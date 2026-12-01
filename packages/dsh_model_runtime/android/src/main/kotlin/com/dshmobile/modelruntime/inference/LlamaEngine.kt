package com.dshmobile.modelruntime.inference

import com.dshmobile.modelruntime.IInferenceCallback
import com.dshmobile.modelruntime.Json
import com.dshmobile.modelruntime.Logs
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * llama.cpp engine living in the :inference process.
 *
 * Inference core: official llama.android sample (ai_chat.cpp) ported into
 * libdsh_llama.so — chat template rendering via llama-common, system prompt
 * + multi-turn conversation kept in the native context, per-request sampler.
 *
 * One model at a time. Generation runs on its own thread so the AIDL binder
 * thread returns a job id immediately; deltas are pushed through
 * [IInferenceCallback] and re-emitted by the main process.
 */
object LlamaEngine {
    private val lock = Any()
    private var loaded = false
    private var loadedModelId: String? = null
    private var contextSize = 4096
    private var threads = 0
    private var systemPromptApplied = false
    private var backendInitialized = false
    private var generationThread: Thread? = null

    // Conversation mirror for OpenAI-style `messages` requests: the exact
    // system text and turn history currently present in the native context.
    private var fedSystem: String? = null
    private var fedHistory: List<Pair<String, String>>? = null

    @Volatile
    private var activeJobId: String? = null
    private val cancelRequested = AtomicBoolean(false)

    fun isAvailable(): Boolean = LlamaNative.available

    fun status(mainProcessPid: Int): String {
        val isLoaded = synchronized(lock) { loaded }
        val modelId = synchronized(lock) { loadedModelId }
        return Json.stringify(
            linkedMapOf(
                "available" to LlamaNative.available,
                "state" to when {
                    !LlamaNative.available -> "unavailable"
                    isLoaded -> "loaded"
                    else -> "idle"
                },
                "engine" to "llama.cpp",
                "core" to "llama.android/official",
                "reason" to if (LlamaNative.available) null else "engine_not_installed",
                "modelId" to modelId,
                "contextSize" to synchronized(lock) { if (isLoaded) contextSize else 0 },
                "pid" to android.os.Process.myPid(),
                "processName" to processName(),
                "mainProcessPid" to mainProcessPid,
            ),
        )
    }

    fun load(modelId: String, modelPath: String, optionsJson: String): String {
        if (!LlamaNative.available) {
            return fail("ENGINE_NOT_INSTALLED", "llama.cpp 原生库未打包进当前构建", modelId)
        }
        val modelFile = File(modelPath)
        if (!modelFile.isFile) {
            return fail("MODEL_NOT_FOUND", "模型文件不存在：$modelPath", modelId)
        }

        val options = runCatching { Json.parseObject(optionsJson) }.getOrDefault(emptyMap())
        val requestedContext = intOption(options["contextSize"], 4096).coerceIn(512, 32768)
        val requestedThreads = intOption(options["threads"], defaultThreads()).coerceIn(1, 16)
        val gpuLayers = intOption(options["gpuLayers"], 0)
        val systemPrompt = (options["systemPrompt"] as? String)?.takeIf { it.isNotBlank() }

        synchronized(lock) {
            if (!stopGenerationLocked()) {
                return fail("ENGINE_BUSY", "上一个生成任务仍在收尾，请稍后重试", modelId)
            }
            releaseLocked()

            try {
                ensureBackendLocked()
                if (LlamaNative.nativeLoad(modelPath, requestedContext, requestedThreads, gpuLayers) != 0) {
                    return fail("ENGINE_ERROR", "llama.cpp 无法加载该 GGUF（架构不支持或文件损坏）", modelId)
                }
                if (LlamaNative.nativePrepare() != 0) {
                    LlamaNative.nativeUnload()
                    return fail("ENGINE_ERROR", "llama.cpp 未能创建上下文", modelId)
                }
                // A fresh model must start with a clean chat history (the
                // native message list survives unload otherwise).
                runCatching { LlamaNative.nativeResetConversation() }
                systemPromptApplied = false
                if (systemPrompt != null) {
                    if (LlamaNative.nativeProcessSystemPrompt(systemPrompt) == 0) {
                        systemPromptApplied = true
                    } else {
                        Logs.w("system prompt rejected by native engine; continuing without it")
                    }
                }
                loaded = true
                loadedModelId = modelId
                contextSize = requestedContext
                threads = requestedThreads
                fedSystem = systemPrompt
                fedHistory = emptyList()
            } catch (error: Throwable) {
                Logs.e("llama load failed: ${error.message}", error)
                runCatching { LlamaNative.nativeUnload() }
                loaded = false
                loadedModelId = null
                return fail("ENGINE_ERROR", (error.message ?: "模型加载失败"), modelId)
            }

            val info = runCatching { Json.parseObject(LlamaNative.nativeSystemInfo()) }
                .getOrDefault(emptyMap())
            return Json.stringify(
                linkedMapOf(
                    "ok" to true,
                    "modelId" to modelId,
                    "engine" to "llama.cpp",
                    "core" to "llama.android/official",
                    "contextSize" to contextSize,
                    "threads" to threads,
                    "systemPromptApplied" to systemPromptApplied,
                    "info" to info,
                ),
            )
        }
    }

    fun generate(requestJson: String, callback: IInferenceCallback?): String {
        val request = runCatching { Json.parseObject(requestJson) }.getOrDefault(emptyMap())
        val jobId = (request["jobId"] as? String)?.takeIf { it.isNotBlank() }
            ?: "job-${System.currentTimeMillis()}"

        // Two request shapes:
        //  - OpenAI-style `messages` (from the local HTTP server): history is
        //    replayed into the native context when its prefix does not match.
        //  - legacy `prompt` (example/demo): single user turn, no bookkeeping.
        val managed = request["messages"] is List<*>
        var prompt: String? = null
        var replaySystem: String? = null
        var replayHistory: List<Pair<String, String>> = emptyList()
        if (managed) {
            val messages = parseMessages(request["messages"] as List<*>)
            if (messages == null || messages.last().first != "user") {
                emitDone(callback, jobId, code = "INVALID_REQUEST", message = "messages 最后一条必须是 user 消息")
                return jobId
            }
            prompt = messages.last().second
            val body = messages.dropLast(1)
            replaySystem = body.filter { it.first == "system" }
                .joinToString("\n\n") { it.second }
                .ifBlank { null }
            replayHistory = body.filter { it.first == "user" || it.first == "assistant" }
        } else {
            prompt = request["prompt"] as? String
        }
        if (prompt.isNullOrBlank()) {
            emitDone(callback, jobId, code = "INVALID_REQUEST", message = "prompt 不能为空")
            return jobId
        }
        if (request["kind"] != null && request["kind"] != "text") {
            emitDone(callback, jobId, code = "UNSUPPORTED_KIND", message = "llama.cpp 只支持文本生成")
            return jobId
        }

        synchronized(lock) {
            if (!loaded) {
                emitDone(callback, jobId, code = "ENGINE_NOT_LOADED", message = "请先加载模型")
                return jobId
            }
            if (generationThread?.isAlive == true) {
                emitDone(callback, jobId, code = "ENGINE_BUSY", message = "已有生成任务在运行")
                return jobId
            }

            val maxTokens = intOption(request["maxTokens"], 512).coerceIn(1, 4096)
            val temperature = doubleOption(request["temperature"], 0.7).toFloat().coerceIn(0.0f, 2.0f)
            val topK = intOption(request["topK"], 40).coerceIn(1, 200)
            val topP = doubleOption(request["topP"], 0.95).toFloat().coerceIn(0.0f, 1.0f)
            val systemPrompt = (request["systemPrompt"] as? String)?.takeIf { it.isNotBlank() }

            cancelRequested.set(false)
            activeJobId = jobId
            val modelIdForJob = loadedModelId ?: ""
            val thread = Thread(
                {
                    runGeneration(
                        jobId = jobId,
                        modelId = modelIdForJob,
                        prompt = prompt,
                        maxTokens = maxTokens,
                        temperature = temperature,
                        topK = topK,
                        topP = topP,
                        requestSystemPrompt = systemPrompt,
                        managed = managed,
                        replaySystem = replaySystem,
                        replayHistory = replayHistory,
                        callback = callback,
                    )
                },
                "dsh-llama-generate",
            )
            generationThread = thread
            thread.start()
            return jobId
        }
    }

    /** Parses OpenAI-style content (string or list of text parts). */
    private fun parseMessages(raw: List<*>): List<Pair<String, String>>? {
        val out = ArrayList<Pair<String, String>>(raw.size)
        for (item in raw) {
            val map = item as? Map<*, *> ?: continue
            val role = (map["role"] as? String)?.lowercase() ?: continue
            val content = when (val c = map["content"]) {
                is String -> c
                is List<*> -> c.mapNotNull { part ->
                    (part as? Map<*, *>)?.let { pm ->
                        (pm["text"] as? String) ?: (pm["content"] as? String)
                    }
                }.joinToString("")
                else -> ""
            }
            out.add(role to content)
        }
        return out.ifEmpty { null }
    }

    fun cancel(jobId: String) {
        val matches = synchronized(lock) { activeJobId == jobId || activeJobId == null }
        if (!matches) return
        // The official core has no abort hook; the generation loop notices the
        // flag between tokens. The next processUserPrompt resets short-term
        // native state, so a cancelled turn does not poison the conversation.
        cancelRequested.set(true)
    }

    fun unload() {
        synchronized(lock) {
            if (stopGenerationLocked()) {
                releaseLocked()
            }
        }
    }

    private fun runGeneration(
        jobId: String,
        modelId: String,
        prompt: String,
        maxTokens: Int,
        temperature: Float,
        topK: Int,
        topP: Float,
        requestSystemPrompt: String?,
        managed: Boolean,
        replaySystem: String?,
        replayHistory: List<Pair<String, String>>,
        callback: IInferenceCallback?,
    ) {
        var code: String? = null
        var message: String? = null
        val text = StringBuilder()
        var tokens = 0
        try {
            if (managed) {
                // Replay the conversation prefix unless the native context already
                // holds exactly this system prompt + history.
                synchronized(lock) {
                    val same = fedSystem == replaySystem && fedHistory == replayHistory
                    if (!same) {
                        LlamaNative.nativeResetConversation()
                        replaySystem?.let {
                            if (LlamaNative.nativeProcessSystemPrompt(it) != 0) {
                                Logs.w("system prompt rejected by native engine; continuing without it")
                            }
                            systemPromptApplied = true
                        }
                        for ((role, content) in replayHistory) {
                            if (role == "user") {
                                LlamaNative.nativeProcessUserPrompt(content, 1, temperature, topK, topP)
                            } else {
                                LlamaNative.nativeProcessAssistantMessage(content)
                            }
                        }
                        fedSystem = replaySystem
                        fedHistory = replayHistory
                    }
                }
            } else if (requestSystemPrompt != null) {
                // A per-request system prompt is applied once, before the first user turn.
                synchronized(lock) {
                    if (!systemPromptApplied) {
                        if (LlamaNative.nativeProcessSystemPrompt(requestSystemPrompt) == 0) {
                            systemPromptApplied = true
                        } else {
                            Logs.w("system prompt rejected by native engine; ignoring")
                        }
                    }
                }
            }
            if (LlamaNative.nativeProcessUserPrompt(prompt, maxTokens, temperature, topK, topP) != 0) {
                code = "ENGINE_ERROR"
                message = "用户消息过长或上下文不可用"
            } else {
                while (!cancelRequested.get()) {
                    val piece = LlamaNative.nativeNextToken() ?: break
                    tokens++
                    if (piece.isEmpty()) continue
                    text.append(piece)
                    callback?.onEvent(
                        Json.stringify(
                            linkedMapOf(
                                "type" to "generation.delta",
                                "jobId" to jobId,
                                "kind" to "text",
                                "delta" to piece,
                            ),
                        ),
                    )
                }
                if (cancelRequested.get()) {
                    code = "CANCELLED"
                    message = "生成已取消"
                }
            }
        } catch (error: Throwable) {
            Logs.e("llama generate failed: ${error.message}", error)
            code = "ENGINE_ERROR"
            message = error.message ?: "生成失败"
        } finally {
            if (activeJobId == jobId) activeJobId = null
            // Update the conversation mirror: a clean EOG keeps the native
            // assistant turn, anything else marks the context dirty.
            synchronized(lock) {
                if (managed && code == null) {
                    fedHistory = replayHistory + ("assistant" to text.toString())
                } else if (managed) {
                    fedHistory = null
                } else {
                    // Legacy prompt requests leave unknown state behind.
                    fedHistory = null
                }
            }
        }
        emitDone(
            callback,
            jobId,
            code,
            message,
            result = linkedMapOf(
                "text" to text.toString(),
                "tokens" to tokens,
                "modelId" to modelId,
            ),
        )
    }

    /**
     * Returns false when a generation thread is still alive; the native state
     * must not be freed in that case.
     */
    private fun stopGenerationLocked(): Boolean {
        cancelRequested.set(true)
        val thread = generationThread
        if (thread != null && thread.isAlive) {
            runCatching { thread.join(5_000) }
            if (thread.isAlive) {
                Logs.w("generation thread did not stop in time; keeping native state")
                return false
            }
        }
        generationThread = null
        activeJobId = null
        return true
    }

    private fun ensureBackendLocked() {
        if (backendInitialized) return
        LlamaNative.nativeInit()
        backendInitialized = true
    }

    private fun releaseLocked() {
        if (loaded) {
            runCatching { LlamaNative.nativeUnload() }
        }
        loaded = false
        loadedModelId = null
        systemPromptApplied = false
        fedSystem = null
        fedHistory = null
    }

    private fun fail(code: String, message: String, modelId: String): String = Json.stringify(
        linkedMapOf(
            "ok" to false,
            "modelId" to modelId,
            "code" to code,
            "message" to message,
        ),
    )

    private fun emitDone(
        callback: IInferenceCallback?,
        jobId: String,
        code: String? = null,
        message: String? = null,
        result: Map<String, Any?>? = null,
    ) {
        val payload = linkedMapOf<String, Any?>(
            "type" to "generation.done",
            "jobId" to jobId,
        )
        if (code != null) {
            payload["code"] = code
            payload["message"] = message
        }
        if (result != null) payload["result"] = result
        runCatching { callback?.onEvent(Json.stringify(payload)) }
    }

    private fun defaultThreads(): Int = (Runtime.getRuntime().availableProcessors() - 1)
        .coerceIn(2, 6)

    private fun intOption(value: Any?, fallback: Int): Int = when (value) {
        is Number -> value.toInt()
        is String -> value.toIntOrNull() ?: fallback
        else -> fallback
    }

    private fun doubleOption(value: Any?, fallback: Double): Double = when (value) {
        is Number -> value.toDouble()
        is String -> value.toDoubleOrNull() ?: fallback
        else -> fallback
    }

    private fun processName(): String {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
            android.app.Application.getProcessName()?.let { return it }
        }
        return runCatching {
            File("/proc/self/cmdline").readText().trimEnd('\u0000')
        }.getOrDefault("unknown")
    }
}
