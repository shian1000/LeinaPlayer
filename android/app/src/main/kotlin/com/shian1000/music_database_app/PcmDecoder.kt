package com.shian1000.music_database_app

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.nio.ByteOrder

/** What [PcmDecoder] hands a file's samples to: interleaved floats, always whole frames. */
interface PcmSink {
    fun add(samples: FloatArray, count: Int)
}

/**
 * Decodes a whole file with the phone's own MediaCodec, so it reads whatever the player plays
 * (mp3, m4a, webm/opus, flac) — one pass shared by the loudness measurement and the spectrum
 * analyser's bars (`RecordingAnalysis`).
 */
object PcmDecoder {
    /** Decodes [path]; [sink] is made once the sample rate and channel count are known. */
    fun <S : PcmSink> decode(path: String, sink: (rate: Int, channels: Int) -> S): S {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)
                    ?.startsWith("audio/") == true
            } ?: throw IllegalArgumentException("no audio track")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            try {
                codec.configure(format, null, null, 0)
                codec.start()
                return run(extractor, codec, format, sink)
            } finally {
                codec.release()
            }
        } finally {
            extractor.release()
        }
    }

    private fun <S : PcmSink> run(
        extractor: MediaExtractor,
        codec: MediaCodec,
        input: MediaFormat,
        makeSink: (Int, Int) -> S,
    ): S {
        var sink: S? = null
        var float = false
        // Read in bulk, not a call per sample.
        var shorts = ShortArray(0)
        var floats = FloatArray(0)
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var waitUs = 0L
        while (true) {
            // Feed every free input buffer and take every ready output without waiting; only
            // when no output is ready, wait for the decoder.
            while (!inputDone) {
                val index = codec.dequeueInputBuffer(0)
                if (index < 0) break
                val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                if (size < 0) {
                    codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    inputDone = true
                } else {
                    codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                    extractor.advance()
                }
            }
            val out = codec.dequeueOutputBuffer(info, waitUs)
            waitUs = if (out == MediaCodec.INFO_TRY_AGAIN_LATER) TIMEOUT_US else 0L
            when {
                out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    val f = codec.outputFormat
                    float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                        f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    if (sink == null) {
                        sink = makeSink(
                            f.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                            f.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                        )
                    }
                }
                out >= 0 -> {
                    val s = sink ?: makeSink(
                        input.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                        input.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                    ).also { sink = it }
                    val buffer = codec.getOutputBuffer(out)!!
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    val ordered = buffer.order(ByteOrder.nativeOrder())
                    val count = if (float) info.size / 4 else info.size / 2
                    if (floats.size < count) floats = FloatArray(count)
                    if (float) {
                        ordered.asFloatBuffer().get(floats, 0, count)
                    } else {
                        if (shorts.size < count) shorts = ShortArray(count)
                        ordered.asShortBuffer().get(shorts, 0, count)
                        for (i in 0 until count) floats[i] = shorts[i] / 32768f
                    }
                    s.add(floats, count)
                    codec.releaseOutputBuffer(out, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        }
        return sink ?: throw IllegalStateException("no audio decoded")
    }

    private const val TIMEOUT_US = 10_000L
}
