package com.dshmobile.modelruntime

import android.content.Intent
import android.net.Uri
import com.dshmobile.modelruntime.catalog.CatalogFile
import com.dshmobile.modelruntime.catalog.CatalogModel
import com.dshmobile.modelruntime.catalog.CatalogRepository
import com.dshmobile.modelruntime.catalog.CatalogSharedFile
import com.dshmobile.modelruntime.device.DeviceProbe
import com.dshmobile.modelruntime.download.DownloadCancelledException
import com.dshmobile.modelruntime.download.DownloadControl
import com.dshmobile.modelruntime.download.DownloadPausedException
import com.dshmobile.modelruntime.download.InsufficientStorageException
import com.dshmobile.modelruntime.download.ModelDownloadService
import com.dshmobile.modelruntime.download.SegmentedDownloader
import com.dshmobile.modelruntime.engine.InferenceClient
import com.dshmobile.modelruntime.license.LicenseStore
import com.dshmobile.modelruntime.storage.Hashing
import com.dshmobile.modelruntime.storage.InstallRecord
import com.dshmobile.modelruntime.storage.InstalledFile
import com.dshmobile.modelruntime.storage.InstalledSharedFile
import com.dshmobile.modelruntime.storage.ModelStorage
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class ModelException(
    val errorCode: String,
    message: String,
    val retryable: Boolean = false,
) : Exception(message)

private enum class Stage(val wire: String) {
    IDLE("idle"),
    QUEUED("queued"),
    DOWNLOADING("downloading"),
    PAUSED("paused"),
    VERIFYING("verifying"),
    READY("ready"),
    FAILED("failed"),
}

private data class JobState(
    val modelId: String,
    val stage: Stage,
    val catalogVersion: String,
    val receivedBytes: Long,
    val totalBytes: Long,
    val currentFileIndex: Int,
    val currentFile: String?,
    val source: String?,
    val errorCode: String?,
    val errorMessage: String?,
    val updatedAt: Long,
)

private data class ActiveJob(
    val model: CatalogModel,
    val control: DownloadControl,
    var thread: Thread? = null,
)

private data class FileOutcome(
    val file: com.dshmobile.modelruntime.catalog.CatalogFile,
    val merged: File,
    val sha256: String,
)

private data class SharedOutcome(
    val shared: CatalogSharedFile,
    val sha256: String,
)

private data class DownloadTask(
    val label: String,
    val sources: List<String>,
    val expectedSha256: String?,
    val expectedSize: Long,
    val workDir: File,
    val file: CatalogFile?,
    val shared: CatalogSharedFile?,
)

/**
 * Main-process orchestrator. Downloads and installs models, exposes catalog
 * and device state, and delegates inference to the :inference process.
 */
class ModelManager(val host: ModelRuntimeHost) {
    private val catalogRepository = CatalogRepository(host.context, host.isDebuggable)
    private val storage = ModelStorage(host.modelRoot, host.downloadRoot)
    private val licenseStore = LicenseStore(host.prefs)
    private val deviceProbe = DeviceProbe(host.context, storage)
    private val inference = InferenceClient(host.context)
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "dsh-model-manager")
    }
    private val activeLock = Any()
    private val stateLock = Any()

    @Volatile
    private var active: ActiveJob? = null

    @Volatile
    private var activeState: JobState? = null

    val events = ModelEventBus()

    fun initialize() {
        executor.execute {
            runCatching { restoreStates() }
                .onFailure { Logs.e("restore download state failed", it) }
        }
    }

    fun catalog(): List<Map<String, Any?>> {
        val models = runCatching { catalogRepository.load().models }
            .getOrElse { throw ModelException("CATALOG_INVALID", it.message ?: "catalog error") }
        return models.map(::describeModel)
    }

    fun probeDevice(): Map<String, Any?> = deviceProbe.probe()

    fun storageInfo(): Map<String, Any?> = linkedMapOf(
        "root" to host.modelRoot.absolutePath,
        "freeBytes" to storage.freeBytes(),
        "totalBytes" to storage.totalBytes(),
        "modelsBytes" to storage.modelsBytes(),
    )

    fun downloadState(modelId: String): Map<String, Any?> {
        val state = activeState?.takeIf { it.modelId == modelId } ?: readState(modelId)
        val fileCount = runCatching {
            val model = modelOrThrow(modelId)
            model.files.size + model.sharedFiles.size
        }.getOrDefault(0)
        return if (state == null) {
            idleStateMap(modelId)
        } else {
            stateMap(state, speedBps = 0, etaSeconds = 0, fileCount = fileCount)
        }
    }

    fun startDownload(modelId: String) {
        val model = modelOrThrow(modelId)
        validateDownload(model)
        synchronized(activeLock) {
            if (active != null) {
                throw ModelException("DOWNLOAD_ACTIVE", "已有下载任务正在进行")
            }
            val job = ActiveJob(model = model, control = DownloadControl())
            active = job
            val state = JobState(
                modelId = model.id,
                stage = Stage.QUEUED,
                catalogVersion = model.version,
                receivedBytes = existingBytes(model),
                totalBytes = model.totalBytes,
                currentFileIndex = 0,
                currentFile = model.files.firstOrNull()?.name,
                source = null,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            )
            activeState = state
            persist(state)
            emitState(state)
            runCatching { ModelDownloadService.start(host.context, model.id) }
                .onFailure { Logs.w("foreground download service failed: ${it.message}", it) }
            val thread = Thread({ runJob(job) }, "dsh-model-download-${model.id}")
            job.thread = thread
            thread.start()
        }
    }

    fun pause(modelId: String) {
        val job = active?.takeIf { it.model.id == modelId }
            ?: throw ModelException("DOWNLOAD_NOT_ACTIVE", "没有正在下载的模型")
        job.control.pause()
        val previous = activeState ?: readState(modelId) ?: return
        val paused = previous.copy(
            stage = Stage.PAUSED,
            receivedBytes = existingBytes(job.model),
            updatedAt = System.currentTimeMillis(),
        )
        activeState = paused
        persist(paused)
        emitState(paused)
        ModelDownloadService.stop(host.context)
    }

    fun resume(modelId: String) {
        val model = modelOrThrow(modelId)
        val state = readState(modelId)
            ?: throw ModelException("DOWNLOAD_NOT_ACTIVE", "没有可继续的下载")
        if (state.stage != Stage.PAUSED && state.stage != Stage.FAILED) {
            throw ModelException("DOWNLOAD_NOT_ACTIVE", "当前状态不可继续")
        }
        startDownload(model.id)
    }

    fun cancel(modelId: String) {
        val job = active?.takeIf { it.model.id == modelId }
        if (job != null) {
            // The worker owns the files; it will delete the download directory
            // when it observes the cancel flag. Deleting here would race with
            // an in-flight write and surface as a spurious failure.
            job.control.cancel()
            return
        }
        storage.deleteDownload(modelId)
        emitState(
            JobState(
                modelId = modelId,
                stage = Stage.IDLE,
                catalogVersion = "",
                receivedBytes = 0,
                totalBytes = 0,
                currentFileIndex = 0,
                currentFile = null,
                source = null,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            ),
        )
    }

    fun delete(modelId: String) {
        if (active?.model?.id == modelId) {
            throw ModelException("DOWNLOAD_ACTIVE", "请先取消正在进行的下载")
        }
        val model = catalogRepository.find(modelId)
        storage.deleteDownload(modelId)
        storage.deleteModel(modelId)
        if (model != null) {
            val catalog = runCatching { catalogRepository.load() }.getOrNull()
            model.sharedFiles.forEach { shared ->
                val stillUsed = catalog?.models?.any { other ->
                    other.id != modelId &&
                        other.sharedFiles.any { it.id == shared.id } &&
                        storage.isInstalled(other)
                } == true
                if (!stillUsed) {
                    storage.deleteShared(shared.id)
                    storage.deleteSharedDownload(shared.id)
                }
            }
        }
        emitState(
            JobState(
                modelId = modelId,
                stage = Stage.IDLE,
                catalogVersion = "",
                receivedBytes = 0,
                totalBytes = 0,
                currentFileIndex = 0,
                currentFile = null,
                source = null,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            ),
        )
    }

    fun verify(modelId: String): Map<String, Any?> {
        val model = modelOrThrow(modelId)
        if (!storage.isInstalled(model)) {
            throw ModelException("NOT_INSTALLED", "模型尚未安装")
        }
        val result = storage.verifyInstalled(model)
        val record = storage.readInstall(modelId)
        if (record != null) {
            val updatedFiles = record.files.map { installed ->
                val verified = result.files.firstOrNull { it.name == installed.name }
                if (installed.sha256 == null && verified?.actualSha256 != null) {
                    installed.copy(sha256 = verified.actualSha256)
                } else {
                    installed
                }
            }
            storage.writeInstall(
                record.copy(
                    files = updatedFiles,
                    verifiedAt = if (result.ok) System.currentTimeMillis() else null,
                ),
            )
        }
        return linkedMapOf(
            "ok" to result.ok,
            "message" to result.message,
            "files" to result.files.map { file ->
                linkedMapOf(
                    "name" to file.name,
                    "expectedSha256" to file.expectedSha256,
                    "actualSha256" to file.actualSha256,
                    "ok" to file.ok,
                )
            },
        )
    }

    fun licenseStatus(modelId: String): Map<String, Any?> {
        val model = modelOrThrow(modelId)
        return linkedMapOf(
            "modelId" to model.id,
            "accepted" to licenseStore.isAccepted(model.id, model.license),
            "commercialUse" to model.license.commercialUse,
            "allowNonCommercial" to licenseStore.allowNonCommercial(),
            "license" to licenseMap(model),
        )
    }

    fun acceptLicense(modelId: String, licenseVersion: String) {
        val model = modelOrThrow(modelId)
        licenseStore.accept(model.id, licenseVersion.ifBlank { model.license.version })
    }

    fun allowNonCommercial(): Boolean = licenseStore.allowNonCommercial()

    fun setAllowNonCommercial(value: Boolean) {
        licenseStore.setAllowNonCommercial(value)
    }

    fun engineStatus(): Map<String, Any?> = inference.status()

    fun loadEngine(modelId: String, optionsJson: String): Map<String, Any?> {
        val model = modelOrThrow(modelId)
        if (!storage.isInstalled(model)) {
            throw ModelException("NOT_INSTALLED", "模型尚未安装")
        }
        val path = model.files.firstOrNull()?.let { storage.filePath(model.id, it.name) }
            ?: throw ModelException("MODEL_NOT_FOUND", "模型没有文件")
        // The :inference process needs to know which backend to instantiate;
        // the UI only sends generic engine options.
        val options = runCatching { Json.parseObject(optionsJson).toMutableMap() }
            .getOrDefault(mutableMapOf())
        options["engine"] = model.engine
        return inference.load(model.id, path.absolutePath, Json.stringify(options))
    }

    fun generate(requestJson: String): String = inference.generate(requestJson) { eventJson ->
        val map = runCatching { Json.parseObject(eventJson) }.getOrDefault(emptyMap())
        val type = map["type"] as? String ?: "generation.delta"
        events.emit(type, map)
    }

    fun cancelGeneration(jobId: String) = inference.cancel(jobId)

    fun unloadEngine() = inference.unload()

    fun openUrl(url: String) {
        val uri = runCatching { Uri.parse(url) }.getOrNull()
            ?: throw ModelException("INVALID_URL", "URL 非法")
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") {
            throw ModelException("INVALID_URL", "只允许打开 HTTP(S) 链接")
        }
        val intent = Intent(Intent.ACTION_VIEW, uri).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        host.context.startActivity(intent)
    }

    /** Emits a snapshot so a newly attached EventChannel does not miss state. */
    fun emitSnapshot() {
        runCatching {
            catalogRepository.load().models.forEach { model ->
                val state = activeState?.takeIf { it.modelId == model.id } ?: readState(model.id)
                if (state != null && state.stage != Stage.IDLE) {
                    emitState(state)
                }
            }
        }.onFailure { Logs.w("emit snapshot failed: ${it.message}", it) }
    }

    private fun runJob(job: ActiveJob) {
        val model = job.model
        val installedShared = model.sharedFiles.filter(storage::isSharedInstalled)
        var completedBytes = installedShared.sumOf { it.file.size }
        val tasks = buildList {
            model.sharedFiles.filterNot(storage::isSharedInstalled).forEach { shared ->
                add(
                    DownloadTask(
                        label = "[shared:${shared.id}] ${shared.file.name}",
                        sources = shared.file.sources,
                        expectedSha256 = shared.file.sha256,
                        expectedSize = shared.file.size,
                        workDir = storage.sharedDownloadDir(shared.id),
                        file = null,
                        shared = shared,
                    ),
                )
            }
            model.files.forEachIndexed { index, file ->
                add(
                    DownloadTask(
                        label = file.name,
                        sources = file.sources,
                        expectedSha256 = file.sha256,
                        expectedSize = file.size,
                        workDir = storage.ensureDownloadDir(model.id, index),
                        file = file,
                        shared = null,
                    ),
                )
            }
        }
        var currentFileIndex = 0
        var currentFile: String? = tasks.firstOrNull()?.label ?: model.files.firstOrNull()?.name
        var currentFileTotal = (model.totalBytes - completedBytes).coerceAtLeast(0)
        var source: String? = null
        val ownOutcomes = mutableListOf<FileOutcome>()
        val sharedOutcomes = mutableListOf<SharedOutcome>()
        var lastPersistAt = 0L

        fun progressTotal(overall: Long): Long =
            maxOf(model.totalBytes, overall, completedBytes + currentFileTotal)

        fun persistProgress(stage: Stage, received: Long, total: Long) {
            val now = System.currentTimeMillis()
            if (now - lastPersistAt < 1_000 && stage == Stage.DOWNLOADING) return
            lastPersistAt = now
            val state = JobState(
                modelId = model.id,
                stage = stage,
                catalogVersion = model.version,
                receivedBytes = received,
                totalBytes = total,
                currentFileIndex = currentFileIndex,
                currentFile = currentFile,
                source = source,
                errorCode = null,
                errorMessage = null,
                updatedAt = now,
            )
            activeState = state
            persist(state)
        }

        try {
            persistProgress(Stage.DOWNLOADING, existingBytes(model), model.totalBytes)
            for ((index, task) in tasks.withIndex()) {
                job.control.check()
                currentFileIndex = index
                currentFile = task.label
                val downloader = SegmentedDownloader(
                    sourceUrls = task.sources,
                    workDir = task.workDir,
                    expectedSha256 = task.expectedSha256,
                    network = host.networkConfig,
                    listener = object : SegmentedDownloader.Listener {
                        override fun onSourceSelected(sourceUrl: String) {
                            source = sourceUrl
                        }

                        override fun onProgress(
                            receivedBytes: Long,
                            totalBytes: Long,
                            speedBps: Long,
                        ) {
                            currentFileTotal = totalBytes
                            val overall = completedBytes + receivedBytes
                            val total = progressTotal(overall)
                            val eta = if (speedBps > 0) {
                                ((total - overall).coerceAtLeast(0) / speedBps).toInt()
                            } else {
                                0
                            }
                            events.emit(
                                "download.progress",
                                linkedMapOf(
                                    "modelId" to model.id,
                                    "stage" to Stage.DOWNLOADING.wire,
                                    "receivedBytes" to overall,
                                    "totalBytes" to total,
                                    "speedBps" to speedBps,
                                    "etaSeconds" to eta,
                                    "currentFile" to task.label,
                                    "source" to source,
                                ),
                            )
                            persistProgress(Stage.DOWNLOADING, overall, total)
                        }

                        override fun onVerifying(hashedBytes: Long, totalBytes: Long) {
                            val overall = completedBytes + hashedBytes
                            val total = maxOf(completedBytes + totalBytes, overall)
                            events.emit(
                                "download.progress",
                                linkedMapOf(
                                    "modelId" to model.id,
                                    "stage" to Stage.VERIFYING.wire,
                                    "receivedBytes" to overall,
                                    "totalBytes" to total,
                                    "speedBps" to 0,
                                    "etaSeconds" to 0,
                                    "currentFile" to task.label,
                                    "source" to source,
                                ),
                            )
                            persistProgress(Stage.VERIFYING, overall, total)
                        }
                    },
                )
                val result = downloader.download(job.control)
                val shared = task.shared
                if (shared != null) {
                    storage.installSharedFile(shared, result.file)
                    sharedOutcomes += SharedOutcome(shared, result.sha256)
                    storage.deleteSharedDownload(shared.id)
                } else {
                    ownOutcomes += FileOutcome(task.file!!, result.file, result.sha256)
                }
                completedBytes += result.totalBytes
                currentFileIndex = index + 1
                currentFileTotal = (model.totalBytes - completedBytes).coerceAtLeast(0)
                persistProgress(Stage.DOWNLOADING, completedBytes, progressTotal(completedBytes))
            }

            job.control.check()
            for (outcome in ownOutcomes) {
                storage.installFile(model.id, outcome.merged, outcome.file.name)
            }
            val sharedRecords = model.sharedFiles.map { shared ->
                val actual = sharedOutcomes.firstOrNull { it.shared.id == shared.id }?.sha256
                    ?: shared.file.sha256
                InstalledSharedFile(
                    id = shared.id,
                    name = shared.file.name,
                    size = shared.file.size,
                    sha256 = actual,
                )
            }
            val record = InstallRecord(
                modelId = model.id,
                version = model.version,
                files = ownOutcomes.map { outcome ->
                    InstalledFile(
                        name = outcome.file.name,
                        size = outcome.file.size,
                        sha256 = outcome.sha256,
                    )
                },
                installedAt = System.currentTimeMillis(),
                verifiedAt = if (
                    model.files.all { it.sha256 != null } &&
                    model.sharedFiles.all { it.file.sha256 != null }
                ) {
                    System.currentTimeMillis()
                } else {
                    null
                },
                licenseVersion = model.license.version,
                sharedFiles = sharedRecords,
            )
            storage.writeInstall(record)
            storage.deleteDownload(model.id)
            val ready = JobState(
                modelId = model.id,
                stage = Stage.READY,
                catalogVersion = model.version,
                receivedBytes = model.totalBytes,
                totalBytes = model.totalBytes,
                currentFileIndex = model.files.size,
                currentFile = null,
                source = source,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            )
            activeState = ready
            emitState(ready)
        } catch (paused: DownloadPausedException) {
            val state = JobState(
                modelId = model.id,
                stage = Stage.PAUSED,
                catalogVersion = model.version,
                receivedBytes = existingBytes(model),
                totalBytes = model.totalBytes,
                currentFileIndex = currentFileIndex,
                currentFile = currentFile,
                source = source,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            )
            activeState = state
            persist(state)
            emitState(state)
        } catch (cancelled: DownloadCancelledException) {
            storage.deleteDownload(model.id)
            val state = JobState(
                modelId = model.id,
                stage = Stage.IDLE,
                catalogVersion = model.version,
                receivedBytes = 0,
                totalBytes = 0,
                currentFileIndex = 0,
                currentFile = null,
                source = null,
                errorCode = null,
                errorMessage = null,
                updatedAt = System.currentTimeMillis(),
            )
            activeState = state
            emitState(state)
        } catch (storageError: InsufficientStorageException) {
            fail(model, currentFileIndex, currentFile, source, "INSUFFICIENT_STORAGE", storageError.message)
        } catch (sha: com.dshmobile.modelruntime.download.ShaMismatchException) {
            fail(model, currentFileIndex, currentFile, source, "SHA_MISMATCH", sha.message)
        } catch (error: Throwable) {
            val code = when (error) {
                is ModelException -> error.errorCode
                is IOException -> "NETWORK"
                else -> "INTERNAL"
            }
            fail(model, currentFileIndex, currentFile, source, code, error.message ?: "download failed")
        } finally {
            synchronized(activeLock) {
                if (active === job) active = null
            }
            ModelDownloadService.stop(host.context)
        }
    }

    private fun fail(
        model: CatalogModel,
        currentFileIndex: Int,
        currentFile: String?,
        source: String?,
        code: String,
        message: String?,
    ) {
        val state = JobState(
            modelId = model.id,
            stage = Stage.FAILED,
            catalogVersion = model.version,
            receivedBytes = existingBytes(model),
            totalBytes = model.totalBytes,
            currentFileIndex = currentFileIndex,
            currentFile = currentFile,
            source = source,
            errorCode = code,
            errorMessage = message,
            updatedAt = System.currentTimeMillis(),
        )
        activeState = state
        persist(state)
        emitState(state)
        events.emit(
            "error",
            linkedMapOf(
                "scope" to "download",
                "code" to code,
                "message" to (message ?: "download failed"),
                "retryable" to (code != "SHA_MISMATCH"),
                "modelId" to model.id,
            ),
        )
    }

    private fun validateDownload(model: CatalogModel) {
        if (!model.downloadable) {
            throw ModelException(
                "MODEL_NOT_DOWNLOADABLE",
                model.pendingReason ?: "模型目录未配置完整",
            )
        }
        val totalRamMb = deviceProbe.totalRamMb()
        if (model.minRamMb > 0 && totalRamMb < model.minRamMb) {
            throw ModelException(
                "DEVICE_INCOMPATIBLE",
                "设备内存不足：模型最低 ${model.minRamMb} MB，本机 $totalRamMb MB",
            )
        }
        if (!licenseStore.isAccepted(model.id, model.license)) {
            throw ModelException("LICENSE_NOT_ACCEPTED", "请先阅读并接受模型许可证")
        }
        if (!model.license.commercialUse && !licenseStore.allowNonCommercial()) {
            throw ModelException(
                "COMMERCIAL_BLOCKED",
                "该模型标记为不可商用；请先在本地模型页允许非商用模型",
            )
        }
        if (storage.isInstalled(model) && storage.installedVersion(model.id) == model.version) {
            throw ModelException("ALREADY_INSTALLED", "模型已安装，如需重下请先删除")
        }
        val required = model.ownBytes + storage.missingSharedBytes(model) + INSTALL_HEADROOM
        val free = storage.freeBytes()
        if (free in 1 until required) {
            throw ModelException(
                "INSUFFICIENT_STORAGE",
                "存储空间不足：需要 ${required} 字节，可用 $free 字节",
            )
        }
    }

    private fun describeModel(model: CatalogModel): Map<String, Any?> {
        val state = activeState?.takeIf { it.modelId == model.id } ?: readState(model.id)
        val installed = storage.isInstalled(model)
        val verified = installed && storage.installedVerified(model)
        val installedVersion = storage.installedVersion(model.id)
        val installState = when {
            state != null && state.stage == Stage.PAUSED -> "paused"
            state != null && state.stage == Stage.FAILED -> "failed"
            state != null && state.stage == Stage.DOWNLOADING -> "downloading"
            state != null && state.stage == Stage.VERIFYING -> "verifying"
            installed && installedVersion != null && installedVersion != model.version ->
                "updateAvailable"
            installed -> "ready"
            !model.downloadable -> "pending"
            else -> "notInstalled"
        }
        val received = when {
            state != null && state.stage in setOf(
                Stage.QUEUED,
                Stage.DOWNLOADING,
                Stage.VERIFYING,
                Stage.PAUSED,
                Stage.FAILED,
            ) -> state.receivedBytes
            installed -> model.totalBytes
            else -> 0
        }
        return linkedMapOf(
            "id" to model.id,
            "name" to model.name,
            "family" to model.family,
            "engine" to model.engine,
            "format" to model.format,
            "quantization" to model.quantization,
            "tier" to model.tier,
            "description" to model.description,
            "version" to model.version,
            "minRamMb" to model.minRamMb,
            "recommendedRamMb" to model.recommendedRamMb,
            "license" to licenseMap(model),
            "files" to model.files.map { file ->
                linkedMapOf(
                    "name" to file.name,
                    "size" to file.size,
                    "sha256" to file.sha256,
                    "url" to file.url,
                    "mirrors" to file.mirrors,
                )
            },
            "totalBytes" to model.totalBytes,
            "ownBytes" to model.ownBytes,
            "sharedBytes" to model.sharedBytes,
            "downloadBytes" to (model.ownBytes + storage.missingSharedBytes(model)),
            "sharedFiles" to model.sharedFiles.map { shared ->
                linkedMapOf(
                    "id" to shared.id,
                    "name" to shared.name,
                    "fileName" to shared.file.name,
                    "size" to shared.file.size,
                    "sha256" to shared.file.sha256,
                    "note" to shared.note,
                )
            },
            "installState" to installState,
            "receivedBytes" to received,
            "verified" to verified,
            "licenseAccepted" to licenseStore.isAccepted(model.id, model.license),
            "unverified" to model.unverified,
            "downloadable" to model.downloadable,
            "debugOnly" to model.debugOnly,
            "disabled" to model.disabled,
            "disabledReason" to model.disabledReason,
            "pendingReason" to model.pendingReason,
        )
    }

    private fun licenseMap(model: CatalogModel): Map<String, Any?> = linkedMapOf(
        "name" to model.license.name,
        "url" to model.license.url,
        "commercialUse" to model.license.commercialUse,
        "version" to model.license.version,
        "notice" to model.license.notice,
    )

    private fun stateMap(
        state: JobState,
        speedBps: Long,
        etaSeconds: Int,
        fileCount: Int,
    ): Map<String, Any?> =
        linkedMapOf(
            "modelId" to state.modelId,
            "stage" to state.stage.wire,
            "receivedBytes" to state.receivedBytes,
            "totalBytes" to state.totalBytes,
            "speedBps" to speedBps,
            "etaSeconds" to etaSeconds,
            "currentFile" to state.currentFile,
            "fileCount" to fileCount,
            "source" to state.source,
            "errorCode" to state.errorCode,
            "errorMessage" to state.errorMessage,
        )

    private fun emitState(state: JobState) {
        events.emit(
            "download.state",
            linkedMapOf(
                "modelId" to state.modelId,
                "stage" to state.stage.wire,
                "receivedBytes" to state.receivedBytes,
                "totalBytes" to state.totalBytes,
                "errorCode" to state.errorCode,
                "errorMessage" to state.errorMessage,
            ),
        )
    }

    private fun idleStateMap(modelId: String): Map<String, Any?> = linkedMapOf(
        "modelId" to modelId,
        "stage" to Stage.IDLE.wire,
        "receivedBytes" to 0,
        "totalBytes" to 0,
        "speedBps" to 0,
        "etaSeconds" to 0,
        "currentFile" to null,
        "fileCount" to 0,
        "source" to null,
        "errorCode" to null,
        "errorMessage" to null,
    )

    private fun modelOrThrow(modelId: String): CatalogModel =
        catalogRepository.find(modelId)
            ?: throw ModelException("MODEL_NOT_FOUND", "模型不存在：$modelId")

    private fun existingBytes(model: CatalogModel): Long {
        return existingBytes(model.id) + model.sharedFiles.sumOf { shared ->
            if (storage.isSharedInstalled(shared)) {
                shared.file.size
            } else {
                sharedDownloadBytes(shared.id)
            }
        }
    }

    private fun existingBytes(modelId: String): Long {
        val dir = storage.downloadDir(modelId)
        if (!dir.isDirectory) return 0
        return dir.walkTopDown()
            .filter {
                it.isFile &&
                    (it.name.startsWith("part_") || it.name == "merged.bin")
            }
            .sumOf { it.length() }
    }

    private fun sharedDownloadBytes(sharedId: String): Long {
        val dir = storage.sharedDownloadDir(sharedId)
        if (!dir.isDirectory) return 0
        return dir.walkTopDown()
            .filter {
                it.isFile &&
                    (it.name.startsWith("part_") || it.name == "merged.bin")
            }
            .sumOf { it.length() }
    }

    private fun persist(state: JobState) {
        synchronized(stateLock) {
            val dir = storage.downloadDir(state.modelId)
            dir.mkdirs()
            val target = File(dir, STATE_NAME)
            val temp = File(dir, "$STATE_NAME.tmp")
            val dto = StateDto(
                modelId = state.modelId,
                stage = state.stage.wire,
                catalogVersion = state.catalogVersion,
                receivedBytes = state.receivedBytes,
                totalBytes = state.totalBytes,
                currentFileIndex = state.currentFileIndex,
                currentFile = state.currentFile,
                source = state.source,
                errorCode = state.errorCode,
                errorMessage = state.errorMessage,
                updatedAt = state.updatedAt,
            )
            runCatching {
                temp.writeText(Json.gson.toJson(dto))
                if (target.exists()) target.delete()
                if (!temp.renameTo(target)) {
                    temp.copyTo(target, overwrite = true)
                    temp.delete()
                }
            }.onFailure { Logs.w("persist state failed: ${it.message}", it) }
        }
    }

    private fun readState(modelId: String): JobState? {
        synchronized(stateLock) {
            val file = File(storage.downloadDir(modelId), STATE_NAME)
            if (!file.isFile) return null
            return runCatching {
                val dto = Json.gson.fromJson(file.readText(), StateDto::class.java)
                val stage = Stage.entries.firstOrNull { it.wire == dto.stage } ?: Stage.IDLE
                JobState(
                    modelId = dto.modelId.orEmpty().ifBlank { modelId },
                    stage = stage,
                    catalogVersion = dto.catalogVersion.orEmpty(),
                    receivedBytes = dto.receivedBytes ?: 0,
                    totalBytes = dto.totalBytes ?: 0,
                    currentFileIndex = dto.currentFileIndex ?: 0,
                    currentFile = dto.currentFile,
                    source = dto.source,
                    errorCode = dto.errorCode,
                    errorMessage = dto.errorMessage,
                    updatedAt = dto.updatedAt ?: 0,
                )
            }.getOrNull()
        }
    }

    private fun restoreStates() {
        val dirs = host.downloadRoot.listFiles().orEmpty().filter { it.isDirectory }
        for (dir in dirs) {
            val modelId = dir.name
            val state = readState(modelId)
            if (state == null) {
                val model = catalogRepository.find(modelId)
                val bytes = if (model != null) existingBytes(model) else existingBytes(modelId)
                if (bytes > 0) {
                    val paused = JobState(
                        modelId = modelId,
                        stage = Stage.PAUSED,
                        catalogVersion = "",
                        receivedBytes = bytes,
                        totalBytes = 0,
                        currentFileIndex = 0,
                        currentFile = null,
                        source = null,
                        errorCode = null,
                        errorMessage = null,
                        updatedAt = System.currentTimeMillis(),
                    )
                    persist(paused)
                    emitState(paused)
                }
                continue
            }
            when (state.stage) {
                Stage.QUEUED, Stage.DOWNLOADING, Stage.VERIFYING -> {
                    val model = catalogRepository.find(modelId)
                    val paused = state.copy(
                        stage = Stage.PAUSED,
                        receivedBytes = if (model != null) {
                            existingBytes(model)
                        } else {
                            existingBytes(modelId)
                        },
                        updatedAt = System.currentTimeMillis(),
                    )
                    persist(paused)
                    emitState(paused)
                }
                Stage.READY -> {
                    // The process died between writing the marker and clearing
                    // downloads; drop the stale download directory.
                    storage.deleteDownload(modelId)
                }
                else -> Unit
            }
        }
    }

    private data class StateDto(
        val modelId: String? = null,
        val stage: String? = null,
        val catalogVersion: String? = null,
        val receivedBytes: Long? = null,
        val totalBytes: Long? = null,
        val currentFileIndex: Int? = null,
        val currentFile: String? = null,
        val source: String? = null,
        val errorCode: String? = null,
        val errorMessage: String? = null,
        val updatedAt: Long? = null,
    )

    companion object {
        private const val STATE_NAME = "state.json"
        private const val INSTALL_HEADROOM = 1024L * 1024 * 1024
    }
}
