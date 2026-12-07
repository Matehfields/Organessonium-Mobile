package com.matehfields.organessonium

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/** Hashes upload sources on Android without sending their contents over a channel. */
object UploadChecksumChannel {
    fun register(messenger: BinaryMessenger) {
        val queue = messenger.makeBackgroundTaskQueue(
            BinaryMessenger.TaskQueueOptions().setIsSerial(false)
        )
        MethodChannel(messenger, "organessonium/upload_checksums", StandardMethodCodec.INSTANCE, queue)
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                val chunkSize = call.argument<Int>("chunkSize")
                if (path.isNullOrEmpty() || (call.method != "whole" && (chunkSize ?: 0) <= 0)) {
                    result.error("invalid_source", "Invalid upload checksum source.", null)
                    return@setMethodCallHandler
                }
                val file = File(path)
                try {
                    when (call.method) {
                        "whole" -> result.success(digest(file))
                        "first" -> result.success(digest(file, chunkSize!!.toLong()))
                        "manifest" -> result.success(manifest(file, chunkSize!!))
                        else -> result.notImplemented()
                    }
                } catch (_: IOException) {
                    result.error("unreadable_source", "Cannot read upload checksum source.", null)
                }
            }
    }

    private fun digest(file: File, limit: Long = Long.MAX_VALUE): String {
        val hash = MessageDigest.getInstance("SHA-256")
        read(file, limit) { buffer, size -> hash.update(buffer, 0, size) }
        return hex(hash.digest())
    }

    private fun manifest(file: File, chunkSize: Int): Map<String, Any> {
        val whole = MessageDigest.getInstance("SHA-256")
        val part = MessageDigest.getInstance("SHA-256")
        val chunks = mutableListOf<String>()
        var inPart = 0
        read(file, Long.MAX_VALUE) { buffer, size ->
            whole.update(buffer, 0, size)
            var offset = 0
            while (offset < size) {
                val count = minOf(size - offset, chunkSize - inPart)
                part.update(buffer, offset, count)
                offset += count
                inPart += count
                if (inPart == chunkSize) {
                    chunks.add(hex(part.digest()))
                    inPart = 0
                }
            }
        }
        if (inPart != 0 || chunks.isEmpty()) chunks.add(hex(part.digest()))
        return mapOf(
            "version" to 1,
            "algorithm" to "SHA-256",
            "sha256" to hex(whole.digest()),
            "chunkSizeBytes" to chunkSize,
            "chunks" to chunks
        )
    }

    private fun read(file: File, limit: Long, consume: (ByteArray, Int) -> Unit) {
        val buffer = ByteArray(1024 * 1024)
        try {
            file.inputStream().use { input ->
                val length = input.channel.size()
                var remaining = minOf(length, limit)
                while (remaining > 0) {
                    val count = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
                    if (count <= 0) throw IOException("Truncated upload source.")
                    consume(buffer, count)
                    remaining -= count
                }
                if (input.channel.size() != length) throw IOException("Changed upload source.")
            }
        } finally {
            buffer.fill(0)
        }
    }

    private fun hex(bytes: ByteArray): String {
        val digits = "0123456789abcdef"
        return buildString(bytes.size * 2) {
            for (byte in bytes) {
                val value = byte.toInt() and 0xff
                append(digits[value ushr 4])
                append(digits[value and 0x0f])
            }
        }
    }
}
