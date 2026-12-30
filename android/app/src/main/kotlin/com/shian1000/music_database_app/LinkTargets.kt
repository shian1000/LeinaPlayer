package com.shian1000.music_database_app

import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream

/** The services whose links this app takes over, and what a tapped link of each does. */
enum class LinkService(
    val key: String,
    val appPackage: String,
    /** A link of the service, to ask Android which apps open such links. */
    val sampleUrl: String,
) {
    YOUTUBE(
        "youtube", "com.google.android.youtube",
        "https://www.youtube.com/watch?v=jNQXAC9IVRw",
    ),
    SPOTIFY(
        "spotify", "com.spotify.music",
        "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC",
    );

    companion object {
        fun of(uri: Uri): LinkService? {
            val host = uri.host?.lowercase() ?: return null
            return when {
                host == "youtu.be" || host == "youtube.com" || host.endsWith(".youtube.com") ->
                    YOUTUBE
                host == "open.spotify.com" || host == "spotify.link" ||
                    host == "spotify.app.link" -> SPOTIFY
                else -> null
            }
        }
    }
}

/**
 * What a tapped link of a service does: ask (the chooser), or always the same — [APP] and
 * [BROWSER] are the apps picked in Ustawienia › Otwieranie linków ([DefaultApp]).
 */
enum class LinkChoice(val key: String) {
    ASK("ask"), LEINA("leina"), APP("app"), BROWSER("browser");

    companion object {
        fun of(key: String?): LinkChoice = entries.firstOrNull { it.key == key } ?: ASK
    }
}

/**
 * Ustawienia › Otwieranie linków › "Domyślna aplikacja YouTube / Spotify", "Domyślna
 * przeglądarka": the app that stands for each, picked from those that open [sampleUrl]; none
 * picked (or uninstalled since) is the service's own app / the phone's default browser.
 */
enum class DefaultApp(val key: String, val sampleUrl: String) {
    YOUTUBE("youtube", LinkService.YOUTUBE.sampleUrl),
    SPOTIFY("spotify", LinkService.SPOTIFY.sampleUrl),
    BROWSER("browser", "https://example.com");

    companion object {
        fun of(key: String?): DefaultApp? = entries.firstOrNull { it.key == key }

        fun of(service: LinkService): DefaultApp =
            if (service == LinkService.YOUTUBE) YOUTUBE else SPOTIFY
    }
}

/**
 * Opening links outside this app, which may be the phone's choice for YouTube and Spotify
 * links now — so always a named package, never the system's choice (it would open this app
 * again).
 */
object LinkTargets {
    private const val PREFS = "link_chooser"

    /** The chooser's colours, from the Flutter theme (`setChooserLook`). */
    const val LOOK_KEY = "look"

    fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun choice(context: Context, service: LinkService): LinkChoice {
        val prefs = prefs(context)
        // "Inna aplikacja…" (until 2026-12): its app becomes the service's default app.
        if (prefs.getString("choice_${service.key}", null) == "other") {
            val edit = prefs.edit().putString("choice_${service.key}", LinkChoice.APP.key)
                .remove("other_${service.key}")
            val other = prefs.getString("other_${service.key}", null)
            val target = DefaultApp.of(service)
            if (other != null && pickedApp(context, target) == null) {
                edit.putString("default_${target.key}", other)
            }
            edit.apply()
            return LinkChoice.APP
        }
        return LinkChoice.of(prefs.getString("choice_${service.key}", null))
    }

    fun setChoice(context: Context, service: LinkService, choice: LinkChoice) {
        prefs(context).edit().putString("choice_${service.key}", choice.key).apply()
    }

    /**
     * Ustawienia › Otwieranie linków › "Odtwarzaj w tle": a video or track opened in Leina
     * Player is played or queued by the app already running, without bringing it up. On unless
     * switched off (user's choice).
     */
    fun playInBackground(context: Context): Boolean =
        prefs(context).getBoolean(BACKGROUND_KEY, true)

    fun setPlayInBackground(context: Context, on: Boolean) {
        prefs(context).edit().putBoolean(BACKGROUND_KEY, on).apply()
    }

    private const val BACKGROUND_KEY = "play_in_background"

    /**
     * Ustawienia › Otwieranie linków › "Pokazuj nazwę z linku": the sheet asks the service what
     * the link is ([LinkNames]). On unless switched off.
     */
    fun showNames(context: Context): Boolean = prefs(context).getBoolean(NAMES_KEY, true)

    fun setShowNames(context: Context, on: Boolean) {
        prefs(context).edit().putBoolean(NAMES_KEY, on).apply()
    }

    private const val NAMES_KEY = "show_names"

    /**
     * Whether audio_service's service runs in the foreground (music playing or paused): then the
     * app is neither frozen nor barred from playing while hidden, and the chooser needn't wait.
     * Android still lists an app's own services.
     */
    fun musicServiceInForeground(context: Context): Boolean = try {
        @Suppress("DEPRECATION")
        context.getSystemService(ActivityManager::class.java)
            .getRunningServices(Int.MAX_VALUE)
            .any { it.foreground && it.service.className == AUDIO_SERVICE }
    } catch (e: Exception) {
        false
    }

    private const val AUDIO_SERVICE = "com.ryanheise.audioservice.AudioService"

    /** The app picked for [target], or null for the automatic one. */
    fun pickedApp(context: Context, target: DefaultApp): String? =
        prefs(context).getString("default_${target.key}", null)

    /** [packageName] null: back to the automatic one. */
    fun setPickedApp(context: Context, target: DefaultApp, packageName: String?) {
        prefs(context).edit().apply {
            if (packageName == null) remove("default_${target.key}")
            else putString("default_${target.key}", packageName)
        }.apply()
    }

    /** Where [service]'s own app opens a link: the picked app if still installed, else the service's. */
    fun serviceApp(context: Context, service: LinkService): String =
        pickedApp(context, DefaultApp.of(service))?.takeIf { isInstalled(context, it) }
            ?: service.appPackage

    /** The app's name, or null when it's not installed (any more). */
    fun appLabel(context: Context, packageName: String): String? = try {
        val pm = context.packageManager
        pm.getApplicationInfo(packageName, 0).loadLabel(pm).toString()
    } catch (e: PackageManager.NameNotFoundException) {
        null
    }

    /**
     * Every app but this one that opens [target]'s links (for a service: its app, browsers,
     * other players), as `{package, label, icon}` — the icon a PNG — sorted by name.
     */
    fun appsFor(context: Context, target: DefaultApp): List<Map<String, Any?>> {
        val pm = context.packageManager
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse(target.sampleUrl))
            .addCategory(Intent.CATEGORY_BROWSABLE)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PackageManager.MATCH_ALL
        } else {
            0
        }
        return pm.queryIntentActivities(probe, flags)
            .map { it.activityInfo.applicationInfo }
            .filter { it.packageName != context.packageName }
            .distinctBy { it.packageName }
            .map { info ->
                mapOf(
                    "package" to info.packageName,
                    "label" to info.loadLabel(pm).toString(),
                    "icon" to iconPng(context, info.loadIcon(pm)),
                )
            }
            .sortedBy { (it["label"] as String).lowercase() }
    }

    private fun iconPng(context: Context, icon: android.graphics.drawable.Drawable): ByteArray? =
        try {
            val size = (48 * context.resources.displayMetrics.density).toInt()
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            icon.setBounds(0, 0, size, size)
            icon.draw(Canvas(bitmap))
            ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                out.toByteArray()
            }
        } catch (e: Exception) {
            null
        }

    fun isInstalled(context: Context, packageName: String): Boolean = try {
        context.packageManager.getApplicationInfo(packageName, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** [uri] in the app [packageName], else (not installed) a browser. */
    fun openInApp(context: Context, uri: Uri, packageName: String): Boolean {
        try {
            context.startActivity(view(uri).setPackage(packageName))
            return true
        } catch (e: ActivityNotFoundException) {
            // Not installed: a browser instead.
        }
        return openInBrowser(context, uri)
    }

    fun openInBrowser(context: Context, uri: Uri): Boolean {
        val browser = browserPackage(context) ?: return false
        return try {
            context.startActivity(view(uri).setPackage(browser))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    /** The picked browser if still installed, else the phone's default, else any but this app. */
    fun browserPackage(context: Context): String? {
        pickedApp(context, DefaultApp.BROWSER)?.takeIf { isInstalled(context, it) }
            ?.let { return it }
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com"))
        val pm = context.packageManager
        val preferred = pm.resolveActivity(probe, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName
        // "android" is the chooser, shown when no browser is the default.
        if (preferred != null && preferred != "android" && preferred != context.packageName) {
            return preferred
        }
        return pm.queryIntentActivities(probe, 0)
            .map { it.activityInfo.packageName }
            .firstOrNull { it != context.packageName }
    }

    private fun view(uri: Uri) =
        Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}
