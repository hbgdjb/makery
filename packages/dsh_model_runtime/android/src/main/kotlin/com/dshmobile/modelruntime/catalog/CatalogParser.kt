package com.dshmobile.modelruntime.catalog

import com.dshmobile.modelruntime.Json
import java.net.URI

/**
 * Pure catalog parser, kept separate from Android asset loading so it can be
 * unit-tested on the JVM.
 */
object CatalogParser {
    fun parse(raw: String, isDebuggable: Boolean): ModelCatalog {
        val dto = try {
            Json.gson.fromJson(raw, CatalogDto::class.java)
        } catch (error: Throwable) {
            throw CatalogException("模型目录 JSON 解析失败：${error.message}")
        } ?: throw CatalogException("模型目录为空")

        if (dto.schemaVersion != SCHEMA_VERSION) {
            throw CatalogException("不支持的模型目录版本 ${dto.schemaVersion}")
        }

        val sharedFiles = dto.sharedFiles.orEmpty().map {
            normalizeShared(it, isDebuggable)
        }
        val sharedIds = mutableSetOf<String>()
        sharedFiles.forEach { file ->
            if (!sharedIds.add(file.id)) {
                throw CatalogException("共享文件 ID 重复：${file.id}")
            }
        }
        val sharedById = sharedFiles.associateBy { it.id }

        val models = dto.models.orEmpty()
            .filter { !it.debugOnly.orFalse() || isDebuggable }
            .map { normalize(it, sharedById, isDebuggable) }
        val ids = mutableSetOf<String>()
        models.forEach { model ->
            if (!ids.add(model.id)) {
                throw CatalogException("模型 ID 重复：${model.id}")
            }
        }
        return ModelCatalog(
            schemaVersion = SCHEMA_VERSION,
            updatedAt = dto.updatedAt,
            minRuntimeVersion = dto.minRuntimeVersion,
            models = models,
            sharedFiles = sharedFiles,
        )
    }

    private fun normalizeShared(dto: SharedFileDto, isDebuggable: Boolean): CatalogSharedFile {
        val id = dto.id.orEmpty().trim()
        if (!ID_PATTERN.matches(id) || id.contains("..")) {
            throw CatalogException("非法共享文件 ID：$id")
        }
        val file = normalizeFile(
            ownerId = id,
            file = FileDto(
                name = dto.fileName,
                size = dto.size,
                sha256 = dto.sha256,
                url = dto.url,
                mirrors = dto.mirrors,
            ),
            isDebuggable = isDebuggable,
        )
        return CatalogSharedFile(
            id = id,
            name = dto.name.orEmpty().ifBlank { id },
            file = file,
            note = dto.note,
        )
    }

    private fun normalize(
        dto: ModelDto,
        sharedById: Map<String, CatalogSharedFile>,
        isDebuggable: Boolean,
    ): CatalogModel {
        val id = dto.id.orEmpty().trim()
        if (!ID_PATTERN.matches(id) || id.contains("..") || id == "_shared") {
            throw CatalogException("非法模型 ID：$id")
        }
        val files = dto.files.orEmpty().map { file ->
            normalizeFile(id, file, isDebuggable)
        }
        val sharedFiles = dto.sharedFiles.orEmpty().map { sharedId ->
            sharedById[sharedId]
                ?: throw CatalogException("模型 $id 引用了不存在的共享文件：$sharedId")
        }
        val licenseDto = dto.license ?: LicenseDto()
        val license = CatalogLicense(
            name = licenseDto.name.orEmpty().ifBlank { "Unknown" },
            url = licenseDto.url?.takeIf { it.isNotBlank() },
            commercialUse = licenseDto.commercialUse.orFalse(),
            version = licenseDto.version.orEmpty().ifBlank { "1" },
            notice = licenseDto.notice,
        )
        return CatalogModel(
            id = id,
            name = dto.name.orEmpty().ifBlank { id },
            family = dto.family.orEmpty().lowercase().ifBlank { "other" },
            engine = dto.engine.orEmpty().ifBlank { "-" },
            format = dto.format.orEmpty().ifBlank { "-" },
            quantization = dto.quantization.orEmpty().ifBlank { "-" },
            tier = dto.tier.orEmpty().ifBlank { "-" },
            description = dto.description.orEmpty(),
            version = dto.version.orEmpty().ifBlank { "1.0.0" },
            minRamMb = dto.minRamMb ?: 0,
            recommendedRamMb = dto.recommendedRamMb ?: 0,
            license = license,
            files = files,
            debugOnly = dto.debugOnly.orFalse(),
            sharedFiles = sharedFiles,
            disabled = dto.disabled.orFalse(),
            disabledReason = dto.disabledReason?.takeIf { it.isNotBlank() },
        )
    }

    private fun normalizeFile(
        ownerId: String,
        file: FileDto,
        isDebuggable: Boolean,
    ): CatalogFile {
        val name = file.name.orEmpty().trim()
        if (!isSafeRelativePath(name)) {
            throw CatalogException("$ownerId 的文件名非法：$name")
        }
        val size = file.size ?: 0L
        val sha = file.sha256?.trim()?.takeIf { it.isNotEmpty() }
        if (sha != null && !SHA_PATTERN.matches(sha)) {
            throw CatalogException("$ownerId 的 SHA-256 非法")
        }
        val url = normalizeUrl(ownerId, file.url, isDebuggable)
        val mirrors = file.mirrors.orEmpty().mapNotNull {
            normalizeUrl(ownerId, it, isDebuggable)
        }
        return CatalogFile(
            name = name,
            size = size,
            sha256 = sha?.lowercase(),
            url = url,
            mirrors = mirrors,
        )
    }

    private fun normalizeUrl(modelId: String, value: String?, isDebuggable: Boolean): String? {
        val text = value?.trim().orEmpty()
        if (text.isEmpty()) return null
        val uri = try {
            URI.create(text)
        } catch (_: Throwable) {
            throw CatalogException("$modelId 的 URL 非法：$text")
        }
        val scheme = uri.scheme?.lowercase()
        if (scheme != "https" && scheme != "http") {
            throw CatalogException("$modelId 的 URL 必须是 HTTP(S)：$text")
        }
        if (scheme == "http" && !isDebuggable) {
            throw CatalogException("$modelId 在 release 目录中使用了 HTTP")
        }
        return text
    }

    /** Allows safe relative sub-paths such as dict/jieba.dict.utf8. */
    private fun isSafeRelativePath(name: String): Boolean {
        if (name.isEmpty() || name.length > 200) return false
        if (name.startsWith("/") || name.endsWith("/")) return false
        if (name.contains('\\') || name.contains("..")) return false
        val segments = name.split('/')
        return segments.isNotEmpty() && segments.none { it.isEmpty() || it == "." }
    }

    private fun Boolean?.orFalse(): Boolean = this == true

    private data class CatalogDto(
        val schemaVersion: Int? = null,
        val updatedAt: String? = null,
        val minRuntimeVersion: String? = null,
        val models: List<ModelDto>? = null,
        val sharedFiles: List<SharedFileDto>? = null,
    )

    private data class SharedFileDto(
        val id: String? = null,
        val name: String? = null,
        val fileName: String? = null,
        val size: Long? = null,
        val sha256: String? = null,
        val url: String? = null,
        val mirrors: List<String>? = null,
        val note: String? = null,
    )

    private data class ModelDto(
        val id: String? = null,
        val name: String? = null,
        val family: String? = null,
        val engine: String? = null,
        val format: String? = null,
        val quantization: String? = null,
        val tier: String? = null,
        val description: String? = null,
        val version: String? = null,
        val minRamMb: Int? = null,
        val recommendedRamMb: Int? = null,
        val license: LicenseDto? = null,
        val files: List<FileDto>? = null,
        val sharedFiles: List<String>? = null,
        val debugOnly: Boolean? = null,
        val disabled: Boolean? = null,
        val disabledReason: String? = null,
    )

    private data class LicenseDto(
        val name: String? = null,
        val url: String? = null,
        val commercialUse: Boolean? = null,
        val version: String? = null,
        val notice: String? = null,
    )

    private data class FileDto(
        val name: String? = null,
        val size: Long? = null,
        val sha256: String? = null,
        val url: String? = null,
        val mirrors: List<String>? = null,
    )

    private const val SCHEMA_VERSION = 1
    private val ID_PATTERN = Regex("^[A-Za-z0-9._-]{1,64}$")
    private val SHA_PATTERN = Regex("^[a-fA-F0-9]{64}$")
}
