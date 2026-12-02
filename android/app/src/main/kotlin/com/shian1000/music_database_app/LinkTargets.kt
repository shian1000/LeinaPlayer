package com.shian1000.music_database_app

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
    /** "Zapamiętaj wybór dla linków z YouTube": one whole sentence per service (Polish cases). */
    val rememberText: Int,
    /** A link of the service, to ask Android which apps open such links. */
    val sampleUrl: String,
) {
    YOUTUBE(
        "youtube", "com.google.android.youtube", R.string.link_remember_youtube,
        "https://www.youtube.com/watch?v=jNQXAC9IVRw",
    ),
    SPOTIFY(
        "spotify", "com.spotify.music", R.string.link_remember_spotify,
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
 * What a tapped link of a service does: ask (the chooser), or always the same — [OTHER] is an
 * app the user picked in Ustawienia › Otwieranie linków ([LinkTargets.otherApp]).
 */
enum class LinkChoice(val key: String) {
    ASK("ask"), LEINA("leina"), APP("app"), BROWSER("browser"), OTHER("other");

    companion object {
        fun of(key: String?): LinkChoice = entries.firstOrNull { it.key == key } ?: ASK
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

    fun choice(context: Context, service: LinkService): LinkChoice =
        LinkChoice.of(prefs(context).getString("choice_${service.key}", null))

    fun setChoice(context: Context, service: LinkService, choice: LinkChoice) {
        prefs(context).edit().putString("choice_${service.key}", choice.key).apply()
    }

    /** The app picked for [LinkChoice.OTHER], or null. */
    fun otherApp(context: Context, service: LinkService): String? =
        prefs(context).getString("other_${service.key}", null)

    fun setOtherApp(context: Context, service: LinkService, packageName: String) {
        prefs(context).edit().putString("other_${service.key}", packageName).apply()
    }

    /** Where [LinkChoice.OTHER] opens a link: the picked app, else the service's own. */
    fun otherAppOrService(context: Context, service: LinkService): String =
        otherApp(context, service) ?: service.appPackage

    /** The app's name, or null when it's not installed (any more). */
    fun appLabel(context: Context, packageName: String): String? = try {
        val pm = context.packageManager
        pm.getApplicationInfo(packageName, 0).loadLabel(pm).toString()
    } catch (e: PackageManager.NameNotFoundException) {
        null
    }

    /**
     * Every app but this one that opens [service]'s links (the service's app, browsers, other
     * players), as `{package, label, icon}` — the icon a PNG — sorted by name.
     */
    fun appsFor(context: Context, service: LinkService): List<Map<String, Any?>> {
        val pm = context.packageManager
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse(service.sampleUrl))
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

    /** The phone's default browser, else any browser but this app. */
    fun browserPackage(context: Context): String? {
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
