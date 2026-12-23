package com.shian1000.music_database_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * "Pobieranie utworów": a foreground service (type dataSync) that only shows a notification while
 * the Dart side (`lib/src/playback/downloads.dart`) downloads songs. Its being there is the
 * point — a process with a foreground service isn't frozen by Android 12+'s cached-app freezer
 * nor first to be killed, so the downloads go on with the screen off. The work itself stays in
 * Dart. "Kopiuj na USB" (`usb_copy.dart`) shows it too, with its own text.
 */
class DownloadService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = notification(
            this,
            intent?.getIntExtra(EXTRA_DONE, 0) ?: 0,
            intent?.getIntExtra(EXTRA_TOTAL, 0) ?: 0,
            intent?.getStringExtra(EXTRA_TITLE) ?: "",
            intent?.getBooleanExtra(EXTRA_TO_USB, false) ?: false,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, notification)
        }
        running = true
        // Killed meanwhile, it isn't restarted: Dart resumes the queue when the app comes back.
        return START_NOT_STICKY
    }

    // Android 15 limits dataSync services to 6 hours a day; past that the system asks to stop.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "downloads"
        private const val ID = 4201
        private const val EXTRA_DONE = "done"
        private const val EXTRA_TOTAL = "total"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TO_USB = "toUsb"

        /** Started: progress then only updates its notification — starting it again from the
         *  background may be refused on Android 12+. */
        @Volatile private var running = false

        private fun notification(
            appContext: Context,
            done: Int,
            total: Int,
            title: String,
            toUsb: Boolean,
        ): Notification {
            val context = AppLanguage.wrap(appContext)
            val manager = context.getSystemService(NotificationManager::class.java)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // Created again each time: that renames it after a language change.
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL,
                        context.getString(R.string.downloads_channel),
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                )
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
            return builder
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(
                    context.getString(
                        if (toUsb) R.string.usb_copy_progress else R.string.downloads_progress,
                        done + 1,
                        total,
                    ),
                )
                .setContentText(title)
                .setProgress(total, done, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .apply {
                    if (open != null) {
                        setContentIntent(
                            PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE),
                        )
                    }
                }
                .build()
        }

        fun show(context: Context, done: Int, total: Int, title: String, toUsb: Boolean) {
            if (running) {
                context.getSystemService(NotificationManager::class.java)
                    .notify(ID, notification(context, done, total, title, toUsb))
                return
            }
            val intent = Intent(context, DownloadService::class.java)
                .putExtra(EXTRA_DONE, done)
                .putExtra(EXTRA_TOTAL, total)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TO_USB, toUsb)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                // Android 12+ refuses to start one from the background (e.g. the queue resumed
                // while the app wasn't visible): the downloads go on without it.
                Log.w("DownloadService", "Not started: $e")
            }
        }

        fun hide(context: Context) {
            context.stopService(Intent(context, DownloadService::class.java))
        }
    }
}

/** `music_database_app/downloads`: Dart's `DownloadNotification`. */
class DownloadBridge(val messenger: BinaryMessenger, private val context: Context) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/downloads")

    init {
        channel.setMethodCallHandler(this)
    }

    /** One song at a time, at background priority, so music and the screen go first. */
    private val converting = Executors.newSingleThreadExecutor { task ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            task.run()
        }, "Mp3Encoder")
    }
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "show" -> {
                DownloadService.show(
                    context,
                    call.argument<Int>("done") ?: 0,
                    call.argument<Int>("total") ?: 0,
                    call.argument<String>("title") ?: "",
                    call.argument<Boolean>("toUsb") ?: false,
                )
                result.success(null)
            }
            "hide" -> {
                DownloadService.hide(context)
                result.success(null)
            }
            "toMp3" -> {
                val from = call.argument<String>("from")!!
                val to = call.argument<String>("to")!!
                val kbps = call.argument<Int>("kbps")!!
                val tags = Mp3Encoder.Tags(
                    call.argument<String>("title"),
                    call.argument<String>("artist"),
                    call.argument<String>("album"),
                    call.argument<String>("year"),
                    call.argument<String>("genre"),
                    call.argument<ByteArray>("cover"),
                )
                converting.execute {
                    try {
                        Mp3Encoder.convert(from, to, kbps, tags) { percent ->
                            main.post {
                                channel.invokeMethod(
                                    "mp3Progress",
                                    mapOf("to" to to, "percent" to percent),
                                )
                            }
                        }
                        main.post { result.success(null) }
                    } catch (e: Exception) {
                        main.post { result.error("failed", e.toString(), null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }
}
