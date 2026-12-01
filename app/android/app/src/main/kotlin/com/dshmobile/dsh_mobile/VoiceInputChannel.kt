package com.dshmobile.dsh_mobile

import android.app.Activity
import android.content.Intent
import android.speech.RecognizerIntent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/** Thin bridge to the platform speech recognizer used by the composer mic. */
object VoiceInputChannel {
    const val NAME = "dsh_mobile/voice"
    private const val REQUEST_CODE = 4201

    private var activity: Activity? = null
    private var pending: MethodChannel.Result? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> start(activity, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun start(activity: Activity, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("BUSY", "语音输入仍在进行", null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PROMPT, "说出你的任务")
        }
        try {
            pending = result
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (error: Throwable) {
            pending = null
            result.error("VOICE", error.message ?: "无法启动语音识别", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val result = pending
        pending = null
        if (result == null) return true
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return true
        }
        val text = data
            ?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.firstOrNull()
            ?.trim()
        result.success(text?.takeIf { it.isNotEmpty() })
        return true
    }
}
