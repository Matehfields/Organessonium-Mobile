package com.matehfields.organessonium.streaming

import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class InvalidVideoChunk(message: String, cause: Throwable? = null) : IOException(message, cause)

/** The same authenticated ORGAESGC v1 envelope used by the Dart uploader. */
object VideoChunkCrypto {
    fun verifyChecksum(bytes: ByteArray, expected: String?) {
        if (expected == null) return
        if (!Regex("^[0-9a-f]{64}$").matches(expected)) throw InvalidVideoChunk("Invalid video checksum")
        val wanted = ByteArray(32) { i -> expected.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
        if (!MessageDigest.isEqual(MessageDigest.getInstance("SHA-256").digest(bytes), wanted)) {
            throw InvalidVideoChunk("Video chunk checksum mismatch")
        }
    }

    fun decrypt(bytes: ByteArray, key: ByteArray, salt: ByteArray,
                role: Int, index: Int, count: Int, expected: Long): ByteArray {
        if (bytes.size.toLong() != expected + 70 || key.size != 32 || salt.size != 16 ||
            !bytes.copyOfRange(0, 8).contentEquals("ORGAESGC".toByteArray(Charsets.US_ASCII))) {
            throw InvalidVideoChunk("Invalid encrypted video envelope")
        }
        val header = ByteBuffer.wrap(bytes)
        if (bytes[8].toInt() != 1 || bytes[9].toInt() != role || header.getInt(10) != index + 1 ||
            header.getInt(14) != count || header.getLong(18) != expected ||
            !MessageDigest.isEqual(salt, bytes.copyOfRange(26, 42))) {
            throw InvalidVideoChunk("Encrypted video header does not match metadata")
        }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"),
                GCMParameterSpec(128, bytes.copyOfRange(42, 54)))
            cipher.updateAAD(bytes, 0, 54)
            return cipher.doFinal(bytes, 54, bytes.size - 54).also {
                if (it.size.toLong() != expected) throw InvalidVideoChunk("Video plaintext size mismatch")
            }
        } catch (error: Exception) {
            throw InvalidVideoChunk("Video authentication failed", error)
        }
    }
}
