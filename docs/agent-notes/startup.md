# App start

What a cold start does and why it's ordered so. Measured on the Huawei (Kirin 710, Android 10);
the Pixel is faster but has the same shape.

## Where the time goes

Times from Dart's `main` (the process starts ~0.6–0.7 s earlier: Android, the Flutter engine,
plugins — not looked into yet):

| | |
|---|---|
| first frame, the saved song already in the mini player | ~0.3 s |
| tag.db's moods read | ~0.4 s |
| `SongCatalog` ready (music.db + files.db) | ~0.7 s |
| `YouTubeLibrary` read (local.db) — now the last one the queue waits for | ~0.9 s |
| the frame with the restored queue (heart, the queue's real hits) | ~0.95 s |
| playlists read | ~1.8 s |

Before this work the mini player came at ~4.9 s. Each step below was found by measuring, not
guessed — measure again before moving things.

## Why it's slow at all: one queue, one thread

- **sqflite on Android has one worker thread for every database** (`SqflitePlugin.THREAD_COUNT
  = 1`): music.db, files.db, tag.db and local.db reads all wait in one queue. Every result row
  also crosses the platform channel as a map with its column names and is decoded on Dart's
  main isolate. Many loads started at once in `initState` make each other late.
- **Dart work on the main isolate blocks everything else**, the frames and the delivery of other
  queries' results alike. Building the catalog's 6.6k songs used to take ~1.9 s that way; reading
  every playlist's tracks ~1.2 s.

## What's done about it (keep it)

- **The saved song shows before anything is read** (`QueueSession.showSaved`): the session keeps
  what the player showed (`shown` in `playback.session`: names, Latin forms, version, cover
  request) and `restore` puts the real queue in later. "Odtwórz" tapped meanwhile waits for it.
- **`CatalogSong`'s search texts are lazy** (`_normalizedTitle`, `_normalizedArtists`,
  `_fieldTexts`): `normalizeForSearch` ran ~12 times per song with three regexes each while
  loading. Each is separately lazy — `_byTitle` (name matching) needs only the title.
  After the queue is back (`_restoreSession` in `main.dart`) `SongCatalog.prepareSearch` builds
  them all in an isolate: the main isolate only gathers each song's raw fields, 1000 songs per
  event-loop turn (~80 ms in all on the desktop), and the result is used only if the songs, the
  "Szukaj w" fields and the moods haven't changed meanwhile. Without it the first query after
  a start took ~3 s on the Huawei (23k songs); with it ~150 ms. The closure given to
  `Isolate.run` must not touch `this` (it would copy the whole catalog in) — hence the static
  `_prepareTexts`. Nor may it be written inside an `async` method: there the closure takes
  along every variable kept across an `await`, the catalog too — the song radio's first version
  blocked the main isolate 80–170 ms on the desktop sending one list that way; each `Isolate.run`
  goes in a small static function given only what it sends (~2 ms; `radio_sources.dart`). The
  radio's per-song features are built the same way once per music.db read
  (`SongCatalog.derivedLater`, 500 songs per event-loop turn, each text field of all songs sent
  as one joined string). Measure against a real music.db with
  `SEARCH_BENCH_DIR=<folder with music.db and tag.db> flutter test test/search_benchmark_test.dart`.
  `normalizeForSearch` is one pass with a per-character class memo rather than four Unicode
  regexes (~6× faster; verified identical on every name of the 2026-12 music.db).
- **music.db, files.db and tag.db are read with the `sqlite3` package (FFI) in background
  isolates**, not through sqflite (`_CatalogReader._readInBackground`, `MoodLibrary._readTagDb`):
  no platform channel, other cores, the main isolate free (it stayed under ~30 ms late through
  the catalog's read), and sqflite's queue left to local.db. music.db is opened once for all its
  tables (one `sqlite_master` query tells which exist); files.db is read in an isolate of its own
  meanwhile (150 ms alone); the songs are built in the isolate and come back without a copy
  (`Isolate.run` ends with `Isolate.exit`). A background isolate's `debugPrint` doesn't reach the
  error log: errors come back with the result and are logged on the main isolate.
  The package's build hook downloads a prebuilt `libsqlite3.so` per ABI (its hashes pinned in
  the package; ~1.7 MB each in the APK). It is 16 KB-page aligned like Flutter's own libraries,
  as phones with Android 15+ may need — after upgrading `sqlite3`, check again:
  `llvm-readelf -lW lib/arm64-v8a/libsqlite3.so` (LOAD align `0x4000`) on the unpacked APK and
  `zipalign -c -P 16 -v 4 <apk>`.
- **Only read-only files go through `sqlite3`.** `local.db` stays with sqflite only: the package
  bundles its own SQLite, and two SQLite copies in one process writing one file can corrupt it
  (their POSIX locks don't see each other — sqlite.org/howtocorrupt.html). music.db, tag.db and
  files.db are never written by the phone (`DatabaseSync` swaps whole files).
- **Playlists are read once, after the queue is back** (`_sessionRestored` in `main.dart`): read
  before the catalog they cost as much as again after it (`_catalogChanged`) and held the queue up.
  `PlaylistLibrary.sync` reads them again only when it changed something (`_syncChanged`). The
  start-up syncs (playlists, moods, folders, listens, saved songs, later links) also wait for the
  restore — and for the frame showing it (`endOfFrame`): the playlists' read keeps the main
  isolate busy ~0.5 s and held that frame up.
- **Home keeps its layout while reading**: stores have `loaded`; a row still being read that was
  shown last time (`HomeLayout.lastShown`) keeps its place (`_HomeSection.reading`); an empty row
  is hidden only once read.
- **Home's first cards and the mini player show last start's covers** (`StartupCovers`, in
  `covers.md`), and Home's cards their remembered texts until music.db is read — a card is
  matched by the song's kept key (`TrackRef.key` of the history / saved entry), never by its
  names: those change as music.db loads (a video's title, then music.db's).

- **`SongCatalog.findByName`'s answers are kept** per music.db file (its time and size — not
  `DatabaseSync.lastSync`, usually not read yet when the catalog loads) and build (`BUILD_TIME`,
  set by `tool/build_release_apk.sh`; without it only in memory), in `name_matches.json` beside
  music.db. Every reading of the playlists looks up each track music.db lacks by name
  (`_linkByName`, then `_songOf` again); the first lookup builds the name indexes. Measured
  2026-12-16 on the Huawei: 9.4 s of a frozen screen on every cold start and ~3 s on every
  return to the app (the resume's playlist sync reloads them) — on the Pixel the queue opened
  with a 0.66 s stall after coming back. With the kept answers: neither. The same file keeps
  `findByLibraryFile`'s answers (key: artist, title, seconds), dropped when files.db is another
  file (`files`) while the names' answers stay.
- **Names with no kept answer are looked up in a background isolate** (`findByName(orLater:
  true)`, the default of `playlistSongByName` — what is only shown or linked by itself):
  `_matchInBackground` reads music.db (and files.db) again there and builds the indexes there.
  Its 13.7 s (455 names, Huawei, 39k songs, 2026-12-17) were: reading music.db 2.3 s,
  normalizing names 2.0 s (both done once already on the main isolate), the title-core indexes
  — their cores (`titleCoreKey`, the costly part) are now worked out once per song
  (`CatalogSong._titleCores`), 2.4 s saved —, artists' names 1.2 s, the lookups themselves
  1.6 s. `looseLatinKey` is only ~0.8 s: not worth a rewrite that must give the same keys;
  carrying answers over to a changed music.db would save little (the indexes are needed for
  any one name), so neither was done (user agreed). With the recorder on, each step shows as
  `isolate: …`;
  until the answers come (`notifyListeners`, `nameMatchesVersion`, which reloads the playlists
  and relinks moods), such a track shows as not in music.db. So a new music.db's first start no
  longer freezes either. What the user waits for asks without `orLater` (a song list import,
  `songOfListedNames`; imports and phone files call `findByName` directly). Tests wait with
  `SongCatalog.namesLookedUp()` — also in a `tearDown` that closes local.db, else the reload
  the answers start hits a closed database.
- **YouTube videos are recognised in an isolate too** (`SongCatalog.readVideos`, awaited before a
  list of videos is shown; rows then ask `readVideo`, which only looks the answer up). Wyszukaj's
  rows used to call `findByVideoTitle` while they were drawn: the first one built the name indexes
  on the main isolate, 6–7.5 s of a frozen Huawei (error log's recorder, 2026-12-23, 40k songs).
  The isolate (`_VideoReader`) stays for 2 minutes after the last question, and
  `prepareVideoReader` starts it once a query is typed (with YouTube search on): getting ready
  takes ~10 s there, a question after that 0.2 s. Something new that shows or
  recognises videos awaits `readVideos` first.
- **A downloaded file is read again only when it's another file** (`DatabaseSync.fileVersion`:
  time and size): `SongCatalog` (music.db + files.db) and `MoodLibrary` (tag.db) used to compare
  `DatabaseSync.lastSync`, and `DatabaseSync` notifies for much more (a sync starting or
  failing, a setting) — at start, with `lastSync` still `null` at the catalog's load, any such
  notify read the whole catalog again. A server download whose bytes equal the phone's copy
  (`DatabaseSync.sameContent`) keeps the old file, so an unchanged music.db costs nothing: before,
  each such "download" meant ~2 s reading, ~3 s `prepareSearch`, the playlists twice (0.5 s
  blocked) and 10–13 s of name matching. Something new reading these files keys on
  `fileVersion` too (or `SongCatalog.loadedDatabase`), never on `lastSync`.
- **Moods change song search's texts only for the songs whose moods' names changed**
  (`MoodLibrary.onMoodNamesChanged` → `SongCatalog.moodsChanged(ids)`); every mood sync used to
  drop them all, and the first search then rebuilt them on the main isolate (~0.2 s).
- **Home's recommendations are worked out only while Home is shown** (its tab, the app resumed):
  ~0.1 s each, growing with the plays, and they used to run at every song change in the
  background. The resume's syncs run once even when a new activity reports "resumed" twice.
- **What a screen shows from all the songs is worked out once per music.db read**
  (`SongCatalog.derived`): Wyszukaj's "Przeglądaj" counts and genres, Home's "Nowe w bazie" were
  ~1 s of `build` on every rebuild (start, coming back). Something new in a `build` that goes
  over `catalog.songs` goes through it.
- Measured after both (cold start, Huawei): no stretch of the main isolate ≥ 70 % busy longer
  than 0.2 s; coming back: ~0.8 s of work spread out, none in one block (was 3.5 s, 1.1 s at once).

Not done: the history isn't read before music.db — it would delay the queue, and its row keeps
its place anyway.

## Ideas not done yet (discussed with the user)

The user will say when: restore the queue from its own songs (`WHERE id IN`) before the whole
catalog; local.db's start-up reads ordered by what the queue needs (the YouTube library first;
covers and the history show remembered stand-ins anyway); move the playlists' read (~0.5 s of
main-isolate work), recommendations and stats off the main isolate; a profile build with a
Perfetto trace to see the engine's start before Dart.

## Measuring

- **The performance recorder** (Synchronizacja › Raportowanie błędów › Telefon › Problemy ›
  "Rejestrator wydajności", `perf_log.dart`, off by default) keeps the last 30 min — slow
  frames (≥ 40 ms, UI / raster), the main isolate blocked (≥ 100 ms, a 250 ms timer's
  lateness), local.db's `SELECT 1` (≥ 300 ms), named steps, a 10 s summary (screen, music,
  memory) — and 7 days of stalls ≥ 1 s with their 10 s before; "Zgłoś problem" includes it.
  Wrap a suspect step in `PerfLog.span` / `spanAsync` (free while off); an isolate has no
  recorder — `PerfLog.collectSteps()` there and `PerfLog.steps()` with what it sends back.
  On the Huawei read the report with `uiautomator dump` of Zgłoś problem's preview (its text
  attribute is single-quoted). Leaving the app with Back on the root while music is paused
  ends it: the next open is a cold start.
- **A profile build with the Dart VM's CPU profiler** shows which functions hold the main
  isolate (2026-12-16). Build it like the release one but `--profile` (same `--build-number`,
  dart-defines and `BUILD_TIME`), then sign it with the release key (`apksigner sign` with
  `android/key.properties`' store, alias and passwords passed as `env:`): it then installs over
  the release app with `adb install -r`, keeping its data (Flutter signs `--profile` with the
  debug key). The profile build prints its VM service URL to logcat even on the Huawei. The
  engine is made by audio_service, so intent flags (`--enable-dart-profiling`) never reach it:
  `adb forward` the port and, with `package:vm_service`, `setFlag('profiler', 'true')` and
  `setVMTimelineFlags([...])` right after the URL shows (~0.3 s into the start; the timeline
  keeps the engine's events from before), then `getCpuSamples` / `getVMTimeline` (a ring
  buffer of ~6 s — fetch it every 2 s and merge). `getCpuSamples` itself runs on the main
  isolate: don't count its seconds. Judge the main isolate by its share of 1 ms samples per
  100 ms, not by gaps between frames — a still screen draws none.
- The Huawei shows no app logs. Temporary `debugPrint('STARTUP …ms: …')` marks (a top-level
  `Stopwatch` started in `main`) land in the app's own error log; read it with `uiautomator dump`
  (Synchronizacja › Raportowanie błędów › Telefon › Dziennik błędów), newest first, so take a run's lines up to its `main`.
  Never commit the marks.
- Useful probes: a 250 ms `Timer.periodic` printing its lateness (main isolate blocked) and the
  time a `SELECT 1` on local.db takes (sqflite queue busy). For one screen's jank:
  `SchedulerBinding.addTimingsCallback` logging frames over ~40 ms, a mark in a post-frame
  callback after the suspect step, and global counters of `SongTile` builds / `SongCover`
  lookups — they showed the playlist's jump to its bookmark building 473 rows in one frame.
- The Huawei has no `screenrecord`. `adb exec-out screencap` (raw, no `-p`) takes a frame every
  ~0.7 s; PNG ones every ~1.2 s. Convert the raw ones with the 12-byte header (width, height,
  format) skipped.
- A measured start: run the app once and press Home (the session and Home's remembered rows and
  covers are saved then), `am force-stop`, then start.
