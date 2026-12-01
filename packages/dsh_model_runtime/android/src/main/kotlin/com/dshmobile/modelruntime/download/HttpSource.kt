package com.dshmobile.modelruntime.download

import com.dshmobile.modelruntime.NetworkConfig
import java.io.BufferedInputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

open class DownloadException(message: String, cause: Throwable? = null) :
    IOException(message, cause)

class SourceUnavailableException(message: String, cause: Throwable? = null) :
    DownloadException(message, cause)

class RangeNotSupportedException(message: String) : DownloadException(message)

class ShaMismatchException(val expected: String, val actual: String) :
    DownloadException("SHA-256 mismatch: expected $expected, got $actual")

class DownloadPausedException : DownloadException("paused")

class DownloadCancelledException : DownloadException("cancelled")

/**
 * Minimal HTTP client built on HttpURLConnection.
 *
 * OkHttp was in the original design, but the host build is offline-first and
 * has no OkHttp in its Gradle cache. HttpURLConnection covers everything the
 * downloader needs (Range, ETag, redirects) with zero new dependencies.
 */
class HttpSource(private val network: NetworkConfig) {

    data class Probe(
        val url: String,
        val totalBytes: Long,
        val etag: String?,
        val lastModified: String?,
        val ranges: Boolean,
    )

    class RangeResponse(
        val stream: InputStream,
        val totalBytes: Long,
        val etag: String?,
        val lastModified: String?,
        private val connection: HttpURLConnection,
    ) : AutoCloseable {
        override fun close() {
            runCatching { stream.close() }
            runCatching { connection.disconnect() }
        }
    }

    @Throws(IOException::class)
    fun probe(url: String): Probe {
        // A ranged GET is the most reliable probe: it both returns the total
        // length and proves the server honours Range. Some servers reject
        // HEAD, so HEAD is only a fallback.
        val ranged = runCatching { open(url, "GET", "bytes=0-0") }
        if (ranged.isSuccess) {
            val connection = ranged.getOrThrow()
            try {
                val code = connection.responseCode
                if (code == HttpURLConnection.HTTP_PARTIAL) {
                    val total = parseContentRangeTotal(connection.getHeaderField("Content-Range"))
                        ?: throw IOException("Content-Range missing total")
                    val probe = Probe(
                        url = connection.url.toString(),
                        totalBytes = total,
                        etag = connection.getHeaderField("ETag"),
                        lastModified = connection.getHeaderField("Last-Modified"),
                        ranges = true,
                    )
                    drain(connection)
                    return probe
                }
                if (code == HttpURLConnection.HTTP_OK) {
                    val total = connection.contentLengthLong
                    if (total > 0) {
                        val probe = Probe(
                            url = connection.url.toString(),
                            totalBytes = total,
                            etag = connection.getHeaderField("ETag"),
                            lastModified = connection.getHeaderField("Last-Modified"),
                            ranges = false,
                        )
                        drain(connection)
                        return probe
                    }
                }
            } finally {
                runCatching { connection.disconnect() }
            }
        }

        // HEAD fallback.
        val head = open(url, "HEAD", null)
        return try {
            val code = head.responseCode
            if (code !in 200..299) {
                throw SourceUnavailableException("HTTP $code for $url")
            }
            val total = head.contentLengthLong
            if (total <= 0) {
                throw SourceUnavailableException("server did not give a file size for $url")
            }
            Probe(
                url = head.url.toString(),
                totalBytes = total,
                etag = head.getHeaderField("ETag"),
                lastModified = head.getHeaderField("Last-Modified"),
                ranges = head.getHeaderField("Accept-Ranges")?.contains("bytes") == true,
            )
        } finally {
            runCatching { head.disconnect() }
        }
    }

    @Throws(IOException::class)
    fun openRange(url: String, start: Long, endInclusive: Long): RangeResponse {
        val connection = open(url, "GET", "bytes=$start-$endInclusive")
        val code = connection.responseCode
        if (code == HttpURLConnection.HTTP_PARTIAL) {
            val contentRange = connection.getHeaderField("Content-Range")
            val rangeStart = parseContentRangeStart(contentRange)
            if (rangeStart != null && rangeStart != start) {
                connection.disconnect()
                throw IOException("server returned range starting at $rangeStart instead of $start")
            }
            return RangeResponse(
                stream = BufferedInputStream(connection.inputStream, BUFFER_SIZE),
                totalBytes = parseContentRangeTotal(contentRange) ?: -1,
                etag = connection.getHeaderField("ETag"),
                lastModified = connection.getHeaderField("Last-Modified"),
                connection = connection,
            )
        }
        if (code == HttpURLConnection.HTTP_OK && start == 0L) {
            // Server ignored Range; valid only for a single full download.
            return RangeResponse(
                stream = BufferedInputStream(connection.inputStream, BUFFER_SIZE),
                totalBytes = connection.contentLengthLong,
                etag = connection.getHeaderField("ETag"),
                lastModified = connection.getHeaderField("Last-Modified"),
                connection = connection,
            )
        }
        if (code == 416) {
            connection.disconnect()
            throw RangeNotSupportedException("HTTP 416 for range $start-$endInclusive")
        }
        val message = runCatching {
            connection.errorStream?.bufferedReader()?.use { it.readText().take(200) }
        }.getOrNull()
        connection.disconnect()
        throw IOException("HTTP $code for range $start-$endInclusive ${message.orEmpty()}")
    }

    private fun open(url: String, method: String, range: String?): HttpURLConnection {
        var current = url
        var redirects = 0
        while (true) {
            val connection = URL(current).openConnection() as HttpURLConnection
            connection.instanceFollowRedirects = false
            connection.requestMethod = method
            connection.connectTimeout = network.connectTimeoutMs
            connection.readTimeout = network.readTimeoutMs
            connection.setRequestProperty("User-Agent", network.userAgent)
            connection.setRequestProperty("Accept-Encoding", "identity")
            if (range != null) connection.setRequestProperty("Range", range)
            val code = connection.responseCode
            if (code in 300..399) {
                val location = connection.getHeaderField("Location")
                connection.disconnect()
                if (location.isNullOrBlank()) {
                    throw IOException("HTTP $code without Location for $url")
                }
                redirects++
                if (redirects > MAX_REDIRECTS) {
                    throw IOException("too many redirects for $url")
                }
                current = URL(URL(current), location).toString()
                continue
            }
            return connection
        }
    }

    private fun drain(connection: HttpURLConnection) {
        runCatching { connection.inputStream?.use { input -> input.read(ByteArray(1)) } }
    }

    companion object {
        private const val MAX_REDIRECTS = 6
        private const val BUFFER_SIZE = 256 * 1024
        private val CONTENT_RANGE = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)

        fun parseContentRangeStart(value: String?): Long? {
            val match = CONTENT_RANGE.find(value.orEmpty()) ?: return null
            return match.groupValues[1].toLongOrNull()
        }

        fun parseContentRangeTotal(value: String?): Long? {
            val match = CONTENT_RANGE.find(value.orEmpty()) ?: return null
            return match.groupValues[3].toLongOrNull()
        }
    }
}
