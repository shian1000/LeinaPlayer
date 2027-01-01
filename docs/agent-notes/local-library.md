# Phone library, search and playback

Covers `lib/src/data/local_library.dart`, `song_catalog.dart` (and its parts
`song_catalog_reading.dart`, `song_catalog_matching.dart`), `combined_search.dart`,
`text_normalizer.dart` and `lib/src/playback/`.

## Matching phone files to MusicDatabase

- Artist/title of a file come from its **tags first, the file name only when tags lack a title or
  an artist** — the same rule as MusicDatabase's mp3 import. Decided with the user even though it
  means a file named "Atrapa - Do usuniecia.mp3" tagged as Johnny Cash matches Johnny Cash.
  Don't flip it to filename-first.
- The file-name fallback ports the first two stages of MusicDatabase's `split_artist_title()`
  (spaced ` - `/` – `/` — `/` _ `, then bare `-`/`_`/`~`). Names with neither (e.g. double
  spaces) get no artist and show as "Nieznany wykonawca"; that's inherited, not a bug here.
- `normalizeForSearch()` folds what MusicDatabase's `normalize()` folds, Greek and Cyrillic
  too ("Вахтёрам" = "вахтерам", "й" = "и"; the table is generated from Python's `unicodedata`).
  `local.db` keeps keys made by it (`mood_tracks`, `youtube_track_matches`, `youtube_not_found`,
  `cover_lookups`): a change to what it folds needs a schema version that makes them again
  (`_renormalizeKeys`, version 24), or old rows are never hit. Code spelling Cyrillic in Latin
  letters does it before normalising (`Outbox.cleanSenderName`): after it "Цой" is "tsoi".
- Matching is `SongCatalog.findByName`: first `findExact` — normalized title equal **and**
  normalized artist equal to one of the song's artists, the whole "A feat. B" label, or an
  artist synonym — then without feat. credits, in the title (music.db keeps them out of
  `songs.title`) or in the artist (`withoutFeatCredits`; uploads credit the guest there:
  "Organek feat. Ralph Kaminski" is music.db's "Ørganek"), then a joined credit — "Dawid
  Podsiadło i Kaśka Sochacka", split by `artistCreditParts()` with MusicDatabase's separators,
  "i"/"and" included — only when the song credits every part (so "Simon & Garfunkel" can't
  wander), or the song's artists' names side by side with no separator ("Fisz Emade Tworzywo",
  the trio's channel, once an artist of its own in music.db before it was split — a re-import
  matching anew lost the old link), then artist and title swapped (fan uploads titled "Title -
  Artist"). A version's marker ("(Live)") is never dropped. An artist matches with a leading
  "The" either side not counting ("Velvet Underground" is "The Velvet Underground" —
  MusicDatabase's `name_key()`).
- Last of all (`SongCatalog._byTitleCore`, lite `find_song_loosely()` of MusicDatabase's
  `LocalSongMatcher`): the song of that artist whose title has the same core (`titleCoreKey()`
  in `youtube_playlist.dart`, lite `_title_core()`, on both sides): every bracket dropped,
  trailing junk, a leading "The" and the words standing for "&" too — "The Foggy Dew" is "Foggy
  Dew", "Sound & Color" "Sound And Color", "Ill Ray (The King)" "Ill Ray". A title with a
  version's marker, a release that isn't upload junk ("(Radio Edit)"), a cover credit or "Full
  Album" has no core, so it never meets the studio song this way; songs that are a version, a
  project's or a full album aren't looked at, nor names reading a project. Then the same in
  loose Latin letters (`looseLatinKey()`, the YouTube matcher's `_loose`), the artist's every
  name too: "Khrystyna Soloviy" | "Trymai" is music.db's "Христина Соловій" (Latin form
  "Khrystyna Solovii") | "Тримай" ("Trymai") — MusicDatabase's artist lookup takes a name that
  similar. Since 2026-12-01 (playlist "Download (2018.10)": 69 of its 99 tracks "outside the
  database" were music.db songs) a "(Bonus track)" is dropped there too, as MusicDatabase does;
  on playlist "Ibis" (2026-11-11) a bonus track was a different recording (262 s vs 215 s), so
  such a track may be taken for the album one.
- Playlist of 2026-12-02 (60 of 90 tracks "outside the database", most of them music.db songs)
  added these after the exact steps (`_pastExactNames`, also `findByVideoTitle`'s tail):
  with the exact title, a band named after the artist (`_byLeadArtist`: "Krzysztof Klenczon" is
  "Krzysztof Klenczon I Trzy Korony", the part before the first "i / and / & / +" of the song's
  artist's name, two words or more — "The Ball" stays apart from "The Ball & Chain") and an
  artist followed by a channel's junk word (`_byNameWithJunk`: "Miki Matsubara Official "stay
  with me"" is 松原みき by her Latin form; official / vevo / topic / channel, one song only —
  Rainych's cover of the same title isn't hers). Then the cores, also with spaces left out for
  eight letters or more (`_spacelessKey`: "rokenrol" is "rok en rol", same artist); a title
  censored with "*" (`_byCensoredTitle`: "hu***y" is "Hujozy" — each run one letter or more,
  only the artist's own songs, three letters not censored, one song only; a "?" before a letter
  is one lost letter, "?adna" is "ładna"); last, names an older
  import split at a title's dash (`_byJoinedNames`: "В Питере" — "пить" is Ленинград's "В Питере
  — пить"; the song's title must have the spaced dash, one song only, and an artist music.db
  knows must be credited by it). "〜", "～" and "/" between a title's parts are all a space once
  normalized, so "真夜中のドア〜stay with me" already is "真夜中のドア/Stay With Me". An artist's
  `artists.synonyms` ("Виктор Цой" on Кино) count as before. `titlesToMatch()` also drops
  "(Full Ukrainian Version)" / "(Full Version)" (`readVersion` alone reads an `other` version),
  a release year after a dash, block-letter art and a collaborator glued before the title
  ("Bregovic -Byłam Różą", `gluedCollaborator`).
- Playlist "Preuzimati (2019-10)" (2026-12-11: all 26 tracks "outside the database" were
  music.db songs without a link) added, after those: a title that is a known artist's one song
  plus upload junk (`_byTitlePrefix`, `titlePrefixReadings()`: cut at " - ", " -", "(", "[",
  ": ", " ft." or before a junk word — "Hora Din Moldova - … Eurovision 2009", "-The Long Face
  -Icelandic …"; core of 4 letters or more, one song only, never when the title or the cut-off
  rest reads a version: "Superstition (Todd Terje Edit)" stays apart from "Superstition"; a part
  before the dash that is the artist's album is no title — `_afterAlbumName`).
  Then, only when the cleaned artist is one music.db knows, other readings of the artist
  (`_byOtherReadings` / `_artistReadings`): a Latin gloss in brackets dropped
  (`withoutLatinGloss`: "Тінь Сонця (Tin' Sontsya)"), junk after ":" / "|" / " -" ("Kollektivet:
  Music Video"), an artist with its title in quotes ("JENNIFER PAIGE 'CRUSH'"), and the first
  name of a joined credit ("Fkj & Tom Misch" — not when another name of it is a known artist:
  "Tiësto & The Weeknd" stays unmatched). For an unknown artist (a channel): a known artist's
  whole name at the title's start or end, or a cover credited to a known performer in a final
  bracket (`_byArtistInTitle`: "12 Aria Skoluby (…) Stanisław Moniuszko", "Африка (… Cover)
  [UkrTrashDub]"); last, the one song of the whole catalog with that title core
  (`_byDistinctiveTitle`, MusicDatabase's `is_distinctive_title`: 3 words and 15 characters at
  least, and refused when the given artist shares a word of 3+ letters with the song's artist,
  so "The Ball" / "Golden Sun 2 Soundtrack" / "Krzysztof" stay apart). Known trade-off: an
  unknown uploader's cover with a distinctive title is taken for the original. That title-only
  guess is `findByName`'s only (playlists, files, Spotify) — `findByVideoTitle` never uses it.
  Playlist "Czornobajiwka" (2026-12-22, 11 of 12 "outside the database" were in it) added to
  `findByVideoTitle`: a title saying only what the upload is ("videoklip", "Polish song about …")
  is the one song titled as the artist part (`_byDescribedTitle`, 7+ letters); the channel's own
  cover before the original (`_byChannelsCover`, "the_miracle_aligner"); "F**K" on "Release -
  Topic" the one song censored at the same letters ("_" in a file name's title = "*", which also
  settles two fitting songs in `_byCensoredTitle`); '("The Hanging Tree" cover)' names a title, so
  it is tried without. Also: an unknown artist's guests count when they are the song's every main
  artist (`_byGuestCredit`), cores drop a leading "A" / "An", "(Director's Edit Version)" is a
  release, `… | Artist - "Title"` and "A || B - Title" are read by `parseYouTubeTrack`.
  `_byJoinedNames` also takes a stored title whose last part is quoted ('Intro Theme "This
  Life"').
- Versions (music.db's `songs.version_kind` / `version_label` / `version_of`, MusicDatabase's
  migration 0022 and ADR-0007) are rows of their own titled **without** the marker, so the
  normalized title alone would match the studio row and the live one alike. `findExact` asks
  `SongCatalog._titled` (lite `songs_for_entry()`): a title whose marker names a version
  (`readVersion`, `version_names.dart`, lite `read_version()`) matches only versions of that
  kind — the same marker first ("Live at Opener"), then rows still titled with the marker, then
  other markers of the kind; a title without one never matches a version — except one with
  the marker run on, no bracket or dash ("Dancing Shoes KAMP! REMIX", a YouTube title):
  `readVersion` can't tell where the title ends, so it names the version whose title and marker
  together normalize to it, after any row titled so. A release's marker
  ("Radio Edit", "Album Version", "Remastered", "Bonus track") is no version, and a plain
  "(Version)" narrows nothing (a version with that marker, else a row titled so). "Ver." reads
  as "version" (`versionMarkerKey`), "(UK Radio Edit)" as a release. Before 0022
  the columns are missing and there are no versions.
- Projects (music.db's `songs.project_id` and `projects` dictionary, MusicDatabase's migration
  0019, hand-off `projects-for-musicdatabaseapp.md`): a Tiny Desk / Męskie Granie recording is
  a row of its own titled like the studio song, `CatalogSong.project` its name. `findByName`
  first reads the project the names say (`readProject`, `project_names.dart`, lite
  `read_project()`: whole dictionary spellings only, a bracket left with only numbers goes too —
  "(Męskie Granie 2018)"; an artist set apart from it, "Kaunas Acoustics : Liūdni slibinai",
  loses it; one only containing it, "Męskie Granie Orkiestra 2016", keeps it; a channel as the
  artist, "NPR Music", leaves who plays in the title; a lone capital "I" right next to the
  spelling is a "|" typed by hand — "The Dø I A Take Away Show" — and "show" names a whole set
  like "concert" / "session"), cuts it out, and `_titled` takes only
  that project's rows — names naming none take only rows of no project (lite
  `songs_for_entry(..., project)`). Names that don't say it can't be told apart: folder playlist
  "14. Chersoń" (2026-11-12) has "Nosowska, Igo, Organek, Krzysztof Zalewski - Sobie i Wam" as
  #6585 (Męskie Granie), which by name is the studio #3822 — MusicDatabase asks the owner there,
  so don't guess; the stored `song_id` wins anyway. Before 0019 there are no projects.
- A title ending in junk with no bracket ("… full song", "… ending theme", "… Music Video",
  "HD" — MusicDatabase's `TITLE_JUNK_SUFFIXES`, `stripTrailingJunkSuffix` in
  `youtube_playlist.dart`, port of `strip_trailing_junk_suffix()`; a title that is only such a
  phrase stays) is cut by `parseYouTubeTrack`, and `findByName` tries a title without it after
  the title as it is — playlist tracks keep the title they were imported with. It also tries
  `titlesToMatch()`' deeper cut (junk brackets but the edits, "(Original)", "(Version II)",
  "((Videoclip))", "{Official Music Video}", "[HD Upgrade]", "prod. X", a file's extension
  ("Courante.wmv", MusicDatabase's `MEDIA_EXTENSION_RE`), a bare trailing "lyrics" / "official"
  ("Fast Car Lyrics.") or " - Video" — matching only), and every
  reading once more with the songs' `title_latin` / `other_titles` after their own titles
  ("Shunkan Sentimental" is "瞬間センチメンタル"; `findExact` itself stays own-title only).
  An artist synonym counts one by one from the comma-separated `artists.synonyms`.
- Soundtrack works (music.db's `soundtrack_works`, MusicDatabase's migration 0025, hand-off
  `soundtrack-works-for-musicdatabaseapp.md`): uploads and files credit a song to the film,
  game or anime ("Nana - Kuroi Namida" is 土屋アンナ's "黒い涙" on "Nana OST"). When nothing
  else matched, `findByName`'s last step (`_creditedToWork`, lite `match_work()`) asks
  `SoundtrackWorks` (`soundtrack_works.dart`) whether the artist is a work — a listed name or
  alias as a whole name, a work of a non-single `albums` title ending in a soundtrack word with
  two words or more ("Rio OST" doesn't make "Rio" a film), or a name ending in one — and takes
  the one song of any artist titled so (`songs.title`, `title_latin` or `other_titles`) whose album or artists' names hold the work as whole
  words; several or none: no match. A longer listed work isn't the shorter one ("Persona 5" /
  "Persona 5 Strikers", "Tekken" / "Tekken 3" — `SoundtrackWorks.longerThan`), but "`<work>:
  <subtitle>`" and "`<work> Remastered`" still are: uploads call those by the work alone.
  MusicDatabase's `match_work()` doesn't make this difference yet. `findByVideoTitle` tries it only after the channel
  readings. Without the table only albums and endings make works.
- `text_normalizer.dart` mirrors MusicDatabase's `normalize()`. Dart has no Unicode
  decomposition, so the accent table is generated from Python's `unicodedata`; regenerate rather
  than hand-edit it. One difference: Greek look-alikes in a Latin word ("eΧ dream") are read as
  Latin (`_fixMixedScriptWords`), which MusicDatabase doesn't do yet.
- `tag.db` holds only MusicDatabase's technical markers today ("album_checked", "spellchecked"),
  and the mood columns are empty — that's why neither is a search field.

## `local.db`

- Lives in `<app support>/local/local.db`, separate from the downloaded `database/` folder.
  Table `local_songs`: MusicDatabase's `songs` columns (artist as a name, no artists table), plus
  `file_path` (unique), `main_db_id`, `pending`, `added_at`, `checked_at`. The user said more
  columns will come; bump `version` and add `onUpgrade` when they do.
- A scan drops rows whose files vanished and re-checks every pending row. Pending rows are also
  re-checked, without a scan, whenever another `music.db` has been read
  (`LocalLibrary.recheckPending`, called by `main.dart` on the catalog's changes; once per
  `SongCatalog.loadedDatabase`, names looked up in the background isolate). Scans are only ever
  started by hand, so before that a requested song MusicDatabase had added showed twice in
  search. Without a downloaded `music.db` everything is pending.
- Tags are read in `Isolate.run` (the parser is synchronous). All rows are kept in memory so
  search doesn't hit SQLite per keystroke.

## Device access

- Reading files by path needs READ_EXTERNAL_STORAGE (≤ Android 12; plus
  `requestLegacyExternalStorage` for Android 10) or READ_MEDIA_AUDIO (13+). The screen requests
  both and accepts either.
- "Pobierz" into a folder the user picked (Oszczędzanie danych › Miejsce na pobrane utwory,
  user's choice: any folder, files named "Artist - Title", earlier downloads moved along) writes
  by path, which takes MANAGE_EXTERNAL_STORAGE ("all files access") on Android 11+ and
  WRITE_EXTERNAL_STORAGE on 10 — asked only when a write probe in the picked folder fails. The
  partial file is written in the app's own folder and then moved (copy + delete across storage),
  so the user's folder never shows a half-done song; `MediaScannerConnection` (`scanMedia` on
  the links channel) tells other music apps. The scan skips that folder (the songs would be
  there twice, the YouTube ones untagged). A download whose folder is gone (SD card out) keeps
  its row and comes back when the folder does — only a missing file in a present folder drops it.
- "Pobieraj jako MP3" (Oszczędzanie danych, on by default — user's decision, 2026-11-03):
  after "Pobierz" finishes, a song that isn't MP3 (YouTube's webm/opus or m4a, a server FLAC —
  lossless lost too, user's choice) is re-encoded as CBR 256 kbps MP3 with an ID3v2.3 tag
  of music.db's values (title, artist, album, year, the main genre) and the album cover as the
  app shows it, unfiltered (`AlbumCovers.coverBytes`), and replaces the original under the same name
  (`TrackPlayer.download` → `ServerDownloads` / `YouTubeLibrary.convertToMp3`,
  `mp3_conversion.dart`). Only "Pobierz": the YouTube cache keeps what it played, and songs
  downloaded before the switch stay as they are (user's choice). Natively `Mp3Encoder.kt`
  (`toMp3` on the downloads channel, one song at a time on a background thread): MediaCodec
  decodes, jump3r (`de.sciss:jump3r`, LAME in Java, LGPL — Android has no MP3 encoder, and
  ffmpeg-kit was retired) encodes; jump3r's `lowlevel.LameEncoder` needs javax.sound, so the
  encoder is wired from its `mp3` package the way that class does it. A failed conversion only
  logs and keeps the original; the recording keys (server file id, video id) don't change, so
  the measured loudness still applies. Speed: on the Huawei (Android 10) a song encodes at about
  twice its playing speed (6.5 min ≈ 3 min with the download) — fine under the download's
  foreground service; native LAME through the NDK would be several times faster if it ever matters.
  That is why MP3 has 15 of the 20 parts of a download's circle (`Downloads._run`), and why it
  counts from 0 at once instead of guessing by time first: guessed, the circle jumped to ~90%
  and stood there for the whole conversion.
- "Kopiuj na USB" (a song's menu and the ticked songs' bar, only while a USB drive is plugged
  in; `playback/usb_copy.dart`, `data/usb_storage.dart`, `UsbStorage.kt`) copies songs as
  "Artist - Title" to the folder set in Oszczędzanie danych › Folder na pamięci USB. Android gives
  apps no path of a USB drive (all-files access included, on Android 10), so it goes through the
  system's folder picker and `DocumentsContract`, not `dart:io`; that permission is for one drive,
  so each has its own folder, kept natively (`usb_folders` preferences, not in the backup) by the
  volume's id. No API says a removable volume is USB: it's one that gives the app no
  `getExternalFilesDirs` folder (an SD card does), or whose name says "USB". Android announces
  the USB device seconds before its storage is there, and never that storage, hence the repeated
  looks (`lookSoon`). A song not kept on the phone is downloaded as "Pobierz" does (MP3 when
  that's on), copied and taken off again — audio only cached from playing too, since it's
  webm/opus. A file of the same name and size is skipped, another of that name stays and the new
  one gets " (2)". Written as `.leina-part`, synced
  every 512 KB or more (the progress counts only what's synced: Android takes a whole song into
  memory at once, so the bar jumped to 100% and stood there), then renamed. `Downloads.holdNotification`
  keeps one foreground service over the whole copy.
- On the Huawei test phone the user picked the SD card's Music folder
  (`/storage/2023-3514/Music`), not internal `/storage/emulated/0/Music`.

## Search results and playback

- Results combine MusicDatabase songs (with the phone files linked to them) and phone-only
  pending files. `SongAvailability`: **available** = has a phone file (pending or not) or a
  stored `youtube_video_id`; **potentiallyAvailable** = no video id stored (YouTube search may
  find it); **unavailable** = not on the phone and `youtube_video_id` is MusicDatabase's
  `NO_VIDEO_SENTINEL` ("N/A" — confirmed by hand as not on YouTube; an empty string counts as
  nothing stored). Older `music.db` files without the column are read as "nothing stored".
- Which source plays a song is `SourceSettings.activePlaybackOrder` (user-ordered, only the
  switched-on sources; first source that `SearchHit.playableFrom` wins). `PlaybackSource.server` streams the song's file from
  MusicDatabase's music library (`files.db` → `CatalogSong.serverFile`, `GET /library/<files.id>`;
  [ADR 0010](../decisions/0010-server-files.md)): `TrackPlayer` sends a `HEAD` first so an
  unreachable address is passed over in seconds and "no connection" (queue retries) is told from
  404/503 (queue moves on), and when the server can't play it the next source in the order
  does. So does a phone file that can't play: one gone since the last scan (moved or deleted —
  the scan runs only on request, so `local.db` keeps such files) is dropped from `local.db`
  right then (`TrackPlayer.onPhoneFileGone` → `LocalLibrary.forgetGone`) without being opened;
  one that's there but fails to open is kept. A queue entry still holds its old `phoneFiles`,
  so it tries the gone path (a quick `File.exists`) each time it plays. A new `PlaybackSource` lands in saved orders right after the value it follows by
  default (`_withAll`), not at the end — otherwise YouTube would keep winning. YouTube is searched (`YouTubeSearch`) only on an explicit
  action — the "Wyszukaj na YouTubie" button or tapping a song no source has — never per
  keystroke. YouTube search, matching and playback: [`youtube.md`](youtube.md).
- Snackbars on the search screen use `clearSnackBars()`, not `hideCurrentSnackBar()`: a
  "Szukam…" snackbar shown while another is still visible sits in the queue, so a fast answer
  would otherwise wait behind it for its whole duration.
- `PlayerController` (over `just_audio`) plays one song; `PlaybackQueue`
  (`lib/src/playback/playback_queue.dart`) decides what comes next and plays each song through
  `TrackPlayer` (`track_player.dart`: the source choice, YouTube search and matching — no UI, so
  it also works with the screen off). On `PlayerController.completions` the queue plays the next
  song that can be played; moving on by itself never opens the YouTube app. "Następny" from the
  notification / a headset (`MediaSkip.next`) does the same (`_skipToNext` → `_playOn`), not
  `next()`: `next()` gives up on a song that fails and leaves the player empty — just_audio
  idle, which `MediaSession` reports as loading — so the notification hung on "loading"
  with nothing playing and no message (seen on the Pixel). "Poprzedni" uses
  `PlayerController.currentPosition` (5 s rule, counted from the trim's start). Entries are `SearchHit`s, resolved only when
  played (YouTube stream URLs expire). `just_audio`'s `play()` future completes only when
  playback stops — never await it. So `PlayerController.playing` turns true only a while after
  `play()` returns (when just_audio reports it): don't check it right after starting a song (test
  fakes report it at once and hide this).
- Phone calls: `MediaSession`'s players run with `handleInterruptions: false` and it pauses and
  resumes them itself (`interrupted_players.dart`), comparing the audio outputs at the call's
  start and end: a speaker or headphones gone in between means no resume. just_audio's own flag
  can't be cleared once the player is paused (`pause()` returns early), and Android's "becoming
  noisy" isn't reliable during a call.
- Never pause between songs. A finished song stays "playing" (just_audio keeps `playing` true in
  the completed state) until the queue has started the next one, or calls
  `PlayerController.stopAtEnd` at the end of the queue. audio_service holds the foreground service
  and a partial wake lock only while the session says it plays; the old pause-on-completion
  dropped both for the seconds the next YouTube song took to resolve, and with the screen off or
  the app in the background the phone froze it there — music stopped after a few songs (5–15
  min) until the app was opened again. Seen on the Pixel 7a (Android 17) in logcat: `Background
  started FGS: Disallowed … ForegroundServiceStartNotAllowedException` at the next song, network
  cut off (`UnknownHostException`), then `freezing <pid> com.shian1000.music_database_app`. The
  Huawei (Android 10) never showed it — test background playback on Android 12+.
- "Przenikanie utworów" (Ustawienia › Odtwarzanie, 0–12 s, `SourceSettings.crossfadeSeconds`,
  0 = off). The media session owns two `AudioPlayer`s; `JustAudioBackend` forwards only the
  active one's position / duration / state, and `MediaSession.active` follows it, so the
  notification and the "playing" state never see the song fading out. `PlayerController` asks
  `onNearEnd` (the queue) once per song when `crossfade` is left (at most half the song);
  the queue runs its usual `_advance`, and the `play` it ends with becomes
  `crossfadeTo(track, timeLeft)`: the next song loads on the other player, starts at volume 0,
  takes over, and the volumes cross (sin/cos) until the old one is stopped. A YouTube song that
  takes long to resolve fades over what's left, or not at all if the old song already ended
  (its completion is swallowed while the queue is already moving on). Only automatic moves
  fade: every user pick (`_play` with `allowExternal`) calls `cancelFade` and switches at once;
  a pause ends a fade (old song stops). Checked on the Huawei: `dumpsys audio` shows two
  started AudioTracks of the app for the fade, then one.
- Recording trims ("Pomijaj wstawki przed i po utworze", ADR 0019, `RecordingTrims`):
  `PlayerController.trimOf` (set in `main.dart`, none while the setting is off) gives the song's
  trim, `trim` the part of it its length allows. `play` seeks to the start (`crossfadeTo`'s
  `start` = just_audio's `initialPosition`, so a fade-in doesn't start at 0:00); the position
  reaching the end calls the same `_finished` a real completion does, after
  `AudioBackend.setMuted(true)` — the upload plays on silenced while the next song loads, never
  paused (see "Never pause between songs"); `open` / `stopAtEnd` give the sound back.
  `_checkNearEnd` and the fade length use the trimmed end and length, `seek` clamps into the
  trim, `playedLength` / `completed` keep the listening stats to the heard part. While the
  sheet is open `editingTrim` plays the whole recording. The media notification's own seek
  goes to the player directly and isn't clamped.
- Songs inside a recording ("Utwory w nagraniu", ADR 0021, `RecordingTracklists`): the player and
  the queue know nothing of them, they still play one song. Only `ListeningTracker` (a play per
  listed song heard, none for the recording), `TracklistCard` and `LyricsPanel` (the heard song's
  lyrics, from its start) go by the position.
- "Korektor" (Ustawienia › Odtwarzanie › Korektor and the full player's panel,
  `SourceSettings.equalizer*`, default off): the same `DynamicsProcessing` as the leveling below,
  as its pre-EQ — the effect's config is fixed when it's made and two effects on one session
  could fight, so `VolumeLeveling.kt` always makes it with 10 pre-EQ bands (flat while the
  equaliser is off; band edges halfway between the shown centres 60 Hz … 16 kHz, as
  DynamicsProcessing's bands are ranges, not peaks) and it lives while leveling **or** the
  equaliser is on. The preamp is added to the leveling's gain in Dart; boosted bands are caught
  by the same −1 dB limiter. `VolumeLeveling` sends a dragged slider's changes one at a time,
  the latest winning (`_apply`), and only passes `bands` while the equaliser is on.
- "Wyrównywanie głośności" (Ustawienia › Odtwarzanie, `SourceSettings.leveling` (on by default) /
  `levelingPercent`, 10–100 %): `VolumeLeveling` follows both players'
  `androidAudioSessionIdStream` and puts Android's `DynamicsProcessing` on each session
  (`VolumeLeveling.kt`, Android 9+) as one steady input gain for the whole song (cuts and boosts
  both work, unlike `setVolume`), with a limiter at −1 dB only as a safety net. Done in the
  audio framework, so it costs next to nothing and covers every source and both crossfading
  players. `Loudness.gainDb` = strength × (−14 LUFS − the recording's loudness): a cut in full
  (down to −15 dB), a boost only until the measured peak reaches −1 dBFS (`peakCeilingDb`), none
  when the peak isn't known — so the limiter never squashes anything. A song not measured yet
  plays unchanged (0 dB). No compressor (user's decision, 2026-11-03): the first version
  compressed unmeasured songs and let boosts push peaks 6 dB into the limiter, and both were
  heard as the music ducking in songs with a wide dynamic range; the user wants Spotify
  "Normal"-like leveling — the whole song moved by so many dB, its dynamics untouched. The price:
  a first play with no known loudness isn't leveled, and a quiet, very dynamic recording isn't
  lifted all the way. Loudness is kept per recording, never per song —
  each is mastered differently: `local.db`'s `recordings` table (`recordings.dart`) keyed by
  (`source`, `key`) — a server `files.id`, else a YouTube video id (also when it plays from the
  cache or a download), else a phone file's path (`Recordings.keyOf`). It also keeps the
  recording's length (`duration_ms`: from the measurement, or from the player when a song
  loads — `_rememberDuration` in `main.dart`); rows are filled column by column with
  update-then-insert-ignore, as Android 10's SQLite (3.22) has no UPSERT. `loudness_method`:
  null = not looked at, `none` = tags read, nothing there (still to be measured), `replayGain`,
  `analysis`, `failed` (not retried). Sources, in order:
  - the music scan reads ReplayGain tags (ID3 TXXX, Vorbis comments, APE, Opus
    `R128_TRACK_GAIN`; ReplayGain 2.0's −18 LUFS reference; not M4A — audio_metadata_reader
    skips MP4 freeform atoms), each phone file once;
  - `LoudnessMeasurer` measures everything else the phone has whole — the YouTube cache newest
    first (so the queue's songs cached ahead are measured before they play), downloads, scanned
    files — one at a time, only while leveling and "Mierz głośność na telefonie"
    (`SourceSettings.activeLevelingMeasure`, default on) are on, woken by YouTubeLibrary /
    ServerDownloads / LocalLibrary changes. `LoudnessMeter.kt` decodes with MediaCodec on a
    background-priority thread and computes EBU R128 integrated loudness (BS.1770 K-weighting
    re-derived per sample rate as libebur128 does, 400 ms blocks, −70 LUFS and −10 LU gates),
    the sample peak and the length; checked against ffmpeg's `ebur128` within 0.02 LU at 44.1
    and 48 kHz (60 s of pink noise in ~130 ms on the computer). The meter's inner loop keeps
    the filter state in locals and reads samples in bulk — per-sample calls and array/field
    access were 4× slower interpreted (ART runs it interpreted until JIT kicks in). On the
    Huawei (Android 10) a 3–4 min YouTube song (webm/Opus) takes ~25–33 s while music plays,
    the meter only 1–2.5 s of it: the rest is MediaCodec (an IPC round per small Opus packet),
    not helped by feeding / draining the codec without waits. Fine in practice — songs cached
    ahead are measured long before they play — but a first pass over a big cache takes a while.
  A stream played the first time (not cached ahead) has no value yet and plays unchanged;
  it's measured once it's cached. The gain is set by `JustAudioBackend`'s `onLoading` before a
  song loads on its player, so each of two crossfading songs has its own; a value found while a
  song plays waits for its next play (no jump mid-song). Not in the backup (paths are the
  phone's — `_cacheTables`).
  The decoding (`PcmDecoder.kt`) is shared with the full player's spectrum analyser:
  `RecordingAnalysis.analyse` feeds one pass to the loudness meter, `SpectrumAnalyser.kt` or both,
  as Dart's `measure` call asks (`MeasurementWanted`). The analyser's bars: mono mix, Hann
  window of ~1/16 s (2048 samples at 44.1/48 kHz), a radix-2 FFT on the phone (no library), 16
  log-spaced bands 40 Hz–16 kHz with the power summed per band, −60…0 dB → 0–255, 20 frames/s —
  ~77 KB per 4-minute song, in `local.db`'s `spectra` (`spectra.dart`, a cache: Pamięć podręczna,
  default 200 MB, the longest unshown first; a file that failed has an empty row). Worked out
  only while the panel's analyser is shown (`ThemeController.shownCoverPanelParts`), and while
  the cache is under its limit — past it only the song the panel shows (`Spectra.want` →
  `LoudnessMeasurer.prefer`, which also puts that song first), or every file would push another
  out forever. `SpectrumAnalyser` (the widget) draws them with a `Ticker` (only while the music
  or falling bars move) at the player's position run on with the clock between its reports,
  interpolated between frames. Planned: YouTube's own `loudnessDb` for first plays (if NewPipe
  exposes it), later MusicDatabase's values per `files.id` / `video_id` (they'd win, ADR 0003);
  the lengths aren't shown anywhere yet (`playlistTrackLength` could fall back to them).
- No connection while moving on by itself (`PlayOutcome.offline`, from `isNetworkError` in
  `network_errors.dart`): the queue tries the same song again after 5, 15 and 30 s
  (`PlaybackQueue.offlineRetries`) instead of skipping it — it used to race through dozens of
  songs in a second, each "unplayable" — and then stops on it (`PlayerController.park`: shown
  paused, "Odtwórz" tries again). Only real refusals (a video YouTube won't serve, N/A) skip.
- Queue model: `_history` (played, oldest first), `_current` and `_upcoming`, each entry with the
  origin it was queued from. `_generation` is bumped by every user action so whatever started
  earlier gives up. That holds all the way down: a song is looked for and loaded over seconds, and
  when "Następny" is pressed quickly several are under way at once. `TrackPlayer.play` gets
  `superseded` and asks it (`checkTurn`) after each wait, before anything that plays or opens the
  YouTube app; `PlayerController.play` and `JustAudioBackend` count their own runs and throw
  `PlaySuperseded`. A new way of playing a song (a source, a method) must do the same: just_audio
  breaks off a load when another starts, and taken for a failure that sent the skipped song to its
  next source, over the new one. `_starting` marks the generation still loading: meanwhile the old
  song's end doesn't move the queue on, "Poprzedni" ignores the old song's position, and "Następny"
  outside the app past the last song is ignored (it would call off the last song's load). A song
  picked while another loads waits `skipSettle` (0.3 s) first, so songs passed quickly aren't
  asked for at all. `test/fast_skipping_test.dart`. Caching ahead has its own run counter (a queue edit restarts it in the new order
  without cancelling playback). A queue holds `SearchHit`s as they were when it was filled, so
  `TrackPlayer` re-checks `YouTubeLibrary.matchFor` before playing — otherwise a video found
  while caching ahead would be searched again.
- Kept queues (`SavedQueues`, `saved_queues.dart`; `local.db`'s `saved_queues`, v29): the whole
  queue as gzipped JSON (a queue of all of music.db would pass Android's ~2 MB limit for a row)
  with a small `summary` for the list. The queue playing carries its saved row's id
  (`PlaybackQueue.savedId`, kept in the session's snapshot): while it plays the session is the
  truth and the row lags behind — it's written when the queue is replaced or the app is hidden,
  so read the playing one from `queue.stored()`, never from its row. Writes go one at a time.
  A test makes `SavedQueues` inside `tester.runAsync`: its first future made in fake time never
  completes there.
- Restoring after a restart (`QueueSession`): the snapshot (`PlaybackQueue.snapshot`, songs as
  `TrackRef` JSON) is saved on every queue/player change, every 10 s while playing and when the
  app is hidden; restored once `local.db`, the YouTube matches and music.db are loaded. The
  player only shows the song (`PlayerController.showRestored`) — nothing is loaded until play,
  since a YouTube stream would need the network just to start the app; play goes through
  `PlaybackQueue.playCurrent`, and `PlayerController.play` seeks to the saved position between
  opening the song and starting it (seeking after the start once depended on `playing` and
  silently restarted every restored song from 0:00). Play pressed outside the app (a headset, the
  lock screen) takes the same way through `MediaSession.playRestored`: just_audio has nothing
  loaded yet, so its own play gave no music and an empty notification (or, after `park`, would
  play the song loaded before). While the song loads the session already says it plays
  (`_starting`), as Android 12+ lets the service into the foreground only right after the
  press. Not handled or tried: a press that itself starts the closed app, before
  `QueueSession` has shown the saved song.
- Caching ahead (`TrackPlayer.prefetch`) resolves a stream with the switched-on stream methods
  and downloads it with `YouTubeLibrary.download` (1 MB Range chunks, like the cache while
  streaming). The cache limit used everywhere is `SourceSettings.cacheKeep` (≥ N + 2), so songs
  cached ahead can't push out the playing one before they're played. It starts 5 s after the
  queue last changed (`PlaybackQueue.prefetchDelay`, user's choice): songs added one after
  another (several "Odtwórz jako następny" in a row) used to start a download each, most
  pushed out of the songs cached ahead by the next one, and the finished ones pushed recently
  played songs out of the cache. A download under way is finished, not broken off (user's
  choice). With no connection it stops at the first song (`PrefetchOffline`) until the queue
  next changes. Tests pass `prefetchDelay: Duration.zero` — then it starts at once, with no `Timer`
  left pending at the end of a widget test.
- The NewPipe method-channel bridge is created once per Flutter engine (`MainActivity`
  companion), not per activity: the engine outlives the activity while music plays in the
  background, and the queue still needs NewPipe for the next song.
- Background playback and the media notification come from `audio_service` directly, not
  `just_audio_background` (which shows previous/next only for its own playlist sources, while
  the queue resolves songs one by one): `MediaSession` (`player_controller.dart`, a
  `BaseAudioHandler` owning the app's two `AudioPlayer`s) is created by `AudioService.init` in
  `main()`; it pipes just_audio's events into the notification state and sends previous/next
  presses (`MediaSkip`) through `PlayerController.skips` to the queue. `JustAudioBackend.open`
  sets the notification's `MediaItem` (re-sent with the duration once known, for its seek bar,
  and with the cover once found). It is sent only when one of these changes, so our copy of
  audio_service gives the last one to a service Android created again under the living app
  (`third_party/audio_service/PATCHED.md`), or the notification has no title or cover until the
  next song. The original package hands every `setMediaItem` to Android on a new thread, so a
  burst could land out of order — an earlier item without the cover landing last left the
  Pixel's media player black for the whole song. Our copy sends them through one thread;
  `MediaSession.show` still re-sends the last item alone 0.8 s after the burst, needed again if
  the copy is dropped. Covers are downscaled to 512 px
  (`artDownscaleWidth/Height` in `main.dart`), and `AlbumCovers._writeArt` keeps its last three
  files, since Android reads the file only a moment after getting its path.
  `MainActivity` extends `AudioServiceActivity`; the service/receiver/permissions are in
  `AndroidManifest.xml`. If `AudioService.init` fails, music still plays without a
  notification. While music plays, the
  foreground service keeps Android from killing the app (checked: still playing after 2+ minutes
  locked on the Huawei). It stays in the foreground while paused too
  (`androidStopForegroundOnPause: false`, so the notification can't be swiped away then): a
  service that left it can't come back from the background on Android 12+ (`BFGS denied` in
  `dumpsys activity services`), so music resumed or moved on there played outside it and the
  Pixel froze the app within seconds (`am_freeze … active while frozen`) — and the paused,
  non-foreground service was also stopped as idle (`am_stop_idle_service`). For the same reason
  `MediaSession._state` reports just_audio's `idle` (a song that failed to load) as `loading`:
  audio_service stops its service on idle; only `MediaSession.stop` lets idle through. Failures
  sending the state to Android come out in `AudioService.asyncError`, logged by `main`.
  `android/app/src/main/res/raw/keep.xml` must stay: release resource shrinking otherwise
  removes audio_service's button icons and the notification shows no play/pause/stop.
