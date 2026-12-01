package com.dshmobile.dsh_mobile.runtime

import java.net.URI
import java.security.MessageDigest

/**
 * Shared Base URL normalization, credential slots and local-endpoint rules.
 *
 * Dart, the gateway and this class must agree on the same base string: the
 * per-provider key slots are derived from it. Always route user input through
 * [normalizeBase] before hashing or sending it to the Host.
 */
object ModelEndpoints {
    /** SharedPreferences keys recording which keys the running Host owns. */
    const val ENV_MODEL_KEY_FP = "env_model_key_fp"
    const val ENV_SEARCH_KEY_FP = "env_search_key_fp"

    private val suffixes = listOf(
        "/chat/completions",
        "/completions",
        "/v1/messages",
        "/messages",
        "/models",
    )

    fun normalizeBase(raw: String): String {
        val value = raw.trim()
        if (value.isEmpty()) return ""
        val parsed = runCatching { URI(value) }.getOrNull()
        if (parsed == null) return legacyNormalize(value)
        val scheme = parsed.scheme?.lowercase()
        val host = parsed.host?.lowercase()?.removePrefix("[")?.removeSuffix("]")
        if (scheme != "http" && scheme != "https") return legacyNormalize(value)
        if (host.isNullOrEmpty()) return legacyNormalize(value)
        val port = when {
            parsed.port == -1 -> -1
            scheme == "http" && parsed.port == 80 -> -1
            scheme == "https" && parsed.port == 443 -> -1
            else -> parsed.port
        }
        var path = parsed.path.orEmpty()
        while (path.endsWith("/")) path = path.dropLast(1)
        for (suffix in suffixes) {
            if (path.endsWith(suffix)) {
                path = path.dropLast(suffix.length)
                while (path.endsWith("/")) path = path.dropLast(1)
                break
            }
        }
        return buildString {
            append(scheme).append("://")
            append(if (host.contains(':')) "[$host]" else host)
            if (port != -1) append(':').append(port)
            append(path)
        }
    }

    /** Stable slot used to isolate credentials for one endpoint/protocol. */
    fun providerSlot(preset: String, api: String, baseURL: String): String {
        return digest(
            listOf(preset, api, normalizeBase(baseURL)).joinToString("|"),
        ).take(8).joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    /**
     * Slot algorithm used before Base URL normalization was unified. Only kept
     * so an upgrade can copy already-saved keys into the new slot.
     */
    fun legacyProviderSlot(preset: String, api: String, baseURL: String): String {
        return digest(
            listOf(preset, api, legacyNormalize(baseURL)).joinToString("|"),
        ).take(8).joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    fun fingerprint(raw: String): String {
        return digest(raw).joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    /**
     * Endpoints on the phone itself or the local network usually do not use
     * an API key. Keep this list aligned with Dart's `isLocalModelHost`.
     */
    fun isLocalHost(rawHost: String): Boolean {
        val host = rawHost.trim().lowercase().removePrefix("[").removeSuffix("]")
        if (host.isEmpty()) return false
        if (host == "localhost" || host == "10.0.2.2" || host.endsWith(".local")) return true
        val parts = host.split('.')
        if (parts.size == 4) {
            val numbers = parts.map { it.toIntOrNull() }
            if (numbers.all { it != null }) {
                val a = numbers[0]!!
                val b = numbers[1]!!
                if (a == 127 || a == 10) return true
                if (a == 192 && b == 168) return true
                if (a == 172 && b in 16..31) return true
                if (a == 169 && b == 254) return true
            }
        }
        if (host.contains(':')) {
            return host == "::1" ||
                host.startsWith("fe80:") ||
                host.startsWith("fc") ||
                host.startsWith("fd")
        }
        return false
    }

    private fun digest(raw: String): ByteArray {
        return MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
    }

    private fun legacyNormalize(raw: String): String {
        var value = raw.trim()
        while (value.endsWith("/")) value = value.dropLast(1)
        for (suffix in suffixes) {
            if (value.endsWith(suffix)) {
                value = value.dropLast(suffix.length)
                while (value.endsWith("/")) value = value.dropLast(1)
                break
            }
        }
        return value
    }
}
