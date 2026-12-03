package com.shian1000.music_database_app

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * "Muzyka w pobliżu" (Ja): a foreground service (type microphone) that every few minutes records
 * [SAMPLE_SECONDS] from the microphone and turns them into a Shazam signature
 * ([ShazamSignature]). The recording never leaves the phone; Dart
 * (`lib/src/playback/nearby_music.dart`) gets only the signature, asks Shazam and saves the song.
 * Android 14+ lets a microphone service start only while the app is on screen, so it's started
 * from the screen's switch and not brought back after the app was killed.
 */
class NearbyMusicService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP_ACTION) {
            bridge?.stopped()
            stopSelf()
            return START_NOT_STICKY
        }
        val notification = notification(this, intent?.getStringExtra(EXTRA_TEXT) ?: "")
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification)
            }
        } catch (e: Exception) {
            // No microphone permission, or Android 14+ with the app not on screen.
            Log.w(TAG, "Not started: $e")
            bridge?.stopped()
            stopSelf()
            return START_NOT_STICKY
        }
        if (listener == null) {
            listener = Listener().also { it.start() }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        listener?.finish()
        listener = null
        super.onDestroy()
    }

    /** Records a sample, then waits out the rest of [intervalMs], until [finish]. */
    private class Listener : Thread("NearbyMusic") {
        private val finishing = CountDownLatch(1)
        @Volatile private var finished = false
        @Volatile private var recorder: AudioRecord? = null

        override fun run() {
            while (!finished) {
                val started = System.currentTimeMillis()
                try {
                    val samples = record()
                    if (samples != null && !finished) {
                        bridge?.sample(ShazamSignature.of(samples), samples.size, started)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Sample failed: $e")
                    bridge?.failed(e.toString())
                }
                // In steps, so a changed interval counts at once.
                while (!finished) {
                    val left = started + intervalMs - System.currentTimeMillis()
                    if (left <= 0) break
                    finishing.await(minOf(left, 1000L), TimeUnit.MILLISECONDS)
                }
            }
        }

        fun finish() {
            finished = true
            try {
                recorder?.stop()
            } catch (e: IllegalStateException) {
                // Released meanwhile.
            }
            finishing.countDown()
        }

        /** [SAMPLE_SECONDS] at 16 kHz; `null` when stopped meanwhile. */
        @SuppressLint("MissingPermission") // The service doesn't start without it.
        private fun record(): ShortArray? {
            val rate = ShazamSignature.SAMPLE_RATE
            val minBuffer = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            // Voice recognition: no automatic gain or noise suppression (Android's CDD), which
            // would bend the music's spectrum.
            val audio = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuffer, rate),
            )
            if (audio.state != AudioRecord.STATE_INITIALIZED) {
                audio.release()
                throw IllegalStateException("microphone not available")
            }
            val samples = ShortArray(rate * SAMPLE_SECONDS)
            try {
                recorder = audio
                audio.startRecording()
                var read = 0
                while (read < samples.size && !finished) {
                    val n = audio.read(samples, read, samples.size - read)
                    if (n < 0) throw IllegalStateException("microphone read failed: $n")
                    if (n == 0) break
                    read += n
                }
                return if (finished || read < samples.size) null else samples
            } finally {
                recorder = null
                try {
                    audio.stop()
                } catch (e: IllegalStateException) {
                    // Never started.
                }
                audio.release()
            }
        }
    }

    companion object {
        const val SAMPLE_SECONDS = 12
        private const val TAG = "NearbyMusic"
        private const val CHANNEL = "nearby_music"
        private const val ID = 4202
        private const val EXTRA_TEXT = "text"
        private const val STOP_ACTION = "com.shian1000.music_database_app.NEARBY_MUSIC_STOP"

        var bridge: NearbyMusicBridge? = null

        @Volatile var intervalMs = 3 * 60 * 1000L
        private var listener: Listener? = null
        val running get() = listener != null

        private fun notification(appContext: Context, text: String): Notification {
            val context = AppLanguage.wrap(appContext)
            val manager = context.getSystemService(NotificationManager::class.java)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL,
                        context.getString(R.string.nearby_music),
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                )
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val stop = PendingIntent.getService(
                context,
                0,
                Intent(context, NearbyMusicService::class.java).setAction(STOP_ACTION),
                PendingIntent.FLAG_IMMUTABLE,
            )
            return builder
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle(context.getString(R.string.nearby_music))
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .addAction(
                    Notification.Action.Builder(
                        null,
                        context.getString(R.string.nearby_music_stop),
                        stop,
                    ).build(),
                )
                .apply {
                    if (open != null) {
                        setContentIntent(
                            PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE),
                        )
                    }
                }
                .build()
        }

        /** Whether it runs now; false when Android refused (Android 12+ from the background). */
        fun start(context: Context, intervalMs: Long, text: String): Boolean {
            this.intervalMs = intervalMs
            if (running) {
                update(context, text)
                return true
            }
            val intent = Intent(context, NearbyMusicService::class.java).putExtra(EXTRA_TEXT, text)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (e: Exception) {
                Log.w(TAG, "Not started: $e")
                false
            }
        }

        fun update(context: Context, text: String) {
            if (!running) return
            context.getSystemService(NotificationManager::class.java)
                .notify(ID, notification(context, text))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, NearbyMusicService::class.java))
        }
    }
}

/**
 * `music_database_app/nearby_music`: Dart's `ChannelNearbyMusicPlatform`. Signatures made while
 * Dart doesn't answer wait in [pending] until it asks for them.
 */
class NearbyMusicBridge(val messenger: BinaryMessenger, private val context: Context) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/nearby_music")
    private val main = Handler(Looper.getMainLooper())
    private val pending = ArrayList<Map<String, Any>>()

    init {
        channel.setMethodCallHandler(this)
    }

    fun sample(signature: ByteArray, sampleCount: Int, at: Long) {
        val sample = mapOf(
            "signature" to signature,
            "samples" to sampleCount,
            "at" to at,
        )
        main.post {
            channel.invokeMethod("sample", sample, object : MethodChannel.Result {
                override fun success(result: Any?) {}

                override fun error(code: String, message: String?, details: Any?) {
                    keep(sample)
                }

                override fun notImplemented() {
                    keep(sample)
                }
            })
        }
    }

    private fun keep(sample: Map<String, Any>) {
        pending.add(sample)
        // Only the latest few: a song heard an hour ago is still worth saving, a hundred aren't.
        while (pending.size > 20) pending.removeAt(0)
    }

    fun failed(error: String) {
        main.post { channel.invokeMethod("failed", error) }
    }

    fun stopped() {
        main.post { channel.invokeMethod("stopped", null) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> result.success(
                NearbyMusicService.start(
                    context,
                    (call.argument<Number>("intervalMs") ?: 180000).toLong(),
                    call.argument<String>("text") ?: "",
                ),
            )
            "update" -> {
                NearbyMusicService.update(context, call.arguments as String)
                result.success(null)
            }
            "stop" -> {
                NearbyMusicService.stop(context)
                result.success(null)
            }
            "isRunning" -> result.success(NearbyMusicService.running)
            "takePending" -> {
                result.success(ArrayList(pending))
                pending.clear()
            }
            else -> result.notImplemented()
        }
    }
}
