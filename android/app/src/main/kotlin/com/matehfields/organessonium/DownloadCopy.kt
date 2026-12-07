package com.matehfields.organessonium

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InterruptedIOException

internal class DownloadSpaceException : IOException()

/** Completes and flushes a private export before its caller publishes it. */
internal fun copyDownload(
    source: File,
    output: FileOutputStream,
    expectedLength: Long,
    cancelled: () -> Boolean
) {
    val buffer = ByteArray(64 * 1024)
    var copied = 0L
    source.inputStream().use { input ->
        while (true) {
            if (cancelled() || Thread.currentThread().isInterrupted) {
                throw InterruptedIOException("Export stopped")
            }
            val read = input.read(buffer)
            if (read == -1) break
            copied += read
            if (copied > expectedLength) throw IOException("Download source changed during export")
            output.write(buffer, 0, read)
        }
    }
    if (copied != expectedLength || source.length() != expectedLength) {
        throw IOException("Download source changed during export")
    }
    output.fd.sync()
}
