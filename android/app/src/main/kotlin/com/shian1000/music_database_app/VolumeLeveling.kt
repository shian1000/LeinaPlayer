package com.shian1000.music_database_app

import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * "Wyrównywanie głośności": Android's DynamicsProcessing on each player's audio session, as one
 * steady gain for the whole song (worked out in Dart, `recordings.dart`; 0 dB for a song not
 * measured yet). No compressor: it squashed songs with a wide dynamic range, which the user
 * heard as the music ducking (2026-11-03). The limiter is only a safety net — the gain is
 * already held back so the song's peak stays under it. On the `music_database_app/volume_leveling` channel
 * (`lib/src/playback/volume_leveling.dart`).
 *
 * "Korektor" lives in the same effect, as its pre-EQ: a DynamicsProcessing's config is fixed when
 * it's made, and two effects on one session could fight, so it is always made with the 10 bands
 * (flat while the equaliser is off) and lives while leveling or the equaliser is on. The
 * equaliser's preamp comes added to the leveling gain from Dart.
 */
class VolumeLevelingBridge(val messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    init {
        MethodChannel(messenger, "music_database_app/volume_leveling").setMethodCallHandler(this)
    }

    /** By audio session id; kept with the engine, so they go on while the app is in the background. */
    private val effects = mutableMapOf<Int, AudioEffect>()

    /** The equaliser's gains last set on each session, so a new leveling gain doesn't reset them. */
    private val bandsSet = mutableMapOf<Int, List<Float>>()

    /** One file at a time, at background priority, so music and the screen go first. */
    private val measuring = Executors.newSingleThreadExecutor { task ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            task.run()
        }, "LoudnessMeter")
    }
    private val main = Handler(Looper.getMainLooper())

    /** The full player's panel: a file's sample rate and channels, from its header only. */
    private val reading = Executors.newSingleThreadExecutor()

    private fun audioFormat(path: String): Map<String, Int>? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val format = (0 until extractor.trackCount)
                .map { extractor.getTrackFormat(it) }
                .firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: return null
            return mapOf(
                "sampleRate" to format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                "channels" to format.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
            )
        } finally {
            extractor.release()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(supported())
            "apply" -> {
                val session = call.argument<Int>("session")!!
                val gainDb = call.argument<Double>("gainDb")!!.toFloat()
                val bands = call.argument<List<Double>>("bands")
                    ?.map { it.toFloat() }
                    ?.takeIf { it.size == BAND_CUTOFFS.size }
                    ?: FLAT
                if (!supported()) {
                    result.error("unsupported", "DynamicsProcessing not available", null)
                    return
                }
                try {
                    apply(session, gainDb, bands)
                    result.success(null)
                } catch (e: Exception) {
                    release(session)
                    result.error("failed", e.toString(), null)
                }
            }
            "measure" -> {
                val path = call.argument<String>("path")!!
                val loudness = call.argument<Boolean>("loudness") ?: true
                val spectrum = call.argument<Boolean>("spectrum") ?: false
                measuring.execute {
                    try {
                        val r = RecordingAnalysis.analyse(path, loudness, spectrum)
                        val answer = mapOf(
                            "lufs" to r.loudness?.lufs,
                            "peakDb" to r.loudness?.peakDb,
                            "durationMs" to r.durationMs,
                            "spectrum" to r.spectrum,
                            "spectrumFps" to SpectrumAnalyser.FPS,
                            "spectrumBands" to SpectrumAnalyser.BANDS,
                        )
                        main.post { result.success(answer) }
                    } catch (e: Exception) {
                        main.post { result.error("failed", e.toString(), null) }
                    }
                }
            }
            "audioFormat" -> {
                val path = call.argument<String>("path")!!
                // Its own thread: behind a measurement it would wait for seconds.
                reading.execute {
                    try {
                        val answer = audioFormat(path)
                        main.post { result.success(answer) }
                    } catch (e: Exception) {
                        main.post { result.error("failed", e.toString(), null) }
                    }
                }
            }
            "release" -> {
                release(call.argument<Int>("session")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun supported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            AudioEffect.queryEffects().orEmpty().any {
                it.type == AudioEffect.EFFECT_TYPE_DYNAMICS_PROCESSING
            }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun apply(session: Int, gainDb: Float, bands: List<Float>) {
        val effect = effects[session] as DynamicsProcessing? ?: DynamicsProcessing(
            0,
            session,
            DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                CHANNELS,
                true, BAND_CUTOFFS.size,
                false, 0,
                false, 0,
                true,
            ).build(),
        ).also {
            it.setLimiterAllChannelsTo(
                DynamicsProcessing.Limiter(true, true, 0, 1f, 60f, 10f, -1f, 0f),
            )
            effects[session] = it
        }
        if (bandsSet[session] != bands) {
            val eq = DynamicsProcessing.Eq(true, true, BAND_CUTOFFS.size)
            for ((i, cutoff) in BAND_CUTOFFS.withIndex()) {
                eq.setBand(i, DynamicsProcessing.EqBand(true, cutoff, bands[i]))
            }
            effect.setPreEqAllChannelsTo(eq)
            bandsSet[session] = bands
        }
        effect.setInputGainAllChannelsTo(gainDb)
        effect.enabled = true
    }

    private fun release(session: Int) {
        bandsSet.remove(session)
        effects.remove(session)?.release()
    }

    private companion object {
        const val CHANNELS = 2

        /**
         * Each band's upper edge, Hz: DynamicsProcessing's bands are ranges, not peaks, so these
         * lie halfway (geometrically) between the centres the screen shows — 60, 170, 310, 600 Hz,
         * 1, 3, 6, 12, 14, 16 kHz (`equalizer.dart`) — and the last one reaches the top.
         */
        val BAND_CUTOFFS = floatArrayOf(
            101f, 230f, 431f, 775f, 1732f, 4243f, 8485f, 12961f, 14967f, 20000f,
        )
        val FLAT = List(BAND_CUTOFFS.size) { 0f }
    }
}
