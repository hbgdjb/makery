package com.dshmobile.modelruntime.inference

/**
 * Thin JNI surface for libdsh_llama.so.
 *
 * The native side is the official llama.android inference core
 * (examples/llama.android/lib/src/main/cpp/ai_chat.cpp), reworked to
 * parameterized load / per-request sampling and a step-based token API
 * (nativeProcessUserPrompt -> repeated nativeNextToken), so no native
 * thread ever calls back into the JVM.
 *
 * Loading is best-effort: builds without the native library still report an
 * unavailable engine instead of crashing the :inference process.
 */
internal object LlamaNative {
    val available: Boolean = runCatching {
        System.loadLibrary("dsh_llama")
        true
    }.getOrDefault(false)

    /** llama_backend_init + Android log redirection; call once per process. */
    external fun nativeInit()

    /** Loads the GGUF model; returns 0 on success, non-zero on failure. */
    external fun nativeLoad(
        modelPath: String,
        contextSize: Int,
        threads: Int,
        gpuLayers: Int,
    ): Int

    /** Creates context, chat templates and batch; returns 0 on success. */
    external fun nativePrepare(): Int

    external fun nativeSystemInfo(): String

    external fun nativeBenchModel(pp: Int, tg: Int, pl: Int, nr: Int): String

    /** Formats + decodes a system message (call right after a successful load). */
    external fun nativeProcessSystemPrompt(systemPrompt: String): Int

    /** Formats + decodes a user message and (re)builds the sampler. */
    external fun nativeProcessUserPrompt(
        userPrompt: String,
        maxTokens: Int,
        temperature: Float,
        topK: Int,
        topP: Float,
    ): Int

    /** Clears kv cache + chat history (start of a replayed conversation). */
    external fun nativeResetConversation(): Int

    /** Appends a historical assistant message without sampling (history replay). */
    external fun nativeProcessAssistantMessage(assistantText: String): Int

    /** Returns the next text piece (完整 UTF-8), or null when generation stops. */
    external fun nativeNextToken(): String?

    external fun nativeUnload()

    external fun nativeShutdown()
}
