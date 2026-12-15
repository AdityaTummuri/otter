package io.github.adityatummuri.otter

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Stores Basic Auth logins per host, encrypted with an AES-256-GCM key that lives in the
 * Android Keystore (never exported). App backups are disabled in the manifest.
 */
class CredentialStore(context: Context) {
    data class Credential(val username: String, val password: String)

    private val prefs = context.getSharedPreferences("otter_credentials", Context.MODE_PRIVATE)

    fun get(host: String): Credential? {
        val blob = prefs.getString(host, null) ?: return null
        return try {
            val plain = decrypt(blob)
            val split = plain.indexOf(SEPARATOR)
            if (split < 0) null else Credential(plain.substring(0, split), plain.substring(split + 1))
        } catch (e: Exception) {
            // Key was invalidated (e.g. lock screen removed) or data is corrupt: forget it.
            remove(host)
            null
        }
    }

    fun put(host: String, credential: Credential) {
        prefs.edit().putString(host, encrypt(credential.username + SEPARATOR + credential.password)).apply()
    }

    fun remove(host: String) {
        prefs.edit().remove(host).apply()
    }

    fun clear() {
        prefs.edit().clear().apply()
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val sealed = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(sealed, Base64.NO_WRAP)
    }

    private fun decrypt(blob: String): String {
        val (iv, sealed) = blob.split(":", limit = 2).map { Base64.decode(it, Base64.NO_WRAP) }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(sealed), Charsets.UTF_8)
    }

    private companion object {
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "otter-credentials"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val SEPARATOR = '\u0000'
    }
}
