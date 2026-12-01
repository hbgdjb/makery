package com.dshmobile.modelruntime.download

import com.dshmobile.modelruntime.NetworkConfig
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.security.MessageDigest

class SegmentedDownloaderTest {

    private lateinit var server: TestHttpServer
    private lateinit var root: File
    private lateinit var body: ByteArray

    @Before
    fun setUp() {
        body = ByteArray(8 * 1024 * 1024).also { bytes ->
            var state = 0x12345678
            for (index in bytes.indices) {
                state = state xor (state shl 13)
                state = state xor (state ushr 17)
                state = state xor (state shl 5)
                bytes[index] = (state and 0xff).toByte()
            }
        }
        root = File.createTempFile("dmr-test", "").let { file ->
            file.delete()
            file.mkdirs()
            file
        }
        server = TestHttpServer(body)
    }

    @After
    fun tearDown() {
        server.close()
        root.deleteRecursively()
    }

    @Test
    fun `part ranges cover the file exactly`() {
        val total = 10_000L
        val ranges = (0 until 7).map { SegmentedDownloader.partRange(it, 7, total) }
        assertEquals(0L, ranges.first().first)
        assertEquals(total, ranges.sumOf { it.second })
        ranges.zipWithNext().forEach { (left, right) ->
            assertEquals(left.first + left.second, right.first)
        }
    }

    @Test
    fun `downloads with multiple parts and verifies sha`() {
        val work = File(root, "single")
        val result = downloader(work).download(DownloadControl())
        assertEquals(body.size.toLong(), result.totalBytes)
        assertEquals(sha256(body), result.sha256)
        assertEquals(sha256(body), sha256(result.file.readBytes()))
        assertEquals(1, work.listFiles().orEmpty().count { it.name == "merged.bin" })
        assertFalse(work.listFiles().orEmpty().any { it.name.startsWith("part_") })
    }

    @Test
    fun `pause keeps parts and resume completes`() {
        server.throttleMs = 20
        val work = File(root, "resume")
        val firstControl = DownloadControl()
        var paused = false
        val first = SegmentedDownloader(
            sourceUrls = listOf(server.url),
            workDir = work,
            expectedSha256 = sha256(body),
            network = NetworkConfig(),
            parallel = 8,
            minChunk = 256 * 1024,
            listener = object : SegmentedDownloader.Listener {
                override fun onSourceSelected(source: String) = Unit
                override fun onProgress(receivedBytes: Long, totalBytes: Long, speedBps: Long) {
                    if (!paused && receivedBytes > 700_000) {
                        paused = true
                        firstControl.pause()
                    }
                }

                override fun onVerifying(hashedBytes: Long, totalBytes: Long) = Unit
            },
        )
        assertThrows(DownloadPausedException::class.java) {
            first.download(firstControl)
        }
        assertTrue(work.walkTopDown().any { it.isFile && it.name.startsWith("part_") })

        server.throttleMs = 0
        val result = downloader(work).download(DownloadControl())
        assertEquals(body.size.toLong(), result.totalBytes)
        assertEquals(sha256(body), result.sha256)
        assertEquals(sha256(body), sha256(result.file.readBytes()))
    }

    @Test
    fun `server without range falls back to one part`() {
        server.supportsRange = false
        val result = downloader(File(root, "norange")).download(DownloadControl())
        assertEquals(body.size.toLong(), result.totalBytes)
        assertEquals(sha256(body), result.sha256)
    }

    @Test
    fun `source failover uses the second mirror`() {
        val bad = "http://127.0.0.1:${server.port}/missing.gguf"
        val result = downloader(listOf(bad, server.url), File(root, "failover"))
            .download(DownloadControl())
        assertEquals(sha256(body), result.sha256)
        assertTrue(result.source.endsWith("/model.gguf"))
    }

    @Test
    fun `sha mismatch deletes the merged file`() {
        val work = File(root, "sha")
        val badHash = "0".repeat(64)
        val downloader = SegmentedDownloader(
            sourceUrls = listOf(server.url),
            workDir = work,
            expectedSha256 = badHash,
            network = NetworkConfig(),
            parallel = 4,
            minChunk = 256 * 1024,
            listener = object : SegmentedDownloader.Listener {
                override fun onSourceSelected(source: String) = Unit
                override fun onProgress(receivedBytes: Long, totalBytes: Long, speedBps: Long) = Unit
                override fun onVerifying(hashedBytes: Long, totalBytes: Long) = Unit
            },
        )
        val error = assertThrows(ShaMismatchException::class.java) {
            downloader.download(DownloadControl())
        }
        assertFalse(File(work, "merged.bin").exists())
        assertEquals(sha256(body), error.actual)
    }

    private fun downloader(work: File): SegmentedDownloader = downloader(listOf(server.url), work)

    private fun downloader(urls: List<String>, work: File): SegmentedDownloader =
        SegmentedDownloader(
            sourceUrls = urls,
            workDir = work,
            expectedSha256 = sha256(body),
            network = NetworkConfig(),
            parallel = 8,
            minChunk = 256 * 1024,
            listener = object : SegmentedDownloader.Listener {
                override fun onSourceSelected(source: String) = Unit
                override fun onProgress(receivedBytes: Long, totalBytes: Long, speedBps: Long) = Unit
                override fun onVerifying(hashedBytes: Long, totalBytes: Long) = Unit
            },
        )

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") {
            "%02x".format(it.toInt() and 0xff)
        }
}
