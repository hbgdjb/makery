package com.dshmobile.dsh_mobile.runtime

import android.content.Context

/** Process-wide runtime singleton; survives Activity recreation. */
object DshRuntimeHolder {
    @Volatile
    private var instance: DshRuntime? = null

    fun get(context: Context): DshRuntime =
        instance ?: synchronized(this) {
            instance ?: DshRuntime(context.applicationContext).also { instance = it }
        }
}
