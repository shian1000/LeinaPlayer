# Architecture

## Current state

A Spotify-style UI (every element in [`menu-map.md`](menu-map.md)) around real search, playback
and playlists. `AppShell` (`lib/src/screens/app_shell.dart`)
is the root: a `Scaffold` with a custom bottom bar (Home, Odkrywaj, Wyszukaj, Biblioteka, Ja) and an `IndexedStack` of one
nested `Navigator` per tab, so pushed screens (playlist, settings) keep the bottom bar visible and
each tab keeps its own back stack. Back is handled centrally in `AppShell` via `PopScope`.
Context menus are modal bottom sheets built by `showMenuSheet()` (`lib/src/widgets/menu_sheet.dart`)
on the root navigator. There are no dummy leaves: an element not built is left out.

Theming: every colour, corner style and font comes from the active theme (`AppPalette` in
`lib/src/theme.dart` or downloaded, read via `context.palette`); the chosen light/dark themes and the dark-mode
settings live in a `ThemeController` (`lib/src/theme_controller.dart`) above `MaterialApp`,
persisted in `shared_preferences`. See
[`agent-notes/theming.md`](agent-notes/theming.md).

Phone library: `lib/src/data/local_library.dart` (`LocalLibrary`, via `LocalLibraryScope`) keeps
the folders to scan and the phone's own SQLite `local.db` (`<app support>/local/`, table
`local_songs`: MusicDatabase's `songs` columns with the artist as a name, plus `file_path`,
`main_db_id`, `pending`, `added_at`, `checked_at`). A scan reads tags off the UI thread
(`Isolate.run`, `audio_metadata_reader`), matches files against `SongCatalog.findExact`, and
keeps all rows in memory so `combined_search.dart` can search both databases per keystroke.

Playback: `lib/src/playback/player_controller.dart` (`PlayerController`, via `PlayerScope`) plays
phone files and streams with `just_audio`, behind a small `AudioBackend` interface so tests use a
fake; the backend is created on first play. `MediaSession` (an `audio_service` handler created in
`main()`) adds the media notification with previous/next and the foreground service that keeps
music playing in the background. `PlaybackQueue` (`playback_queue.dart`, via
`PlaybackQueueScope`) is one list — played, current, upcoming — whose entries each carry the
`QueueOrigin` they were queued from (a playlist or search; none for a single song added by hand),
which the player, history and "Otwórz w YouTube" read; tapping Play replaces all of it, shuffle
only mixes the "main" songs (shown and reordered by `queue_screen.dart`), plays each song through `TrackPlayer` (`track_player.dart`) and caches the
next few ahead. Which source plays a song is the
user's order
(`SourceSettings.playbackOrder`, `lib/src/data/source_settings.dart`, via `SourceSettingsScope`).

YouTube ([`agent-notes/youtube.md`](agent-notes/youtube.md)): search
(`youtube_search.dart`), the phone's own song→video matching (`youtube_matcher.dart`, a lite
version of MusicDatabase's — [ADR 0003](decisions/0003-app-supports-musicdatabase.md)) and
playback through the user's ordered methods (`lib/src/playback/youtube_playback.dart`: cache →
NewPipeExtractor → … → the YouTube app). NewPipeExtractor is a Java library reached over a method
channel (`android/app/src/main/kotlin/.../NewPipeBridge.kt`, `lib/src/data/newpipe.dart`), so it
exists on Android only. Phone-found matches and the audio cache are tables in `local.db`
(`youtube_library.dart`, `YouTubeLibraryScope`).

Playlists ([`agent-notes/playlists.md`](agent-notes/playlists.md)): `PlaylistLibrary`
(`playlist_library.dart`, `PlaylistLibraryScope`) keeps playlists imported from YouTube or Spotify in
`local.db`; their tracks render with the same `SongTile` (`lib/src/widgets/song_tile.dart`) as
search results. `local.db` schema versions live in `LocalLibrary._open` (v2 YouTube tables, v3
playlists, v4 `play_history`, v5 cover lookups and cache, v6 `youtube_track_matches`, v7 `youtube_not_found`, v8 `spotify_track_id` in `playlist_tracks` and `play_history`, v9 `playlist_tracks.youtube_removed`, v10 `youtube_removed_videos`, v11 playlist sync columns,
v12 moods, v13 phone-only moods, v14 picked covers, v15 YouTube copies, v16 excluded tracks,
v17 `listens`, … v28 `recording_trims`, v29 `saved_queues`, v30 `recording_tracklists`).

Moods ([ADR 0008](decisions/0008-moods.md)): `MoodLibrary` (`moods.dart`, `MoodLibraryScope`)
reads global moods from the downloaded `tag.db` and keeps the user's own in `local.db` (songs
music.db doesn't have too, in `mood_tracks`, v23), synced like
playlists; `SongCatalog` asks it for each song's mood names (`SearchField.mood`). Every song row
offers the same menu (`showSongMenu` in `song_tile.dart`: ⋮ or a long press), which is where "Dodaj
do nastroju" lives.

The queue filter (`QueueFilter` in `queue_filter.dart`, `QueueFilterScope`, settings in
`shared_preferences` under `mood_filter.…`, its name when it only filtered by mood) is phone-only: `PlaybackQueue` takes it and asks `allows(hit)` for each
entry. Songs it doesn't allow stay in the queue's lists and are only hidden (`upcoming`,
`history`, `hasNext`) and passed over (`_moveNext`, `previous`), so switching the filter off
brings them back in place. A filter change (or, while filtering by it, a song's moods, like, audio on the phone or recommending friends) re-plans caching
ahead after the usual `prefetchDelay`, only when the songs to cache changed — moods change often
while syncing. A radio left with too few songs that fit gets more after the same delay
(`_refillRadioLater`). Adding a song outside the filter by hand is handled in `queueSongs`
(`song_tile.dart`): by default it switches the filter off and clears it (user's choice), or —
as set in the filter sheet — the song goes in hidden. Songs like one the user picked, or like the
ones skipped in a row (`SimilarSkips`, told by `PlaybackQueue.onLeft`), are kept in the filter as
`SimilarCut`s: ids worked out once for the queue playing, cleared when another list replaces it.
How alike songs are is a song radio's points (`SongLikeness`; `similar_songs.dart`, run in an
isolate by `RadioSources.similarity` / `similarOrder`), without the user's lists that hold more
than half of the songs compared: the playlist playing would make all of them look alike.

History and resuming: `PlayHistory` (`play_history.dart`, `PlayHistoryScope`) records every song
the queue starts (`PlaybackQueue.played`) in `local.db`, shown by `recents_screen.dart`.
`QueueSession` (`lib/src/playback/queue_session.dart`) saves the queue snapshot and the position
in `shared_preferences` and restores them on start. Both keep songs as `TrackRef`s
(`track_ref.dart`: MusicDatabase id / file / video + title), turned back into rows with
`resolveTrack`.

Listening stats ([ADR 0012](decisions/0012-listening-stats.md)): `ListeningTracker`
(`lib/src/playback/`) turns `PlaybackQueue.played` and the player's positions into plays with
their listened time, kept by `ListeningLog` (`listening_log.dart`, `ListeningLogScope`) in
`local.db`'s `listens` and synced with the account (`/users/<name>/listens`). Everything shown is
computed on the phone from those rows: `ListeningStats` (periods), `ListeningHighlights` (the
week), `ListeningSummary` (years and seasons), by `listening_stats_screen.dart` and
`listening_summary_screen.dart`.

Links from outside (Android): a tapped YouTube/Spotify link opens the native
`LinkChooserActivity.kt` sheet (Leina Player / the service's app / a browser, or a remembered
choice); links shared to the app and links the sheet hands on reach `MainActivity.kt`'s
`LinksBridge`, which passes them to `IncomingLinks` (`incoming_links.dart`); `AppShell` imports a
playlist or album, or plays a video or Spotify track (`video_link.dart`) — now, next or at the
end of the queue, as the sheet asked (`IncomingLink.play`). Opening outside the app
always names the package (`LinkTargets.kt`) — the system's choice for these links may be this app
itself.

Album covers ([`agent-notes/covers.md`](agent-notes/covers.md)): `AlbumCovers`
(`album_covers.dart`, `AlbumCoversScope`) finds a song's cover from the user's ordered sources
(phone file, iTunes, Deezer, YouTube thumbnail; MusicDatabase's server is a dummy) and keeps
downloads in a size-limited cache in `local.db` (v5). `SongCover` (`widgets/song_cover.dart`) shows
it wherever a song is drawn, decoded at the shown size and through the user's cover filter
(`widgets/cover_filters.dart`); the gradient `CoverArt` is the placeholder until then. The player
tint and the media notification take the cover too.

Data: `lib/src/data/database_sync.dart` downloads MusicDatabase's `music.db` and `tag.db` from a
user-set address once a day ([`decisions/0002-database-download.md`](decisions/0002-database-download.md)).
`DatabaseSync` is a `ChangeNotifier` created in `main.dart` and exposed via `DatabaseSyncScope`, the
same pattern as `ThemeScope`. `lib/src/data/song_catalog.dart` (`SongCatalog`, with its parts
`song_catalog_reading.dart` and `song_catalog_matching.dart`, exposed via
`SongCatalogScope`) reads `music.db` read-only at start, with the `sqlite3` package in a background
isolate (the restored queue waits for it — [`agent-notes/startup.md`](agent-notes/startup.md)) —
the whole `songs` table with artists (incl. `additional_song_artists`, their origin and
synonyms), kept in memory and filtered in Dart over the fields chosen in the
"Szukaj w" sheet (`SearchField`, saved in `shared_preferences`) — each song's text per set of
fields kept until the songs or moods change, and a query typed on from the last one searched
only among that one's songs (`SongCatalog.search`); the search screen searches once typing
pauses, from 3 characters (`charactersMissingToSearch`, shared with Biblioteka's song search
over `library_songs.dart`), on the UI isolate (only the texts are prepared in another —
[`agent-notes/startup.md`](agent-notes/startup.md)) —
and reloads after each successful download. Matching uses `text_normalizer.dart`, a port of
MusicDatabase's `normalize()`; `tag.db`'s moods are read the same way (`moods.dart`).

Back to MusicDatabase: `lib/src/data/outbox.dart` (`Outbox`, `OutboxScope`) keeps requests — small
SQLite files, so far dead music.db YouTube links with the phone's replacement and the user's
corrections of music.db fields, one kind per file — and sends them to
the inbox on MusicDatabase's sharing server (`PUT /inbox/<name>`, same addresses as the download;
[ADR 0005](decisions/0005-outbox-for-musicdatabase.md)). `lib/src/data/account.dart` (`Account`,
`AccountScope`) is the MusicDatabase user logged in on the phone (`POST /login` → a token sent with
the requests; [ADR 0006](decisions/0006-musicdatabase-login.md)). That user's playlists sync both
ways with their account in MusicDatabase: `PlaylistLibrary.sync` (`playlist_library.dart`, HTTP in
`playlist_sync.dart`) exchanges whole playlists as JSON on `/users/<name>/playlists`
([ADR 0007](decisions/0007-playlist-sync.md)). All the account's data (playlists, moods, folders,
plays, saved songs and links) shares `AccountSync` (`account_sync.dart`).
Every one of these requests goes through `ServerTrust.instance.client()`
(`lib/src/data/server_trust.dart`): the server serves HTTPS with its own certificate, pinned once
the user confirms its code, and a server file plays through `ServerAudioSource`
([ADR 0015](decisions/0015-server-https.md)).

## Intended shape (not yet implemented)

- **`lib/main.dart`** — app entry point and top-level `MaterialApp` setup only.
- **`lib/src/screens/`** — one widget tree per screen.
- **`lib/src/widgets/`** — shared widgets reused across screens.
- **`lib/src/data/`** — getting MusicDatabase's data onto the phone (see ADR 0002) and, later,
  reading it and the models it returns.

## Boundary with MusicDatabase

[`MusicDatabase`](../../MusicDatabase) owns business logic (matching, enrichment, the schema)
and its values always win. The app may fill a gap locally — e.g. find a YouTube link a song
doesn't have yet — with deliberately simplified logic whose results stay on the phone until
MusicDatabase has its own ([ADR 0003](decisions/0003-app-supports-musicdatabase.md)). The app must
keep working when MusicDatabase's server is unreachable. Proper fixes still belong in
MusicDatabase: the phone reports what it found through its outbox, and the owner reviews it there
(Manage database › "Resolve new requests") — nothing is applied automatically
([ADR 0005](decisions/0005-outbox-for-musicdatabase.md)). The user's own data (playlists) is
private and isn't reviewed: it goes straight into their `user.db`
([ADR 0007](decisions/0007-playlist-sync.md)).
