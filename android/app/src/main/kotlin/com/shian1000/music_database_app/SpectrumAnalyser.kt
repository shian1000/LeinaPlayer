package com.shian1000.music_database_app

import java.io.ByteArrayOutputStream
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * The spectrum analyser's bars of a whole file (`lib/src/data/spectra.dart`): [FPS] frames a
 * second, each [BANDS] bytes — a band's level from 0 (−[RANGE_DB] dB or less) to 255 (0 dB, a
 * full-scale sine). Frame k is a Hann-windowed FFT of the mono mix centred on k / [FPS] s.
 * Worked out from the file rather than with Android's Visualizer, which needs the microphone
 * permission (the user's choice).
 */
class SpectrumAnalyser(private val rate: Int, private val channels: Int) : PcmSink {
    companion object {
        const val FPS = 20
        const val BANDS = 16
        private const val LOWEST_HZ = 40.0
        private const val HIGHEST_HZ = 16_000.0
        private const val RANGE_DB = 60.0
    }

    /** About a 16th of a second: 2048 samples at 44.1 and 48 kHz, 4096 at 96 kHz. */
    private val size = Integer.highestOneBit(maxOf(rate / 16, 256))
    private val window = DoubleArray(size) { 0.5 - 0.5 * cos(2 * PI * it / size) }

    /** The last [size] mono samples, a ring starting at [at]. */
    private val ring = DoubleArray(size)
    private var at = 0
    private var frames = 0L
    private var nextFrame = 0L
    private val out = ByteArrayOutputStream()

    private val re = DoubleArray(size)
    private val im = DoubleArray(size)
    private val cosTable = DoubleArray(size / 2) { cos(2 * PI * it / size) }
    private val sinTable = DoubleArray(size / 2) { sin(2 * PI * it / size) }
    private val reversed = IntArray(size).also { r ->
        val bits = Integer.numberOfTrailingZeros(size)
        for (i in 0 until size) r[i] = Integer.reverse(i) ushr (32 - bits)
    }

    /** Each band's FFT bins, [from, to); every band gets at least one, the lowest ones may share. */
    private val bins: List<IntRange> = run {
        val binHz = rate.toDouble() / size
        val top = minOf(HIGHEST_HZ, rate / 2.0)
        (0 until BANDS).map { b ->
            val lo = LOWEST_HZ * (top / LOWEST_HZ).pow(b.toDouble() / BANDS)
            val hi = LOWEST_HZ * (top / LOWEST_HZ).pow((b + 1).toDouble() / BANDS)
            val from = (lo / binHz).roundToInt().coerceIn(1, size / 2 - 1)
            val to = maxOf(from + 1, (hi / binHz).roundToInt()).coerceAtMost(size / 2)
            from until to
        }
    }

    /** A full-scale sine's power in its bin with the Hann window: (size / 4)². */
    private val fullScale = (size / 4.0).pow(2)
    private val levels = ByteArray(BANDS)

    override fun add(samples: FloatArray, count: Int) {
        var i = 0
        while (i < count) {
            var mono = 0.0
            for (c in 0 until channels) mono += samples[i + c]
            ring[at] = mono / channels
            at = (at + 1) % size
            frames++
            i += channels
            // The window ends half a window after the frame's moment, so it is centred on it.
            if (frames == nextFrame * rate / FPS + size / 2) {
                frame()
                nextFrame++
            }
        }
    }

    private fun frame() {
        for (n in 0 until size) {
            val j = reversed[n]
            re[j] = ring[(at + n) % size] * window[n]
            im[j] = 0.0
        }
        var half = 1
        while (half < size) {
            val step = size / (half * 2)
            var start = 0
            while (start < size) {
                for (k in 0 until half) {
                    val wr = cosTable[k * step]
                    val wi = -sinTable[k * step]
                    val a = start + k
                    val b = a + half
                    val tr = re[b] * wr - im[b] * wi
                    val ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                }
                start += half * 2
            }
            half *= 2
        }
        for (b in 0 until BANDS) {
            // Power summed over the band: pink noise, as music roughly is, shows level bars.
            var power = 0.0
            for (k in bins[b]) power += re[k] * re[k] + im[k] * im[k]
            val db = if (power > 0) 10 * log10(power / fullScale) else -RANGE_DB
            val level = ((db + RANGE_DB) / RANGE_DB * 255).roundToInt().coerceIn(0, 255)
            levels[b] = level.toByte()
        }
        out.write(levels)
    }

    fun result(): ByteArray = out.toByteArray()
}

/** One decoding of a file for what Dart asked: its loudness, its spectrum, or both. */
object RecordingAnalysis {
    class Result(val loudness: LoudnessMeter.Result?, val spectrum: ByteArray?, val durationMs: Long)

    fun analyse(path: String, loudness: Boolean, spectrum: Boolean): Result {
        var meter: PcmSink? = null
        var analyser: SpectrumAnalyser? = null
        var frames = 0L
        var rate = 1
        PcmDecoder.decode(path) { r, channels ->
            rate = r
            if (loudness) meter = LoudnessMeter.meter(r, channels)
            if (spectrum) analyser = SpectrumAnalyser(r, channels)
            object : PcmSink {
                override fun add(samples: FloatArray, count: Int) {
                    meter?.add(samples, count)
                    analyser?.add(samples, count)
                    frames += count / channels
                }
            }
        }
        return Result(
            meter?.let { LoudnessMeter.resultOf(it) },
            analyser?.result(),
            frames * 1000 / rate,
        )
    }
}
