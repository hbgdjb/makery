package com.dshmobile.dsh_mobile.runtime

import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * At-rest encryption for model and search credentials.
 *
 * DSH runs as a child of the app process with the same UID, so any credential
 * stored as plain SharedPreferences XML is readable by model-facing tools.
 * Values are now AES-GCM encrypted with a non-exportable Android Keystore key;
 * the ciphertext can be read from `dsh_runtime.xml`, but the key material
 * cannot leave the Keystore. Legacy plaintext entries are migrated in place on
 * first use. If encryption or decryption fails, the credential is treated as
 * absent instead of falling back to plaintext.
 */
object SecretStore {
    private const val TAG = "SecretStore"
    private const val KEYSTORE = "AndroidKeyStore"
    private const val ALIAS = "dsh_mobile_credentials_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val PREFIX = "enc:v1:"
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128

    fun isEncrypted(value: String): Boolean = value.startsWith(PREFIX)

    /** True for every preference key that holds a credential (not its timestamp). */
    fun isSecretKey(key: String): Boolean = when {
        key == "model_api_key" || key == "deepseek_search_api_key" -> true
        key.startsWith("model_key_time_") -> false
        key.startsWith("model_key_") || key.startsWith("search_key_") -> true
        else -> false
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    fun encrypt(plain: String): String {
        if (plain.isEmpty()) return ""
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val ciphertext = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        val payload = ByteArray(IV_BYTES + ciphertext.size)
        System.arraycopy(cipher.iv, 0, payload, 0, cipher.iv.size)
        System.arraycopy(ciphertext, 0, payload, cipher.iv.size, ciphertext.size)
        return PREFIX + Base64.encodeToString(payload, Base64.NO_WRAP)
    }

    /** Decrypt one stored value; a malformed or foreign value is treated as absent. */
    fun decrypt(stored: String): String {
        if (stored.isEmpty() || !isEncrypted(stored)) return stored
        return try {
            val payload = Base64.decode(stored.removePrefix(PREFIX), Base64.NO_WRAP)
            require(payload.size > IV_BYTES)
            val iv = payload.copyOfRange(0, IV_BYTES)
            val ciphertext = payload.copyOfRange(IV_BYTES, payload.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(TAG_BITS, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (error: Throwable) {
            Log.w(TAG, "cannot decrypt a stored credential; treating it as absent", error)
            ""
        }
    }

    fun get(prefs: SharedPreferences, key: String): String =
        decrypt(prefs.getString(key, null).orEmpty())

    /** Encrypt one value into an editor. Throws when the Keystore is unavailable. */
    fun put(editor: SharedPreferences.Editor, key: String, plain: String) {
        if (plain.isEmpty()) {
            editor.remove(key)
        } else {
            editor.putString(key, encrypt(plain))
        }
    }

    /**
     * Encrypt every legacy plaintext credential in one commit. Returns false
     * when at least one value could not be encrypted; callers must then fail
     * closed rather than keep using the plaintext entry.
     */
    fun migrate(prefs: SharedPreferences): Boolean {
        val editor = prefs.edit()
        var changed = false
        for (key in prefs.all.keys.toList()) {
            if (!isSecretKey(key)) continue
            val value = prefs.getString(key, null) ?: continue
            if (value.isEmpty() || isEncrypted(value)) continue
            try {
                editor.putString(key, encrypt(value))
                changed = true
            } catch (error: Throwable) {
                Log.w(TAG, "cannot encrypt legacy credential $key", error)
                return false
            }
        }
        if (!changed) return true
        return editor.commit()
    }
}
