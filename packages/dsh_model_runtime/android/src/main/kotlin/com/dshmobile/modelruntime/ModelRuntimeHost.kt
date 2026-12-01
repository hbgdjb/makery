package com.dshmobile.modelruntime

import android.content.Context
import android.content.pm.ApplicationInfo
import java.io.File

data class NetworkConfig(
    val connectTimeoutMs: Int = 15_000,
    val readTimeoutMs: Int = 30_000,
    val userAgent: String = "DSHModelRuntime/0.1 (Android)",
)

/**
 * Dependencies the module needs from the host app.
 *
 * The host is constructed by [DshModelRuntimePlugin] today; keeping it as a
 * data holder means a future host-side settings page can override paths and
 * network policy without touching ModelManager.
 */
class ModelRuntimeHost(
    val context: Context,
    val modelRoot: File,
    val downloadRoot: File,
    val cacheRoot: File,
    val networkConfig: NetworkConfig,
    val isDebuggable: Boolean,
) {
    val prefs by lazy {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    companion object {
        const val PREFS_NAME = "dsh_model_runtime"

        fun create(context: Context): ModelRuntimeHost {
            val app = context.applicationContext
            val root = app.getExternalFilesDir("models")
                ?: File(app.filesDir, "models")
            val downloads = File(root, "downloads")
            val cache = File(app.cacheDir, "models")
            root.mkdirs()
            downloads.mkdirs()
            cache.mkdirs()
            val debuggable =
                (app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
            return ModelRuntimeHost(
                context = app,
                modelRoot = root,
                downloadRoot = downloads,
                cacheRoot = cache,
                networkConfig = NetworkConfig(),
                isDebuggable = debuggable,
            )
        }
    }
}
