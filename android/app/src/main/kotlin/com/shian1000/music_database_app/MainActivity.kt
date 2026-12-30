package com.shian1000.music_database_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import android.widget.Toast
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

// AudioServiceActivity (a FlutterActivity) lets the media notification/background service and
// the app share one Flutter engine.
class MainActivity : AudioServiceActivity() {
    private var engineConfigured = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        engineConfigured = true
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // The engine outlives this activity while music plays in the background, and the queue
        // still needs NewPipe for the next song then — so the bridge lives with the engine and
        // is never torn down with the activity.
        if (newPipe?.messenger !== messenger) {
            newPipe?.dispose()
            newPipe = NewPipeBridge(messenger)
        }
        if (links?.messenger !== messenger) {
            links = LinksBridge(messenger, applicationContext)
        }
        if (downloads?.messenger !== messenger) {
            downloads = DownloadBridge(messenger, applicationContext)
        }
        if (leveling?.messenger !== messenger) {
            leveling = VolumeLevelingBridge(messenger)
        }
        if (silence?.messenger !== messenger) {
            silence?.dispose()
            silence = SilenceWatchBridge(messenger, applicationContext)
        }
        if (NearbyMusicService.bridge?.messenger !== messenger) {
            NearbyMusicService.bridge = NearbyMusicBridge(messenger, applicationContext)
        }
        if (ScheduledMusic.bridge?.messenger !== messenger) {
            ScheduledMusic.bridge = ScheduledMusicBridge(messenger, applicationContext)
        }
        if (usb?.messenger !== messenger) {
            usb?.dispose()
            usb = UsbStorageBridge(messenger, applicationContext)
        }
        if (screen?.messenger !== messenger) {
            screen = ScreenBridge(messenger)
        }
        // Dart tells the activity it handles Back only when its routes change, so a new activity
        // on an engine that already runs Dart (the old one removed while music played) would be
        // left without the callback, and Back would close the app from any screen.
        if (backHandledBy === messenger) setFrameworkHandlesBack(true)
    }

    override fun setFrameworkHandlesBack(frameworkHandlesBack: Boolean) {
        super.setFrameworkHandlesBack(frameworkHandlesBack)
        // Restoring the activity after its process was killed calls this from FlutterActivity's
        // onCreate, before there's a delegate: flutterEngine would crash the app (seen when
        // scheduled music started it).
        if (!engineConfigured) return
        val messenger = flutterEngine?.dartExecutor?.binaryMessenger ?: return
        backHandledBy = if (frameworkHandlesBack) messenger else null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        shown = WeakReference(this)
        // The engine (and Dart's lyrics screen) may outlive the activity that got the flag.
        applyKeepScreenOn()
        if (intent?.action == ScheduledMusic.START_ACTION) ScheduledMusic.showOverLockScreen(this)
        // A new activity on an engine that already runs Dart (music kept it alive) gets the
        // link pushed; on a cold start Dart asks for it once it's ready.
        if (savedInstanceState == null) links?.receive(intent)
    }

    override fun onResume() {
        super.onResume()
        ScheduledMusic.visibleActivity = WeakReference(this)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == UsbStorageBridge.PICK_REQUEST) {
            usb?.picked(resultCode, data)
        } else {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ScheduledMusic.START_ACTION) ScheduledMusic.showOverLockScreen(this)
        links?.receive(intent)
    }

    private fun applyKeepScreenOn() {
        if (keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    /**
     * Keeps the screen from going off while Dart asks for it (the lyrics on the whole screen —
     * `lib/src/widgets/keep_screen_on.dart`), on the `music_database_app/screen` channel.
     */
    private class ScreenBridge(val messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
        init {
            MethodChannel(messenger, "music_database_app/screen").setMethodCallHandler(this)
        }

        override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "keepScreenOn" -> {
                    keepScreenOn = call.argument<Boolean>("on") == true
                    shown?.get()?.applyKeepScreenOn()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    companion object {
        private var newPipe: NewPipeBridge? = null
        private var screen: ScreenBridge? = null

        /** Whether Dart wants the screen kept on; outlives the activity, like the engine. */
        private var keepScreenOn = false
        private var shown: WeakReference<MainActivity>? = null
        private var links: LinksBridge? = null
        private var usb: UsbStorageBridge? = null

        /** The activity on the engine now, for what needs one (the system's folder picker). */
        fun current(): Activity? = shown?.get()

        /**
         * Hands a video or track link to the Dart already running ("Odtwarzaj w tle"); false
         * when there's none (the app isn't running), and [done] then never runs. [done] gets
         * whether Dart took the link and what to tell the user. [atOnce]: Dart answers before
         * the work and shows the note itself later (`showToast`).
         */
        fun sendLinkInBackground(
            url: String,
            play: String?,
            atOnce: Boolean,
            done: (handled: Boolean, message: String?) -> Unit,
        ): Boolean {
            val bridge = links ?: return false
            bridge.sendInBackground(url, play, atOnce, done)
            return true
        }
        private var downloads: DownloadBridge? = null
        private var leveling: VolumeLevelingBridge? = null
        private var silence: SilenceWatchBridge? = null

        /** The engine whose Dart last said it handles Back. */
        private var backHandledBy: BinaryMessenger? = null
    }
}

/**
 * YouTube and Spotify links coming in ("Udostępnij" to this app, or a link opened with it —
 * through [LinkChooserActivity]) and going out to the YouTube or Spotify app, plus the chooser's
 * settings and the links it saved for later ([LaterLinks]), on the `music_database_app/links`
 * channel (`lib/src/data/incoming_links.dart`, `lib/src/data/later_links.dart`).
 */
private class LinksBridge(val messenger: BinaryMessenger, private val context: Context) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/links")

    /**
     * Received before Dart was listening; handed over by `initialLink`. Each link goes as
     * `{url, play}` — `play` as [LinkChooserActivity.EXTRA_PLAY] says, `null` to play now.
     */
    private var pending: Map<String, String?>? = null

    init {
        channel.setMethodCallHandler(this)
    }

    fun receive(intent: Intent?) {
        val url = linkOf(intent) ?: return
        val link = mapOf(
            "url" to url,
            "play" to intent?.getStringExtra(LinkChooserActivity.EXTRA_PLAY),
        )
        pending = link
        channel.invokeMethod("link", link, object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (pending === link) pending = null
            }

            // Dart isn't listening yet: it takes the link from `pending` when it starts.
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {}
        })
    }

    /** See [MainActivity.sendLinkInBackground]. */
    fun sendInBackground(
        url: String,
        play: String?,
        atOnce: Boolean,
        done: (handled: Boolean, message: String?) -> Unit,
    ) {
        channel.invokeMethod(
            "backgroundLink",
            mapOf("url" to url, "play" to play, "atOnce" to atOnce),
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    // null: no screen to take it yet (Dart still starting).
                    val reply = result as? Map<*, *>
                    done(reply != null, reply?.get("message") as? String)
                }

                override fun error(code: String, message: String?, details: Any?) =
                    done(false, null)

                override fun notImplemented() = done(false, null)
            },
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialLink" -> {
                result.success(pending)
                pending = null
            }
            "openYouTube", "openSpotify" -> {
                val url = call.argument<String>("url")
                if (url == null) {
                    result.error("bad_args", "url missing", null)
                } else {
                    val service =
                        if (call.method == "openYouTube") LinkService.YOUTUBE else LinkService.SPOTIFY
                    result.success(
                        LinkTargets.openInApp(context, Uri.parse(url), LinkTargets.serviceApp(context, service)),
                    )
                }
            }
            "openLinkSettings" -> result.success(openLinkSettings())
            "linkChoices" -> result.success(
                LinkService.entries.associate { it.key to LinkTargets.choice(context, it).key },
            )
            // The apps picked for "Domyślna aplikacja YouTube / Spotify", "Domyślna
            // przeglądarka": `{package, label}`, the label null when it's no longer installed.
            "defaultLinkApps" -> result.success(
                DefaultApp.entries.mapNotNull { target ->
                    LinkTargets.pickedApp(context, target)?.let {
                        target.key to mapOf(
                            "package" to it,
                            "label" to LinkTargets.appLabel(context, it),
                        )
                    }
                }.toMap(),
            )
            "linkApps" -> {
                val target = DefaultApp.of(call.argument<String>("target"))
                if (target == null) {
                    result.error("bad_args", "unknown target", null)
                } else {
                    result.success(LinkTargets.appsFor(context, target))
                }
            }
            "setDefaultLinkApp" -> {
                val target = DefaultApp.of(call.argument<String>("target"))
                if (target == null) {
                    result.error("bad_args", "unknown target", null)
                } else {
                    LinkTargets.setPickedApp(context, target, call.argument<String>("package"))
                    result.success(null)
                }
            }
            "setLinkChoice" -> {
                val service = LinkService.entries
                    .firstOrNull { it.key == call.argument<String>("service") }
                if (service == null) {
                    result.error("bad_args", "unknown service", null)
                } else {
                    LinkTargets.setChoice(
                        context,
                        service,
                        LinkChoice.of(call.argument<String>("choice")),
                    )
                    result.success(null)
                }
            }
            "playInBackground" -> result.success(LinkTargets.playInBackground(context))
            "showToast" -> {
                Toast.makeText(context, call.arguments as String, Toast.LENGTH_LONG).show()
                result.success(null)
            }
            "setPlayInBackground" -> {
                LinkTargets.setPlayInBackground(context, call.arguments == true)
                result.success(null)
            }
            "showLinkNames" -> result.success(LinkTargets.showNames(context))
            "setShowLinkNames" -> {
                LinkTargets.setShowNames(context, call.arguments == true)
                result.success(null)
            }
            "setChooserLook" -> {
                LinkTargets.prefs(context).edit()
                    .putString(LinkTargets.LOOK_KEY, call.arguments as String?)
                    .apply()
                result.success(null)
            }
            // For "Zgłoś problem": which phone and Android a report comes from.
            "deviceInfo" -> result.success(
                mapOf(
                    "manufacturer" to android.os.Build.MANUFACTURER,
                    "model" to android.os.Build.MODEL,
                    "release" to android.os.Build.VERSION.RELEASE,
                    "sdk" to android.os.Build.VERSION.SDK_INT,
                ),
            )
            // Songs downloaded into the user's folder (or taken out of it): other music apps
            // see the change without waiting for Android's own scan.
            "scanMedia" -> {
                @Suppress("UNCHECKED_CAST")
                val paths = (call.arguments as List<String>).toTypedArray()
                MediaScannerConnection.scanFile(context, paths, null, null)
                result.success(null)
            }
            "laterLinks" -> result.success(LaterLinks.all(context))
            "replaceLaterLinks" -> {
                LaterLinks.replaceAll(context, call.arguments as String)
                result.success(null)
            }
            "addLaterPerson" -> result.success(
                LaterLinks.addPerson(context, call.argument<String>("name")!!),
            )
            "renameLaterPerson" -> {
                LaterLinks.renamePerson(
                    context,
                    call.argument<String>("id")!!,
                    call.argument<String>("name")!!,
                )
                result.success(null)
            }
            "removeLaterPerson" -> {
                LaterLinks.removePerson(context, call.argument<String>("id")!!)
                result.success(null)
            }
            "updateLaterLink" -> {
                LaterLinks.updateLink(
                    context,
                    call.argument<String>("id")!!,
                    call.argument<Map<String, Any?>>("fields")!!,
                )
                result.success(null)
            }
            "removeLaterLink" -> {
                LaterLinks.removeLink(context, call.argument<String>("id")!!)
                result.success(null)
            }
            "putLaterLink" -> {
                LaterLinks.putLink(context, call.argument<Map<String, Any?>>("link")!!)
                result.success(null)
            }
            "updateRecommendation" -> {
                LaterLinks.updateRecommendation(
                    context,
                    call.argument<String>("id")!!,
                    call.argument<Map<String, Any?>>("fields")!!,
                )
                result.success(null)
            }
            "addRecommendations" -> {
                LaterLinks.addRecommendations(context, call.argument<String>("items")!!)
                result.success(null)
            }
            "removeRecommendations" -> {
                LaterLinks.removeRecommendations(context, call.argument<List<String>>("ids")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** The system's "Open by default" screen for this app (Android 12+), else its app info. */
    private fun openLinkSettings(): Boolean {
        val uri = Uri.parse("package:${context.packageName}")
        val intents = listOfNotNull(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                Intent(Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS, uri)
            } else {
                null
            },
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri),
        )
        for (intent in intents) {
            try {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (e: ActivityNotFoundException) {
                // Some vendors leave the newer screen out.
            }
        }
        return false
    }

    companion object {
        /** The shared text or the opened address; nothing for a launch from the app list. */
        fun linkOf(intent: Intent?): String? {
            if (intent == null) return null
            // Reopening the app from Recents redelivers the intent it was first started with.
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
            return when (intent.action) {
                Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
                Intent.ACTION_VIEW -> intent.dataString
                else -> null
            }
        }
    }
}
