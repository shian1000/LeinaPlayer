package com.shian1000.music_database_app

import java.io.ByteArrayOutputStream
import java.util.zip.CRC32
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.sin

/**
 * "Muzyka w pobliżu": the Shazam signature of a recording — a port of SongRec's
 * `fingerprinting/algorithm.rs` and `signature_format.rs` (github.com/marin-m/SongRec, GPLv3 like
 * this app). Shazam only accepts what its own app computes, so the numbers below (the ring
 * buffers' 46 / 49 FFTs back, the neighbour offsets, 1477.3 + 6144) are SongRec's, kept as they
 * are; the signature goes to Shazam from Dart (`lib/src/data/song_recognition.dart`).
 *
 * Pure Kotlin, no Android classes, so it can be run on a computer against a known song.
 */
object ShazamSignature {
    const val SAMPLE_RATE = 16000

    private class Peak(val pass: Int, val magnitude: Int, val bin: Int)

    private val hanning = FloatArray(2048) { i ->
        // numpy's hanning(2050) without its leading and trailing zeros, as SongRec's table.
        (0.5 - 0.5 * cos(2 * PI * (i + 1) / 2049)).toFloat()
    }

    /** The binary signature of [samples], 16 kHz mono; best 12 s long. */
    fun of(samples: ShortArray): ByteArray {
        val generator = Generator()
        var offset = 0
        while (offset + 128 <= samples.size) {
            generator.feed(samples, offset)
            offset += 128
        }
        return encode(samples.size, generator.bands)
    }

    private class Generator {
        val bands = Array(4) { ArrayList<Peak>() }

        private val ring = ShortArray(2048)
        private var ringIndex = 0
        private val reordered = FloatArray(2048)
        private val ffts = Array(256) { FloatArray(1025) }
        private var fftIndex = 0
        private val spread = Array(256) { FloatArray(1025) }
        private var spreadIndex = 0
        private var spreadDone = 0
        private val re = DoubleArray(2048)
        private val im = DoubleArray(2048)

        fun feed(samples: ShortArray, offset: Int) {
            fft(samples, offset)
            spreadPeaks()
            spreadDone++
            if (spreadDone >= 46) recognizePeaks()
        }

        private fun fft(samples: ShortArray, offset: Int) {
            System.arraycopy(samples, offset, ring, ringIndex, 128)
            ringIndex = (ringIndex + 128) and 2047
            for (i in 0 until 2048) {
                reordered[i] = ring[(i + ringIndex) and 2047] * hanning[i]
            }
            for (i in 0 until 2048) {
                re[i] = reordered[i].toDouble()
                im[i] = 0.0
            }
            transform(re, im)
            val out = ffts[fftIndex]
            for (i in 0..1024) {
                val power = ((re[i] * re[i] + im[i] * im[i]) / (1 shl 17)).toFloat()
                out[i] = max(power, 0.0000000001f)
            }
            fftIndex = (fftIndex + 1) and 255
        }

        private fun spreadPeaks() {
            val current = spread[spreadIndex]
            System.arraycopy(ffts[(fftIndex - 1) and 255], 0, current, 0, 1025)
            for (i in 0..1022) {
                current[i] = max(max(current[i], current[i + 1]), current[i + 2])
            }
            for (i in 0..1024) {
                for (back in intArrayOf(1, 3, 6)) {
                    val former = spread[(spreadIndex - back) and 255]
                    former[i] = max(former[i], current[i])
                }
            }
            spreadIndex = (spreadIndex + 1) and 255
        }

        private fun recognizePeaks() {
            val fft46 = ffts[(fftIndex - 46) and 255]
            val fft49 = spread[(spreadIndex - 49) and 255]
            for (bin in 10..1014) {
                val value = fft46[bin]
                if (value < 1f / 64 || value < fft49[bin - 1]) continue
                var neighbours = 0f
                for (o in FREQUENCY_NEIGHBOURS) neighbours = max(neighbours, fft49[bin + o])
                if (value <= neighbours) continue
                var around = neighbours
                for (o in TIME_NEIGHBOURS) {
                    around = max(around, spread[(spreadIndex + o) and 255][bin - 1])
                }
                if (value <= around) continue

                val magnitude = magnitudeOf(value)
                val before = magnitudeOf(fft46[bin - 1])
                val after = magnitudeOf(fft46[bin + 1])
                val variation1 = magnitude * 2 - before - after
                val variation2 = (after - before) * 32 / variation1
                // Rust's `as u16` of an i32: the low 16 bits.
                val correctedBin = (bin * 64 + variation2.toInt()) and 0xffff
                val hz = correctedBin * (16000f / 2 / 1024 / 64)
                val band = when (hz.toInt()) {
                    in 250..519 -> 0
                    in 520..1449 -> 1
                    in 1450..3499 -> 2
                    in 3500..5500 -> 3
                    else -> continue
                }
                // Rust's `as u16` of an f32 saturates.
                bands[band].add(
                    Peak(spreadDone - 46, magnitude.toInt().coerceIn(0, 0xffff), correctedBin),
                )
            }
        }

        private fun magnitudeOf(value: Float) = max(ln(value), 1f / 64) * 1477.3f + 6144f
    }

    private val FREQUENCY_NEIGHBOURS = intArrayOf(-10, -7, -4, -3, 1, 2, 5, 8)
    private val TIME_NEIGHBOURS =
        intArrayOf(-53, -45, 165, 172, 179, 186, 193, 200, 214, 221, 228, 235, 242, 249)

    /** In-place radix-2 FFT of 2048 points. */
    private fun transform(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                var t = re[i]; re[i] = re[j]; re[j] = t
                t = im[i]; im[i] = im[j]; im[j] = t
            }
        }
        var length = 2
        while (length <= n) {
            val angle = -2 * PI / length
            val stepRe = cos(angle)
            val stepIm = sin(angle)
            var start = 0
            while (start < n) {
                var wRe = 1.0
                var wIm = 0.0
                for (k in 0 until length / 2) {
                    val a = start + k
                    val b = a + length / 2
                    val tRe = re[b] * wRe - im[b] * wIm
                    val tIm = re[b] * wIm + im[b] * wRe
                    re[b] = re[a] - tRe
                    im[b] = im[a] - tIm
                    re[a] += tRe
                    im[a] += tIm
                    val next = wRe * stepRe - wIm * stepIm
                    wIm = wRe * stepIm + wIm * stepRe
                    wRe = next
                }
                start += length
            }
            length = length shl 1
        }
    }

    private fun encode(sampleCount: Int, bands: Array<ArrayList<Peak>>): ByteArray {
        val out = LittleEndian()
        out.u32(0xcafe2580)
        out.u32(0) // CRC-32, written below
        out.u32(0) // size minus the header, written below
        out.u32(0x94119c00)
        repeat(3) { out.u32(0) }
        out.u32(3L shl 27) // 16000 Hz
        repeat(2) { out.u32(0) }
        out.u32(sampleCount + (SAMPLE_RATE * 0.24f).toLong())
        out.u32((15L shl 19) + 0x40000)
        out.u32(0x40000000)
        out.u32(0) // size minus the header again, written below
        for ((band, peaks) in bands.withIndex()) {
            if (peaks.isEmpty()) continue
            val data = LittleEndian()
            var pass = 0
            for (peak in peaks) {
                if (peak.pass - pass >= 255) {
                    data.u8(0xff)
                    data.u32(peak.pass.toLong())
                    pass = peak.pass
                }
                data.u8(peak.pass - pass)
                data.u16(peak.magnitude)
                data.u16(peak.bin)
                pass = peak.pass
            }
            val bytes = data.bytes()
            out.u32(0x60030040L + band)
            out.u32(bytes.size.toLong())
            out.raw(bytes)
            repeat((4 - bytes.size % 4) % 4) { out.u8(0) }
        }
        val result = out.bytes()
        putU32(result, 8, result.size - 48L)
        putU32(result, 52, result.size - 48L)
        val crc = CRC32()
        crc.update(result, 8, result.size - 8)
        putU32(result, 4, crc.value)
        return result
    }

    private fun putU32(bytes: ByteArray, at: Int, value: Long) {
        for (i in 0 until 4) bytes[at + i] = (value shr (8 * i)).toByte()
    }

    private class LittleEndian {
        private val stream = ByteArrayOutputStream()

        fun u8(value: Int) = stream.write(value and 0xff)

        fun u16(value: Int) {
            u8(value)
            u8(value shr 8)
        }

        fun u32(value: Long) {
            for (i in 0 until 4) u8((value shr (8 * i)).toInt())
        }

        fun u32(value: Int) = u32(value.toLong())

        fun raw(bytes: ByteArray) = stream.write(bytes)

        fun bytes(): ByteArray = stream.toByteArray()
    }
}
