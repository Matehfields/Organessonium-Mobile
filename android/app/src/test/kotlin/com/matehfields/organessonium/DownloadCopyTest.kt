package com.matehfields.organessonium

import java.io.IOException
import java.io.InterruptedIOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DownloadCopyTest {
    @get:Rule val directory = TemporaryFolder()

    @Test fun copiesEveryByteAndRejectsTruncatedOrCancelledInput() {
        val bytes = ByteArray(3 * 64 * 1024 + 17) { (it % 251).toByte() }
        val source = directory.newFile("source").apply { writeBytes(bytes) }
        val target = directory.newFile("target")
        target.outputStream().use { copyDownload(source, it, bytes.size.toLong()) { false } }
        assertArrayEquals(bytes, target.readBytes())

        source.writeBytes(bytes.copyOf(64 * 1024))
        assertThrows(IOException::class.java) {
            target.outputStream().use { copyDownload(source, it, bytes.size.toLong()) { false } }
        }
        var checks = 0
        assertThrows(InterruptedIOException::class.java) {
            target.outputStream().use { copyDownload(source, it, source.length()) { ++checks > 1 } }
        }
    }
}
