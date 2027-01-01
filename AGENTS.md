# AGENTS.md

## Project

MusicDatabaseApp — named **Leina Player** on the phone (`lib/src/app_name.dart`; the package id
stays `music_database_app`; called Leina Radio until 2026-11, a name the backup format id
`leina-radio-backup` and the signing key's file and alias keep — changing them would break old
backups and updates) — is the mobile frontend for [MusicDatabase](../MusicDatabase) — a personal music
library / metadata enrichment tool. MusicDatabase today is a Python terminal app with a local
SQLite database and enrichment from MusicBrainz, Wikipedia, iTunes, and Genius.

This app is a Flutter client, targeting Android first, with iOS support kept buildable.
Everything on GitHub (README, PRIVACY.md, docs) is in English; the app's UI is written in Polish
(user's rule) and translated (Ustawienia › Wygląd › Język, default the phone's language —
[`localization.md`](docs/agent-notes/localization.md)). The public README doesn't mention playing audio from YouTube or name the YouTube
libraries (user's choice; YouTube as a separate add-on was dropped — sharing checklist 8.3). It is for
private use only and is never published in an app store; the app is GPLv3
([ADR 0004](docs/decisions/0004-license-and-distribution.md)). It uses MusicDatabase's data and
supports MusicDatabase: when something is missing there (so far: YouTube links), the phone may
work it out itself with simplified local logic, kept only on the phone until MusicDatabase has
its own value ([ADR 0003](docs/decisions/0003-app-supports-musicdatabase.md)). The app must keep
working without the server.

Current state: navigation and menus are modelled on the Spotify Android app. No element is a
dummy (the old `Atrapa: <ID>` snackbar) any more — what couldn't be built was removed (user's
decision, 2026-10-16); [`docs/menu-map.md`](docs/menu-map.md) lists every element. Home's
recommendation rows come from the listening stats and music.db (`home_recommendations.dart`). Real so
far: themes (Ustawienia › Wygląd; only Dummify is built in, the others are downloaded from the
`shian1000/LeinaThemes` repository with "Pobierz motyw" — [ADR 0016](docs/decisions/0016-downloadable-themes.md); one may propose appearance settings, offered to tick off when it's picked — [`theming.md`](docs/agent-notes/theming.md)), downloading MusicDatabase's `music.db` / `tag.db` from a remote
or home-network address ([ADR 0002](docs/decisions/0002-database-download.md)) or, with no server
answering, from a GitHub Release (`shian1000/LeinaMusicDatabase`; a fresh install's first start asks
whether to use it — `first_run_screen.dart`, shown by `AppShell`), outbox requests
exported as a `.zip` package ("Wyślij paczkę…", [ADR 0014](docs/decisions/0014-github-database-and-request-packages.md)), scanning music
folders on the phone into the phone's own `local.db`, song search over both databases, and
ticking several songs with a long press for a shared action (queue, playlist, download, USB, mood),
playing phone files with a mini/full player, streaming a song's file from MusicDatabase's
music library on the server when its `files.db` knows one (source "Prywatny serwer", Ustawienia › Odtwarzanie › Źródła, where each source opens its own settings;
[ADR 0010](docs/decisions/0010-server-files.md)), a play queue (playlists, "Dodaj do kolejki" —
at the very end — / "Odtwórz jako następny" for songs, playlists, moods, albums and links
saved "Na później", each entry remembering the playlist it was queued from, shuffle, the queue
screen with reordering, swipe-to-remove and groups folded and moved whole, caching the next songs ahead; remembered across
restarts; queues saved by the user, which keep their place like a bookmark, and the last 10
that something else replaced come back from "Kolejki" — `saved_queues.dart`, phone only), crossfading into the next song (Ustawienia ›
Odtwarzanie, 0–12 s), skipping what an upload adds before and after the music (full player's ⋮ ›
"Ustaw początek i koniec", per recording, sent to MusicDatabase — only with the account's
`edit_recording_trims` permission, owner's decision —, which gives them back in music.db's
`youtube_video_trims` / files.db's `file_trims`; Odtwarzanie's "Pomijaj wstawki przed i po
utworze" — [ADR 0019](docs/decisions/0019-recording-trims.md), `recording_trims.dart`;
MusicDatabase's side: [hand-off](docs/handoffs/musicdatabase-recording-trims.md)), listing the
songs inside a compilation with their starts (⋮ › "Utwory w nagraniu": each is shown, opened and
played from there, and counts in the listening stats instead of the compilation —
[ADR 0021](docs/decisions/0021-recording-tracklists.md), `recording_tracklists.dart`,
[hand-off](docs/handoffs/musicdatabase-recording-tracklists.md)), volume leveling there too (Android's DynamicsProcessing on both
players, on/off and a strength: one steady gain for the whole song, no compressor — from
ReplayGain tags or the phone's own EBU R128 measurement of files it has whole, kept per
recording, never per song; [`local-library.md`](docs/agent-notes/local-library.md)), dragging a song row right to play it next or add it to the queue (as
set in Odtwarzanie) and left to take it out of a playlist / mood / Na później, and a
media notification with previous/next and a heart to like the song (keeps playing in the background); a tap on the full
player's cover shows a panel in its place (Wygląd › Panel pod okładką: a digital display
with the time, names and quality, a spectrum analyser — bars worked out from the song's whole
file in the background, no microphone, kept in `local.db`'s `spectra` (`spectra.dart`, Pamięć
podręczna, 200 MB) — and the equaliser; steps of a Winamp-like theme,
[plan](docs/ideas/winamp-like-theme.md)), an equaliser (Ustawienia ›
Odtwarzanie › Korektor: 10 bands, a preamp, built-in and saved presets — the pre-EQ of volume
leveling's DynamicsProcessing, [`local-library.md`](docs/agent-notes/local-library.md)); scrolled down, the full
player shows everything music.db / tag.db / the phone know about the song (all of it for now,
to be trimmed later — user's request), and its own fields can be corrected there (the pencil),
going to the outbox for MusicDatabase while the phone keeps showing music.db's value — except
its YouTube link and music video link, which the phone uses at once; with a music video the
player's YouTube button asks song or music video; play history in
"Ostatnie" (the "Ja" tab). Listening stats like Spotify's (Ja › Statystyki słuchania,
[ADR 0012](docs/decisions/0012-listening-stats.md)): every play with how long it was really
heard, counted from that version on and synced with the account; top songs / artists / albums
and shares over 4 weeks – everything, the week's highlights, and Wrapped-like cards for each
year and season (meteorological) — boards in a music magazine's look of their own, each shared as a picture. Album covers from the server's or the phone's file, iTunes, Deezer or the YouTube
thumbnail, cached on the phone, with optional cover filters (Wygląd › Filtry do albumów);
playlists and moods show a collage of their songs' covers or a picture the user picked
(synced with the account) ([`covers.md`](docs/agent-notes/covers.md)). Names in another
alphabet are shown with their Latin form, "Кино (Kino)", or by it alone, "Kino" (Wygląd › Transliteracja ›
"Nazwy w alfabecie łacińskim", `LatinNames`): only music.db's `title_latin` / `name_latin` columns or an artist's Latin synonym,
never transliterated on the phone for display (user's decision; the YouTube matcher's loose Latin
key only compares names — [`youtube.md`](docs/agent-notes/youtube.md)); the forms are sent as field corrections
([hand-off](docs/handoffs/musicdatabase-latin-names.md)). Transliteracja also has "Języki
wyłączone z transliteracji" (songs in a ticked language keep their original names and lyrics —
`ThemeController.latinNamesFor`), "Transliteracja
tekstów piosenek" (Nigdy / Na życzenie — a button in the lyrics card / Zawsze) and "Metoda
transliteracji" (Pobierz z serwera / Przelicz na miejscu, both, one or none ticked): the server's
Latin text comes with the lyrics (`Lyrics.latin` / `latinAlternatives`, `lyrics_transliteration.dart`,
[hand-off](docs/handoffs/musicdatabase-lyrics-transliteration.md)), "Alternatywne metody
transliteracji › Ukraiński" picks Narodowa (the server's usual one, the national system of 2010) or Słowiańska (its `uk-slavic`) for the lyrics and for artists' names and song / album titles (music.db's `name_transliterations`, also searched — `SongCatalog.latinAlternatives`);
the phone's own is only an [idea](docs/ideas/lyrics-transliteration.md) ("Work in progress :)"). Ustawienia › Synchronizacja gives the catalog, the account's library, requests for
MusicDatabase and problem reports each their own sources, switched and ordered (the private
server, GitHub for the catalog, a future "Serwer Leina" — "Work in progress :)", to take requests only,
[ADR 0020](docs/decisions/0020-leina-server-requests.md)), with the
phone's own data apart ([ADR 0018](docs/decisions/0018-sync-sources.md)). Every cache setting is in one screen, Oszczędzanie
danych i tryb offline › Pamięć podręczna. YouTube: searching it on request, showing which songs
MusicDatabase links to a video, matching songs without a link on the phone, and streaming the
audio on Android through NewPipeExtractor, with a cache of played songs; an age-restricted video
(no login in NewPipe) gives way to another upload of the song, phone-only, else opens in the
YouTube app (Sposoby odtwarzania YouTube's switch) — see
[`youtube.md`](docs/agent-notes/youtube.md). Biblioteka: playlists imported from YouTube or Spotify links or saved from the queue
(Spotify: first 100 tracks; tracks whose video YouTube removed stay, to be searched again), with
a share sheet; playlists made on the phone (empty, or from songs via "Dodaj do playlisty"); songs added to
any saved playlist, imported ones too (kept by their next import); songs removed from
any saved playlist ("Usuń z tej playlisty"; an imported one's next import leaves them out, synced);
playlists and the user's own moods made from a song list in a `.txt`, Excel or Word file
("Dodaj z pliku": the layout guessed for the whole list, music.db telling artist from title,
confirmed on its first three songs; an album music.db lacks is asked for whole —
`album_requests`, [hand-off](docs/handoffs/musicdatabase-album-requests.md) — and its tracks
maybe looked up on Spotify / YouTube; [`playlists.md`](docs/agent-notes/playlists.md));
folders for playlists and moods (synced with the account like playlists —
[ADR 0011](docs/decisions/0011-folder-sync.md)) and a working
"Sortuj wg" and filter chips, several at once (phone only); song search also finds Biblioteka playlists and albums (music.db's by `songs.album_id`, so other artists' albums of one title stay apart, songs without one by name — `albumsById`, as "Przejdź do albumu" does), and its online button YouTube and
Spotify playlists, opened as a preview before saving; songs can be shared as their YouTube or Spotify link,
music.db albums as a Leina Player link (`shian1000.github.io/leina/album/…`, an App Link verified
by `tool/link_site/`'s `assetlinks.json` — opens the album in the app; `album_link.dart`) or Spotify
([`playlists.md`](docs/agent-notes/playlists.md)). A logged-in user's playlists sync with their
MusicDatabase account, both ways ([ADR 0007](docs/decisions/0007-playlist-sync.md)).
The layout follows Juxtopposed's Spotify redesign
([`ideas/`](docs/ideas/spotify-redesign-juxtopposed.md)): tabs Home, Odkrywaj, Wyszukaj,
Biblioteka, Ja (the profile, no avatar or drawer); Home's rows arranged by the user (pin, move,
hide, rows from Biblioteka — `home_layout.dart`); Odkrywaj — one song at a time: "Dla Ciebie" (first; a deck
from the listening stats — songs like the artists / genres / moods heard, the liked, saved and
hidden ones, mixed with a few kept for later and random picks; `discover_deck.dart`, its own
sliders in Ustawienia › Podobne i Odkrywaj, [`discover-for-you.md`](docs/ideas/discover-for-you.md)),
all of MusicDatabase (pure random) or a mood (matched to the taste unless switched off);
an artist page (`artist_screen.dart`, keyed by music.db's `artists.id`: their radio, top
listened, albums, all songs, guest songs, and on request their YouTube channel — recognised by
its videos being their music.db songs, or YouTube's check mark on a channel named exactly like
them, else asked, remembered per artist — YouTube Music songs and, with an API key, Spotify;
[`artist-page.md`](docs/ideas/artist-page.md)) opened by a tap on the full player's artist, the
song menu's "Przejdź do wykonawców" and Informacje o utworze; Biblioteka as categories, with "Polubione utwory" (liked in the
"Dodaj do playlisty" sheet / submenu or with the players' heart — a like is always a heart, empty or full, user's rule),
(`saved_songs.dart`, synced with the account — [ADR 0013](docs/decisions/0013-saved-songs-sync.md);
songs saved "Na później", synced the same way, are shown only by Home's row — no Biblioteka
category, not to be mixed up with Ja › Na później's links, user's decision) and dynamic playlists — a saved search filter
(`smart_playlists.dart`, phone only); the full player's queue button opens the whole queue, and lyrics (from
MusicDatabase's server, else looked up by the phone on LRCLIB — [ADR 0017](docs/decisions/0017-server-lyrics.md),
`lyrics.dart`, in memory only; synced lines shifted ±0.5 s per recording, the shift sent to
MusicDatabase — `lyrics_offsets.dart`, ADR 0017's addendum —, and opened on the whole screen,
a pinch sizing the text — `widgets/lyrics_panel.dart`) are a card under the player, above
"Informacje o utworze" (user's layout: bottom row YouTube, queue filter, share, queue, ⋮; a mood
button where "Polub" was); song menus unfold "Dodaj do playlisty ›" / "Przejdź do
wykonawców ›" in place; Wyszukaj's "Przeglądaj" is grouped (moods, genres, decades, languages,
countries).
Full albums — music.db rows that are a whole album in one recording (`songs.kind`,
`SongKind`) — are marked "Cały album", can be filtered in search, are left out of the radio,
Odkrywaj and Przeglądaj's lists, are looked for on YouTube only as long "full album" videos,
and are marked from Informacje o utworze ([hand-off](docs/handoffs/musicdatabase-song-kind.md)).
Covers (`songs.covered_artist_id` or `covered_title`, `CatalogSong.coverOf`; MusicDatabase's
`cover-songs-for-musicdatabaseapp.md`) are shown "Title (Covered cover)", looked for on YouTube
with the credit and marked from Informacje o utworze
([hand-off](docs/handoffs/musicdatabase-cover-songs.md)); `cover_credit.dart` adds the credit for
display, never to `songs.title`, and a video title's credit only matches a row marked as a cover — a fan's "Radiohead - Creep (cover)" isn't
Radiohead's own song.
Versions — live, remix, acoustic… as rows of their own (`songs.version_kind` / `version_label` /
`version_of`, `CatalogSong.version`; MusicDatabase's ADR-0007 and
`song-versions-for-musicdatabaseapp.md`) — are shown "Boję się (Live)" (before a cover's credit:
"Creep (Live) (Radiohead cover)"), looked for on YouTube with the marker and listed in
Informacje o utworze's "Inne wersje", and marked there too ("Wersja",
[hand-off](docs/handoffs/musicdatabase-song-versions.md)); `version_names.dart` adds the marker for display, never to
`songs.title` or a title correction, and a title matches by name only a version its marker names
— never the studio row, nor a title without a marker a version (unless the marker is run on
without a bracket: "Dancing Shoes KAMP! REMIX" is the "Kamp! remix" version, a year between them
not counting, or the version's own `other_titles` hold that title; a language's "(English
Version)" names the plain row music.db stores in that language) — and a recording a sixth or more off
every known length of a song isn't that song by name (`_farFrom`)
([`local-library.md`](docs/agent-notes/local-library.md)).
Changing a song's artist there is a proposal of another artist for that song (`songs.artist_id`
with a name), never a rename of the shared artist row — that's the separate "Popraw pisownię
nazwy" ([hand-off](docs/handoffs/musicdatabase-song-artist.md)), which asks first when the new
name doesn't resemble the old one (`nameResembles`).
Ustawienia › Prywatność i połączenia lists every service the app talks to (no analytics or
ads), with a way to each switch; the lyrics can be switched off (Oszczędzanie danych).
Ustawienia › Kopia zapasowa saves the user's data to a `.zip` shared by hand and restores it
on the next start (`user_backup.dart`) — for people without a MusicDatabase account.
New versions come as GitHub releases of this repo; a build with `tool/release.env` checks them
once a day and offers a newer one in a dialog, downloaded through the browser
([`releases.md`](docs/agent-notes/releases.md), `app_updates.dart`).
Playback extras: Powtarzaj (off / zatrzymaj po tym utworze — once, the sleep timer's "Koniec utworu" — / wszystkie / utwór, `PlaybackQueue.cycleRepeat`), Wyłącznik
czasowy (song menu), a song's radio — "Podobne utwory" on screen, never "radio" (user's choice, 2026-12-30) — (phone-side alikeness by artist, genre — music.db's
`songs.genre`, [hand-off](docs/handoffs/musicdatabase-genres.md) — moods, language, country,
decade, album, cover ↔ original, soundtrack work, the playlists and own moods songs share —
every playlist weighs the same, imported or not, user's decision — and a slight tilt from the
listening stats; one place per version family; worked out in an isolate — `song_radio.dart`,
`radio_sources.dart`; every weight, the threshold, the limits per artist / album and "Podobne
bez końca" — more songs as a radio's queue nears its end — are the user's to set in Ustawienia ›
Podobne i Odkrywaj, `RecommendationSettings`, phone only), "Pobierz" for a song or playlist (kept offline for good; a queue in
`local.db` that resumes, under a foreground service — `playback/downloads.dart`; in the app's
storage or a folder the user picked, as "Artist - Title" — Oszczędzanie danych › Miejsce na
pobrane utwory, `download_files.dart`; re-encoded as MP3 256 kbps unless "Pobieraj jako MP3" is off —
`mp3_conversion.dart`, [`local-library.md`](docs/agent-notes/local-library.md)), "Kopiuj na USB" while a USB drive is
plugged in (a song's menu, ticked songs; to the folder set per drive in Oszczędzanie danych ›
Folder na pamięci USB — `playback/usb_copy.dart`), "Ukryj utwór"
(phone only), scheduled music (Ja › Zaplanowana muzyka › Zaplanowane uruchomienie: several, like the phone's alarms, each once or on chosen weekdays, at a set time and volume, starting the
app if needed and playing a song, a playlist or the last queue; Zaplanowane wyłączenie: fades the
music out — Android's `setAlarmClock` in `ScheduledMusic.kt`, `playback/scheduled_music.dart`). Every saved playlist: Dodaj, Sortuj; made on the phone: Edytuj.
Ustawienia has a search; Biblioteka a grid view; Home's recommendation rows come from the stats.
Nastroje (moods): global ones from `tag.db` and the user's own (synced the same way; phone-only
while logged out; own ones also hold songs music.db doesn't have, moved to its song once it has
them — [hand-off](docs/handoffs/musicdatabase-mood-tracks.md)), playing shuffled, songs added from any song's menu, found by name in song search; users with MusicDatabase's `edit_global_moods`
permission also edit global moods ([ADR 0008](docs/decisions/0008-moods.md)); a whole playlist,
mood or the queue can be put into a mood at once (after "Czy na pewno?"). Kolejka's "Nagraj nastrój" records
a new mood of the user's own from every song heard for a minute while it's on (`MoodRecorder`).
Ja › Muzyka w pobliżu: while on, a microphone foreground service (`NearbyMusic.kt`) records 12 s
every 1–15 min, turns it into a Shazam signature on the phone (`ShazamSignature.kt`, a port of
SongRec's GPLv3 algorithm — verified against Shazam with real songs; keep its numbers as they
are) and Dart asks Shazam's unofficial endpoint (`song_recognition.dart`) and saves each new
song into a new playlist per switch-on or a picked one (`playback/nearby_music.dart`); not
resumed after the app was killed (Android 14+ allows the microphone only from the screen;
[`nearby-music.md`](docs/agent-notes/nearby-music.md)). The queue filter
("Filtr kolejki", `QueueFilter`) makes the queue hide and pass over songs that don't fit what's
ticked: liked, playable offline, decades, genres, languages, moods, friends who sent them — any value
within one group, every group with something ticked, each value also as "without this" (`FilterMark`);
"Odfiltruj podobne utwory" (playing song's menu) and, off by default, skipping 1–5 similar songs in a row
take the most similar songs out of the queue; "Ułóż podobne obok siebie" orders the queue or a playlist
(as a sort, phone only) by similarity (`similar_songs.dart`); a radio's "Podobne bez końca" then adds only songs that fit, and "Dodaj pasujące" there offers music.db's songs that fit, by the taste (`matching_songs.dart`).
YouTube and Spotify links shared to the app or opened with it import the playlist / album or play
the video / track (a shared one asks first: now, next or at the end of the queue); a playlist with no link (made on the phone, a MusicDatabase folder) can be
made on YouTube from its share sheet — the phone signs in to Google and uses the YouTube Data API
itself, without MusicDatabase (unlisted, a one-off copy; [`youtube.md`](docs/agent-notes/youtube.md));
a tapped link first shows a native sheet asking where to open it (Leina Player — a video or
track then plays now, next or at the end of the queue, with "Odtwarzaj w tle" without bringing up a running app —, the service's app, a browser; a choice can be remembered — Ustawienia › Otwieranie linków, where "Domyślna aplikacja YouTube / Spotify" and "Domyślna przeglądarka" pick which app on the phone stands for each), or
saves it for later with the person who sent it (Ja › Na później,
`later_links.dart`; kept natively in `LaterLinks.kt`, synced with the account from Dart — ADR 0013); its "Od kogo" row names the friend who sent it, prefilled with the one picked in the last 15
minutes — the link's `si=` / `is=` change on every share, so the sender can't be read from it —
and whatever it's opened in becomes their recommendation: Ja › Znajomi, "Polecili" in
Informacje o utworze — `friends_screen.dart`, `Recommendation`; songs ticked in a list are marked
as theirs by hand with "Od znajomego", `widgets/friend_picker.dart`; phone only for now, to sync like
playlists later).

## Read order

1. This file.
2. [`docs/index.md`](docs/index.md) — documentation map.
3. [`docs/menu-map.md`](docs/menu-map.md) — every screen/menu element and its ID.
4. [`docs/architecture.md`](docs/architecture.md) — intended app structure as it grows.
5. `../MusicDatabase/AGENTS.md` — the backend this app will eventually talk to.

## Sources of truth

- Business logic, data model, and enrichment rules live in `MusicDatabase`; its values always
  win. This repo may only add deliberately simplified ("lite") logic to fill gaps locally, per
  [ADR 0003](docs/decisions/0003-app-supports-musicdatabase.md) — name the MusicDatabase
  counterpart where you do, and don't turn it into a full port kept in sync. On the phone this
  means: a value music.db has (a YouTube link, "N/A") always beats what the phone found itself;
  the phone's own findings only fill gaps and are dropped once music.db settles them — never
  the other way round (user agreed; see [`youtube.md`](docs/agent-notes/youtube.md)). One
  exception, for that play only: a video tapped in Wyszukaj's YouTube results plays itself, not
  the song's file or link (`SearchHit.chosenVideoId`; user's decision) — while it's set,
  `phoneFiles` / `serverFile` are empty, so what isn't about playing (covers, Informacje o
  utworze) reads `knownFiles` / `mainSong.serverFile`.
- The app gets MusicDatabase's data by downloading its SQLite files over HTTP
  ([ADR 0002](docs/decisions/0002-database-download.md)) — HTTPS with the server's own
  certificate, pinned after the user compares its code ([ADR 0015](docs/decisions/0015-server-https.md)):
  every request to the server goes through `ServerTrust.instance.client()` (a bare `HttpClient()`
  refuses the certificate), and a server file over HTTPS plays through `ServerAudioSource`, since
  Android's player can't use the pin. What goes back is a request file in the
  phone's outbox ([ADR 0005](docs/decisions/0005-outbox-for-musicdatabase.md), `outbox.dart`; so
  far dead music.db YouTube links, videos the phone found for songs music.db has no link for,
  the user's corrections of song / artist / album fields — incl. YouTube links set by hand — and
  songs played that music.db doesn't have, asked to be added (`song_requests.dart`; ones
  MusicDatabase's owner rejected come back in music.db's `rejected_song_requests` and aren't
  asked for again, and the ones it found or added come back in `settled_song_requests` with
  the song each became — `SongCatalog.findSettledRequest()`, tried first by
  `playlistSongByName()` and the phone files' matcher, so such a track is that song even when
  nothing else connects them; MusicDatabase's hand-off
  `settled-song-requests-for-musicdatabaseapp.md`);
  whole albums a song list named that music.db lacks — `album_requests`, ones the owner rejected come back in `rejected_album_requests`; a recording's final
  lyrics shift of a play — `lyrics_offsets`; where a recording's music starts and ends —
  `recording_trims`; the songs inside a recording — `recording_tracklists`; each kind in files of its own), sent to MusicDatabase's inbox (`PUT /inbox/<name>` on the
  sharing server — the request format is a contract, see the
  [hand-off](docs/handoffs/musicdatabase-outbox.md)). The phone logs in with a MusicDatabase user
  (Ustawienia › Konto, `account.dart`; `POST /login` — with the phone's model as `device`, kept by the
  server with the token so the owner can revoke it per phone — gives a token sent with the requests —
  [ADR 0006](docs/decisions/0006-musicdatabase-login.md); the server side is in a
  [hand-off](docs/handoffs/musicdatabase-login.md)). The account's playlists are exchanged as JSON
(`/users/<name>/playlists` — [ADR 0007](docs/decisions/0007-playlist-sync.md)), and so are its
moods (`/users/<name>/moods`), changes to global moods (`/global-moods/…`) and its permissions
(`GET /users/<name>`) — [ADR 0008](docs/decisions/0008-moods.md). Covers picked for playlists and moods go with them: the picture as
`/users/<name>/covers/<sha256>`, global moods' own covers as `/users/<name>/global-mood-covers`
([ADR 0009](docs/decisions/0009-cover-sync.md)). The music library's files are streamed from
`GET /library/<files.id>` ([ADR 0010](docs/decisions/0010-server-files.md)), a song's lyrics
from `GET /lyrics/<songs.id>` ([ADR 0017](docs/decisions/0017-server-lyrics.md)). Biblioteka's folders go as JSON too
(`/users/<name>/folders`, [ADR 0011](docs/decisions/0011-folder-sync.md); server side in a
[hand-off](docs/handoffs/musicdatabase-folders.md)); its sort order, filter chips and "last opened" stay on the
phone (`library_folders.dart`), not synced. Liked songs and songs saved "Na później" go as
`/users/<name>/saved-songs`, links saved "Na później" as `/users/<name>/later-links`, one item at a
time ([ADR 0013](docs/decisions/0013-saved-songs-sync.md); server side in a
[hand-off](docs/handoffs/musicdatabase-saved-songs.md)). Without a server: the catalog also comes from a GitHub
Release (`https://github.com/<owner>/<repo>/releases/download/database/` — `version.json` +
`music.db` / `tag.db`; in the order set under Ustawienia › Synchronizacja — a server first by default —, never a publish older than the phone's copy; default repo `shian1000/LeinaMusicDatabase`)
and the outbox's files go as a `.zip` package through the share sheet, counting as sent
([ADR 0014](docs/decisions/0014-github-database-and-request-packages.md); the contract is
MusicDatabase's `docs/handoffs/public-database-for-musicdatabaseapp.md`).
Any other way of talking to MusicDatabase is not decided — check with the user
  first, and record the decision as an ADR in `docs/decisions/`.

## Standard commands

```bash
flutter pub get              # install dependencies
flutter run                  # run on a connected device/emulator
flutter analyze              # static analysis — run before considering a change done
flutter test                 # run widget/unit tests
tool/build_release_apk.sh    # build the release APK — always this, not a bare `flutter build apk`
                             # (signed with the release key from android/key.properties — signing.md;
                             # build-time settings from the git-ignored tool/release.env)
tool/prepare_release.sh      # universal + arm64 APKs and the tag for a GitHub release (releases.md)
```

The release build is numbered by `tool/build_info.sh`: build number = commit count (Android's
versionCode is that × 10 + the APK's CPU variant — `releases.md`; the app gets the build number
from `BUILD_NUMBER`), plus the short commit hash with "+zmiany" when `lib/`, `android/` or the pubspec
files differ from it — shown in Informacje i pomoc (`GIT_COMMIT` dart-define). Only the "1.0.0"
part of `version:` in `pubspec.yaml` is bumped by hand; leave its `+1` alone.

## Project layout

- `lib/main.dart` — app entry point.
- `lib/src/screens/` — one file per screen/sheet (the artist page: `artist_screen.dart`, `openArtistOf`); `app_shell.dart` holds the bottom nav and
  per-tab navigators.
- `lib/src/widgets/` — shared widgets (placeholder cover art, menu bottom sheet, chips, headers,
  `SongTile` — the song row with its source icon (the first source in the playback order that has it, "*" when not in MusicDatabase, a pin when playable offline) used by search, playlists, the queue and history;
  `showSongMenu` — a song's menu, opened by ⋮ (and a long press outside a selection area);
  `SongSelectionArea` in `song_selection.dart` — wrap a song list's body in it and a long press on
  a `SongTile` starts ticking songs, with a bar of actions for all of them (new song lists should
  use it; a list with moves of its own gives the bar its own `SongSelectionAction`s — Kolejka; the bar fits about five buttons, so a rarer action goes into `SongSelectionAction.more`, "Więcej" — user's choice); `usb_copy_sheet.dart` — "Kopiuj na USB"'s menu entry, progress dialog and settings rows; `showAddToPlaylistSheet` in `playlist_picker.dart`; `youtube_export_dialog.dart` — "Utwórz na YouTube"; `folder_sheet.dart` — "Przenieś do
  folderu" for Biblioteka;
  `ProgressRing` / `ProgressBar` in `progress.dart` — work under way, from a `ProgressValue`;
  `PlayingBars` — the animated "playing" mark; `LikeButton` — the heart of the players and of a song menu's header; `FoundAlbumRow` — albums found, a sideways row (Wyszukaj, Biblioteka's search); `SwipeActions` — a row dragged sideways (right
  queues a song — `queueSwipe`, as `SourceSettings.swipePlaysNext` says —, left takes it out —
  `removeSwipe`, `SongTile.onSwipeRemove`); `queueAllEntries` — "Dodaj do kolejki" / "Odtwórz
  jako następny" for a whole list of songs, for any new list's menu; `QueueToast` — the short note above the mini player after
  adding to the queue; `mood_sheet.dart` — "Dodaj do nastroju", "Nastrój dla wszystkich utworów" and `moodIcon` (the crescent moon used for moods everywhere); `queue_filter_sheet.dart` — "Filtr kolejki" and its active chips in Kolejka; `SongInfoCard` — everything about a song under the full player (also from a song's menu, `showSongInfoSheet`); `SongCover` — a song's album cover, with the cover
  filters from `cover_filters.dart`; `CollectionCover` — a playlist's or mood's cover (picked or
  collage); `GenreCover` — a genre's collage; `color_picker.dart`; `TextInputDialog` and
  `PlayerNavigation` in `player_navigation.dart` — a screen opened from the full player goes into the tab under it; `dayMonthLabel` (in the app's language) and `showWorkInProgress` ("Work in progress :)" for an option asked to be shown before it's built) and `CopyableName` / `copyName` (a name copied on a long press) and `WindowTitleBar` (a theme's window title bar over the full player's cover) in `common.dart`; `listening_charts.dart` — the stats' hour chart; `summary_boards.dart` — a year's or season's summary as boards drawn at a fixed size and saved as pictures, with their own colours and fonts in `summary_style.dart`;
  `PlayerPanel` — what a tap on the full player's cover shows (`player_panel.dart`, parts like `LcdDisplay`, `SpectrumAnalyser` and `EqualizerPanel`); `equalizer_bands.dart` — Korektor's upright sliders and its presets menu (`showEqualizerPresets`); `ScrollingText` — a text that slides when it does not fit; `showShareSheet` in `share_sheet.dart`; `sleep_timer_sheet.dart` — "Wyłącznik czasowy"; `lyrics_panel.dart` — the lyrics card under the full player and its full screen; `similar_songs_sheet.dart` — "Odfiltruj podobne" and "Ułóż podobne obok siebie"; `matching_songs_sheet.dart` — "Dodaj pasujące"; `tracklist_card.dart` — the songs inside a recording; `trim_sheet.dart` — "Ustaw początek i koniec" and `trimmed_track.dart` — a slider track with a trim's cut parts greyed out; `KeepScreenOn` — the screen kept on while it's shown (the lyrics' full screen; `ScreenBridge` in `MainActivity.kt`); `update_dialog.dart` — "Dostępna nowa wersja"; `feature_info.dart` — the long-press explanation sheet (`showFeatureInfo`, texts in `screens/feature_infos.dart`); `song_names.dart` — `shownTitle` / `shownArtist` /
  `shownAlbum`, a song's names as screens show them, with the Latin form when switched on).
- `lib/src/data/` — data: downloading MusicDatabase's files from a server or GitHub (`database_sync.dart`), each synced function's sources and their order (`sync_sources.dart`), "Synchronizuj wszystko" (`sync_everything.dart`) and how far a sync is (`progress_value.dart`), reading
  `music.db` and `files.db` (`song_catalog.dart`: the catalog and its search; its parts
  `song_catalog_reading.dart` — the SQL, in an isolate — and `song_catalog_matching.dart` — which
  song names from elsewhere are, its `_by…` steps tried from the surest to the loosest), the phone's `local.db` and folder scan (`local_library.dart`),
  search over both (`combined_search.dart`), Biblioteka's songs for its search (`library_songs.dart`), requests for MusicDatabase waiting to be sent, and their `.zip` packages
  (`outbox.dart`), the logged-in MusicDatabase user (`account.dart`), YouTube and Spotify links given to the app
  (`incoming_links.dart`, `video_link.dart`), links saved for later from the link sheet
  (`later_links.dart`), YouTube search / matching / audio
  (`youtube_search.dart`, `youtube_matcher.dart`, `youtube_audio.dart`), making a YouTube
  playlist from a Biblioteka one (`youtube_account.dart` — Google sign-in, `youtube_api.dart`,
  `youtube_export.dart`), phone-found YouTube
  links and the audio cache (`youtube_library.dart`), Spotify playlists, albums and tracks — fetching, and searching playlists
  (`spotify_playlist.dart`), playlists found by search (`playlist_search.dart`), song lists from files — reading them,
  telling artist from title and matching them (`song_list_file.dart`, `song_list_parser.dart`,
  `song_list_import.dart`), Biblioteka's
  folders (synced), sort order, filter chips and "last opened" (`library_folders.dart`), songs saved for
  later and liked songs (`saved_songs.dart`, synced item by item with `item_sync.dart`'s `ItemSync`
  like the later links), songs hidden with "Ukryj utwór" (`hidden_songs.dart`), the songs whose covers make each genre's picture in Wyszukaj and on Home (`genre_collages.dart`, by the listening stats, kept a week, phone only), artists kept off Home's "Nowe w bazie" and Odkrywaj (`showcase.dart`, from music.db), the song last played from each playlist, marked with a bookmark (`playlist_bookmarks.dart`, phone only), the last queries of song search (`search_history.dart`, phone only), dynamic playlists (`smart_playlists.dart`), Home's row layout
  (`home_layout.dart`), the covers and texts Home's first cards and the mini player showed at the last start (`startup_covers.dart`) — all four phone only, syncing
playlists with MusicDatabase (`playlist_sync.dart`, used by `PlaylistLibrary.sync`), moods
  (`moods.dart`: global ones from tag.db, the user's own synced like playlists), the queue's
  filter: liked, offline, years, genres, languages, moods, friends (`queue_filter.dart`),
  a song's whole music.db / tag.db record (`song_details.dart`), covers the user picked for
  playlists and moods (`custom_covers.dart`),
  album covers and their cache
  (`album_covers.dart`), play history (`play_history.dart`,
  songs kept as `TrackRef`s from `track_ref.dart`), the listening stats — plays with their
  listened time, synced (`listening_log.dart`), and what's computed from them
  (`listening_stats.dart`, `listening_highlights.dart`, `listening_summary.dart`), music source settings, playback order and
  queue caching (`source_settings.dart`), telling "no connection" from other failures
  (`network_errors.dart`), the "Jakość" line of Informacje o utworze (`audio_quality.dart`), what the phone found out about each recording — its loudness for volume leveling and its length (`recordings.dart`), Latin forms of names in other alphabets (`latin_names.dart`), music.db's language codes and their names (`language_codes.dart`), reading a version's marker from a title (`version_names.dart`, lite `read_version()`), the project a song's names say — Tiny Desk, Męskie Granie (`project_names.dart`, lite `read_project()`), the films, games and anime a song may be credited to instead of its singer — "Nana - Kuroi Namida" (`soundtrack_works.dart`, music.db's `soundtrack_works`; lite `match_work()`), and the
  port of MusicDatabase's `normalize()` (`text_normalizer.dart`), lyrics from the server or LRCLIB (`lyrics.dart`), how far the user shifted a recording's synced lyrics (`lyrics_offsets.dart`), where each recording's music starts and ends (`recording_trims.dart`), the songs inside a recording (`recording_tracklists.dart`), the update check against GitHub releases (`app_updates.dart`), the error log and problem reports (`error_log.dart`, `problem_report.dart`), the performance recorder — slow frames, a blocked main isolate, named steps (`PerfLog.span`), sent with a problem report (`perf_log.dart`, [`startup.md`](docs/agent-notes/startup.md)), Korektor's bands and presets (`equalizer.dart`), the spectrum analyser's bars of each recording (`spectra.dart`), asking Shazam what a microphone sample is (`song_recognition.dart`), the backup file ("Kopia zapasowa", `user_backup.dart`), server files kept with "Pobierz" (`server_downloads.dart`), USB drives and writing to their folders (`usb_storage.dart`), and a song's radio — songs like it, phone-only (`song_radio.dart`; its points between the songs of one list — `similar_songs.dart`; gathered and run in isolates by `radio_sources.dart`, with the playlists and own moods songs share — `playlist_affinity.dart` — and the taste worked out from the listening stats — `taste_profile.dart`, also behind Odkrywaj's "Dla Ciebie" deck — `discover_deck.dart`), an artist's page — their songs, albums and top listened (`artist_page.dart`, `ArtistRef`), their remembered YouTube channel, recognising it and sifting what YouTube / Spotify give (`artist_online.dart`, `ArtistChannels`; a channel's videos, releases and playlists — `youtube_channel.dart`), the radio's and Odkrywaj's coefficients (`recommendation_settings.dart`).
- `lib/src/playback/` — `PlayerController` (`just_audio`, one song; two players only while
  crossfading), `PlaybackQueue` (what plays
  next), `TrackPlayer` (plays one song from the user's preferred source, no UI), `QueueSession`
  (the queue and position saved across restarts), `SavedQueues` (queues the user saved and the last ones replaced), `Downloads` ("Pobierz": songs and playlists kept on the phone for good), `UsbCopy` ("Kopiuj na USB"), `YouTubePlayback` (the user's ordered ways
  of playing a YouTube video) and `LoudnessMeasurer` (measures the loudness of recordings the phone has whole, and works out the analyser's bars, in the background) `ScheduledMusic` (Ja's scheduled start and stop, `scheduled_music.dart`), `NearbyMusic` (Ja's "Muzyka w pobliżu", `nearby_music.dart`), `SimilarSkips` (similar songs taken out of the queue after skipping, `similar_skips.dart`), `InterruptedPlayers` (what a phone call paused and whether to play on after it) and `MoodRecorder` (Kolejka's "Nagraj nastrój": songs heard for a minute into a new mood) and `ListeningTracker` (the listened time of each play, from
  `PlayerController.positionChanges`, for the stats). Never pause between songs — see
  [`local-library.md`](docs/agent-notes/local-library.md) (Android 12+ freezes the app).
- `lib/src/theme.dart`, `lib/src/theme_controller.dart` — the built-in theme and the appearance
  settings, incl. downloaded themes; `lib/src/theme_suggestions.dart` — the appearance settings a
  theme proposes (`suggestedSettings`), asked about by `pickTheme` in
  `widgets/theme_suggestions_dialog.dart` wherever a theme is picked; `lib/src/data/theme_repository.dart` — the theme file format
  and fetching from GitHub; `screens/theme_browser_screen.dart` — "Pobierz motyw".
- `test/` — widget/unit tests, mirrors `lib/`; `test/support/` holds shared test helpers.
- `tool/` — scripts run on the computer (and `link_site/`, the GitHub Pages site behind Leina Player's links): `build_release_apk.sh` and `build_info.sh` (the numbered release build), `prepare_release.sh` (a GitHub release's APK and tag), `youtube_match_benchmark.dart`, `generate_icons.py`
  (draws the app icon and writes every Android/iOS size — rerun it instead of editing the PNGs),
  `generate_icon_variants.py` (each Material icon's Material Symbols for themes' `iconStyle`, and
  which icons are the full / empty halves of a state pair — `lib/src/icon_variants.dart`).
- `android/`, `ios/` — platform projects generated by `flutter create`. Avoid hand-editing
  generated platform files unless a specific platform integration requires it. Hand-written:
  `android/app/src/main/kotlin/.../NewPipeBridge.kt` (NewPipeExtractor behind a method channel),
  `MainActivity.kt` (extends `AudioServiceActivity` for background playback; `LinksBridge`:
  incoming YouTube/Spotify links and opening the YouTube app by package),
  `LinkChooserActivity.kt` (the "Otwórz w…" sheet for tapped links, "Jak odtworzyć?" for shared ones), `LinkNames.kt` (the link's name shown there, asked from YouTube / Spotify), `LinkTargets.kt`,
  `LaterLinks.kt` (links saved for later), `ScheduledMusic.kt` (the times of the scheduled starts / stop, each by the key Dart gives it; it also moves a repeating one to its next day itself, as a stop finds no Dart running when the app is closed), `VolumeLeveling.kt` (DynamicsProcessing for "Wyrównywanie głośności" and "Korektor"; also a file's sample rate and channels for the player's panel), `SilenceWatch.kt` (tells Dart when the music volume reaches zero — "Pauzuj po ściszeniu do zera", `playback/silence_watch.dart`), `NearbyMusic.kt` and `ShazamSignature.kt` ("Muzyka w pobliżu": the microphone service and the Shazam signature), `PcmDecoder.kt` (a whole file decoded with MediaCodec, shared by:), `LoudnessMeter.kt` (a file's EBU R128 loudness), `SpectrumAnalyser.kt` (the panel's analyser bars, FFT on the phone; `RecordingAnalysis` decodes once for both), `Mp3Encoder.kt` ("Pobieraj jako MP3": MediaCodec + jump3r), `DownloadService.kt` (the "Pobieranie utworów"
  foreground service while "Pobierz" works — Dart's `download_notification.dart`), `UsbStorage.kt`
  ("Kopiuj na USB": USB drives, their folders and writing there — Dart's `data/usb_storage.dart`),
  `android/app/proguard-rules.pro` and `android/app/src/main/res/raw/keep.xml`.
- `third_party/audio_service/` — a patched copy of audio_service 0.18.19 (`dependency_overrides`
  in `pubspec.yaml`): without the patch the notification's and lock screen's buttons die for
  good once Android stops the service while the app's engine lives on (seen on the Pixel after
  days), and the notification loses the song's title and cover. What and why: `third_party/audio_service/PATCHED.md`; keep it when upgrading the
  package unless the new release fixes it.
- `docs/` — documentation for humans and AI agents (see [`docs/index.md`](docs/index.md)).

## Coding conventions

- Follow standard Dart/Flutter style; keep `flutter analyze` clean (the default
  `analysis_options.yaml` from `flutter create` is the baseline — do not weaken its rules without
  discussion).
- Prefer `StatelessWidget`/`StatefulWidget` composition over premature abstraction. Do not
  introduce a state-management package (Provider, Riverpod, Bloc, etc.) or a networking layer
  until there is an actual feature that needs it.
- Before writing a helper, look for it: `confirmDialog`, `ChoiceTile` (`widgets/common.dart`),
  `SongListScreen` / `RadioListScreen` (a screen that is a list of songs), `httpSend`
  (`http_send.dart`, one HTTP request with timeouts and a size limit), `formats.dart` (dates,
  times, megabytes), `NowPlaying.of(hit, …)`.
- Data synced with the account extends `AccountSync` (`account_sync.dart`: running a sync, its
  problems and messages); items sent one by one also mix in `SyncedItems`, with `SyncedTable` for
  rows of `local.db`. In `main.dart` it gets a `_syncOf(…)` job; listeners go through `_listen`,
  a scope into `_scopes`, a load or save nobody waits for into `_attempt`.
- A list of songs a `build` works out goes through `keptHits` (`kept_hits.dart`: kept until
  music.db, the phone's files, YouTube matches or the given `basis` change), never recomputed on
  each rebuild; a notifier's change such lists don't depend on is `notifyUncounted()`.
- App-wide state is a `ChangeNotifier` created in `main.dart` and exposed through an
  `InheritedNotifier` scope (`RecommendationSettingsScope`, `ArtistChannelsScope`, `ThemeScope`, `DatabaseSyncScope`, `SongCatalogScope`,
  `LocalLibraryScope`, `YouTubeLibraryScope`, `OutboxScope`, `AccountScope`, `YouTubeAccountScope`, `PlaylistLibraryScope`, `MoodLibraryScope`, `QueueFilterScope`, `LyricsOffsetsScope`, `RecordingTrimsScope`, `RecordingTracklistsScope`, `PlayHistoryScope`, `ListeningLogScope`, `LaterLinksScope`, `LibraryFoldersScope`, `DownloadsScope`, `UsbCopyScope`, `HiddenSongsScope`, `GenreCollagesScope`, `PlaylistBookmarksScope`, `SearchHistoryScope`, `AppUpdatesScope`, `SyncEverythingScope`, `SavedSongsScope`, `LikedSongsScope`, `SavedSongsSyncScope`, `SmartPlaylistsScope`, `SavedQueuesScope`, `HomeLayoutScope`,
  `AlbumCoversScope`, `CustomCoversScope`, `SpectraScope`,
  `PlayerScope`,
  `PlaybackQueueScope`, `MoodRecorderScope`, `ScheduledMusicScope`, `NearbyMusicScope`, `SourceSettingsScope`; plus
  `YouTubeScope`, an `InheritedWidget` so tests can swap YouTube search, audio and playlist
  fetching); no
  state-management package. Settings persist via `shared_preferences`.
- A music.db song id kept by the phone or synced (plays, saved data) may be one MusicDatabase
  has since merged or deleted: look it up with `SongCatalog.current` (follows music.db's
  `song_id_changes`), not `byId`. MusicDatabase never remaps ids in what it stores for the phone.
- A new list the phone fills by itself from all of music.db (a radio, random picks, a browse
  category to play through) leaves out full albums (`CatalogSong.isFullAlbum`; `hitsWhere(…,
  fullAlbums: false)`); lists the user built or searched keep them (MusicDatabase's hand-off).
- Home's "Nowe w bazie" and Odkrywaj (every deck, moods too) also leave out songs by artists
  the owner keeps off the showcase (`artists.showcase_hidden`, `CatalogSong.keptOffShowcase`,
  `showcase.dart`): MusicDatabase holds the word list and asks the owner per artist, the phone
  has no list of its own — it's about what's on show, not censoring the database, so no other
  list skips them (user's decision, 2026-12-02;
  [hand-off](docs/handoffs/musicdatabase-showcase-artists.md)).
- A YouTube video turned into a song (`SearchHit`) never takes the raw video title and channel:
  go through `parseYouTubeTrack()` — with `artistNamed: catalog.artistNamed` wherever names are
  stored or sent, else a fan channel stays the artist and "Artist: Title" isn't split — and the
  catalog (`hitForVideoLink` / `hitForSearchedVideo` in `video_link.dart`, `PlaylistLibrary`) — otherwise the song request sent to MusicDatabase
  asks for the channel as artist and the whole video title as title (it happened with search
  results). A video title naming no artist still leaves the channel as the artist: a request
  goes through `SongRequest.of(hit, artistNamed: catalog.artistNamed)`, which turns a name
  that is one of an artist's `artists.synonyms` / `name_latin` into music.db's name
  ("familyboombox" → "Бумбокс"), and which asks for a YouTube track's title without the junk
  an older import may have stored in it (`requestTitleOfVideo`).
- Which moods a song shown on screen is in goes by the hit (`Mood.has`, `moodKeysOfHit`,
  `moodNameListOfHit`, changes through `setHits`), not `hit.mainSong!.id`: a user's mood also holds
  songs music.db doesn't have (`Mood.tracks`). Only a list made of music.db songs (a radio) may use
  the id.
- A song looked up by its names to show or link it by itself (a playlist's or mood's track,
  `playlistHit`) goes through `playlistSongByName`, whose `orLater` defaults to true: an
  unknown name is answered in a background isolate and the screens notified — the first lookup
  builds name indexes over all of music.db, ~9 s of a frozen Huawei. What the user waits for
  (an import) passes `orLater: false` or calls `findByName` directly. YouTube videos to show
  or recognise go through `await catalog.readVideos(…)` first, then `readVideo`, never
  `findByVideoTitle` in a `build`. Something a `build` works
  out from all of `catalog.songs` goes through `SongCatalog.derived` (once per music.db read)
  ([`startup.md`](docs/agent-notes/startup.md)).
- Screens show a song's title / artist / album through `shownTitle` / `shownArtist` /
  `shownAlbum` (`song_names.dart`), never `hit.title` directly, so the Latin form setting,
  a version's marker and a cover's credit reach them (something new carrying a song's names to the
  player passes `version`, `coverOf` and `language` along, as `NowPlaying` does); raw values stay for keys, matching, sharing text and requests to MusicDatabase.
  A Latin form shown outside them (an artist in the stats, Home's artist cards) goes through
  `latinNamesOf(context, language: <the song's songs.language>)`, never the bare
  `ThemeController.latinNames`: "Języki wyłączone z transliteracji" switches it off per language,
  and "Alternatywne metody transliteracji" swaps in the picked method's forms of artists' names
  (`LatinNamesShown.forms`, from `SongCatalog.latinAlternatives`, keyed by the name; titles and
  albums go through `.showTitle`, from `latinTitleAlternatives`, keyed by the title and the
  language — [hand-off](docs/handoffs/musicdatabase-title-transliterations.md)).
- music.db's `songs.language` holds ISO 639-3 codes ("pol", several as "eng / jpn", `zxx` no
  words, `und` not known — MusicDatabase's `language-codes-for-musicdatabaseapp.md`), read,
  compared and shown through `language_codes.dart`: `languagesOf` / `isKnownLanguage` (skips
  `und`), `languageNames` for screens (`l10n.languageName`, an ICU select in the ARB files — a new
  code gets its names there, an unknown one shows as the code), `languageValueOfTyped` for a
  correction. Values from before 2026-11-25 were English names ("Polish"): `languageCode` reads
  them, so anything the phone kept with a language (a saved queue, a setting) goes through it.
- A new search over songs typed into a field searches like Wyszukaj: once typing pauses (250 ms),
  from 3 characters unless Enter is pressed (`charactersMissingToSearch`) — 1–2 characters match
  most of the 23k-song catalog and froze the phone (user's decision). Filtering one short list
  (a playlist's own search) may stay per keystroke.
- Words typed into a search are looked for in `searchableText(…)` (`text_normalizer.dart`), not
  in `normalizeForSearch(…)`: it adds "and" to a text with "&" / "+", so "alice and the mountain"
  finds "Alice & the Mountain". For looking words up only — keys, names compared and matching stay
  on `normalizeForSearch` (a port of MusicDatabase's `normalize()`) / `normalizeWithAnd`.
- Lists sorted by a name (playlists, folders, moods, artists, track titles) use `compareNames`
  (`text_normalizer.dart`): numbers by value, so "2. Telefon" comes before "10. Pidvalia" —
  not `normalizeForSearch(a).compareTo(…)` (user's request; numbered names are common there).
- Work the user waits for that can be measured or split into stages shows its progress
  (`ProgressRing` / `ProgressBar`), not a spinner (user's request, 2026-12-23): a `ProgressValue`
  when it counts, a `StagedProgress` (`progress_value.dart`) when it has stages — one that can't
  count fills by its usual time, never past its own end. A bare `CircularProgressIndicator` is for
  short reads from the phone and logging in. Kotlin tells its progress back over the same method
  channel (`mp3Progress`, `playlistProgress`).
- Screens never hard-code a text: it is a key in `lib/l10n/app_pl.arb` (Polish, the template)
  read through the global `l10n` (`lib/src/l10n.dart`), with its translations in the same change
  where they exist; a value that is also stored or matched (`SongRequest.unknownArtist`) stays
  Polish and is mapped for display ([`localization.md`](docs/agent-notes/localization.md)).
- Icons are drawn with `ThemedIcon`, never `Icon`, so a theme's `iconStyle` reaches them; a new
  Material icon needs `tool/generate_icon_variants.py` rerun ([`theming.md`](docs/agent-notes/theming.md)).
- Screens never hard-code colours or font sizes: `context.palette` and `AppFontSize` (the
  one exception: the listening summary's boards, `widgets/summary_style.dart`)
  ([`theming.md`](docs/agent-notes/theming.md), [`ui-sizing.md`](docs/agent-notes/ui-sizing.md)).
- A screen opened from the full player (an artist's page, an album) goes through
  `PlayerNavigation.push`, not `Navigator.push`: the player (on the root navigator) closes and
  the screen opens in the tab under it, with the mini player and the bottom bar (the reference
  app's way; pushed over the player it hid both). `openArtistPage` / `openAlbumSongs` already do.
  The exception is a screen about what plays itself ("Utwory w nagraniu", the lyrics' full
  screen): on the root navigator over the player, so Back returns to it, with the player's
  controls (`_PlaybackControls`) at its bottom (user's choice).
- System Back in `AppShell` pops tab routes directly (bypassing their `PopScope`), so a pushed
  sub-screen can't hand a result back through `pop` — pass a callback instead. Keep Flutter's
  `PredictiveBackPageTransitionsBuilder` out of the theme: on Android 16+ it lets a hidden tab
  route take the back gesture from whatever covers it (full player, root sheets).
- Anything new the phone stores to work offline (a cache) gets its settings in the
  `cache_settings_screen.dart` ("Pamięć podręczna" — the only name for it in the UI, not
  "cache"), not on the screen of the feature that fills it (user's decision).
- Ustawienia › Konto holds only the MusicDatabase and Google accounts (user's decision,
  2026-11-20). How each synced function last synced is at the end of its Synchronizacja screen
  ("Ostatnia synchronizacja"), with the very widget its own screen uses (`DatabaseDownloadTiles`,
  `AccountSyncTile`, `OutboxSendTiles`), and "Synchronizuj wszystko" on top of Synchronizacja
  runs them in turn (`sync_tiles.dart`): something new that syncs gets a shared tile there and a
  step in `SyncEverything` (`sync_everything.dart`). How far a sync is goes through a
  `ProgressValue`, never the data's own `notifyListeners` — its listeners do real work.
- Each synced function chooses its own sources on Ustawienia › Synchronizacja (user's rule —
  [ADR 0018](docs/decisions/0018-sync-sources.md)): its sync takes the server's addresses from
  `DatabaseSync.serverAddressesFor(<its SyncFeature>)`, never the bare `serverAddresses()` — that
  one is only for what isn't synced (the server's files, lyrics, logging in). A new kind of
  synced data belongs to one of the `SyncFeature`s (or gets one, with its screen). The phone's
  own data is "Dane na telefonie", never a source with a switch.
- A `SnackBar` with an `action` stays until closed by hand in this Flutter version (`persist`
  defaults to true) and floats over whatever is pushed on top — pass `persist: false`. Notes about
  the queue use `QueueToast` above the mini player instead (Spotify-like, user's choice).
- A text that may not fit (anything dynamic: names, titles, details) is a `ScrollingText`
  (`widgets/scrolling_text.dart`), not `Text` with `TextOverflow.ellipsis` (user's rule, everywhere):
  it slides back and forth when too long; with `maxLines` above 1 it wraps while it fits and
  scrolls on one line otherwise. The exception is what's saved as a picture (the listening
  summary's boards), where a moment of the slide would be captured. It animates only while its route and
  tab are shown, so an `IndexedStack` keeping something hidden needs `TickerMode` around that
  child (`app_shell.dart`), or hidden texts keep asking for frames.
- A picture the app draws by itself (`RenderRepaintBoundary.toImage`, `Picture.toImage` — not
  on a tap) waits while the app is hidden / paused: with no window on screen Impeller's OpenGL ES
  crashes the whole app in its raster thread (`SIGSEGV` in `1.raster`; Home's `_StartupSnapshot`
  did it ~3 s into a start whenever the screen went off, and after every scheduled start —
  reproduced on the Huawei by a cold start and `input keyevent KEYCODE_SLEEP` 2–4 s later).
- `Scrollable.ensureVisible` scrolls every scrollable above the widget too — inside a card that
  scrolls on its own within a page (the lyrics under the full player) it drags the whole page
  along; scroll the inner controller to `RenderAbstractViewport.getOffsetToReveal` instead.
- A long song list that opens scrolled far down (the playlist's bookmark) needs its rows' extent
  known — `SliverPrototypeExtentList` / `itemExtent`: a plain `ListView` / `SliverList` builds and
  lays out every row above the target in one frame, each `SongCover` starting a cover lookup
  (row 463 of 588 froze the Huawei for ~4 s; `playlist_screen.dart`). Kolejka is one
  `SliverReorderableList` with a `prototypeItem` (all of the history above the song playing, so
  songs drag across it): every heading and note there is given a song row's height (`_Fill`) —
  something new in that list must fit it.
- Context menus are `showMenuSheet`: rare options go in `quickEntries` (a small block on top),
  and options with choices of their own unfold in place via `MenuSheetEntry.submenu` rather than
  opening a second sheet (Juxtopposed's redesign, user's choice); a submenu's entry may unfold
  once more (a Biblioteka folder's playlists in "Dodaj do playlisty ›"), no deeper. Lists of
  playlists to pick from show those in a folder under its row, not loose (user's request). The sheet closes itself before
  an entry's `onTap` runs — an `onTap` that pops again takes the screen underneath with it (a
  black screen, then Back closes the app). Likewise a sheet that closes itself when a notifier
  changes pops once, behind a flag: `PlayerController` notifies many times while a song changes,
  and each pop more closed the full player too (`trim_sheet.dart`'s `_closing`).
- Gestures work the same wherever they can (user's rule): any list row that can be queued or
  taken out swipes like a song row — `SwipeActions`, right as `swipePlaysNext` says, left
  `removeSwipe` (Na później's link rows too, `later_links_screen.dart`). A new list gets them.
  Likewise a name shown as a screen's or a ⋮ menu's heading (the player's title, a playlist's,
  mood's or album's name) copies its raw name on a long press — `CopyableName` in `common.dart`,
  `MenuSheetHeader.copyText` (which also closes the menu, else the note is hidden under it); a
  new heading gets it. List rows keep their own long press (menu, ticking songs).
- Every connection the app makes is listed on Ustawienia › Prywatność i połączenia
  (`privacy_screen.dart`) with why, when and what it sends, and with a way to the switch that
  stops it (or "Tylko gdy sam tego użyjesz") — a new service or a new kind of data sent goes
  there and into `PRIVACY.md` (the public version, in English like everything on GitHub;
  YouTube described neutrally, no NewPipe — user's choice) in the same change, and a new automatic connection gets a switch (user's rule;
  the lyrics got "Pobieraj teksty piosenek" for it). Each section's "Teraz: …" line is computed
  from those switches (accent = connects, the theme's error red = doesn't) — a new switch must
  feed it.
- Some elements explain themselves on a long press (`showFeatureInfo`, texts in
  `screens/feature_infos.dart`: what it is, what for, how it works, libraries, connections) —
  only ones the user picked, and only where a long press isn't already used. The texts were
  reviewed by the user: a change to how one of those features works updates its text in the
  same change; something not tried in practice says so in `note` ("W budowie…").
- Failures are reported with `debugPrint` ("Loading … failed: $e"): `main` routes every
  `debugPrint` and uncaught error into the on-phone error log (`error_log.dart`, 14 days /
  500 KB, tokens and passwords scrubbed, server IPs and Tailscale / home-network names turned
  into `<Tailscale>` / `<sieć domowa>` / `<IP>`, `/users/<name>` into `/users/<konto>`, signed
  googlevideo URLs into `https://<googlevideo>` — the report goes to someone else, user's
  choice) that "Zgłoś problem" sends — so log what helps diagnose, never a secret (a phone
  file by its name, not its path), and don't swallow an error silently.
- Something new the phone keeps for the user goes into the backup (`user_backup.dart`) by
  itself when it's a `shared_preferences` key or a `local.db` table; a secret or a key that only
  describes this phone's state goes into `UserBackup.keptKeys`, a cache table whose files aren't
  in the backup into `_cacheTables`, and data in a folder of its own or kept natively needs
  adding there.
- No dummy elements: a feature is built or its button is left out (user's decision; the old
  `showDummy` / `Atrapa:` snackbar is gone). A `MenuSheetEntry` needs an `onTap` unless it has a
  `submenu`.
- `MainActivity`'s overrides mustn't touch `flutterEngine` before `configureFlutterEngine`: an
  activity restored after its process was killed gets `setFrameworkHandlesBack` from
  FlutterActivity's `onCreate`, with no delegate yet — a crash at start (`engineConfigured`).
- MusicDatabase's files (music.db, files.db, tag.db) are read with the `sqlite3` package in a
  background isolate (`Isolate.run`, no sqflite — [`startup.md`](docs/agent-notes/startup.md));
  `local.db` only ever through sqflite, never opened with `sqlite3`: that package bundles its own
  SQLite, and two SQLite copies writing one file in one process can corrupt it.
  Whatever reads them again after a sync checks `DatabaseSync.fileVersion` (time and size) /
  `SongCatalog.loadedDatabase`, never `DatabaseSync.lastSync`: `DatabaseSync` notifies for every
  sync attempt and setting, and a download of unchanged bytes keeps the old file — each re-read
  of music.db costs ~20 s of work on the Huawei ([`startup.md`](docs/agent-notes/startup.md)).
- `local.db` code can't use UPSERT (`INSERT … ON CONFLICT … DO UPDATE`): Android 10's SQLite
  is 3.22, older than it. Update, then insert with `ConflictAlgorithm.ignore`
  (`Recordings._putIn`); `ConflictAlgorithm.replace` would wipe the row's other columns.
- An in-flight map of futures (`_downloads[id] ??= work().whenComplete(...)`) must remove the
  entry in a block, `() { map.remove(id); }`: `() => map.remove(id)` returns that very future,
  which `whenComplete` then waits for — the download hangs forever.
- No comments explaining *what* code does; only *why*, when non-obvious.

## Testing & verification

- Run `flutter analyze` and `flutter test` before considering a change complete.
- **The machine is shared and small** (7.3 GB RAM, 4 GB swap; other Claude sessions build and
  test their own projects on it at the same time). On 2026-11-18 this repo's full test suite
  (several Dart frontend servers and testers), a LeinaTube build in another session and seven
  Claude processes filled RAM and swap; the kernel killed the Claude app and the desktop froze
  until a reboot (the machine's own notes, outside the repo). Run
  `tool/check_resources.sh` before every Gradle build **and** before the full `flutter test`; on
  exit 1 (never pipe it through `head`: that hides the exit code, or with `pipefail` fails by
  itself) don't start — show the user its output (it names each heavy process's folder) and let
  them decide; never kill processes that aren't this session's. One heavy thing at a time: no
  tests or analyze while a build runs. `OK` only describes that moment: another session's compiler
  started beside a build and the kernel killed the Claude app again (2026-12-24), so also check that
  none runs (`pgrep -f "cc1plus|ninja"`) and build in a capped unit of its own (the
  `run-on-physical-phone` skill, step 3).
- Tests waiting for real background work (files, SQLite, isolates, a local HTTP server) wait
  for the condition with `waitUntil` / `pumpUntil` from `test/support/waiting.dart` — never a
  fixed number of short sleeps: with the whole suite in parallel on this machine those timed out
  at random (a different test failing each full run). In a widget test wait for what the screen
  shows, not for a notifier's field: `PlaylistLibrary.load` sets `playlists` before its second
  query and its `notifyListeners`, so waiting on the field let the test check the screen too
  early (and `find.text` also matches an open dialog's `TextField`). Work a widget started
  (in the test's fake time) moves only while frames are pumped: wait for it with `pumpUntil`,
  never `runAsync(() => thatFuture)` (it hangs), and let it finish before `tearDown` deletes
  its files (else "disk I/O error" after the test, only with the whole suite running).
- A wait whose text never comes doesn't fail: `pumpUntil` gives up after 30 s and the test goes on.
  A list's row below the 800×600 test screen is never built, and a `tap` on something off screen
  only prints a warning — one test "removed" a song that way for weeks without removing it. Wait
  for a row that is on the screen (or set a taller `tester.view.physicalSize`), and `expect` the
  change itself after the wait; a passing test that takes over 30 s is this.
- A test that plays a song gives `PlayerController` a fake `backend:`: the real one has no plugin
  in tests, so the song fails and is looked for on YouTube, whose retry timer now and then
  outlives the test ("A Timer is still pending" — a random failure).
- After `tester.scrollUntilVisible(…)` call `await tester.pump()` before tapping what it found:
  it ends with an `ensureVisible` jump but draws no frame, so `tap` aims where the last drag left
  the widget. Where that is can depend on the screen's content — the listening stats test
  failed only at 12:xx (a drag starting on the hour chart's bar lost its touch slop to the
  bar's `Tooltip`, leaving the card under the app bar).
- For UI changes, actually run the app and look at it — a green test suite does not confirm the
  screen looks right. Use the `run-on-physical-phone` skill (release build on the USB Huawei, with
  the Gradle memory precautions; the Huawei is for debugging only, so a build with temporary
  probes may stay on it) or `share-build-tailscale` for the user's Pixel 7a; check screens
  with `adb exec-out screencap`. Before each tap of a series check that this app is on top
  (`dumpsys window | grep mCurrentFocus`): a song only the YouTube app can play opens it, and blind
  taps then landed on an ad and in a shop's offer. For quick "Następny" / "Poprzedni" use
  `input keyevent 87 87 87` / `88 88`, which can't open another app. A green frame around the screen after `input keyevent` / `input
  text` is Android's focus highlight, not the app; a tap clears it. A grey band across a row at the same
  height in every screenshot is the hover of the mouse cursor resting in scrcpy's window. To check a gesture mid-way, hold it with
  `input motionevent DOWN/MOVE … ` and screenshot before `UP` (each adb call takes ~0.2 s, so
  apps with long-press menus — Spotify — read it as a long press). `uiautomator dump` hangs on screens with running animations
  (e.g. while music plays) — use screenshots there. The Huawei runs Android 10, so background
  restrictions of Android 12+ (foreground-service starts, app freezing) only show on the Pixel;
  it can be reached remotely over Tailscale with wireless debugging (the user pairs; the pairing
  and connect ports are random — `adb mdns services` lists them, else scan 30000–49999 with `nc -z`).
  Pair and connect with the SDK's `~/Android/Sdk/platform-tools/adb`, not the Debian `/usr/bin/adb`
  (34): with that one the connection stays "offline" (TLS `CERTIFICATE_UNKNOWN`), and a pairing
  made with it isn't accepted by the newer one. The Pixel turns wireless debugging off by itself
  after a while (e.g. during a ~9 min build) — the user switches it back on, no new pairing.
  Notification / lock-screen controls are tested from adb: `cmd media_session dispatch
  pause|play|next` (Android 10 lacks it — `input keyevent KEYCODE_MEDIA_PAUSE`), then
  `dumpsys media_session` for the state (on the Huawei `KEYCODE_MEDIA_PLAY` may pause a playing
  song, so check the state after each press). A new activity on the engine music kept alive (the
  user swiped the app away, or Android dropped it) is reproduced by `am stack remove <taskId>`
  (`am stack list`) while a song plays, then opening the app again — the Dart routes survive,
  native per-activity state doesn't (Back's callback was lost that way — `MainActivity`). A scheduled start is tested with the app killed by
  `am kill <package>` after Home (`am force-stop` would cancel Android's alarms too) and the screen off;
  the time picker's dial rounds minutes to fives, and `dumpsys alarm | grep triggerTime` shows what's set.
  It needs Android 14+'s "Powiadomienia pełnoekranowe" permission, which the Pixel doesn't give a
  sideloaded app by itself: without it only the "Zaplanowana muzyka" notification shows (logcat:
  `Background activity launch blocked`), so the start screen asks for it and warns. Take it away
  for a test with `appops set --uid <package> USE_FULL_SCREEN_INTENT deny` (the package mode alone
  doesn't count) and give it back with `allow`. The
  Huawei has only a swipe lock: wake it (`input keyevent KEYCODE_WAKEUP`) and unlock it with
  `input swipe 540 1800 540 600 300` rather than waiting for the user. It also shows no app logs
  (`logcat -s flutter` stays empty) — diagnose there from the screen. On the Pixel the `main`
  logcat buffer keeps only a few minutes, so a problem from earlier is gone from it: read the
  app's own log (Synchronizacja › Raportowanie błędów › Telefon › Dziennik błędów, `uiautomator dump` gives its text) and
  the sharing server's journal (`journalctl --user -u musicdatabase-share.service`), which shows
  what the phone asked for (`HEAD` + `GET /library/<id>` = the song streamed; two `GET` 206 alone
  = only its cover read); `dumpsys media_session` and `dumpsys audio` (players created and
  released) show where playback stands. The release build allows no
  `run-as`, so the app's files can't be read over adb: check its data on screen, or make a backup
  (Kopia zapasowa) and save it locally with Total Commander from the share sheet (it lands in
  `/sdcard/Download/`, pullable). On the Huawei the YouTube app takes a tapped YouTube link
  itself; reach the "Otwórz w…" sheet with `am start -a android.intent.action.VIEW -d <url> -n
  com.shian1000.music_database_app/.LinkChooserActivity`; the same with `-a
  android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT <playlist link>` imports
  (or re-imports) a playlist, as sharing it from YouTube does. A stored playlist track's title and
  artist change only by a re-import — a parser fix doesn't reach tracks saved before it.
- The user's MusicDatabase `sharing_server.py` (systemd service) listens on port 8002 on both the
  Tailscale and LAN addresses. Run test servers on another port and stop them by their own PID —
  never by "whatever listens on the port".

## Git policy

- Both repos are public on GitHub. Nothing committed may carry this machine's or a user's
  private data — the Tailscale or LAN address, local paths (`/home/…`, `/media/…`), drive or
  host names, account names: write `<tailscale-ip>`, "the owner's account", "the data drive",
  or read the value at run time (`tailscale ip -4`). Such values live only in git-ignored local
  files (user's rule, 2026-10-21); what stays on this computer only may keep them.
- This is a separate git repository from `MusicDatabase`; do not assume shared history or try to
  reference `MusicDatabase` commits from here.
- Only commit when explicitly asked. Do not push to any remote — the user pushes via their own
  IDE (VS Code or Android Studio).
- Never `git checkout <file>` (or `git restore`) to drop `dart format` noise in a file: it also
  throws away the session's uncommitted edits to it (it once wiped `PlaylistLibrary.rearrange`).
  Format only the files you changed instead.

## Topic notes (`docs/agent-notes/`)

- [`theming.md`](docs/agent-notes/theming.md) — themes (Dummify built in, the rest downloaded from `LeinaThemes`), `context.palette`, how to add
  one.
- [`local-library.md`](docs/agent-notes/local-library.md) — phone music scan, matching files to
  MusicDatabase (tags first — user's decision), `local.db`, search availability (incl. YouTube
  links), playback order, crossfade (two players), playback limits.
- [`youtube.md`](docs/agent-notes/youtube.md) — YouTube search methods, the lite matcher and its
  benchmark, NewPipe playback (build requirements, 403s), remembered matches, "not found" and
  removed videos, server-wins rule, the audio cache (why it downloads in 1 MB ranges), links
  given to the app and the native "Otwórz w…" sheet (incl. "Zapisz na później"), making a YouTube
  playlist (Google Cloud clients, signing key SHA-1, daily limit), what's not done.
- [`playlists.md`](docs/agent-notes/playlists.md) — Biblioteka playlists: `local.db` tables,
  YouTube import (fetching, title parsing, recognising songs by video first), Spotify import (the
  embed page, 100-track limit, albums, track links), searching playlists (Spotify key / anonymous web-player search
  and its changing hash), previews, sharing, adding songs (phone-made playlists only), phone-only
  folders, R8 rules.
- [`covers.md`](docs/agent-notes/covers.md) — album covers: sources and their order, matching,
  rate limits, the cover cache, the MusicDatabase hand-off, playlist/mood collages and picked
  covers, last start's covers shown at start (`StartupCovers`).
- [`startup.md`](docs/agent-notes/startup.md) — what a cold start does and why in that order
  (sqflite's one thread, MusicDatabase's files read with `sqlite3` in isolates, lazy search texts,
  playlists after the queue, Home keeping its layout),
  the ideas left for later, and how to measure a start on the Huawei.
- [`signing.md`](docs/agent-notes/signing.md) — the release key (outside the repo,
  `android/key.properties`), why it must never change, its SHA-1 in Google Cloud.
- [`releases.md`](docs/agent-notes/releases.md) — making a GitHub release (tag `<version>+<build>`)
  and the app's update check (`tool/release.env`, once a day, dialog, APK via the browser).
- [`localization.md`](docs/agent-notes/localization.md) — the UI's languages: ARB files, the
  global `l10n`, key naming, plurals, what stays untranslated, the Kotlin side.
- [`nearby-music.md`](docs/agent-notes/nearby-music.md) — Ja › Muzyka w pobliżu: the microphone
  service, the SongRec port of Shazam's signature, checking it against Shazam without a phone.
- [`ui-sizing.md`](docs/agent-notes/ui-sizing.md) — font sizes/spacing are calibrated against the
  reference app; why there's no screen-size scaling.

As the app grows other non-obvious subsystems (networking layer, caching, auth), add a short note
per topic there rather than growing this file indefinitely.
