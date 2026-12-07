package com.matehfields.organessonium.streaming

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import java.io.IOException
import kotlin.math.min

class OrganessoniumDataSource(private val session: NativeVideoStreamSession) : BaseDataSource(true) {
    private var uri: Uri? = null
    private var position = 0L
    private var remaining = 0L
    private var opened = false
    override fun open(spec: DataSpec): Long {
        transferInitializing(spec)
        if (spec.position < 0 || spec.position > session.index.length) throw IOException("Video offset out of bounds")
        position = spec.position
        remaining = if (spec.length == C.LENGTH_UNSET.toLong()) session.index.length - position
            else min(spec.length, session.index.length - position)
        uri = spec.uri
        opened = true
        transferStarted(spec)
        return remaining
    }
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        val number = session.index.locate(position)
        val chunk = session.readChunk(number)
        val within = (position - session.index.starts[number]).toInt()
        val count = min(min(length.toLong(), remaining), (chunk.size - within).toLong()).toInt()
        System.arraycopy(chunk, within, buffer, offset, count)
        position += count
        remaining -= count
        bytesTransferred(count)
        return count
    }
    override fun getUri(): Uri? = uri
    override fun close() {
        uri = null
        if (opened) { opened = false; transferEnded() }
    }
    class Factory(private val session: NativeVideoStreamSession) : DataSource.Factory {
        override fun createDataSource(): DataSource = OrganessoniumDataSource(session)
    }
}
