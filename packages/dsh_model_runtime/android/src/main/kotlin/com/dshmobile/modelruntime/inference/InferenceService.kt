package com.dshmobile.modelruntime.inference

import android.app.Service
import android.content.Intent
import android.os.IBinder
import com.dshmobile.modelruntime.IInferenceCallback
import com.dshmobile.modelruntime.IInferenceService
import com.dshmobile.modelruntime.Json
import com.dshmobile.modelruntime.Logs

/**
 * Runs in the :inference process. Holds at most one native engine at a time.
 * The AIDL contract is unchanged: JSON in, JSON/events out.
 */
class InferenceService : Service() {
    private var mainProcessPid: Int = 0
    private var activeEngine: String = ENGINE_NONE

    private val binder = object : IInferenceService.Stub() {
        override fun load(modelId: String, modelPath: String, optionsJson: String): String {
            val options = runCatching { Json.parseObject(optionsJson) }.getOrDefault(emptyMap())
            val engine = (options["engine"] as? String)?.lowercase() ?: "llama.cpp"
            activeEngine = engine
            return when (engine) {
                "llama.cpp" -> LlamaEngine.load(modelId, modelPath, optionsJson)
                else -> {
                    activeEngine = ENGINE_STUB
                    StubEngine.load(modelId, modelPath, optionsJson)
                }
            }
        }

        override fun generate(requestJson: String, callback: IInferenceCallback?): String {
            return when (activeEngine) {
                "llama.cpp" -> LlamaEngine.generate(requestJson, callback)
                else -> StubEngine.generate(requestJson, callback)
            }
        }

        override fun cancel(jobId: String) {
            if (activeEngine == "llama.cpp") {
                LlamaEngine.cancel(jobId)
            }
        }

        override fun unload() {
            if (activeEngine == "llama.cpp") {
                LlamaEngine.unload()
            }
            activeEngine = ENGINE_NONE
        }

        override fun status(): String {
            if (LlamaEngine.isAvailable()) {
                return LlamaEngine.status(mainProcessPid)
            }
            return StubEngine.status(mainProcessPid)
        }
    }

    override fun onBind(intent: Intent?): IBinder {
        mainProcessPid = intent?.getIntExtra(EXTRA_MAIN_PID, 0) ?: 0
        Logs.d("inference bound, main pid=$mainProcessPid")
        return binder
    }

    override fun onDestroy() {
        if (activeEngine == "llama.cpp") {
            runCatching { LlamaEngine.unload() }
        }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_MAIN_PID = "mainProcessPid"
        private const val ENGINE_NONE = "none"
        private const val ENGINE_STUB = "stub"
    }
}
