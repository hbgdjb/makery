package com.dshmobile.dsh_mobile.runtime

import org.json.JSONArray
import org.json.JSONObject
import java.io.InputStream
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.net.UnknownHostException
import javax.net.ssl.SSLException

/** A provider model list entry with only non-secret metadata. */
data class DiscoveredModel(
    val id: String,
    val ownedBy: String? = null,
    val name: String? = null,
)

class DiscoveryFailure(
    val code: String,
    message: String,
    val statusCode: Int? = null,
    val snippet: String? = null,
) : Exception(message)

/**
 * Provider-side model discovery. Kept in Native so the saved per-provider Key
 * never has to cross the MethodChannel back into Dart.
 */
object ModelDiscovery {
    private const val MAX_BODY = 2_000_000
    private const val MAX_PAGES = 10

    private val nonChat = Regex(
        "(embed|embedding|rerank|tts|speech|transcrib|whisper|moderation|" +
            "dall-e|stable-diffusion|sdxl|flux|image|video)",
        RegexOption.IGNORE_CASE,
    )

    fun discover(
        baseURL: String,
        api: String,
        preset: String,
        apiKey: String,
        showAll: Boolean,
        noAuth: Boolean,
    ): Map<String, Any?> {
        val base = ModelEndpoints.normalizeBase(baseURL)
        if (base.isEmpty()) {
            throw DiscoveryFailure("ENDPOINT_NOT_FOUND", "Base URL 为空")
        }
        if (apiKey.isBlank() && !noAuth) {
            throw DiscoveryFailure("AUTH_REQUIRED", "请先填写 API Key")
        }
        val isOllama = preset == "ollama" || base.contains(":11434")
        val isGemini = preset == "gemini" || runCatching {
            URL(base).host == "generativelanguage.googleapis.com"
        }.getOrDefault(false)

        val raw = try {
            when {
                isOllama -> discoverOllama(base)
                isGemini -> discoverGemini(apiKey)
                api == "anthropic-messages" -> discoverAnthropic(base, apiKey)
                else -> discoverOpenAI(base, apiKey)
            }
        } catch (error: DiscoveryFailure) {
            throw error
        } catch (error: SocketTimeoutException) {
            throw DiscoveryFailure("NETWORK_TIMEOUT", "请求超时，请检查网络后重试")
        } catch (error: UnknownHostException) {
            throw DiscoveryFailure("NETWORK_ERROR", "无法解析端点地址：${error.message.orEmpty()}")
        } catch (error: ConnectException) {
            throw DiscoveryFailure("NETWORK_ERROR", "无法连接端点：${error.message.orEmpty()}")
        } catch (error: SSLException) {
            throw DiscoveryFailure("TLS_ERROR", "TLS 握手失败：${error.message.orEmpty()}")
        } catch (error: Exception) {
            throw DiscoveryFailure("PROVIDER_ERROR", error.message ?: "模型列表请求失败")
        }

        val seen = LinkedHashMap<String, DiscoveredModel>()
        for (model in raw) {
            val id = model.id.trim()
            if (id.isEmpty() || seen.containsKey(id)) continue
            seen[id] = model.copy(id = id)
        }
        // `models` is what the picker shows (respects "show all"); `chatModels`
        // is always safe to write into the DSH model catalog.
        val chatModels = seen.values
            .filterNot { nonChat.containsMatchIn(it.id) }
            .sortedBy { it.id.lowercase() }
        val models = (if (showAll) seen.values else chatModels)
            .sortedBy { it.id.lowercase() }
        if (models.isEmpty()) {
            throw DiscoveryFailure(
                "EMPTY_MODEL_LIST",
                if (showAll) "供应商没有返回可用模型" else "供应商没有返回对话模型，可尝试显示全部模型",
            )
        }
        return mapOf(
            "models" to models.map {
                mapOf(
                    "id" to it.id,
                    "ownedBy" to it.ownedBy,
                    "name" to it.name,
                )
            },
            "chatModels" to chatModels.map {
                mapOf(
                    "id" to it.id,
                    "ownedBy" to it.ownedBy,
                    "name" to it.name,
                )
            },
            "source" to "provider",
            "fetchedAt" to System.currentTimeMillis(),
            "filtered" to (seen.size - chatModels.size).coerceAtLeast(0),
        )
    }

    private fun discoverOllama(base: String): List<DiscoveredModel> {
        val root = base.removeSuffix("/v1").trimEnd('/')
        val body = httpGet("$root/api/tags", emptyMap())
        val json = parse(body)
        val array = json.optJSONArray("models") ?: JSONArray()
        val out = ArrayList<DiscoveredModel>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val id = item.optString("name").ifBlank { item.optString("model") }
            if (id.isNotBlank()) out.add(DiscoveredModel(id, name = id))
        }
        return out
    }

    private fun discoverGemini(apiKey: String): List<DiscoveredModel> {
        var token: String? = null
        var page = 0
        val out = ArrayList<DiscoveredModel>()
        do {
            val url = buildString {
                append("https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")
                token?.takeIf { it.isNotBlank() }?.let {
                    append("&pageToken=").append(URLEncoder.encode(it, "UTF-8"))
                }
            }
            val json = parse(httpGet(url, mapOf("x-goog-api-key" to apiKey)))
            val array = json.optJSONArray("models") ?: JSONArray()
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val methods = item.optJSONArray("supportedGenerationMethods")
                val canChat = methods == null || (0 until methods.length()).any {
                    methods.optString(it) == "generateContent"
                }
                if (!canChat) continue
                val id = item.optString("name").removePrefix("models/")
                if (id.isNotBlank()) {
                    out.add(DiscoveredModel(id, ownedBy = "google", name = item.optString("displayName")))
                }
            }
            token = json.optString("nextPageToken").takeIf { it.isNotBlank() }
            page += 1
        } while (token != null && page < MAX_PAGES)
        return out
    }

    private fun discoverAnthropic(base: String, apiKey: String): List<DiscoveredModel> {
        val root = base.removeSuffix("/v1").trimEnd('/')
        var after: String? = null
        var page = 0
        val out = ArrayList<DiscoveredModel>()
        do {
            val url = buildString {
                append(root).append("/v1/models?limit=100")
                after?.takeIf { it.isNotBlank() }?.let {
                    append("&after_id=").append(URLEncoder.encode(it, "UTF-8"))
                }
            }
            val json = parse(
                httpGet(
                    url,
                    mapOf(
                        "x-api-key" to apiKey,
                        "anthropic-version" to "2023-06-01",
                    ),
                ),
            )
            val array = json.optJSONArray("data") ?: JSONArray()
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val id = item.optString("id")
                if (id.isNotBlank()) {
                    out.add(DiscoveredModel(id, ownedBy = "anthropic", name = item.optString("display_name")))
                }
            }
            after = if (json.optBoolean("has_more")) json.optString("last_id").takeIf { it.isNotBlank() } else null
            page += 1
        } while (after != null && page < MAX_PAGES)
        return out
    }

    private fun discoverOpenAI(base: String, apiKey: String): List<DiscoveredModel> {
        var after: String? = null
        var page = 0
        val out = ArrayList<DiscoveredModel>()
        do {
            val url = buildString {
                append(base).append("/models")
                after?.takeIf { it.isNotBlank() }?.let {
                    append("?after=").append(URLEncoder.encode(it, "UTF-8"))
                }
            }
            val json = parse(httpGet(url, mapOf("Authorization" to "Bearer $apiKey")))
            val array = json.optJSONArray("data") ?: json.optJSONArray("models") ?: JSONArray()
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index)
                val id = if (item != null) {
                    item.optString("id").ifBlank { item.optString("model") }
                } else {
                    array.optString(index)
                }
                if (id.isNotBlank()) {
                    out.add(
                        DiscoveredModel(
                            id,
                            ownedBy = item?.optString("owned_by")?.takeIf { it.isNotBlank() },
                            name = item?.optString("name")?.takeIf { it.isNotBlank() },
                        ),
                    )
                }
            }
            after = if (json.optBoolean("has_more")) json.optString("last_id").takeIf { it.isNotBlank() } else null
            page += 1
        } while (after != null && page < MAX_PAGES)
        return out
    }

    private fun httpGet(url: String, headers: Map<String, String>): String {
        var current = url
        var redirects = 0
        while (true) {
            val connection = URL(current).openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "GET"
                connection.connectTimeout = 15_000
                connection.readTimeout = 25_000
                // Never let HttpURLConnection replay credentials to another
                // origin; redirects are followed manually below.
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Accept", "application/json")
                connection.setRequestProperty("User-Agent", "MAKERY/1.0")
                for ((name, value) in headers) connection.setRequestProperty(name, value)
                val status = connection.responseCode
                if (status in 300..399) {
                    val location = connection.getHeaderField("Location")
                    if (location.isNullOrBlank()) {
                        throw DiscoveryFailure("PROVIDER_ERROR", "端点返回重定向但缺少 Location")
                    }
                    if (redirects >= 3) {
                        throw DiscoveryFailure("PROVIDER_ERROR", "端点重定向次数过多")
                    }
                    val source = URL(current)
                    val target = URL(source, location)
                    if (!sameOrigin(source, target)) {
                        throw DiscoveryFailure(
                            "PROVIDER_ERROR",
                            "端点重定向到其他域名，已拒绝携带凭据",
                        )
                    }
                    current = target.toString()
                    redirects += 1
                    continue
                }
                val stream = if (status in 200..299) connection.inputStream else connection.errorStream
                val body = readLimited(stream)
                if (status !in 200..299) {
                    val snippet = body.trim().replace(Regex("\\s+"), " ").take(300)
                    throw DiscoveryFailure(
                        codeForStatus(status),
                        "模型列表请求失败 HTTP $status${if (snippet.isEmpty()) "" else "：$snippet"}",
                        status,
                        snippet,
                    )
                }
                return body
            } finally {
                connection.disconnect()
            }
        }
    }

    private fun sameOrigin(first: URL, second: URL): Boolean {
        if (!first.protocol.equals(second.protocol, ignoreCase = true)) return false
        if (!first.host.equals(second.host, ignoreCase = true)) return false
        val firstPort = if (first.port == -1) first.defaultPort else first.port
        val secondPort = if (second.port == -1) second.defaultPort else second.port
        return firstPort == secondPort
    }

    private fun readLimited(stream: InputStream?): String {
        if (stream == null) return ""
        stream.use { input ->
            val bytes = ByteArray(8192)
            val out = java.io.ByteArrayOutputStream()
            var total = 0
            while (total < MAX_BODY) {
                val read = input.read(bytes)
                if (read <= 0) break
                val keep = minOf(read, MAX_BODY - total)
                out.write(bytes, 0, keep)
                total += keep
            }
            return out.toString(Charsets.UTF_8.name())
        }
    }

    private fun parse(body: String): JSONObject {
        return try {
            if (body.trimStart().startsWith("[")) {
                JSONObject().put("data", JSONArray(body))
            } else {
                JSONObject(body)
            }
        } catch (error: Exception) {
            throw DiscoveryFailure("INVALID_RESPONSE", "返回内容不是 JSON 模型列表，Base URL 可能不是 API 端点")
        }
    }

    private fun codeForStatus(status: Int): String = when (status) {
        401, 403 -> "AUTH_INVALID"
        404 -> "ENDPOINT_NOT_FOUND"
        400 -> "BAD_REQUEST"
        429 -> "RATE_LIMITED"
        in 500..599 -> "PROVIDER_ERROR"
        else -> "PROVIDER_ERROR"
    }
}
