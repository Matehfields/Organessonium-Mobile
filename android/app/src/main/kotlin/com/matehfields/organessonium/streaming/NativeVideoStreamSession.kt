package com.matehfields.organessonium.streaming

import java.io.Closeable
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.LinkedHashMap
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.min
import kotlin.math.ceil

data class VideoChunk(val name: String, var url: String, val attachmentBytes: Long, val plaintextBytes: Long,
                      val sha256: String? = null)

/** Owns one player's RAM and requests. No files, disk cache, sockets or REST token. */
class NativeVideoStreamSession(
    private val chunks: List<VideoChunk>,
    private val key: ByteArray?, private val salt: ByteArray?, private val role: Int,
    prefetch: Int,
    private val refreshUrl: (Int) -> String,
    private val event: (Map<String, Any>) -> Unit,
    private val heapBytes: Long = Runtime.getRuntime().maxMemory(),
    private val loader: ((Int, AtomicBoolean) -> ByteArray)? = null,
    private val openConnection: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val waitMillis: (Long) -> Unit = Thread::sleep,
) : Closeable {
    val index = VideoChunkIndex(chunks.map { it.plaintextBytes })
    private val budget = min(96L * 1024 * 1024, heapBytes / 6)
    private val chunkLimit = min(64L * 1024 * 1024,
        maxOf(20L * 1024 * 1024 + 70, heapBytes / 8))
    private val requestedPrefetch = prefetch.coerceIn(0, 6)
    private var effectivePrefetch = requestedPrefetch
    private val lock = Any()
    private val cache = LinkedHashMap<Int, ByteArray>()
    private data class Request(val cancelled: AtomicBoolean, val value: CompletableFuture<ByteArray>,
                               var worker: Future<*>? = null, var demanded: Boolean = false,
                               var connection: HttpURLConnection? = null, var readers: Int = 0)
    private val requests = mutableMapOf<Int, Request>()
    // Demand has a reserved worker. Speculation can never hold up a seek.
    private val demandExecutor = Executors.newSingleThreadExecutor()
    private val prefetchExecutor = Executors.newSingleThreadExecutor()
    @Volatile private var closed = false
    private var playing = false
    private var prepared = false
    private var current = 0
    private var networkRequests = 0
    private val cdnRetryAt = ConcurrentHashMap<String, Long>()

    init {
        require(chunks.all { it.attachmentBytes > 0 && it.attachmentBytes <= chunkLimit &&
            it.plaintextBytes <= chunkLimit && it.plaintextBytes + (if (key == null) 0 else 70) == it.attachmentBytes }) {
            "Video chunk exceeds the mobile memory limit or has an invalid size"
        }
        require(key == null || (key.size == 32 && salt?.size == 16))
        require(chunks.all { it.sha256 == null || Regex("^[0-9a-f]{64}$").matches(it.sha256) }) {
            "Invalid video checksum"
        }
    }

    fun readChunk(number: Int): ByteArray {
        val request: Request
        synchronized(lock) {
            checkOpen()
            current = number
            pruneLocked()
            cache[number]?.let { schedulePrefetchLocked(); return it }
            val existing = requests[number]
            // Promote queued speculation by cancelling it and issuing demand.
            if (existing != null && !existing.demanded && existing.connection == null) {
                cancelLocked(number, existing)
            }
            request = requests[number] ?: startLocked(number, true)
            request.demanded = true
            request.readers++
        }
        try {
            val bytes = request.value.get()
            synchronized(lock) { checkOpen(); schedulePrefetchLocked() }
            return bytes
        } catch (error: ExecutionException) {
            throw (error.cause as? IOException ?: IOException("Video chunk unavailable", error.cause))
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            throw IOException("Video loading interrupted", error)
        } catch (error: java.util.concurrent.CancellationException) {
            throw IOException("Video loading cancelled", error)
        } finally {
            synchronized(lock) {
                request.readers--
                // ExoPlayer interrupts its old loader on seek. Do not leave its
                // abandoned demand occupying the worker needed by the new offset.
                if (request.readers == 0 && !request.value.isDone) cancelLocked(number, request)
            }
        }
    }

    private fun startLocked(number: Int, demand: Boolean): Request {
        val request = Request(AtomicBoolean(false), CompletableFuture(), demanded = demand)
        requests[number] = request
        val executor = if (demand) demandExecutor else prefetchExecutor
        request.worker = executor.submit {
            var counted = false
            try {
                synchronized(lock) { checkOpen(); networkRequests++; counted = true; networkEventLocked() }
                val bytes = loader?.invoke(number, request.cancelled) ?: download(number, request)
                try {
                    VideoChunkCrypto.verifyChecksum(bytes, chunks[number].sha256)
                } catch (error: InvalidVideoChunk) {
                    bytes.fill(0)
                    throw error
                }
                synchronized(lock) {
                    if (closed || request.cancelled.get()) throw IOException("Video loading cancelled")
                    cache[number] = bytes
                    pruneLocked()
                }
                request.value.complete(bytes)
            } catch (error: Throwable) {
                request.value.completeExceptionally(error)
            } finally {
                synchronized(lock) {
                    if (requests[number] === request) requests.remove(number)
                    if (counted) networkRequests = (networkRequests - 1).coerceAtLeast(0)
                    networkEventLocked()
                    // Failed speculation is retried only if the player demands it.
                }
            }
        }
        return request
    }

    private fun download(number: Int, request: Request): ByteArray {
        val chunk = chunks[number]
        var last: IOException? = null
        for (attempt in 0 until 4) {
            if (closed || request.cancelled.get()) throw IOException("Video loading cancelled")
            var connection: HttpURLConnection? = null
            var body: ByteArray? = null
            var retryDelay = 250L shl attempt
            try {
                val url = URL(chunk.url)
                require(url.protocol == "https" && (url.port == -1 || url.port == 443) &&
                    url.userInfo == null && (url.host == "cdn.discordapp.com" ||
                    url.host == "media.discordapp.net" || url.host == "cdn.discord.com")) {
                    "Invalid video attachment host"
                }
                while (true) {
                    val remaining = (cdnRetryAt[url.host] ?: 0) - nowMillis()
                    if (remaining <= 0) break
                    if (remaining > 30_000) throw VideoRetryDeferred()
                    waitMillis(remaining)
                    if (request.cancelled.get() || closed) throw IOException("Video loading cancelled")
                }
                connection = openConnection(url)
                connection.connectTimeout = 15_000
                connection.readTimeout = 20_000
                connection.useCaches = false
                connection.instanceFollowRedirects = false
                synchronized(lock) { checkOpen(); request.connection = connection }
                val status = connection.responseCode
                if (status == 403 || status == 404) {
                    if (attempt == 3) throw IOException("Video attachment unavailable")
                    connection.disconnect()
                    chunk.url = refreshUrl(number)
                    continue
                }
                if (status != 200) {
                    if (status == 429) {
                        val now = nowMillis()
                        val deadline = retryAt(connection.getHeaderField("Retry-After"), now)
                        cdnRetryAt.merge(url.host, deadline) { a, b -> maxOf(a, b) }
                        // The next attempt observes the CDN deadline after the socket is closed.
                        retryDelay = 0
                    }
                    throw IOException("Video attachment HTTP $status")
                }
                val advertised = connection.getHeaderField("Content-Length")?.toLongOrNull()
                if (advertised != null && advertised != chunk.attachmentBytes) throw InvalidVideoChunk("Video attachment size changed")
                body = ByteArray(chunk.attachmentBytes.toInt())
                connection.inputStream.use { input ->
                    var offset = 0
                    var lastEvent = 0L
                    while (offset < body.size) {
                        if (closed || request.cancelled.get()) throw IOException("Video loading cancelled")
                        val read = input.read(body, offset, min(128 * 1024, body.size - offset))
                        if (read < 0) throw IOException("Truncated video attachment")
                        offset += read
                        val now = System.nanoTime()
                        if (request.demanded && now - lastEvent > 250_000_000) {
                            event(mapOf("event" to "openingProgress", "progress" to offset.toDouble() / body.size))
                            lastEvent = now
                        }
                    }
                    if (input.read() != -1) throw InvalidVideoChunk("Oversized video attachment")
                }
                if (key == null) return body
                val fileKey = synchronized(lock) { checkOpen(); key.copyOf() }
                try {
                    return VideoChunkCrypto.decrypt(body, fileKey, salt!!, role, number, chunks.size, chunk.plaintextBytes)
                } finally {
                    fileKey.fill(0)
                    body.fill(0)
                }
            } catch (error: InvalidVideoChunk) {
                throw error
            } catch (error: VideoRetryDeferred) {
                throw error
            } catch (error: Exception) {
                body?.fill(0)
                last = error as? IOException ?: IOException("Video attachment unavailable", error)
                if (closed || request.cancelled.get()) throw last
            } finally {
                connection?.disconnect()
                synchronized(lock) { request.connection = null }
            }
            if (attempt < 3 && retryDelay > 0) waitMillis(retryDelay)
        }
        throw last ?: IOException("Video attachment unavailable")
    }

    private fun retryAt(header: String?, now: Long): Long {
        if (header != null) {
            val seconds = header.trim().toDoubleOrNull()
            if (seconds != null && seconds.isFinite() && seconds >= 0) {
                return now + ceil(seconds * 1000).toLong().coerceIn(250, Long.MAX_VALUE - now)
            }
            try {
                return maxOf(now + 250, ZonedDateTime.parse(header, DateTimeFormatter.RFC_1123_DATE_TIME)
                    .toInstant().toEpochMilli())
            } catch (_: DateTimeParseException) {
                // An invalid header falls back to the CDN retry interval.
            }
        }
        return now + 1000
    }

    private class VideoRetryDeferred : IOException("Video attachment is temporarily rate limited")

    fun setPlaying(value: Boolean) = synchronized(lock) {
        if (closed) return@synchronized
        playing = value
        if (value) prepared = true
        if (!value) cancelSpeculationLocked() else schedulePrefetchLocked()
        pruneLocked()
    }
    fun seek() = synchronized(lock) {
        if (!closed) cancelSpeculationLocked()
    }
    fun trimMemory() = synchronized(lock) {
        if (closed) return@synchronized
        effectivePrefetch = 0
        cancelSpeculationLocked()
        cache.keys.filter { it != current }.forEach { cache.remove(it) }
    }
    private fun schedulePrefetchLocked() {
        if (!playing || closed || effectivePrefetch == 0) return
        val available = budget - chunks[current].plaintextBytes -
            (if (current > 0) chunks[current - 1].plaintextBytes else 0)
        var reserved = 0L
        for (n in current + 1 .. min(chunks.lastIndex, current + effectivePrefetch)) {
            reserved += chunks[n].plaintextBytes
            if (reserved > available) break
            if (!cache.containsKey(n) && !requests.containsKey(n)) startLocked(n, false)
        }
    }
    private fun pruneLocked() {
        val keep = mutableSetOf(current)
        if (current > 0) keep.add(current - 1)
        if (!prepared) keep.add(0) // Preserve the header during old MP4 tail-moov probing.
        if (playing) for (n in current + 1 .. min(chunks.lastIndex, current + effectivePrefetch)) keep.add(n)
        cache.keys.filter { it !in keep }.forEach { cache.remove(it) }
        while (cache.values.sumOf { it.size.toLong() } > budget && cache.size > 1) {
            val remove = cache.keys.filter { it != current && !(it == 0 && !prepared) }
                .maxByOrNull { kotlin.math.abs(it - current) } ?: break
            cache.remove(remove)
        }
        requests.toMap().forEach { (n, r) -> if (!r.demanded && n !in keep) cancelLocked(n, r) }
    }
    private fun cancelSpeculationLocked() {
        requests.toMap().forEach { (n, r) -> if (!r.demanded) cancelLocked(n, r) }
    }
    private fun cancelLocked(number: Int, request: Request) {
        request.cancelled.set(true)
        request.connection?.disconnect()
        request.worker?.cancel(true)
        request.value.cancel(true)
        if (requests[number] === request) requests.remove(number)
    }
    private fun checkOpen() { if (closed) throw IOException("Video session is closed") }
    private fun networkEventLocked() { event(mapOf("event" to "network", "busy" to (!closed && networkRequests > 0))) }
    fun stats(): Map<String, Any> = synchronized(lock) {
        mapOf("cachedChunks" to cache.size, "cachedBytes" to cache.values.sumOf { it.size.toLong() },
            "budgetBytes" to budget, "requests" to requests.size, "length" to index.length)
    }
    override fun close() = synchronized(lock) {
        if (closed) return@synchronized
        closed = true
        requests.toMap().forEach { (n, r) -> cancelLocked(n, r) }
        cache.clear()
        key?.fill(0)
        salt?.fill(0)
        demandExecutor.shutdownNow()
        prefetchExecutor.shutdownNow()
        networkEventLocked()
    }
}
