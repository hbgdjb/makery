package com.dshmobile.modelruntime.inference

import android.app.Application
import android.os.Build
import android.os.Process
import com.dshmobile.modelruntime.IInferenceCallback
import com.dshmobile.modelruntime.Json

/**
 * v1 engine placeholder. It proves the AIDL/process boundary; the next phase
 * replaces it with LlamaEngine / DiffusionEngine without changing the AIDL.
 */
object StubEngine {
    fun status(mainProcessPid: Int): String = Json.stringify(
        linkedMapOf(
            "available" to false,
            "state" to "unavailable",
            "engine" to "none",
            "reason" to "engine_not_installed",
            "pid" to Process.myPid(),
            "processName" to processName(),
            "mainProcessPid" to mainProcessPid,
        ),
    )

    fun load(modelId: String, modelPath: String, optionsJson: String): String = Json.stringify(
        linkedMapOf(
            "ok" to false,
            "modelId" to modelId,
            "code" to "ENGINE_NOT_INSTALLED",
            "message" to "推理引擎尚未接入（第二阶段）",
        ),
    )

    fun generate(requestJson: String, callback: IInferenceCallback?): String {
        val request = runCatching { Json.parseObject(requestJson) }.getOrDefault(emptyMap())
        val jobId = (request["jobId"] as? String)?.takeIf { it.isNotBlank() }
            ?: "job-${System.currentTimeMillis()}"
        val event = Json.stringify(
            linkedMapOf(
                "type" to "generation.done",
                "jobId" to jobId,
                "code" to "ENGINE_NOT_INSTALLED",
                "message" to "推理引擎尚未接入（第二阶段）",
            ),
        )
        runCatching { callback?.onEvent(event) }
        return jobId
    }

    private fun processName(): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Application.getProcessName()?.let { return it }
        }
        return runCatching {
            java.io.File("/proc/self/cmdline").readText().trimEnd('\u0000')
        }.getOrDefault("unknown")
    }
}
