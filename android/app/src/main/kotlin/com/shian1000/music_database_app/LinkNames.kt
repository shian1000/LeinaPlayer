package com.shian1000.music_database_app

import android.net.Uri
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/** A link's own title and who it's by (a channel, artists, a playlist's owner), if known. */
data class LinkName(val title: String, val by: String?)

/**
 * What a YouTube or Spotify link is, for the "Otwórz w…" sheet, which runs without Flutter:
 * YouTube's oEmbed (Dart's `oEmbedTitle`) and Spotify's embed page (Dart's
 * `spotify_playlist.dart`; its oEmbed names no artist). Only the id from the link is sent, not
 * the link with its sharing parameters.
 */
object LinkNames {
    /** Blocks; `null` for a link with no name to show (a channel, a short link) or no answer. */
    fun of(uri: Uri, service: LinkService): LinkName? = try {
        when (service) {
            LinkService.YOUTUBE -> youTube(uri)
            LinkService.SPOTIFY -> spotify(uri)
        }
    } catch (e: Exception) {
        Log.w("LinkNames", "Reading a link's name failed: $e")
        null
    }

    private fun youTube(uri: Uri): LinkName? {
        val segments = uri.pathSegments.filter { it.isNotEmpty() }
        val video = when {
            uri.host == "youtu.be" -> segments.firstOrNull()
            segments.firstOrNull() == "watch" -> uri.getQueryParameter("v")
            segments.firstOrNull() in setOf("shorts", "live", "embed") -> segments.getOrNull(1)
            else -> null
        }
        val list = uri.getQueryParameter("list").takeIf { segments.firstOrNull() == "playlist" }
        val page = when {
            video != null -> "https://www.youtube.com/watch?v=${Uri.encode(video)}"
            list != null -> "https://www.youtube.com/playlist?list=${Uri.encode(list)}"
            else -> return null
        }
        val json = JSONObject(
            read("https://www.youtube.com/oembed?format=json&url=${Uri.encode(page)}") ?: return null,
        )
        return name(json.optString("title"), json.optString("author_name").removeSuffix(" - Topic"))
    }

    private fun spotify(uri: Uri): LinkName? {
        val (kind, id) = SPOTIFY_PATH.find(uri.path ?: "")?.destructured ?: return null
        val html = read("https://open.spotify.com/embed/$kind/$id") ?: return null
        val data = NEXT_DATA.find(html)?.groupValues?.get(1) ?: return null
        val entity = JSONObject(data).getJSONObject("props").getJSONObject("pageProps")
            .getJSONObject("state").getJSONObject("data").getJSONObject("entity")
        val artists = entity.optJSONArray("artists")
        val by = if (artists != null && artists.length() > 0) {
            (0 until artists.length()).joinToString(", ") {
                artists.getJSONObject(it).optString("name")
            }
        } else {
            entity.optString("subtitle")
        }
        return name(entity.optString("name").ifEmpty { entity.optString("title") }, by)
    }

    private fun name(title: String, by: String): LinkName? =
        if (title.isBlank()) null else LinkName(title.trim(), by.trim().ifEmpty { null })

    /** `null` when the service has nothing there (a private or removed video). */
    private fun read(url: String): String? {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            if (connection.responseCode != 200) return null
            return connection.inputStream.bufferedReader().use { it.readText() }
        } finally {
            connection.disconnect()
        }
    }

    private const val TIMEOUT_MS = 8_000
    private val SPOTIFY_PATH = Regex("/(track|album|playlist)/([A-Za-z0-9]{22})")
    private val NEXT_DATA = Regex(
        "<script id=\"__NEXT_DATA__\" type=\"application/json\">(.*?)</script>",
        RegexOption.DOT_MATCHES_ALL,
    )
}
