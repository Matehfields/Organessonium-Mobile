package com.matehfields.organessonium.streaming

/** Plaintext offsets, independent of the upload chunk-size setting. */
class VideoChunkIndex(lengths: List<Long>) {
    val starts = LongArray(lengths.size + 1)
    val count get() = starts.size - 1
    val length get() = starts.last()
    init {
        require(lengths.isNotEmpty()) { "Empty video chunk index" }
        lengths.forEachIndexed { i, size ->
            require(size > 0 && starts[i] <= Long.MAX_VALUE - size) { "Invalid video chunk length" }
            starts[i + 1] = starts[i] + size
        }
    }
    fun locate(position: Long): Int {
        require(position >= 0 && position < length) { "Video offset out of bounds" }
        var low = 0
        var high = count
        while (low + 1 < high) {
            val middle = (low + high) ushr 1
            if (starts[middle] <= position) low = middle else high = middle
        }
        return low
    }
}
