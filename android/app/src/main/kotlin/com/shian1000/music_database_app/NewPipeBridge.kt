package com.shian1000.music_database_app

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.channel.ChannelInfo
import org.schabi.newpipe.extractor.channel.ChannelInfoItem
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabInfo
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabs
import org.schabi.newpipe.extractor.Page
import org.schabi.newpipe.extractor.playlist.PlaylistInfo
import org.schabi.newpipe.extractor.playlist.PlaylistInfoItem
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.search.SearchInfo
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeChannelLinkHandlerFactory
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubePlaylistLinkHandlerFactory
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeSearchQueryHandlerFactory
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeStreamLinkHandlerFactory
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem

/**
 * Exposes NewPipeExtractor to Dart on the `music_database_app/newpipe` channel
 * (`lib/src/data/youtube_audio.dart`). Extraction does network I/O, so it runs off the main thread.
 */
class NewPipeBridge(val messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/newpipe")
    private val executor = Executors.newSingleThreadExecutor()
    private val mainThread = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler(this)
        initOnce()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "audioStreams" -> {
                val videoId = call.argument<String>("videoId")
                if (videoId == null) {
                    result.error("bad_args", "videoId missing", null)
                    return
                }
                runInBackground(result) { audioStreams(videoId) }
            }
            "video" -> {
                val videoId = call.argument<String>("videoId")
                if (videoId == null) {
                    result.error("bad_args", "videoId missing", null)
                    return
                }
                runInBackground(result) { video(videoId) }
            }
            "search" -> {
                val query = call.argument<String>("query")
                if (query == null) {
                    result.error("bad_args", "query missing", null)
                    return
                }
                runInBackground(result) { search(query) }
            }
            "searchPlaylists" -> {
                val query = call.argument<String>("query")
                if (query == null) {
                    result.error("bad_args", "query missing", null)
                    return
                }
                runInBackground(result) { searchPlaylists(query) }
            }
            "searchChannels" -> {
                val query = call.argument<String>("query")
                if (query == null) {
                    result.error("bad_args", "query missing", null)
                    return
                }
                runInBackground(result) { searchChannels(query) }
            }
            "searchMusicSongs" -> {
                val query = call.argument<String>("query")
                if (query == null) {
                    result.error("bad_args", "query missing", null)
                    return
                }
                runInBackground(result) { searchMusicSongs(query) }
            }
            "channel" -> {
                val channelId = call.argument<String>("channelId")
                if (channelId == null) {
                    result.error("bad_args", "channelId missing", null)
                    return
                }
                val tabs = call.argument<List<String>>("tabs") ?: listOf(ChannelTabs.VIDEOS)
                val maxVideos = call.argument<Int>("maxVideos") ?: MAX_CHANNEL_VIDEOS
                runInBackground(result) { channel(channelId, tabs, maxVideos) }
            }
            "playlist" -> {
                val playlistId = call.argument<String>("playlistId")
                if (playlistId == null) {
                    result.error("bad_args", "playlistId missing", null)
                    return
                }
                val language = call.argument<String>("language")
                val request = call.argument<Int>("request")
                runInBackground(result) {
                    playlist(playlistId, language) { read, total ->
                        if (request != null) {
                            mainThread.post {
                                channel.invokeMethod(
                                    "playlistProgress",
                                    mapOf("request" to request, "read" to read, "total" to total),
                                )
                            }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun runInBackground(result: MethodChannel.Result, work: () -> Any?) {
        executor.execute {
            try {
                val value = work()
                mainThread.post { result.success(value) }
            } catch (e: Exception) {
                mainThread.post {
                    result.error(e.javaClass.simpleName, e.message ?: "$e", null)
                }
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    private fun audioStreams(videoId: String): List<Map<String, Any?>> {
        val info = StreamInfo.getInfo(
            ServiceList.YouTube,
            "https://www.youtube.com/watch?v=$videoId",
        )
        return info.audioStreams.map {
            mapOf(
                "url" to it.content,
                "itag" to it.itag,
                "format" to it.format?.name,
                "mimeType" to it.format?.mimeType,
                "bitrate" to it.averageBitrate,
                "delivery" to it.deliveryMethod.name,
                "trackType" to it.audioTrackType?.name,
            )
        }
    }

    /** Title, channel and length of one video (a link opened with the app). */
    private fun video(videoId: String): Map<String, Any?> {
        val info = StreamInfo.getInfo(
            ServiceList.YouTube,
            "https://www.youtube.com/watch?v=$videoId",
        )
        return mapOf(
            "id" to videoId,
            "title" to info.name,
            "channel" to info.uploaderName,
            "duration" to info.duration,
            "views" to info.viewCount,
        )
    }

    /** Videos only (not channels/playlists), first results page (~20). */
    private fun search(query: String): List<Map<String, Any?>> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.VIDEOS),
            "",
        )
        val links = YoutubeStreamLinkHandlerFactory.getInstance()
        return SearchInfo.getInfo(youtube, handler).relatedItems
            .filterIsInstance<StreamInfoItem>()
            .map {
                mapOf(
                    "id" to links.getId(it.url),
                    "title" to it.name,
                    "channel" to it.uploaderName,
                    // -1 when unknown, e.g. live streams.
                    "duration" to it.duration,
                    "views" to it.viewCount,
                )
            }
    }

    /** Playlists only, first results page. */
    private fun searchPlaylists(query: String): List<Map<String, Any?>> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.PLAYLISTS),
            "",
        )
        val links = YoutubePlaylistLinkHandlerFactory.getInstance()
        return SearchInfo.getInfo(youtube, handler).relatedItems
            .filterIsInstance<PlaylistInfoItem>()
            .map {
                mapOf(
                    "id" to links.getId(it.url),
                    "name" to it.name,
                    "owner" to it.uploaderName,
                    // -1 when unknown.
                    "count" to it.streamCount,
                    "thumbnail" to it.thumbnails.maxByOrNull { t -> t.width }?.url,
                )
            }
    }

    /** Channels only, first results page: the artist page looks for the artist's own channel. */
    private fun searchChannels(query: String): List<Map<String, Any?>> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.CHANNELS),
            "",
        )
        return SearchInfo.getInfo(youtube, handler).relatedItems
            .filterIsInstance<ChannelInfoItem>()
            .map {
                mapOf(
                    "id" to channelIdOf(it.url),
                    "name" to it.name,
                    // -1 when unknown.
                    "subscribers" to it.subscriberCount,
                    "videos" to it.streamCount,
                    "verified" to it.isVerified,
                )
            }
    }

    /**
     * YouTube Music's "songs" filter, first results page: the uploader is the song's artist (a
     * "Topic" channel's name without the suffix), the title the song's own.
     */
    private fun searchMusicSongs(query: String): List<Map<String, Any?>> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.MUSIC_SONGS),
            "",
        )
        val links = YoutubeStreamLinkHandlerFactory.getInstance()
        return SearchInfo.getInfo(youtube, handler).relatedItems
            .filterIsInstance<StreamInfoItem>()
            .map {
                mapOf(
                    "id" to links.getId(it.url),
                    "title" to it.name,
                    "channel" to it.uploaderName,
                    "duration" to it.duration,
                    "views" to it.viewCount,
                )
            }
    }

    /**
     * A channel's name and the tabs asked for ([ChannelTabs] names): its videos (up to
     * [maxVideos], following pages), and its releases (albums) and playlists as playlists. A
     * tab the channel doesn't have is left out; one that fails too, unless every one asked for
     * failed.
     */
    private fun channel(channelId: String, tabs: List<String>, maxVideos: Int): Map<String, Any?> {
        val youtube = ServiceList.YouTube
        val url = when {
            channelId.startsWith("UC") -> "https://www.youtube.com/channel/$channelId"
            channelId.startsWith("http") -> channelId
            else -> "https://www.youtube.com/$channelId"
        }
        val info = ChannelInfo.getInfo(youtube, url)
        val streams = YoutubeStreamLinkHandlerFactory.getInstance()
        val playlistLinks = YoutubePlaylistLinkHandlerFactory.getInstance()
        val videos = mutableListOf<Map<String, Any?>>()
        val releases = mutableListOf<Map<String, Any?>>()
        val playlists = mutableListOf<Map<String, Any?>>()
        var read = 0
        var failure: Exception? = null
        for (tab in info.tabs) {
            val name = tab.contentFilters.firstOrNull() ?: continue
            if (name !in tabs) continue
            try {
                val tabInfo = ChannelTabInfo.getInfo(youtube, tab)
                val items = tabInfo.relatedItems.toMutableList()
                var page = tabInfo.nextPage
                val isVideos = name == ChannelTabs.VIDEOS || name == ChannelTabs.TRACKS
                while (isVideos && Page.isValid(page) && items.size < maxVideos) {
                    val more = ChannelTabInfo.getMoreItems(youtube, tab, page)
                    items += more.items
                    page = more.nextPage
                }
                when (name) {
                    ChannelTabs.VIDEOS, ChannelTabs.TRACKS ->
                        items.filterIsInstance<StreamInfoItem>().take(maxVideos).mapTo(videos) {
                            mapOf(
                                "id" to streams.getId(it.url),
                                "title" to it.name,
                                "channel" to (it.uploaderName ?: info.name),
                                "duration" to it.duration,
                                "views" to it.viewCount,
                            )
                        }
                    else ->
                        items.filterIsInstance<PlaylistInfoItem>().mapTo(
                            if (name == ChannelTabs.ALBUMS) releases else playlists,
                        ) {
                            mapOf(
                                "id" to playlistLinks.getId(it.url),
                                "name" to it.name,
                                "owner" to (it.uploaderName ?: info.name),
                                "count" to it.streamCount,
                                "thumbnail" to it.thumbnails.maxByOrNull { t -> t.width }?.url,
                            )
                        }
                }
                read++
            } catch (e: Exception) {
                failure = e
            }
        }
        if (read == 0 && failure != null) throw failure
        return mapOf(
            "id" to channelId,
            "name" to info.name,
            "videos" to videos,
            "releases" to releases,
            "playlists" to playlists,
        )
    }

    /** "UC…" from a channel's address, else the address's path ("@handle", "user/…"). */
    private fun channelIdOf(url: String): String {
        Regex("/channel/(UC[\\w-]+)").find(url)?.let { return it.groupValues[1] }
        return try {
            YoutubeChannelLinkHandlerFactory.getInstance().getId(url).removePrefix("channel/")
        } catch (e: Exception) {
            url
        }
    }

    /**
     * Name, owner and every video of a playlist (all pages, at most [MAX_PLAYLIST_VIDEOS]). With
     * [language] YouTube is asked in that language instead of NewPipe's default (en-GB): it gives
     * video titles translated into the language asked for when the uploader (or YouTube) has a
     * translation, so Dart compares two languages to find them (`youtube_titles.dart`). [onRead] after each
     * page, with the videos read so far and all of them.
     */
    private fun playlist(
        playlistId: String,
        language: String?,
        onRead: (Int, Int) -> Unit,
    ): Map<String, Any?> {
        val youtube = ServiceList.YouTube
        val url = "https://www.youtube.com/playlist?list=$playlistId"
        val extractor = youtube.getPlaylistExtractor(url)
        if (language != null) extractor.forceLocalization(Localization(language))
        extractor.fetchPage()
        val info = PlaylistInfo.getInfo(extractor)
        val items = info.relatedItems.toMutableList()
        var page = info.nextPage
        val total = info.streamCount.coerceAtMost(MAX_PLAYLIST_VIDEOS.toLong()).toInt()
        if (total > 0) onRead(items.size, total)
        while (Page.isValid(page) && items.size < MAX_PLAYLIST_VIDEOS) {
            val more = extractor.getPage(page)
            items += more.items
            if (total > 0) onRead(items.size, total)
            page = more.nextPage
        }
        val links = YoutubeStreamLinkHandlerFactory.getInstance()
        return mapOf(
            "name" to info.name,
            "owner" to info.uploaderName,
            "videos" to items.map {
                mapOf(
                    "id" to links.getId(it.url),
                    "title" to it.name,
                    "channel" to it.uploaderName,
                    "duration" to it.duration,
                    "views" to it.viewCount,
                )
            },
        )
    }

    companion object {
        private const val MAX_PLAYLIST_VIDEOS = 5000
        private const val MAX_CHANNEL_VIDEOS = 100
        private var initialized = false

        @Synchronized
        private fun initOnce() {
            if (initialized) return
            NewPipe.init(UrlConnectionDownloader())
            initialized = true
        }
    }
}

/** The HTTP client NewPipeExtractor asks for; plain HttpURLConnection, no extra dependency. */
private class UrlConnectionDownloader : Downloader() {
    override fun execute(request: Request): Response {
        val connection = URL(request.url()).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = request.httpMethod()
            connection.connectTimeout = 15_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("User-Agent", USER_AGENT)
            for ((name, values) in request.headers()) {
                // setRequestProperty for the first value replaces any default (e.g. User-Agent).
                values.forEachIndexed { i, value ->
                    if (i == 0) {
                        connection.setRequestProperty(name, value)
                    } else {
                        connection.addRequestProperty(name, value)
                    }
                }
            }
            val body = request.dataToSend()
            if (body != null) {
                connection.doOutput = true
                connection.outputStream.use { it.write(body) }
            }
            val code = connection.responseCode
            val stream = if (code >= 400) connection.errorStream else connection.inputStream
            val text = stream?.bufferedReader()?.use { it.readText() }
            val headers = connection.headerFields.filterKeys { it != null }
            return Response(code, connection.responseMessage ?: "", headers, text, connection.url.toString())
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        // A desktop browser UA: the YouTube web pages NewPipeExtractor parses are served for it.
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; rv:128.0) Gecko/20100101 Firefox/128.0"
    }
}
