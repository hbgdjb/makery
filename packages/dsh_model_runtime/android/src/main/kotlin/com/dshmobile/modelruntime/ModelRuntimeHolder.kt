package com.dshmobile.modelruntime

import android.content.Context

/**
 * Process-wide holder so ModelDownloadService can reach the same manager the
 * Flutter plugin created. It is process-local by design; the :inference
 * process has its own copy and never touches downloads.
 */
object ModelRuntimeHolder {
    @Volatile
    private var manager: ModelManager? = null

    fun init(host: ModelRuntimeHost): ModelManager {
        manager?.let { return it }
        return synchronized(this) {
            manager ?: ModelManager(host).also {
                manager = it
                it.initialize()
            }
        }
    }

    fun get(context: Context): ModelManager {
        manager?.let { return it }
        return init(ModelRuntimeHost.create(context))
    }

    fun peek(): ModelManager? = manager
}
