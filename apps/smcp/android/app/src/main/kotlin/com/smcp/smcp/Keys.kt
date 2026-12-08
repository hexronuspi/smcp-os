package com.smcp.smcp

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

object Sodium {
    init {
        System.loadLibrary("sodium")
        System.loadLibrary("smcpjni")
    }

    @JvmStatic external fun seal(m: ByteArray, pk: ByteArray): ByteArray?
    @JvmStatic external fun open(c: ByteArray, nonce: ByteArray, key: ByteArray): ByteArray?
}

object Keys {
    private const val ALIAS = "smcp_device_key"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build())
        return gen.generateKey()
    }

    fun seal(b: ByteArray): ByteArray = Cipher.getInstance("AES/GCM/NoPadding").run {
        init(Cipher.ENCRYPT_MODE, key())
        iv + doFinal(b)
    }

    fun open(b: ByteArray): ByteArray = Cipher.getInstance("AES/GCM/NoPadding").run {
        init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12))
        doFinal(b, 12, b.size - 12)
    }

    fun deviceSecret(c: Context): ByteArray {
        val sp = c.getSharedPreferences("smcp_secret", Context.MODE_PRIVATE)
        sp.getString("v", null)?.let { return open(Base64.decode(it, Base64.NO_WRAP)) }
        val s = ByteArray(32).also { SecureRandom().nextBytes(it) }
        sp.edit().putString("v", Base64.encodeToString(seal(s), Base64.NO_WRAP)).apply()
        return s
    }
}
