package com.dshmobile.modelruntime.storage

import android.os.StatFs
import com.dshmobile.modelruntime.Json
import com.dshmobile.modelruntime.Logs
import com.dshmobile.modelruntime.catalog.CatalogFile
import com.dshmobile.modelruntime.catalog.CatalogModel
import com.dshmobile.modelruntime.catalog.CatalogSharedFile
import java.io.File
import java.io.FileOutputStream

data class InstalledFile(
    val name: String,
    val size: Long,
    val sha256: String?,
)

data class InstalledSharedFile(
    val id: String,
    val name: String,
    val size: Long,
    val sha256: String?,
)

data class InstallRecord(
    val modelId: String,
    val version: String,
    val files: List<InstalledFile>,
    val installedAt: Long,
    val verifiedAt: Long?,
    val licenseVersion: String,
    val sharedFiles: List<InstalledSharedFile> = emptyList(),
)

data class StoredFileVerify(
    val name: String,
    val expectedSha256: String?,
    val actualSha256: String?,
    val ok: Boolean,
)

data class StoredVerifyResult(
    val ok: Boolean,
    val files: List<StoredFileVerify>,
    val message: String?,
)

/**
 * Owns the on-disk model layout and install markers.
 *
 * Everything here is best-effort atomic: the marker is written only after all
 * files are in place, and a failed rename falls back to copy+delete.
 */
class ModelStorage(
    private val modelRoot: File,
    private val downloadRoot: File,
) {
    init {
        modelRoot.mkdirs()
        downloadRoot.mkdirs()
    }

    fun modelDir(modelId: String): File = File(modelRoot, modelId)

    fun filePath(modelId: String, name: String): File {
        val dir = modelDir(modelId).canonicalFile
        val file = File(dir, name).canonicalFile
        require(file.path.startsWith(dir.path + File.separator)) {
            "file escapes model directory: $name"
        }
        return file
    }

    fun downloadDir(modelId: String): File = File(downloadRoot, modelId)

    fun sharedDir(sharedId: String): File = File(modelRoot, "$SHARED_DIR_NAME/$sharedId")

    fun sharedDownloadDir(sharedId: String): File =
        File(downloadRoot, "$SHARED_DIR_NAME/$sharedId")

    fun sharedFilePath(sharedId: String, name: String): File {
        val dir = sharedDir(sharedId).canonicalFile
        val file = File(dir, name).canonicalFile
        require(file.path.startsWith(dir.path + File.separator)) {
            "file escapes shared directory: $name"
        }
        return file
    }

    fun isSharedInstalled(shared: CatalogSharedFile): Boolean {
        val file = sharedFilePath(shared.id, shared.file.name)
        if (!file.isFile) return false
        return shared.file.size <= 0 || file.length() == shared.file.size
    }

    fun missingSharedBytes(model: CatalogModel): Long =
        model.sharedFiles.filterNot(::isSharedInstalled).sumOf { it.file.size }

    fun installSharedFile(shared: CatalogSharedFile, source: File): File {
        val target = sharedFilePath(shared.id, shared.file.name)
        target.parentFile?.mkdirs()
        if (target.exists() && !target.delete()) {
            throw IllegalStateException("cannot replace shared ${target.name}")
        }
        if (!source.renameTo(target)) {
            source.copyTo(target, overwrite = true)
            source.delete()
        }
        return target
    }

    fun deleteShared(sharedId: String) {
        sharedDir(sharedId).deleteRecursively()
    }

    fun deleteSharedDownload(sharedId: String) {
        sharedDownloadDir(sharedId).deleteRecursively()
    }

    fun freeBytes(): Long = runCatching {
        StatFs(modelRoot.absolutePath).availableBytes
    }.getOrDefault(0L)

    fun totalBytes(): Long = runCatching {
        StatFs(modelRoot.absolutePath).totalBytes
    }.getOrDefault(0L)

    fun modelsBytes(): Long {
        if (!modelRoot.isDirectory) return 0
        return modelRoot.listFiles().orEmpty()
            .filter { it.isDirectory && it.name != DOWNLOAD_DIR_NAME }
            .sumOf { dir -> dir.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
    }

    fun readInstall(modelId: String): InstallRecord? {
        val marker = File(modelDir(modelId), MARKER_NAME)
        if (!marker.isFile) return null
        return runCatching {
            val dto = Json.gson.fromJson(marker.readText(), InstallDto::class.java)
            val files = dto.files.orEmpty().map { file ->
                InstalledFile(
                    name = file.name.orEmpty(),
                    size = file.size ?: 0L,
                    sha256 = file.sha256,
                )
            }
            val sharedFiles = dto.sharedFiles.orEmpty().map { file ->
                InstalledSharedFile(
                    id = file.id.orEmpty(),
                    name = file.name.orEmpty(),
                    size = file.size ?: 0L,
                    sha256 = file.sha256,
                )
            }
            InstallRecord(
                modelId = dto.modelId.orEmpty().ifBlank { modelId },
                version = dto.version.orEmpty(),
                files = files,
                installedAt = dto.installedAt ?: 0L,
                verifiedAt = dto.verifiedAt,
                licenseVersion = dto.licenseVersion.orEmpty(),
                sharedFiles = sharedFiles,
            )
        }.onFailure {
            Logs.w("cannot read install marker for $modelId: ${it.message}", it)
        }.getOrNull()
    }

    fun writeInstall(record: InstallRecord) {
        val dir = modelDir(record.modelId)
        dir.mkdirs()
        val marker = File(dir, MARKER_NAME)
        val temp = File(dir, "$MARKER_NAME.tmp")
        val dto = InstallDto(
            modelId = record.modelId,
            version = record.version,
            files = record.files.map { InstallFileDto(it.name, it.size, it.sha256) },
            sharedFiles = record.sharedFiles.map {
                InstallSharedFileDto(it.id, it.name, it.size, it.sha256)
            },
            installedAt = record.installedAt,
            verifiedAt = record.verifiedAt,
            licenseVersion = record.licenseVersion,
        )
        FileOutputStream(temp).use { output ->
            output.write(Json.gson.toJson(dto).toByteArray())
            output.flush()
            runCatching { output.fd.sync() }
        }
        if (marker.exists() && !marker.delete()) {
            throw IllegalStateException("cannot replace install marker")
        }
        if (!temp.renameTo(marker)) {
            temp.copyTo(marker, overwrite = true)
            temp.delete()
        }
    }

    fun isInstalled(model: CatalogModel): Boolean {
        val record = readInstall(model.id) ?: return false
        if (record.files.size != model.files.size) return false
        val ownInstalled = model.files.all { expected ->
            val file = filePath(model.id, expected.name)
            val installed = record.files.firstOrNull { it.name == expected.name }
            file.isFile &&
                installed != null &&
                file.length() == expected.size &&
                (installed.size == 0L || installed.size == file.length())
        }
        return ownInstalled && model.sharedFiles.all(::isSharedInstalled)
    }

    fun installedVerified(model: CatalogModel): Boolean {
        val record = readInstall(model.id) ?: return false
        return record.verifiedAt != null && isInstalled(model)
    }

    fun installedVersion(modelId: String): String? = readInstall(modelId)?.version

    fun deleteModel(modelId: String) {
        modelDir(modelId).deleteRecursively()
    }

    fun deleteDownload(modelId: String) {
        downloadDir(modelId).deleteRecursively()
    }

    fun ensureDownloadDir(modelId: String, fileIndex: Int): File {
        val dir = File(downloadDir(modelId), fileIndex.toString())
        dir.mkdirs()
        return dir
    }

    fun installFile(modelId: String, source: File, name: String): File {
        val target = filePath(modelId, name)
        target.parentFile?.mkdirs()
        if (target.exists() && !target.delete()) {
            throw IllegalStateException("cannot replace ${target.name}")
        }
        if (!source.renameTo(target)) {
            source.copyTo(target, overwrite = true)
            source.delete()
        }
        return target
    }

    fun verifyInstalled(model: CatalogModel): StoredVerifyResult {
        val results = mutableListOf<StoredFileVerify>()
        var allOk = true
        for (file in model.files) {
            val target = filePath(model.id, file.name)
            if (!target.isFile) {
                results += StoredFileVerify(file.name, file.sha256, null, false)
                allOk = false
                continue
            }
            val actual = target.length() == file.size || file.size <= 0
            val sha = runCatching { Hashing.sha256(target) }.getOrNull()
            val hashOk = file.sha256 == null || sha.equals(file.sha256, ignoreCase = true)
            val ok = actual && hashOk
            if (!ok) allOk = false
            results += StoredFileVerify(file.name, file.sha256, sha, ok)
        }
        for (shared in model.sharedFiles) {
            val label = "[shared:${shared.id}] ${shared.file.name}"
            val target = sharedFilePath(shared.id, shared.file.name)
            if (!target.isFile) {
                results += StoredFileVerify(label, shared.file.sha256, null, false)
                allOk = false
                continue
            }
            val actual = target.length() == shared.file.size || shared.file.size <= 0
            val sha = runCatching { Hashing.sha256(target) }.getOrNull()
            val hashOk = shared.file.sha256 == null ||
                sha.equals(shared.file.sha256, ignoreCase = true)
            val ok = actual && hashOk
            if (!ok) allOk = false
            results += StoredFileVerify(label, shared.file.sha256, sha, ok)
        }
        return StoredVerifyResult(
            ok = allOk,
            files = results,
            message = if (allOk) null else "文件缺失、大小不符或 SHA-256 不匹配",
        )
    }

    fun catalogFiles(model: CatalogModel): List<CatalogFile> = model.files

    private data class InstallDto(
        val modelId: String? = null,
        val version: String? = null,
        val files: List<InstallFileDto>? = null,
        val sharedFiles: List<InstallSharedFileDto>? = null,
        val installedAt: Long? = null,
        val verifiedAt: Long? = null,
        val licenseVersion: String? = null,
    )

    private data class InstallFileDto(
        val name: String? = null,
        val size: Long? = null,
        val sha256: String? = null,
    )

    private data class InstallSharedFileDto(
        val id: String? = null,
        val name: String? = null,
        val size: Long? = null,
        val sha256: String? = null,
    )

    companion object {
        private const val MARKER_NAME = "install.json"
        private const val DOWNLOAD_DIR_NAME = "downloads"
        private const val SHARED_DIR_NAME = "_shared"
    }
}
