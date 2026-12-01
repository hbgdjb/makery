package com.dshmobile.modelruntime.download

import com.dshmobile.modelruntime.NetworkConfig
import com.dshmobile.modelruntime.storage.Hashing.toHex
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

class InsufficientStorageException(message: String) : DownloadException(message)

/** Cooperative pause/cancel flags checked between every socket read. */
class DownloadControl {
    @Volatile
    var paused: Boolean = false
        private set

    @Volatile
    var cancelled: Boolean = false
        private set

    fun pause() {
        paused = true
    }

    fun cancel() {
        cancelled = true
    }

    fun reset() {
        paused = false
        cancelled = false
    }

    fun check() {
        if (cancelled) throw DownloadCancelledException()
        if (paused) throw DownloadPausedException()
    }
}

/**
 * Segmented, resumable downloader.
 *
 * Ported from the proven DSH-Mobile ModelDownloader: 12 connections bypass
 * per-connection source throttling, part files are the only progress state,
 * and a metadata signature invalidates stale parts when the source changes.
 * Added here: multi-source probing, SHA-256 during merge, and cooperative
 * pause/cancel.
 */
class SegmentedDownloader(
    private val sourceUrls: List<String>,
    private val workDir: File,
    private val expectedSha256: String?,
    private val network: NetworkConfig,
    private val parallel: Int = DEFAULT_PARALLEL,
    private val minChunk: Long = MIN_CHUNK,
    private val listener: Listener,
) {
    interface Listener {
        fun onSourceSelected(source: String)
        fun onProgress(receivedBytes: Long, totalBytes: Long, speedBps: Long)
        fun onVerifying(hashedBytes: Long, totalBytes: Long)
    }

    data class Result(
        val file: File,
        val sha256: String,
        val totalBytes: Long,
        val source: String,
        val resumed: Boolean,
    )

    @Throws(IOException::class)
    fun download(control: DownloadControl): Result {
        workDir.mkdirs()
        val http = HttpSource(network)
        val probe = probeSources(http)
        listener.onSourceSelected(probe.url)

        if (probe.totalBytes <= 0) {
            throw SourceUnavailableException("服务器没有给出文件大小：${probe.url}")
        }
        val headroom = workDir.usableSpace
        if (headroom in 1 until probe.totalBytes + MIN_HEADROOM) {
            throw InsufficientStorageException(
                "空间不足：需要 ${probe.totalBytes + MIN_HEADROOM} 字节，可用 $headroom 字节",
            )
        }

        val partCount = choosePartCount(probe)
        val meta = Meta(
            source = probe.url,
            totalBytes = probe.totalBytes,
            etag = probe.etag,
            lastModified = probe.lastModified,
            partCount = partCount,
        )
        val previous = readMeta()
        val compatible = previous != null &&
            previous.totalBytes == meta.totalBytes &&
            previous.partCount == meta.partCount &&
            previous.etag == meta.etag &&
            previous.lastModified == meta.lastModified
        if (!compatible) {
            clearParts()
        } else if (partCount == 1 && !probe.ranges) {
            // A non-range source cannot resume a partial body; start clean.
            clearParts()
        }
        writeMeta(meta)

        val partFiles = (0 until partCount).map(::partFile)
        var existing = 0L
        for ((index, file) in partFiles.withIndex()) {
            val (_, length) = partRange(index, partCount, probe.totalBytes)
            if (file.exists() && file.length() > length) {
                file.delete()
            }
            existing += if (file.exists()) file.length() else 0L
        }
        val downloaded = AtomicLong(existing)
        var resumed = existing > 0
        if (resumed) {
            listener.onProgress(existing, probe.totalBytes, 0)
        }

        val executor = Executors.newFixedThreadPool(partCount)
        try {
            val futures = (0 until partCount).map { index ->
                executor.submit {
                    downloadPart(
                        http = http,
                        probe = probe,
                        index = index,
                        partCount = partCount,
                        partFile = partFiles[index],
                        downloaded = downloaded,
                        control = control,
                    )
                }
            }
            for (future in futures) {
                future.get()
            }
        } catch (error: Throwable) {
            executor.shutdownNow()
            val cause = (error as? java.util.concurrent.ExecutionException)?.cause ?: error
            throw when (cause) {
                is DownloadException -> cause
                else -> IOException(cause.message ?: "download failed", cause)
            }
        } finally {
            executor.shutdown()
            runCatching { executor.awaitTermination(5, TimeUnit.SECONDS) }
        }

        val merged = mergeAndHash(partFiles, probe.totalBytes, control)
        return Result(
            file = merged.first,
            sha256 = merged.second,
            totalBytes = probe.totalBytes,
            source = probe.url,
            resumed = resumed,
        )
    }

    private fun probeSources(http: HttpSource): HttpSource.Probe {
        val sources = sourceUrls.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        if (sources.isEmpty()) {
            throw SourceUnavailableException("模型目录没有可用下载地址")
        }
        var lastError: Throwable? = null
        for (source in sources) {
            try {
                val probe = http.probe(source)
                if (probe.totalBytes > 0) return probe
            } catch (error: Throwable) {
                lastError = error
                com.dshmobile.modelruntime.Logs.w("source failed: $source", error)
            }
        }
        throw SourceUnavailableException(
            "所有下载源均不可用：${lastError?.message ?: "unknown"}",
            lastError,
        )
    }

    private fun choosePartCount(probe: HttpSource.Probe): Int {
        if (!probe.ranges || probe.totalBytes < minChunk * 2) return 1
        val possible = (probe.totalBytes / minChunk).toInt().coerceAtLeast(2)
        return possible.coerceAtMost(parallel.coerceAtLeast(1))
    }

    private fun downloadPart(
        http: HttpSource,
        probe: HttpSource.Probe,
        index: Int,
        partCount: Int,
        partFile: File,
        downloaded: AtomicLong,
        control: DownloadControl,
    ) {
        val (start, length) = partRange(index, partCount, probe.totalBytes)
        val end = start + length - 1
        var attempt = 0
        while (true) {
            control.check()
            if (partFile.exists() && partFile.length() > length) {
                downloaded.addAndGet(-partFile.length())
                partFile.delete()
            }
            val existing = if (partFile.exists()) partFile.length() else 0L
            if (existing == length) return
            if (existing > 0 && !probe.ranges) {
                downloaded.addAndGet(-existing)
                partFile.delete()
                continue
            }

            val response = try {
                http.openRange(probe.url, start + existing, end)
            } catch (error: RangeNotSupportedException) {
                if (index == 0 && existing > 0) {
                    downloaded.addAndGet(-existing)
                    partFile.delete()
                    continue
                }
                throw error
            }

            try {
                FileOutputStream(partFile, true).use { output ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    var written = existing
                    while (written < length) {
                        control.check()
                        val toRead = minOf(buffer.size.toLong(), length - written).toInt()
                        val read = response.stream.read(buffer, 0, toRead)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        written += read
                        val current = downloaded.addAndGet(read.toLong())
                        emitProgress(current, probe.totalBytes, force = false)
                    }
                    output.flush()
                    runCatching { output.fd.sync() }
                }
            } finally {
                response.close()
            }

            if (partFile.length() == length) return
            attempt++
            if (attempt >= PART_RETRY) {
                throw IOException(
                    "part $index incomplete: ${partFile.length()}/$length bytes",
                )
            }
        }
    }

    private fun mergeAndHash(
        partFiles: List<File>,
        totalBytes: Long,
        control: DownloadControl,
    ): Pair<File, String> {
        val merged = File(workDir, MERGED_NAME)
        merged.delete()
        val digest = MessageDigest.getInstance("SHA-256")
        var hashed = 0L
        FileOutputStream(merged).use { output ->
            for (part in partFiles) {
                if (control.cancelled) throw DownloadCancelledException()
                if (!part.isFile) {
                    throw IOException("missing part ${part.name}")
                }
                FileInputStream(part).use { input ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        digest.update(buffer, 0, read)
                        val before = hashed
                        hashed += read
                        if (before / EMIT_VERIFY_STEP != hashed / EMIT_VERIFY_STEP) {
                            listener.onVerifying(hashed, totalBytes)
                        }
                    }
                }
                part.delete()
            }
            output.flush()
            runCatching { output.fd.sync() }
        }
        if (hashed != totalBytes) {
            merged.delete()
            throw IOException("merged size $hashed != expected $totalBytes")
        }
        val actual = digest.digest().toHex()
        if (expectedSha256 != null && !actual.equals(expectedSha256, ignoreCase = true)) {
            merged.delete()
            throw ShaMismatchException(expectedSha256, actual)
        }
        listener.onVerifying(totalBytes, totalBytes)
        return merged to actual
    }

    private fun emitProgress(received: Long, total: Long, force: Boolean) {
        val now = System.currentTimeMillis()
        synchronized(progressLock) {
            if (!force && now - lastEmitAt < EMIT_MIN_INTERVAL_MS) return
            val elapsed = now - lastEmitAt
            if (elapsed > 0 && received >= lastEmitBytes) {
                val instant = (received - lastEmitBytes) * 1000.0 / elapsed
                smoothedSpeed =
                    if (smoothedSpeed <= 0) instant else smoothedSpeed * 0.7 + instant * 0.3
            } else if (received < lastEmitBytes) {
                smoothedSpeed = 0.0
            }
            lastEmitAt = now
            lastEmitBytes = received
        }
        listener.onProgress(received, total, smoothedSpeed.toLong().coerceAtLeast(0))
    }

    private fun partFile(index: Int): File = File(workDir, "part_%03d.bin".format(index))

    private fun clearParts() {
        workDir.listFiles().orEmpty()
            .filter { it.name.startsWith("part_") || it.name == MERGED_NAME || it.name == META_NAME }
            .forEach { it.delete() }
    }

    private fun readMeta(): Meta? {
        val file = File(workDir, META_NAME)
        if (!file.isFile) return null
        return runCatching {
            val dto = com.dshmobile.modelruntime.Json.gson.fromJson(
                file.readText(),
                MetaDto::class.java,
            )
            Meta(
                source = dto.source.orEmpty(),
                totalBytes = dto.totalBytes ?: 0,
                etag = dto.etag,
                lastModified = dto.lastModified,
                partCount = dto.partCount ?: 0,
            )
        }.getOrNull()
    }

    private fun writeMeta(meta: Meta) {
        val dto = MetaDto(
            source = meta.source,
            totalBytes = meta.totalBytes,
            etag = meta.etag,
            lastModified = meta.lastModified,
            partCount = meta.partCount,
        )
        File(workDir, META_NAME).writeText(com.dshmobile.modelruntime.Json.gson.toJson(dto))
    }

    private data class Meta(
        val source: String,
        val totalBytes: Long,
        val etag: String?,
        val lastModified: String?,
        val partCount: Int,
    )

    private data class MetaDto(
        val source: String? = null,
        val totalBytes: Long? = null,
        val etag: String? = null,
        val lastModified: String? = null,
        val partCount: Int? = null,
    )

    companion object {
        const val DEFAULT_PARALLEL = 12
        const val MIN_CHUNK = 512 * 1024L
        private const val PART_RETRY = 3
        private const val BUFFER_SIZE = 256 * 1024
        private const val EMIT_MIN_INTERVAL_MS = 120L
        private const val EMIT_VERIFY_STEP = 4L * 1024 * 1024
        private const val MIN_HEADROOM = 256L * 1024 * 1024
        private const val MERGED_NAME = "merged.bin"
        private const val META_NAME = "meta.json"

        /** Split [total] into [parts] ranges; remainder goes to the first parts. */
        fun partRange(index: Int, parts: Int, total: Long): Pair<Long, Long> {
            require(parts > 0)
            require(index in 0 until parts)
            val base = total / parts
            val remainder = total % parts
            val start = index * base + minOf(index.toLong(), remainder)
            val length = base + if (index < remainder) 1 else 0
            return start to length
        }
    }

    private val progressLock = Any()
    private var lastEmitAt = 0L
    private var lastEmitBytes = 0L
    private var smoothedSpeed = 0.0
}
