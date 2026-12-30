package ai.medgan.support.internal

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Where the SDK keeps the anonymous visitor id. Never the customer token. */
internal interface SecureStore {
    fun read(name: String): String?
    fun write(name: String, value: String?)
}

/**
 * SharedPreferences whose values are encrypted with AES-256-GCM under a key that lives in the
 * Android Keystore and never leaves it. A value that cannot be decrypted (for example restored
 * from a backup onto another device) reads as missing.
 */
internal class KeystoreStore(context: Context) : SecureStore {
    private val prefs: SharedPreferences = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private companion object {
        const val PREFS = "ai.medgan.support"
        const val KEY_ALIAS = "ai.medgan.support.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val TAG_BITS = 128
    }

    private fun key(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    override fun read(name: String): String? {
        val stored = prefs.getString(name, null) ?: return null
        val parts = stored.split(':')
        if (parts.size != 2) return null
        return try {
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val data = Base64.decode(parts[1], Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, iv))
            cipher.updateAAD(name.toByteArray(Charsets.UTF_8))
            String(cipher.doFinal(data), Charsets.UTF_8)
        } catch (e: java.security.GeneralSecurityException) {
            null
        } catch (e: IllegalArgumentException) {
            null
        }
    }

    override fun write(name: String, value: String?) {
        if (value == null) {
            check(prefs.edit().remove(name).commit()) { "could not save" }
            return
        }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(name.toByteArray(Charsets.UTF_8))
        val data = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val stored = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(data, Base64.NO_WRAP)
        check(prefs.edit().putString(name, stored).commit()) { "could not save" }
    }
}

/** Values in memory only. */
internal class MemoryStore : SecureStore {
    private val values = mutableMapOf<String, String>()

    @Synchronized override fun read(name: String): String? = values[name]

    @Synchronized override fun write(name: String, value: String?) {
        if (value == null) values.remove(name) else values[name] = value
    }
}

/**
 * The anonymous visitor id for one workspace key: 32 lowercase hex characters, generated once
 * and kept in the secure store. If the store fails (for example a Keystore error) the id is
 * kept in memory for this launch, so chat still works; it is just not remembered.
 */
internal class IdentityStore(
    private val store: SecureStore,
    private val slot: String,
    private val random: () -> String = ::randomHex,
) {
    companion object {
        private val ANONYMOUS = Regex("^[0-9a-f]{32}$")
        private val secureRandom = SecureRandom()

        fun isAnonymousId(value: String) = ANONYMOUS.matches(value)

        /** 32 random lowercase hex characters. */
        fun randomHex(): String {
            val bytes = ByteArray(16)
            secureRandom.nextBytes(bytes)
            return bytes.joinToString("") { "%02x".format(it.toInt() and 0xFF) }
        }
    }

    private val name get() = "mgs.$slot.anon"
    private var memory: String? = null

    /** The saved anonymous id, or a new random one (saved) when there is none or it is invalid. */
    val anonymousId: String
        @Synchronized get() {
            memory?.let { return it }
            runCatching { store.read(name) }.getOrNull()?.takeIf(::isAnonymousId)?.let { return it }
            val fresh = random()
            try {
                store.write(name, fresh)
            } catch (e: Exception) {
                memory = fresh
            }
            return fresh
        }
}
