package com.dshmobile.modelruntime.catalog

import android.content.Context

data class ModelCatalog(
    val schemaVersion: Int,
    val updatedAt: String?,
    val minRuntimeVersion: String?,
    val models: List<CatalogModel>,
    val sharedFiles: List<CatalogSharedFile> = emptyList(),
)

data class CatalogSharedFile(
    val id: String,
    val name: String,
    val file: CatalogFile,
    val note: String?,
)

data class CatalogLicense(
    val name: String,
    val url: String?,
    val commercialUse: Boolean,
    val version: String,
    val notice: String?,
)

data class CatalogFile(
    val name: String,
    val size: Long,
    val sha256: String?,
    val url: String?,
    val mirrors: List<String>,
) {
    val sources: List<String>
        get() = buildList {
            url?.takeIf { it.isNotBlank() }?.let(::add)
            mirrors.filter { it.isNotBlank() && it != url }.forEach(::add)
        }
}

data class CatalogModel(
    val id: String,
    val name: String,
    val family: String,
    val engine: String,
    val format: String,
    val quantization: String,
    val tier: String,
    val description: String,
    val version: String,
    val minRamMb: Int,
    val recommendedRamMb: Int,
    val license: CatalogLicense,
    val files: List<CatalogFile>,
    val debugOnly: Boolean,
    val sharedFiles: List<CatalogSharedFile> = emptyList(),
    val disabled: Boolean = false,
    val disabledReason: String? = null,
) {
    val ownBytes: Long = files.sumOf { it.size }

    val sharedBytes: Long = sharedFiles.sumOf { it.file.size }

    val totalBytes: Long = ownBytes + sharedBytes

    val unverified: Boolean =
        files.any { it.sha256 == null } || sharedFiles.any { it.file.sha256 == null }

    val downloadable: Boolean =
        !disabled &&
            files.isNotEmpty() &&
            files.all { it.size > 0 && it.sources.isNotEmpty() } &&
            sharedFiles.all { it.file.size > 0 && it.file.sources.isNotEmpty() }

    val pendingReason: String? = when {
        disabled -> disabledReason ?: "该模型暂不可下载"
        files.isEmpty() -> "目录未配置文件"
        files.any { it.size <= 0 } -> "文件大小未知"
        files.any { it.sources.isEmpty() } -> "部分文件缺少下载地址"
        sharedFiles.any { it.file.size <= 0 } -> "共享组件大小未知"
        sharedFiles.any { it.file.sources.isEmpty() } -> "共享组件缺少下载地址"
        else -> null
    }
}

class CatalogException(message: String) : Exception(message)

/**
 * Owns the bundled catalog. v1 reads a single asset; a signed remote manifest
 * can replace [load] later without changing the rest of the module.
 */
class CatalogRepository(
    private val context: Context,
    private val isDebuggable: Boolean,
) {
    @Volatile
    private var cached: ModelCatalog? = null

    fun load(): ModelCatalog {
        cached?.let { return it }
        return synchronized(this) {
            cached ?: readAsset().also { cached = it }
        }
    }

    fun find(modelId: String): CatalogModel? = load().models.firstOrNull { it.id == modelId }

    private fun readAsset(): ModelCatalog {
        val raw = try {
            context.assets.open(ASSET_NAME).bufferedReader().use { it.readText() }
        } catch (error: Throwable) {
            throw CatalogException("无法读取内置模型目录 $ASSET_NAME：${error.message}")
        }
        return CatalogParser.parse(raw, isDebuggable)
    }

    companion object {
        private const val ASSET_NAME = "model_catalog.json"
    }
}
