package com.dshmobile.modelruntime.license

import android.content.SharedPreferences
import com.dshmobile.modelruntime.catalog.CatalogLicense

/**
 * Persists license acceptance separately from model files so a catalog update
 * can invalidate old acceptance (the version becomes part of the key).
 */
class LicenseStore(private val prefs: SharedPreferences) {
    fun isAccepted(modelId: String, license: CatalogLicense): Boolean {
        val raw = prefs.getString(key(modelId), null) ?: return false
        val acceptedVersion = raw.substringBefore('|')
        return acceptedVersion == license.version
    }

    fun accept(modelId: String, licenseVersion: String) {
        prefs.edit()
            .putString(key(modelId), "$licenseVersion|${System.currentTimeMillis()}")
            .apply()
    }

    fun allowNonCommercial(): Boolean = prefs.getBoolean(KEY_ALLOW_NON_COMMERCIAL, false)

    fun setAllowNonCommercial(value: Boolean) {
        prefs.edit().putBoolean(KEY_ALLOW_NON_COMMERCIAL, value).apply()
    }

    private fun key(modelId: String): String = "license_$modelId"

    companion object {
        private const val KEY_ALLOW_NON_COMMERCIAL = "allow_non_commercial"
    }
}
