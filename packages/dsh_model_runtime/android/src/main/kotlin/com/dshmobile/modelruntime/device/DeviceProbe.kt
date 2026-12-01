package com.dshmobile.modelruntime.device

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.dshmobile.modelruntime.storage.ModelStorage
import java.io.File

/**
 * Device capabilities used by the download page to predict whether a model can
 * run. The module owns this probe; the host app only displays the result.
 */
class DeviceProbe(
    private val context: Context,
    private val storage: ModelStorage,
) {
    fun totalRamMb(): Int {
        val activityManager =
            context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo().also(activityManager::getMemoryInfo)
        return (memory.totalMem / MB).toInt()
    }

    fun probe(): Map<String, Any?> {
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo().also(activityManager::getMemoryInfo)
        val totalRamMb = (memory.totalMem / MB).toInt()
        val availRamMb = (memory.availMem / MB).toInt()
        val (tier, tierLabel) = tierFor(totalRamMb)
        val abis = Build.SUPPORTED_ABIS?.toList().orEmpty()
        val abi = abis.firstOrNull() ?: Build.CPU_ABI ?: "unknown"
        return linkedMapOf(
            "abi" to abi,
            "supportedAbis" to abis,
            "totalRamMb" to totalRamMb,
            "availRamMb" to availRamMb,
            "freeStorageBytes" to storage.freeBytes(),
            "totalStorageBytes" to storage.totalBytes(),
            "cpuCores" to Runtime.getRuntime().availableProcessors(),
            "vulkan" to hasVulkan(),
            "opencl" to hasOpenCl(),
            "recommendedQuant" to if (totalRamMb < 6144) "Q4_0" else "Q4_K_M",
            "deviceTier" to tier,
            "deviceTierLabel" to tierLabel,
            "androidSdk" to Build.VERSION.SDK_INT,
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
        )
    }

    private fun hasVulkan(): Boolean = runCatching {
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_VERSION)
    }.getOrDefault(false)

    private fun hasOpenCl(): Boolean {
        // There is no public OpenCL API on Android. Checking the vendor library
        // is the best signal available without native code; "detected" does
        // not guarantee that the driver is usable.
        return OPENCL_PATHS.any { path -> runCatching { File(path).isFile }.getOrDefault(false) }
    }

    companion object {
        private const val MB = 1024L * 1024L
        private val OPENCL_PATHS = listOf(
            "/vendor/lib64/libOpenCL.so",
            "/vendor/lib/libOpenCL.so",
            "/system/lib64/libOpenCL.so",
            "/system/lib/libOpenCL.so",
        )

        /** Pure mapping, kept public for unit tests. */
        fun tierFor(totalRamMb: Int): Pair<String, String> = when {
            totalRamMb < 6144 -> "A" to "入门"
            totalRamMb < 8192 -> "B" to "均衡"
            totalRamMb < 12288 -> "C" to "高端"
            else -> "D" to "旗舰"
        }
    }
}
