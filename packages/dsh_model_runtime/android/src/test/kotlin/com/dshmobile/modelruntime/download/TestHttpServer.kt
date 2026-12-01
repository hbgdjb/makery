package com.dshmobile.modelruntime.download

import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Tiny HTTP/1.1 server for downloader unit tests.
 *
 * The Android unit-test classpath does not expose com.sun.net.httpserver, so
 * this uses ServerSocket directly. It supports only what the tests need:
 * GET/HEAD, one path, byte ranges, ETag and optional throttling.
 */
class TestHttpServer(
    private val body: ByteArray,
    private val path: String = "/model.gguf",
    var supportsRange: Boolean = true,
    var throttleMs: Long = 0,
    var etag: String = "\"v1\"",
) : AutoCloseable {
    private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    private val executor = Executors.newCachedThreadPool()
    private val running = AtomicBoolean(true)

    val port: Int get() = socket.localPort
    val url: String get() = "http://127.0.0.1:$port$path"

    init {
        executor.execute { acceptLoop() }
    }

    override fun close() {
        running.set(false)
        runCatching { socket.close() }
        executor.shutdownNow()
    }

    private fun acceptLoop() {
        while (running.get()) {
            val client = runCatching { socket.accept() }.getOrNull() ?: break
            executor.execute { runCatching { handle(client) } }
        }
    }

    private fun handle(client: Socket) {
        client.use { connection ->
            val input = BufferedInputStream(connection.getInputStream())
            val output = BufferedOutputStream(connection.getOutputStream())
            val requestLine = readLine(input) ?: return
            val parts = requestLine.split(' ')
            if (parts.size < 2) return
            val method = parts[0].uppercase()
            val requestPath = parts[1]
            val headers = mutableMapOf<String, String>()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    headers[line.substring(0, colon).trim().lowercase()] =
                        line.substring(colon + 1).trim()
                }
            }
            if (requestPath != path) {
                write(output, method, 404, emptyMap(), ByteArray(0))
                return
            }
            val range = if (supportsRange) parseRange(headers["range"]) else null
            if (range != null) {
                val data = body.copyOfRange(range.first, range.second + 1)
                write(
                    output,
                    method,
                    206,
                    mapOf(
                        "Content-Range" to "bytes ${range.first}-${range.second}/${body.size}",
                    ),
                    data,
                )
            } else {
                write(output, method, 200, emptyMap(), body)
            }
        }
    }

    private fun write(
        output: OutputStream,
        method: String,
        status: Int,
        extra: Map<String, String>,
        data: ByteArray,
    ) {
        val reason = when (status) {
            200 -> "OK"
            206 -> "Partial Content"
            404 -> "Not Found"
            else -> "Error"
        }
        val head = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: application/octet-stream\r\n")
            append("Content-Length: ${data.size}\r\n")
            append("Accept-Ranges: ${if (supportsRange) "bytes" else "none"}\r\n")
            append("ETag: $etag\r\n")
            append("Connection: close\r\n")
            extra.forEach { (key, value) -> append("$key: $value\r\n") }
            append("\r\n")
        }
        output.write(head.toByteArray())
        if (method != "HEAD") {
            var offset = 0
            val chunk = 64 * 1024
            while (offset < data.size) {
                if (throttleMs > 0) Thread.sleep(throttleMs)
                val next = minOf(offset + chunk, data.size)
                output.write(data, offset, next - offset)
                output.flush()
                offset = next
            }
        }
        output.flush()
    }

    private fun parseRange(header: String?): Pair<Int, Int>? {
        if (header == null) return null
        val match = Regex("""bytes=(\d*)-(\d*)""").find(header) ?: return null
        val startRaw = match.groupValues[1]
        val endRaw = match.groupValues[2]
        val start: Int
        val end: Int
        if (startRaw.isEmpty()) {
            val suffix = endRaw.toIntOrNull() ?: return null
            start = (body.size - suffix).coerceAtLeast(0)
            end = body.size - 1
        } else {
            start = startRaw.toIntOrNull() ?: return null
            end = endRaw.toIntOrNull()?.coerceAtMost(body.size - 1) ?: (body.size - 1)
        }
        if (start > end || start >= body.size) return null
        return start to end
    }

    private fun readLine(input: InputStream): String? {
        val buffer = StringBuilder()
        while (true) {
            val byte = input.read()
            if (byte < 0) return if (buffer.isEmpty()) null else buffer.toString()
            if (byte == '\r'.code) {
                input.read() // \n
                return buffer.toString()
            }
            if (byte == '\n'.code) return buffer.toString()
            buffer.append(byte.toChar())
        }
    }
}
