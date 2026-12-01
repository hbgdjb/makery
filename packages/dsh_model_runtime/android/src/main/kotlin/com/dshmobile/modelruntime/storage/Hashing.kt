package com.dshmobile.modelruntime.storage

import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale

object Hashing {
    private const val BUFFER = 1024 * 1024

    fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(BUFFER)
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().toHex()
    }

    fun ByteArray.toHex(): String = joinToString("") { byte ->
        String.format(Locale.US, "%02x", byte.toInt() and 0xff)
    }
}
