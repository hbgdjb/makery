package com.dshmobile.modelruntime.engine

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import android.os.Process
import com.dshmobile.modelruntime.IInferenceCallback
import com.dshmobile.modelruntime.IInferenceService
import com.dshmobile.modelruntime.Json
import com.dshmobile.modelruntime.Logs
import com.dshmobile.modelruntime.ModelException
import com.dshmobile.modelruntime.inference.InferenceService
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Main-process AIDL client.
 *
 * The binding is kept alive between calls: a loaded llama.cpp context lives in
 * the :inference process, so unbinding after every request would tear the
 * engine down. [unload] releases the binding explicitly; if the remote process
 * dies the next call rebinds from scratch.
 */
class InferenceClient(context: Context) {
    private val appContext = context.applicationContext
    private val lock = Any()

    @Volatile
    private var service: IInferenceService? = null
    private var connection: ServiceConnection? = null
    private var generationCallback: IInferenceCallback? = null

    fun status(): Map<String, Any?> {
        return try {
            Json.parseObject(requireService().status())
        } catch (error: Throwable) {
            Logs.w("inference status failed: ${error.message}", error)
            linkedMapOf(
                "available" to false,
                "state" to "unavailable",
                "engine" to "none",
                "reason" to "bind_failed",
                "message" to (error.message ?: "bind failed"),
                "pid" to 0,
                "processName" to "-",
                "mainProcessPid" to Process.myPid(),
            )
        }
    }

    fun load(modelId: String, modelPath: String, optionsJson: String): Map<String, Any?> {
        return try {
            Json.parseObject(requireService().load(modelId, modelPath, optionsJson))
        } catch (error: Throwable) {
            throw ModelException("ENGINE_UNAVAILABLE", error.message ?: "engine bind failed")
        }
    }

    fun generate(requestJson: String, onEvent: (String) -> Unit): String {
        return try {
            val callback = object : IInferenceCallback.Stub() {
                override fun onEvent(eventJson: String) {
                    onEvent(eventJson)
                }
            }
            generationCallback = callback
            requireService().generate(requestJson, callback)
        } catch (error: Throwable) {
            throw ModelException("ENGINE_UNAVAILABLE", error.message ?: "engine bind failed")
        }
    }

    fun cancel(jobId: String) {
        runCatching { service?.cancel(jobId) }
    }

    fun unload() {
        runCatching { service?.unload() }
        release()
    }

    /** Drops the binding so a crashed/idle engine process can be reclaimed. */
    fun release() {
        synchronized(lock) {
            val conn = connection
            connection = null
            service = null
            generationCallback = null
            if (conn != null) {
                runCatching { appContext.unbindService(conn) }
            }
        }
    }

    private fun requireService(): IInferenceService {
        service?.let { return it }
        synchronized(lock) {
            service?.let { return it }
            connection?.let { runCatching { appContext.unbindService(it) } }
            connection = null

            val latch = CountDownLatch(1)
            var connected: IInferenceService? = null
            var disconnected = false
            val conn = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                    connected = IInferenceService.Stub.asInterface(binder)
                    latch.countDown()
                }

                override fun onServiceDisconnected(name: ComponentName?) {
                    if (service === connected) service = null
                    disconnected = true
                    latch.countDown()
                }

                override fun onBindingDied(name: ComponentName?) {
                    if (service === connected) service = null
                    disconnected = true
                    latch.countDown()
                }
            }
            val intent = Intent(appContext, InferenceService::class.java).apply {
                putExtra(InferenceService.EXTRA_MAIN_PID, Process.myPid())
            }
            val bound = try {
                appContext.bindService(intent, conn, Context.BIND_AUTO_CREATE)
            } catch (error: Throwable) {
                throw ModelException("ENGINE_UNAVAILABLE", error.message ?: "bind failed")
            }
            if (!bound) {
                throw ModelException("ENGINE_UNAVAILABLE", "无法绑定 :inference 进程")
            }
            if (!latch.await(BIND_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
                runCatching { appContext.unbindService(conn) }
                throw ModelException("ENGINE_UNAVAILABLE", "绑定 :inference 进程超时")
            }
            val remote = connected
            if (disconnected || remote == null) {
                runCatching { appContext.unbindService(conn) }
                throw ModelException("ENGINE_UNAVAILABLE", ":inference 进程已断开")
            }
            connection = conn
            service = remote
            return remote
        }
    }

    companion object {
        private const val BIND_TIMEOUT_MS = 5_000L
    }
}
