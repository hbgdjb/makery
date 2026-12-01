package com.dshmobile.modelruntime

import android.os.Handler
import android.os.Looper
import com.dshmobile.modelruntime.gguf.GgufMetadataReader
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Flutter entry point. Two channels only:
 * - MethodChannel for commands and queries
 * - EventChannel for download/engine/generation events
 *
 * UI lives in the host app; this plugin is headless.
 */
class DshModelRuntimePlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private lateinit var manager: ModelManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newCachedThreadPool { runnable ->
        Thread(runnable, "dsh-model-channel")
    }

    private var eventSink: EventChannel.EventSink? = null
    private val eventListener: (Map<String, Any?>) -> Unit = { event ->
        mainHandler.post {
            runCatching { eventSink?.success(event) }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val host = ModelRuntimeHost.create(binding.applicationContext)
        manager = ModelRuntimeHolder.init(host)
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL)
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL)
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        manager.events.removeListener(eventListener)
        eventSink = null
        executor.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        executor.execute {
            val outcome = runCatching { dispatch(call) }
            mainHandler.post {
                outcome.onSuccess { result.success(it) }
                    .onFailure { error ->
                        when (error) {
                            is ModelException -> result.error(error.errorCode, error.message, null)
                            else -> result.error(
                                "INTERNAL",
                                error.message ?: "model runtime error",
                                null,
                            )
                        }
                    }
            }
        }
    }

    private fun dispatch(call: MethodCall): Any? {
        return when (call.method) {
            "probeDevice" -> manager.probeDevice()
            "catalog" -> manager.catalog()
            "storageInfo" -> manager.storageInfo()
            "downloadState" -> manager.downloadState(requireString(call, "modelId"))
            "startDownload" -> {
                manager.startDownload(requireString(call, "modelId"))
                null
            }
            "pause" -> {
                manager.pause(requireString(call, "modelId"))
                null
            }
            "resume" -> {
                manager.resume(requireString(call, "modelId"))
                null
            }
            "cancel" -> {
                manager.cancel(requireString(call, "modelId"))
                null
            }
            "delete" -> {
                manager.delete(requireString(call, "modelId"))
                null
            }
            "verify" -> manager.verify(requireString(call, "modelId"))
            "licenseStatus" -> manager.licenseStatus(requireString(call, "modelId"))
            "acceptLicense" -> {
                manager.acceptLicense(
                    requireString(call, "modelId"),
                    requireString(call, "licenseVersion"),
                )
                null
            }
            "setAllowNonCommercial" -> {
                manager.setAllowNonCommercial(call.argument<Boolean>("value") == true)
                null
            }
            "allowNonCommercial" -> manager.allowNonCommercial()
            "engineStatus" -> manager.engineStatus()
            "loadEngine" -> {
                val options = Json.stringify(call.argument<Any?>("options") ?: emptyMap<String, Any?>())
                manager.loadEngine(requireString(call, "modelId"), options)
            }
            "generate" -> {
                val request = call.arguments as? Map<*, *>
                    ?: throw ModelException("INVALID_REQUEST", "generate 参数缺失")
                manager.generate(Json.stringify(request))
            }
            "cancelGeneration" -> {
                manager.cancelGeneration(requireString(call, "jobId"))
                null
            }
            "unloadEngine" -> {
                manager.unloadEngine()
                null
            }
            "parseGgufMetadata" -> parseGgufMetadata(requireString(call, "path"))
            "openUrl" -> {
                manager.openUrl(requireString(call, "url"))
                null
            }
            else -> throw ModelException("METHOD_NOT_FOUND", "未知方法：${call.method}")
        }
    }

    private fun requireString(call: MethodCall, key: String): String {
        return call.argument<String>(key)?.takeIf { it.isNotBlank() }
            ?: throw ModelException("INVALID_ARGUMENT", "缺少参数 $key")
    }

    /**
     * Reads GGUF header/metadata straight from a file on disk (ported from the
     * official llama.android sample) and returns an UI-friendly summary.
     */
    private fun parseGgufMetadata(path: String): Map<String, Any?> {
        val file = java.io.File(path)
        if (!file.isFile) throw ModelException("MODEL_NOT_FOUND", "模型文件不存在：$path")
        val metadata = file.inputStream().use {
            GgufMetadataReader.create().readStructuredMetadata(it)
        }
        return linkedMapOf(
            "path" to path,
            "version" to metadata.version.label,
            "tensorCount" to metadata.tensorCount,
            "kvCount" to metadata.kvCount,
            "name" to metadata.basic.name,
            "nameLabel" to metadata.basic.nameLabel,
            "sizeLabel" to metadata.basic.sizeLabel,
            "architecture" to metadata.architecture?.architecture,
            "fileType" to metadata.architecture?.fileType,
            "vocabSize" to metadata.architecture?.vocabSize,
            "contextLength" to metadata.dimensions?.contextLength,
            "embeddingSize" to metadata.dimensions?.embeddingSize,
            "blockCount" to metadata.dimensions?.blockCount,
            "feedForwardSize" to metadata.dimensions?.feedForwardSize,
            "headCount" to metadata.attention?.headCount,
            "headCountKv" to metadata.attention?.headCountKv,
            "keyLength" to metadata.attention?.keyLength,
            "valueLength" to metadata.attention?.valueLength,
            "experts" to metadata.experts?.count,
            "expertsUsed" to metadata.experts?.usedCount,
            "tokenizerModel" to metadata.tokenizer?.model,
            "chatTemplatePresent" to (metadata.tokenizer?.chatTemplate?.isNotBlank() == true),
            "license" to metadata.author?.license,
            "languages" to metadata.additional?.languages,
            "tags" to metadata.additional?.tags,
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        manager.events.removeListener(eventListener)
        manager.events.addListener(eventListener)
        manager.emitSnapshot()
    }

    override fun onCancel(arguments: Any?) {
        manager.events.removeListener(eventListener)
        eventSink = null
    }

    companion object {
        private const val METHOD_CHANNEL = "dsh_model_runtime"
        private const val EVENT_CHANNEL = "dsh_model_runtime/events"
    }
}
