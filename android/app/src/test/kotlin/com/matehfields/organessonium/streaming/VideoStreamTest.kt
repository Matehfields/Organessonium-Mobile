package com.matehfields.organessonium.streaming

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.nio.ByteBuffer
import java.io.IOException
import java.net.HttpURLConnection
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class VideoStreamTest {
    @Test fun rateLimitedReadsWaitOnlyBeforeAnEligibleRetry() {
        for ((retryAfter, expectedAttempts, expectedWaits) in listOf(
            Triple("1.25", 4, listOf(1250L, 1250L, 1250L)),
            Triple("60", 1, emptyList())
        )) {
            var attempts = 0
            var now = 1_000_000L
            val waits = mutableListOf<Long>()
            val session = NativeVideoStreamSession(
                listOf(VideoChunk("payload", "https://cdn.discordapp.com/fixture", 3, 3)),
                null, null, 1, 0, { error("unexpected refresh") }, {},
                openConnection = { url ->
                    attempts++
                    object : HttpURLConnection(url) {
                        override fun getResponseCode() = 429
                        override fun getHeaderField(name: String) =
                            if (name == "Retry-After") retryAfter else null
                        override fun connect() = Unit
                        override fun disconnect() = Unit
                        override fun usingProxy() = false
                    }
                },
                nowMillis = { now },
                waitMillis = { waits.add(it); now += it }
            )
            session.use {
                assertThrows(IOException::class.java) { it.readChunk(0) }
                assertEquals(expectedAttempts, attempts)
                assertEquals(expectedWaits, waits)
            }
        }
    }

    @Test fun checksumVectorAndChangedPlaintextAreValidatedBeforePlayerCaching() {
        val checksum = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        VideoChunkCrypto.verifyChecksum("abc".toByteArray(), checksum)
        assertThrows(InvalidVideoChunk::class.java) {
            VideoChunkCrypto.verifyChecksum("xyz".toByteArray(), checksum)
        }
        val chunks = listOf(VideoChunk("payload", "https://cdn.discordapp.com/fixture", 3, 3, checksum))
        val session = NativeVideoStreamSession(chunks, null, null, 1, 0, { "" }, {},
            loader = { _, _ -> "xyz".toByteArray() })
        try {
            assertThrows(InvalidVideoChunk::class.java) { session.readChunk(0) }
            assertEquals(0, session.stats()["cachedChunks"])
        } finally { session.close() }
    }

    @Test fun offsetsUseRealSizesIncludingMixedHistoricalChunks() {
        val index = VideoChunkIndex(listOf(10L * 1024 * 1024, 20L * 1024 * 1024, 123))
        assertEquals(0, index.locate(0))
        assertEquals(0, index.locate(index.starts[1] - 1))
        assertEquals(1, index.locate(index.starts[1]))
        assertEquals(2, index.locate(index.length - 1))
        assertThrows(IllegalArgumentException::class.java) { index.locate(index.length) }
        assertThrows(IllegalArgumentException::class.java) { index.locate(-1) }
        assertThrows(IllegalArgumentException::class.java) { VideoChunkIndex(listOf(0)) }
        assertThrows(IllegalArgumentException::class.java) { VideoChunkIndex(listOf(Long.MAX_VALUE, 1)) }
    }
    @Test fun demandIsDeduplicatedAndDisposeCancelsWaitersAndClearsRam() {
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val calls = AtomicInteger()
        val session = session(0) { n, cancelled ->
            calls.incrementAndGet(); started.countDown()
            while (!cancelled.get() && !release.await(10, TimeUnit.MILLISECONDS)) {}
            ByteArray(4096) { n.toByte() }
        }
        val pool = Executors.newFixedThreadPool(2)
        try {
            val first = pool.submit<ByteArray> { session.readChunk(0) }
            assertTrue(started.await(2, TimeUnit.SECONDS))
            val second = pool.submit<ByteArray> { session.readChunk(0) }
            release.countDown()
            assertArrayEquals(first.get(2, TimeUnit.SECONDS), second.get(2, TimeUnit.SECONDS))
            assertEquals(1, calls.get())
            session.close()
            assertEquals(0, session.stats()["cachedChunks"])
            assertThrows(java.io.IOException::class.java) { session.readChunk(0) }
        } finally { session.close(); pool.shutdownNow() }
    }
    @Test fun prefetchZeroOneAndThreeRespectWindowAndSeekDoesNotReadIntermediateChunks() {
        for (prefetch in listOf(0, 1, 3)) {
            val loaded = java.util.Collections.synchronizedSet(mutableSetOf<Int>())
            val session = session(prefetch) { n, _ -> loaded.add(n); ByteArray(4096) { n.toByte() } }
            try {
                session.readChunk(0); session.setPlaying(true)
                val until = System.nanoTime() + 2_000_000_000
                while (loaded.size < prefetch + 1 && System.nanoTime() < until) Thread.sleep(10)
                assertEquals((0..prefetch).toSet(), loaded.toSet())
                session.setPlaying(false); session.seek()
                session.readChunk(7)
                assertTrue(7 in loaded)
                assertFalse(6 in loaded)
                assertFalse(5 in loaded)
                session.trimMemory()
                assertEquals(1, session.stats()["cachedChunks"])
            } finally { session.close() }
        }
    }
    @Test fun anAbandonedReadReleasesDemandWorkerForTheNewSeek() {
        val started = CountDownLatch(1)
        val cancelled = CountDownLatch(1)
        val session = session(0) { n, token ->
            if (n == 0) {
                started.countDown()
                try {
                    while (!token.get()) Thread.sleep(10)
                } finally { cancelled.countDown() }
            }
            ByteArray(4096) { n.toByte() }
        }
        val readers = Executors.newFixedThreadPool(2)
        try {
            val obsolete = readers.submit<ByteArray> { session.readChunk(0) }
            assertTrue(started.await(2, TimeUnit.SECONDS))
            obsolete.cancel(true)
            val target = readers.submit<ByteArray> { session.readChunk(7) }
            assertTrue(cancelled.await(2, TimeUnit.SECONDS))
            assertEquals(7.toByte(), target.get(2, TimeUnit.SECONDS)[0])
        } finally { session.close(); readers.shutdownNow() }
    }
    @Test fun encryptedChunksValidateRoleIndexSaltLengthAndAuthenticationBeforeReturningBytes() {
        val key = ByteArray(32) { it.toByte() }
        val salt = ByteArray(16) { (it + 8).toByte() }
        val nonce = ByteArray(12) { (it + 3).toByte() }
        val plain = "Dart and desktop compatible video bytes".toByteArray()
        val header = ByteBuffer.allocate(54).put("ORGAESGC".toByteArray()).put(1).put(3)
            .putInt(1).putInt(2).putLong(plain.size.toLong()).put(salt).put(nonce).array()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(header)
        val payload = header + cipher.doFinal(plain)
        assertArrayEquals(plain, VideoChunkCrypto.decrypt(payload, key, salt, 3, 0, 2, plain.size.toLong()))
        assertThrows(InvalidVideoChunk::class.java) { VideoChunkCrypto.decrypt(payload, key, salt, 1, 0, 2, plain.size.toLong()) }
        assertThrows(InvalidVideoChunk::class.java) { VideoChunkCrypto.decrypt(payload, key, salt, 3, 1, 2, plain.size.toLong()) }
        val tampered = payload.copyOf().also { it[it.lastIndex] = (it.last().toInt() xor 1).toByte() }
        assertThrows(InvalidVideoChunk::class.java) { VideoChunkCrypto.decrypt(tampered, key, salt, 3, 0, 2, plain.size.toLong()) }
    }
    private fun session(prefetch: Int, loader: (Int, java.util.concurrent.atomic.AtomicBoolean) -> ByteArray) =
        NativeVideoStreamSession((0..7).map { VideoChunk("$it", "unused", 4096, 4096) },
            null, null, 1, prefetch, { "unused" }, {}, loader = loader)
}
