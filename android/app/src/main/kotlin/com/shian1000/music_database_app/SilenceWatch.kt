package com.shian1000.music_database_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * "Pauzuj po ściszeniu do zera": tells Dart (`lib/src/playback/silence_watch.dart`) when the
 * phone's music volume reaches zero, on the `music_database_app/silence` channel. Lives with the
 * engine, so it works with the app in the background too.
 */
class SilenceWatchBridge(val messenger: BinaryMessenger, private val context: Context) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/silence")
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    /** Only the change to silence counts: music started again at zero is left to play. */
    private var silent = false
    private var watching = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val now = isSilent()
            if (now && !silent) channel.invokeMethod("silenced", null)
            silent = now
        }
    }

    init {
        channel.setMethodCallHandler(this)
    }

    /** Read from the system, not the broadcast: a muted stream reports zero here as well. */
    private fun isSilent() = audio.getStreamVolume(AudioManager.STREAM_MUSIC) == 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "watch" -> {
                if (call.arguments as Boolean) start() else stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start() {
        if (watching) return
        silent = isSilent()
        // Not in the SDK's constants, but sent by every Android version the app runs on.
        val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION").apply {
            addAction("android.media.STREAM_MUTE_CHANGED_ACTION")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        watching = true
    }

    private fun stop() {
        if (!watching) return
        context.unregisterReceiver(receiver)
        watching = false
    }

    fun dispose() {
        stop()
        channel.setMethodCallHandler(null)
    }
}
