package com.dshmobile.dsh_mobile.runtime

import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import java.io.File

/**
 * Enumerates the app-specific external directories that can host a workspace.
 *
 * Every volume stays inside `Android/data/<pkg>/files/workspace`, so this never
 * needs a storage permission. Listing a volume must not create directories;
 * the controller creates the workspace directory when the user confirms.
 */
object StorageVolumes {
    /**
     * Returns one entry per mounted app-specific external volume, always
     * including [defaultRoot]. The stable identifier is `primary`, the volume
     * UUID for removable media, or the volume root path as a last resort.
     */
    fun enumerate(context: Context, defaultRoot: String): List<Map<String, Any>> {
        val byRoot = LinkedHashMap<String, Map<String, Any>>()
        try {
            val storageManager =
                context.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
            val volumes: List<StorageVolume> =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && storageManager != null) {
                    storageManager.storageVolumes
                } else {
                    emptyList()
                }
            val primaryRoot = Environment.getExternalStorageDirectory()?.absolutePath
            val appDirs = context.getExternalFilesDirs(null)
            appDirs?.forEach { appDir ->
                if (appDir == null) return@forEach
                val volumeRoot = volumeRootOf(appDir) ?: return@forEach
                val storage = matchStorageVolume(volumes, volumeRoot)
                val isPrimary = primaryRoot != null && normalize(volumeRoot) == normalize(primaryRoot)
                val isRemovable = storage?.isRemovable ?: !isPrimary
                val isEmulated = storage?.isEmulated ?: isPrimary
                val kind = when {
                    isPrimary -> "primary"
                    isRemovable -> "removable"
                    else -> "other"
                }
                val rootPath = normalize(File(appDir, "workspace").absolutePath)
                // StatFs needs an existing directory; the app dir is on the
                // same filesystem as the workspace root we may not have created.
                val stats = stats(appDir.absolutePath)
                byRoot.putIfAbsent(
                    rootPath,
                    mapOf(
                        "id" to volumeId(isPrimary, storage, volumeRoot),
                        "label" to volumeLabel(context, isPrimary, isRemovable, storage),
                        "rootPath" to rootPath,
                        "kind" to kind,
                        "state" to volumeState(storage),
                        "removable" to isRemovable,
                        "emulated" to isEmulated,
                        "freeBytes" to stats.first,
                        "totalBytes" to stats.second,
                    ),
                )
            }
        } catch (_: Throwable) {
            // Enumeration is best-effort; the default root below still works.
        }

        val fallback = normalize(defaultRoot)
        if (fallback.isNotEmpty() && !byRoot.containsKey(fallback)) {
            val stats = stats(File(fallback).parent ?: fallback)
            byRoot[fallback] =
                mapOf(
                    "id" to "primary",
                    "label" to "设备存储",
                    "rootPath" to fallback,
                    "kind" to "primary",
                    "state" to "mounted",
                    "removable" to false,
                    "emulated" to true,
                    "freeBytes" to stats.first,
                    "totalBytes" to stats.second,
                )
        }
        return byRoot.values.sortedBy { kindRank(it["kind"] as? String) }
    }

    /** Derives the volume root (for example `/storage/XXXX-XXXX`) from an app dir. */
    internal fun volumeRootOf(appDir: File): String? {
        val path = normalize(appDir.absolutePath)
        val marker = path.indexOf("/Android/")
        if (marker <= 0) return null
        val root = path.substring(0, marker)
        return root.ifEmpty { null }
    }

    private fun matchStorageVolume(
        volumes: List<StorageVolume>,
        volumeRoot: String,
    ): StorageVolume? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val target = normalize(volumeRoot)
        return volumes.firstOrNull { volume ->
            val directory = volume.directory ?: return@firstOrNull false
            normalize(directory.absolutePath) == target
        }
    }

    private fun volumeId(
        isPrimary: Boolean,
        storage: StorageVolume?,
        volumeRoot: String,
    ): String {
        if (isPrimary) return "primary"
        val uuid = storage?.uuid?.trim().orEmpty()
        if (uuid.isNotEmpty()) return uuid
        return "path:${normalize(volumeRoot)}"
    }

    private fun volumeLabel(
        context: Context,
        isPrimary: Boolean,
        isRemovable: Boolean,
        storage: StorageVolume?,
    ): String {
        if (isPrimary) return "设备存储"
        val description = storage?.getDescription(context)?.trim().orEmpty()
        if (description.isNotEmpty()) return description
        return if (isRemovable) "可移除存储" else "存储位置"
    }

    private fun volumeState(storage: StorageVolume?): String {
        val raw = storage?.state ?: return "mounted"
        return when (raw) {
            Environment.MEDIA_MOUNTED,
            Environment.MEDIA_MOUNTED_READ_ONLY,
            -> "mounted"

            Environment.MEDIA_UNMOUNTED,
            Environment.MEDIA_REMOVED,
            Environment.MEDIA_BAD_REMOVAL,
            Environment.MEDIA_EJECTING,
            Environment.MEDIA_SHARED,
            Environment.MEDIA_UNMOUNTABLE,
            Environment.MEDIA_NOFS,
            -> "unmounted"

            else -> "unknown"
        }
    }

    private fun stats(path: String): Pair<Long, Long> {
        return try {
            val stat = StatFs(path)
            stat.availableBytes to stat.totalBytes
        } catch (_: Throwable) {
            0L to 0L
        }
    }

    private fun kindRank(kind: String?): Int = when (kind) {
        "primary" -> 0
        "removable" -> 1
        else -> 2
    }

    private fun normalize(path: String): String =
        path.replace('\\', '/').trimEnd('/')
}
