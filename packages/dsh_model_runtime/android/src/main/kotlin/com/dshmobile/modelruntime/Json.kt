package com.dshmobile.modelruntime

import android.content.Context
import android.util.Log
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken

/** Small JSON helper so every native boundary uses the same Gson instance. */
object Json {
    val gson: Gson = Gson()

    fun parseObject(text: String): Map<String, Any?> {
        val type = object : TypeToken<Map<String, Any?>>() {}.type
        return gson.fromJson(text, type) ?: emptyMap()
    }

    fun stringify(value: Any?): String = gson.toJson(value)
}

object Logs {
    const val TAG = "DshModelRuntime"

    fun d(message: String) {
        runCatching { Log.d(TAG, message) }
            .onFailure { println("D/$TAG: $message") }
    }

    fun w(message: String, error: Throwable? = null) {
        runCatching { Log.w(TAG, message, error) }
            .onFailure { println("W/$TAG: $message ${error?.stackTraceToString().orEmpty()}") }
    }

    fun e(message: String, error: Throwable? = null) {
        runCatching { Log.e(TAG, message, error) }
            .onFailure { println("E/$TAG: $message ${error?.stackTraceToString().orEmpty()}") }
    }
}
