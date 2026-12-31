# Playlists (Biblioteka)

Code: `lib/src/data/playlist_library.dart` (`PlaylistLibrary`, scope `PlaylistLibraryScope`),
`youtube_playlist.dart` (link parsing, video title → artist/title), `newpipe.dart` /
`youtube_search.dart` (`YouTubePlaylists`: fetching), `spotify_playlist.dart` (Spotify links,
fetching, title cleanup), `screens/playlist_import.dart`, `screens/playlist_screen.dart`,
`widgets/share_sheet.dart`, `playlist_search.dart` (`FoundPlaylist`, Biblioteka search).

## Storage (`local.db` v3, created/migrated by `LocalLibrary`)

- `playlists`: id, name, owner, `source`/`source_id` ('youtube' or 'spotify' + playlist id),
  created/updated. `PlaylistSummary.link` builds the shared link from these.
- `playlist_tracks` also has `spotify_track_id` (v8; for sharing the song as its Spotify track —
  playlists imported before v8 need re-importing to get it; `play_history` got the same column).
- `playlist_tracks`: (playlist_id, position) key, artist, title, `main_db_id` (MusicDatabase
  `songs.id` when recognised), `youtube_video_id` (always for YouTube imports, never for Spotify
  ones), `duration_s` (what the source said; often empty for songs added from music.db).
- A playlist's length is worked out when reading (`playlistTrackLength`, MusicDatabase's hand-off
  `video-durations-for-musicdatabaseapp.md`): the track's own `duration_s`, else music.db's
  `youtube_video_durations` for its video (its own, else its song's current link), else the
  song's `files.db` `duration_s`. Never written back to `playlist_tracks` (they sync; a newer
  music.db would disagree). Tracks still without one are `PlaylistSummary.unknownLengths`, and
  the header then says "ponad …". `PlaylistLibrary` reloads when a new music.db is loaded.
- Re-importing the same playlist replaces its tracks instead of adding a duplicate — except
  YouTube tracks whose video YouTube removed (below) and songs the user added by hand ("Made
  on the phone" below). Its name stays as it is on the phone (the
  user may have renamed it, ⋮ › Zmień nazwę); there's no flag telling a renamed one apart, so a
  name changed at the source doesn't come through either.
- `youtube_removed` (v9): such a track's video is gone; `PlaylistTrack.playableVideoId` is then
  null, so `playlistHit` shows it with a dimmed icon and it's searched on YouTube like a Spotify
  track (the found video is remembered by artist + title).

## Made on the phone (the queue saved, "Dodaj do playlisty", folders)

Kolejka's app-bar button (`queue_screen.dart`) saves every song it lists, in its order: the shown
"Poprzednie" (user's choice), the song playing, what comes next — songs the queue filter hides
stay out with `PlaylistLibrary.create`:
`source` NULL (nothing to re-import or link to), synced like any other. A track keeps
`main_db_id` and a video only when it has no MusicDatabase song (or a playlist video), so
music.db's own link stays music.db's. A phone file not in MusicDatabase has no column of its own
— it's kept by title + artist and `playlistHit` finds it again (`LocalLibrary.pendingFile`); on
another phone, or once renamed, it's searched on YouTube like a Spotify track.

"Dodaj do playlisty" is a toggle (`togglePlaylist`, the owner's decision): it adds only what a
playlist lacks, and a playlist already holding all the songs (✓, `PlaylistLibrary.playlistsWith`,
an index built by `load` — by song, video, Spotify track, or names for tracks without a song) loses
them (`removeSongs`). This can happen from inside the open playlist, so `PlaylistScreen` reloads when
its summary changes: its tracks' positions go to `removeTrack`, and stale ones would remove the
wrong song.

"Utwórz nową playlistę" makes an empty one the same way, and "Dodaj do playlisty"
(`playlist_picker.dart`, also the selection bar's) appends with `PlaylistLibrary.addSongs`, kept
like `create` keeps them — to any saved playlist, imported ones too (the owner called the old
"phone-made only" rule a bug). In an imported one the tracks get `playlist_tracks.added` (v20):
`_save`'s re-import (`_withAddedTracks`) puts them back after the source track they followed
(the first ones at the start; one whose track left the source moves up to the one before), and
`importYouTube` doesn't check their videos as vanished ones. Removing an added track doesn't go
into `excluded_tracks` (it would drop the source's own track with that video). The mark syncs as
the track's `added` ([hand-off](../handoffs/musicdatabase-added-tracks.md)); MusicDatabase
drops the key until that's built, so `_applyRemote` keeps the phone's own marks when the answer
lacks it, matched by title + artist + ids. The playlist screen's Dodaj chip is on every saved
playlist; Edytuj only on `source` NULL ones (an imported one's order and tracks come from the
source). Edytuj saves with `PlaylistLibrary.rearrange` (kept positions in the new order, the rest
deleted, renumbered through negative positions like `removeTrack`). Sortuj works on every
playlist but only reorders what the screen lists and queues — `_tracks` is kept sorted, so the
indexes the screen hands to the queue and to "Usuń z tej playlisty" stay right; `_ownOrder` is
what Edytuj starts from. "Liczba odtworzeń" counts plays once (`PlayCounts`, `listening_stats.dart`)
and not as songs play: rows moving by themselves would make those indexes stale.
"Losowo" orders by a hash of each track with a stored seed (new on every pick), so reopening the
playlist or adding / removing a song doesn't reshuffle the rest.

"Usuń z tej playlisty" (`PlaylistLibrary.removeTrack`) works in every saved playlist, imported
ones too (user's decision): the tracks after it move up (through negative positions — the
`(playlist_id, position)` key). From an imported playlist the track's video id (YouTube) or
Spotify track id is also added to `playlists.excluded_tracks` (v16, a JSON list), and `_save`
leaves those out of every later import; deleting the playlist clears it. The list syncs as
`excluded_source_tracks` with the playlist, whole, the newer side winning
([hand-off](../handoffs/musicdatabase-excluded-tracks.md); MusicDatabase's answer is its
`docs/handoffs/excluded-tracks-for-musicdatabaseapp.md`). Always send a list, never `null` (a
400); an answer without the key (an older server) keeps the phone's own list.

Biblioteka's folders (`LibraryFolders`, `shared_preferences`) sync with the account like
playlists ([ADR 0011](../decisions/0011-folder-sync.md)): on the phone items are keyed by local
ids (`p<playlists.id>`, `Mood.key`), on the wire by the playlist's / mood's `uid` (a global
mood by its tag.db id) — `updateItems` keeps the mapping, refs not on the phone yet wait in
`pending`. Deleting a playlist or mood also takes it out of its folder, since SQLite may hand
the id to a new one. The sort order (Biblioteka's and each folder's own, `library.folderSorts` by folder id), filter chips and "last opened" times stay phone-only, and so do songs
saved "Na później", dynamic playlists and Home's layout — syncing those would need a new
MusicDatabase endpoint and an ADR, not decided.

## Syncing with MusicDatabase ([ADR 0007](../decisions/0007-playlist-sync.md))

`local.db` v11 adds `uid`, `account`, `revision`, `dirty`, `deleted_at` to `playlists`.
`PlaylistLibrary.load()` and the import lookup see only the logged-in account's rows and
phone-only ones (`_scope`) — never assume `playlists` holds only visible rows. Every change
that should reach MusicDatabase sets `dirty` (and `updated_at` when it's the user's change: that
decides conflicts); a deletion of an account playlist sets `deleted_at` instead of deleting.
`PlaylistLibrary.sync` does the exchange; tests use a fake server in
`test/data/playlist_sync_test.dart` that follows MusicDatabase's rules — keep it in step with
MusicDatabase's `docs/handoffs/playlists-for-musicdatabaseapp.md`.

## Import

1. Fetch with the search methods switched on: NewPipeExtractor (Android, all pages, at most
   5000 videos), then youtube_explode. youtube_explode was seen returning **zero videos** for a
   playlist it knew had 19 — an empty result counts as that method failing.
   **Translated titles:** YouTube serves a video's title translated into the language it's asked
   in whenever the uploader (or YouTube) has a translation — NewPipe's default is en-GB, so
   L.U.C.'s "W związku z tym" was stored as "In relation to" ("Preuzeti (2018.05)"). Nothing in
   the playlist page says which title is the original (checked 2026-11-22: same `lockupViewModel`
   either way; `hl` of zxx/und is refused). So `YouTubePlaylists.fetch` reads a NewPipe playlist
   a second time in Polish (`translationCheckLanguage`; `NewPipeBridge.playlist(language)` →
   `forceLocalization`) and for the few videos whose titles differ takes the video's own title
   from oEmbed (`youtube_titles.dart`; oEmbed and the player endpoint's `videoDetails.title` are
   never translated). Either step failing keeps the first reading. youtube_explode (the fallback)
   asks in English only — its titles may still come translated. Blind spot: a video whose
   title YouTube translates into Polish too reads the same both times and stays translated.
   Kept this way because it's cheap (a few page requests + one oEmbed per differing title);
   the owner wants it reconsidered if it starts missing titles or YouTube changes (e.g. starts
   translating into Polish more often, or a playlist response grows an original-title field):
   then switch to asking for every video's own title (oEmbed / player `videoDetails.title`, one
   request per video — ~115 for a playlist like "Preuzeti") instead of only the differing ones.
2. Each video → artist/title with `parseYouTubeTrack()`, a lite version of MusicDatabase's
   `build_metadata_from_item()` (Topic channel = artist; "Artist - Title"; junk brackets, pipe
   suffix, hashtags dropped — except a pipe part naming a version, which becomes a bracket
   ("Evil Morty | Sad Piano Version", "… | LIVE": the request asks for that version, owner's playlist
   "Pidvallia", 2026-12-20; a release name or junk after the pipe is still cut) — but a title that is only hashtags keeps their words: YouTube lists
   Karaś/Rogucki's "#Życzliwość" so, and the empty title left the track unrequestable (`SongRequest.of`
   skips it) until re-imported; real versions like Remix/Live kept). When the part after " - " is
   junk only ("Glow - Lyric Video (English / French)" by Attic Ocean) the left part is the
   title and the channel (no VEVO) the artist — unless the left part is the channel's own name.
   An artist taken from the channel (`_channelArtist`) loses "VEVO" and "Official" (prefix or
   suffix, spaced or CamelCase — "OfficialClutch" is Clutch; never part of a name) always, and a
   "Music" suffix ("PomplamooseMusic", "Pomplamoose Music") only when music.db knows the shorter
   name or the video title names it (≥ 4 letters) and music.db doesn't know the channel's whole
   name; a pipe part "`<artist> ft. <guest>`" adds the guest as feat. ("Les Yeux Noirs (Dark
   Eyes) | Django Reinhardt | Pomplamoose ft. The Vignes Rooftop Revival" — bug L3, 2026-11-26,
   whose requests went to MusicDatabase as "PomplamooseMusic" / "OfficialClutch"). Topic
   channels keep their name as it is.
   A "Title - Artist" upload whose right part (without its trailing junk, else also without a
   trailing bracket — the album's name) is an artist music.db knows and whose left part isn't
   one is read swapped (`_artistAfterTitle`: "Since I've Been Lovin' You - Led Zeppelin HQ (with
   lyrics)", "Bullets - Archive (Controlling Crowds) *CD Quality*" — playlist "Jesienna progresja
   (2018.10)", 2026-12-03; MusicDatabase only flags such a swap for review), the surname first
   too ("Ach te baby - Rynkowski Ryszard"). "*CD Quality*" and an uploader's trailing note
   (`_uploadNote`: "+ Lyrics", "+ tekst", "432 Hz", "ORIGINAL VERSION", "- YouTube", "- H264 …")
   are upload junk; a doubled artist ("The Beatles - The Beatles - …") leaves
   no dash.
   "Renata Przemyk- ''Aniolek''" (the dash glued to the artist) splits too; a dash glued to the
   title ("HALINA FRACKOWIAK -Papierowy ksiezyc", `_splitBeforeTitle`) or lost to a run of three
   spaces ("Czerwone Gitary   Anna Maria", `_lostDash`) only after an artist music.db knows, as
   "Bregovic -Byłam Różą" is a collaborator before the title. A work named first goes when the
   bracket at the end says soundtrack ("FIFA Football 2003 - Safri Duo - Played-A-Live [PC
   Soundtrack]"), or when the channel, an artist music.db knows, covers its song
   ("Cyberpunk: Edgerunners - … - 80s Cover"). A surname alone is completed by the channel's
   name when music.db knows that ("Bednarek" by "Kamil Bednarek Official"). A title in quotes
   loses them. Double quotes beside an artist mark the title (`_splitQuoted`): '"Refugee" - Tom
   Petty & The Heartbreakers - DAMN THE TORPEDOES' (an album after it goes), 'Maciek Balcar
   "Wojna" - oficjalny teledysk', 'Hiroshi Yoshimura "GREEN" (1986)' — the name before them one
   to five words none starting with a small letter, and only brackets or " - junk" after them
   ('Ballad of "Mack the Knife"' stays the channel's). A game's or film's compilation named first
   goes ("Fifa 2000 Soundtrack - Gay Dad - Joy!"). A last " - `<channel>`" or " - `<channel>
   <word>`" part is the channel naming itself ("… - BBC Arts" by BBC) and goes; in such a
   video "`<Artist> play(s) <Title> using …`" reads as that artist and title ("Orkestra Obsolete
   play Blue Monday using 1930s instruments"). A right part describing a cover the channel plays
   — "Cover" with a guest after it, or starting with "Vintage" — makes the left part the title
   and the channel the artist, the guest as feat. ("Black Hole Sun - Vintage Soundgarden Cover
   ft. Haley Reinhart" by PostmodernJukebox), with "(Wham! cover)" when music.db knows the
   covered artist before "Cover"; not when the left part is the channel or a known artist
   ("Radiohead - Creep Cover"). "Hab ne Tante aus Marokko - Kinderlieder zum Mitsingen | Sing
   Kinderlieder" by "Sing mit mir - Kinderlieder": a pipe part made of the channel's words is
   the artist when the right of the dash starts with one of them and the left has none
   (`_channelPipeArtist`). An event's "`<event 2018> | <artist> | <song> | <channel>`" (`_splitEventPipes`,
   MusicDatabase's `split_event_pipes()`) is that artist and song, not the event by the channel. With
   `artistNamed`, "`<known artist> | <title>`" (two parts, no " - ") is that artist and title,
   a trailing note in quotes or a junk / "Director's Cut" / "Uncensored" bracket cut
   (`_knownArtistPipe`: 'Madonna | American Life "Director's Cut UNCENSORED Version"' by a
   fan's channel — playlist "America (2018-12)", 2026-12-09, sent as "Madonna" by the channel).
   A dash glued on both sides splits last (`_splitTightDash`): at a known artist ("Nina
   Simone-I Loves You Porgy"), else only the title's one such dash between two to four
   capitalised words (the last ≥ 4 letters) and ≥ 2 capitalised words, the channel not named in
   the title nor a known artist ("The Supremes-You Keep Me Hangin' On") — never "Jay-Z",
   "T-Rex", "Hip-Hop", "Half-Breed", "Spider-Man" (`_compoundEnds`). "`<title> Lyrics
   <artist>`" (either way round) splits when exactly one side is a known artist
   (`_splitAroundLyrics`). "Top of the Pops `<year>`" / "TOTP" at the end is junk (`_tvShow`,
   in `_stripJunkTail` and `titlesToMatch`; the Kinks' "Top of the Pops" stays; in a bracket it
   stays in the title, see 2026-12-25 below), and a "Title -
   Artist" upload also swaps when the right part is a joined credit one of whose names music.db
   knows ("I Got You Babe - Sonny and Cher …" with only Cher known: "Sonny and Cher" as written).
   `SongCatalog.artistNamed` reads "&" / "+" as "and" when the plain name isn't found ("Sonny
   and Cher" is "Sonny & Cher"), then a soundtrack's suffix as equal (`soundtrackArtistKey`:
   "Golden Sun Soundtrack" / "… Original Soundtrack" / "… Music" is music.db's "Golden Sun OST";
   `_creditsArtist` too, so `findByName` finds such a song; only the suffix, never the work).
   Playlist "Playlista dla Olejnika (2019-06)", 2026-12-09: a last " - " part made only of
   subtitle words ("English Sub & Singable Lyrics", Romaji, Translation…; `_withoutSubtitlePart`,
   only when "`<a> - <b>`" is left — "Lyrics of Love" stays) goes, and so does a leading square
   bracket naming the game ("[ Fatal Frame 2 ] Chou - Amano Tsukiko", `_withoutLeadingWork`;
   not a bracket music.db knows as an artist, nor one with the dash right after it —
   "[Alexandros] - …"); the swap then reads music.db's 天野月 (synonym "Amano Tsukiko") on the
   right as the artist, named as music.db names it. "`<work> Soundtrack|OST|Original
   Soundtrack|Music|Theme(s)`: `<track>`" splits at the colon (`_soundtrackOfWork`).
   A dash inside a bracket never splits ("Summer Paradise (Future Funk - Vaporwave - …)"), " -- "
   splits first (a label's "18.White House Records & Fisz -- Na sznurowadle - KODEX": track
   number, the label's own name and the compilation after " - " go), "Artist: Title" when the
   part before the colon is the channel or a known artist. Trailing credits go: "prod. X"
   (`withoutProducerCredits`; MusicDatabase's `strip_producer_credit()` only cuts bracketed ones),
   ", gitara X", and names listed after a junk bracket ("nipplepeople FRKA (Official video), Kire
   Mitrev, Slavica Maras" — songwriters — is "FRKA" by the channel, whose name in front goes as
   `_stripArtist` cuts it; not after a bracket that is part of the title or a version's); a
   guest ("gość Sarsa", " - feat. X - ") joins the artist as "feat.". Brackets are ASCII,
   【】 and the full-width （） / ［］ ("ゆらゆら（Official Music Video）" by YeYe). "┃Cover by
   Raon Lee" names the performer (the channel when it starts that name), "alt-J (∆) Breezeblocks"
   loses the logo bracket, "SILHOUETTE (シルエット)" the original-alphabet one, "(Bob Dylan's 'Man
   Gave Names…')" the original song's name. With `artistNamed` (what's stored and requested:
   `PlaylistLibrary._youTubeTrack`, `video_link.dart`) a title read by a channel music.db doesn't
   know as an artist takes `channelVideoReadings()`' first reading ("General Woo U mom zivotu" by
   a fan's channel), a title that is only a known artist its first hashtag ("Łona
   #hot16challenge" → "hot16challenge", as written), and "The Cure | Talk Talk | Foghorn - muzyka
   na jesień" names the three artists. Emoji and pictographic symbols go from the title and
   the channel before anything else (`withoutEmoji()`: "ADHD – Dzieci Burzy z Salki ⚡🌩️ |
   LIVE" is "Dzieci Burzy z Salki"; with their variation selectors, skin tones and the joiners
   between them, never a letter of any script nor "©", "®", "™", "‼", "⁉" and arrows, which
   Unicode also counts as pictographic) — and block-letter art ("█▬█ █ ▀█▀", Unicode's block
   elements and "▬", never the "┃" read as a pipe); `requestTitleOfVideo()` drops them from stored titles too.
   The title's end loses junk over and over (`_stripJunkTail`): junk brackets, a release year
   after a dash and the dash they leave ("Đurđevdan - (Audio 1994)", "Kalashnjikov - (audio) -
   1995", "Bosanac -" — playlist of 2026-12-02). A collaborator glued before the title with a
   dash ("Kayah - Bregovic -Byłam Różą": one to three capitalised words, " -" then a capital,
   not a version marker or junk after it — `gluedCollaborator()`) joins an artist read from the
   title as "feat." — "Kayah feat. Bregovic" still finds Kayah's song by name; a channel's own
   upload keeps it. A "- Topic" channel's video title is the whole song title, dash and all ("В
   Питере — пить" by "Ленинград - Topic"). An uploaded file's extension at the title's very end
   goes (`_withoutUploadJunk`, `_mediaExtension`: "Geriam Degtine.mov"; glued to a word, so
   "Mr. Blue Sky" stays). With `artistNamed`, an artist music.db doesn't know that is only a
   stylised spelling of the channel's name takes the channel's (`_channelSpelling`: "Šventinão
   bankuchenão" on "Šventinis bankuchenas" — letters only, no diacritics, Levenshtein ≥ 0.8,
   not equal, the shorter ≥ 6 letters so "Kina" / "Kino" stay; MusicDatabase's review has the
   same rule, `channel_spelling_reading()` — playlist of 2026-12-10).
   The same parse names unknown videos everywhere (search, links, song requests). ADR 0003.
   A track's stored title changes only by a re-import, so `SongRequest.of` asks for a YouTube
   track's title through `requestTitleOfVideo()` — the junk brackets and the credits after one
   cut as the parse now does — rather than asking MusicDatabase for "ゆらゆら（Official Music
   Video）" stored before full-width brackets were read — and without the junk at the title's
   end (`_stripJunkTail`); a collaborator glued before a stored title goes to the artist as
   "feat." when music.db knows the artist ("Kayah feat. Bregovic" — "Byłam Różą").
3. Recognising the MusicDatabase song (`PlaylistLibrary.matchSong`): **by the video first** —
   music.db's `youtube_video_id`, then a video the phone matched earlier (`youtube_matches`) —
   then title + artist (`SongCatalog.findByVideoTitle` → `findByName`: exact, without feat. credits in the title or the artist, swapped; a "(Live)" only a live version — `local-library.md`).
   `findByName` tries every reading with the songs' own titles, then again with `title_latin` and
   `other_titles` ("Shunkan Sentimental" is #3802 "瞬間センチメンタル"; `findExact` stays own-title
   only, for files' tags), and each stored title also as `titlesToMatch()` cuts it: junk brackets
   but the edits ("(Radio Edit)" still keeps a title apart; "(Radio Mix)" and "(Original Club
   Mix)" don't, after a row titled or marked so), "(Original)", "(Version II)" (a second
   music video — `readVersion` still reads it as an `other` version, tried first), a doubled
   "((Videoclip))", "{Official Music Video}", "[HD Upgrade]", "prod. X", a file's extension
   (".wmv"), a bare trailing "lyrics" / "official" or " - Video" (matching only —
   MusicDatabase never cuts a bare "lyrics" from a title). Last, the title's core and another
   Latin spelling of the names (`_byTitleCore` — `local-library.md`): "The Foggy Dew" is "Foggy
   Dew", "Pigs (Three different Ones)" "Pigs", "Khrystyna Soloviy" "Христина Соловій"; also a
   band named after the artist, an artist with a channel's "Official", spacing ("rokenrol"), a
   title censored with "*" and names split at a title's dash (playlist of 2026-12-02 —
   `local-library.md`); a known artist's title with upload junk after it, a cleaned artist
   (Latin gloss, ": Music Video", a joined credit's first name) and a known artist named inside
   the title (playlist of 2026-12-11 — `local-library.md`). Playlist "ффф (2020-02)"
   (2026-12-11; 1 of 100 such tracks found before, 76 after — `test/playlist_match_benchmark_test.dart`
   scores a real music.db with `PLAYLIST_MATCH_DIR`): a game's name before a colon ("Mafia 2:
   Lucille") and a medley's one known part ("Miód/Nazywam się niebo", none when both are) —
   `_byTitlePart`; a whole release's upload ("(Full Album)", "- [ Full LP ]", "(2017 - Full EP
   Stream)") names only a `full_album` row (`_byFullRelease`, `withoutFullReleaseMarker`);
   an artist after a compilation, game or radio station ("Shrek Soundtrack 9. Smash Mouth", "GTA
   … (Radio Del Mundo) Asha Bhosle"), with a nickname in quotes, a year or track number, or a
   singer "with" the band (`_artistReadings`); an uploader's "`<work> Soundtrack - <title>`"
   is the only song of that title not credited to another work (`_bySoundtrackTitle`); names
   spaced or joined otherwise ("wirsind helden", "HeartGold_SoulSilver" — `spacelessNameKey`),
   one typo'd word (`_bySimilarTitle`), "Ohnuki" / "Onuki" (`looseLatinKey`), "Paulina by No
   Doubt", a known band as the whole title (its self-titled song), "<work> <track>" for music.db's
   "<work> OST", and a "#49" that is no hashtag. Live / acoustic / remix / "(New Version)"
   uploads still never name the studio row. The core reads a dropped "g" as written out ("Lovin'" is "Loving",
   `withDroppedG`, not inside single quotes), `titlesToMatch` also tries "A / B" as "A (B)" (Dream
   Theater's "Losing Time / Grande Finale" is "Losing Time (Grand Finale)" by its core), and
   names stored swapped are tried by the core swapped when the title is a known artist and the
   artist isn't (playlist of 2026-12-03). Playlist "ダウンロード" (2026-12-16): a word mixing
   Latin and Cyrillic look-alike letters is read in its own alphabet ("Наc" with a Latin "c" —
   `normalizeForSearch`, MusicDatabase's `fix_mixed_script_words()`), the core drops a release
   year at the asked title's end ("SKALINADA 1986" — `titleCoreKey`, MusicDatabase's `_TRAILING_YEAR`; tried
   after the exact steps, so "Party Like It's 1999" still meets itself), and "• Title • Artist •
   Album" names the part before the channel's / a known artist's name (`bulletedTitle`, for the
   parse and for stored titles). Playlist "SSメテリク (2020-11)" (2026-12-17; 0 of 19 such
   tracks found before, 15 of 21 benchmark cases after — the rest were wrong rows of that DB copy
   or unreachable by name): "Artist「Title」" / "『』" with only upload junk after it ("MV", "MUSIC
   VIDEO", junk brackets — `_splitCornerQuoted`; anything else after it leaves the title unread);
   a channel's "OFFICIAL CHANNEL" goes like "Official"; `normalizeForSearch` reads halfwidth
   katakana and fullwidth ASCII as NFKD does ("･" is "・"); "(Explicit)", "(Explicit Version)",
   "(Clean Version)" are matching junk (`_explicitOrClean`); a title in single quotes after
   "ARTIST ft. GUEST" ('DIE ANTWOORD ft. The Black Goat ‘ALIEN’', guests not counted in the five
   words, "ft." written "feat."), 'Phantom Brave "BAR" OST' is "Phantom Brave OST"'s "BAR";
   "Title - Performer (Original Cover) Ft. Guest" by the performer's channel or a known
   performer is "Title (Original cover)" by "Performer feat. Guest" (`_swappedCover`), and such a
   credit naming a known artist other than the row's also finds the performer's row not marked
   as a cover yet (`_exact` — never with "(cover)" alone or "(jazz cover)"); a version whose
   own `version_label` the video names past the song's names, or the channel is ("Signals -
   Paraesthesia - Secret Sessions"), is that version (`_byNamedVersionLabel`, first in
   `findByVideoTitle`; a plain title still never names a version); `_bySimilarTitle` allows a
   one-letter change in a four-letter word of a title of ≥ 3 words and ≥ 15 letters ("boonika bata
   doba"); a compilation before a glued "Artist- Title" ("FIFA 12 Soundtrack- Alex Metric and
   Steve- Open Your Eyes") and a tight dash after a joined credit of known artists ("Jura
   Stublić & Film-Srce na cesti"). Playlist "Ну пиздець!" (2026-12-18; 1 of 12 benchmark cases
   found before, 10 after — "Defekt mózgu" by "Defekt Muzgó" and Vixen's "Vix.N" upload are
   music.db's data): a plain "(US Version)" naming only an edition or region (`_namesEdition`)
   falls back to the plain song last in `_titled` (MusicDatabase's rule that a plain "version"
   never narrows; "Love Version", "Disco Version", a language's version still do); a cover credit
   with the song's other name in a bracket ("Dragostea Din Tei (Numa Numa) (Medieval Cover)") is
   the performer's marked cover of the title without it (`_exact`); "Title Artist feat.X" after
   the dash; halfwidth "｢｣" like "「」"; 'A & B “C” - Title' reads the quotes as part of the credit
   when every name of it is a known artist ("FA Koprivnica"); a bracket of a version and a
   remaster ("(… Acoustica Mix / 2014 Remastered)") keeps the version — dropping it sent the
   original as the request; a remaster after a dash ("-2021 Remastered-", `remasterSuffix`) is cut
   for matching and from music.db's titles in the title indexes; a "` - Topic`" channel's name
   that starts or ends one name of exactly one artist with a song of the title ("Utada" —
   "Hikaru Utada", `_byTopicArtistWord`); Mathematical Alphanumeric letters ("𝐂𝐥𝐚𝐬𝐬𝐢𝐱") folded
   as NFKC does (`foldStyledLetters`, in the parse and in `normalizeForSearch`) and
   "(Unofficial)" is junk; a hashtag that is the whole part after the dash is the title ("Vavan
   Noggano - #НЕКОРОНА"); "TheCranberriesTV" is The Cranberries when music.db knows the name
   (`withoutTvSuffix`, the channel and a stored artist). Playlist "Для гітаристы крайна струна
   (2021-04)" (2026-12-18; 0 of 15 benchmark cases found before, 12 after): " _ " splits artist
   and title; a trailing upper-case "MV" / "PV" and "[PV]" / "［MV］" are junk; junk between
   slashes ("/Official Music Video/") is a bracket, "A / B" stays; "(Studio Version)" is the
   original; "X | Artist - Title" takes the pipe part whose artist music.db knows
   (`_pipePartWithArtist`); "Title by A & B" only on that artist's channel (`_titleByChannel`,
   "Killed by Death" stays a title); `findByVideoTitle` also tries `titlesToMatch`; "／" splits
   like "/" in `_byTitlePart`; a stored title's part after "〜" / "～" of 6+ letters
   (`_waveDashSubtitleCore`); an artist with initials ("С. Шнуров") tried without them when the
   rest is a known name or synonym; 'Artist "Title"' with one quoted part and no version word
   (`_quotedTitleOfArtist`); a Roman volume after "OST" is the same soundtrack ("Noir OST I"),
   a number isn't (a sequel). Playlist "Nowa rzeczywistość" (2026-12-19; songs imported from mp3
   files, no YouTube link: 1 of 21 benchmark cases found before, 17 after): "Группа" / "Group" /
   "Grupa" / "Zespół" before a band's name (`_bandWord`); "new video by X" before the artist
   (`withoutUploaderPhrase`, in the parse and for stored artists); a joined credit in another
   order than music.db's one row ("MARO & NASAYA" / "NASAYA & MARO", `_byEveryArtist`) and one
   naming a known artist beside the song's ("Nile Rodgers & CHIC" — `_byOneJoinedArtist`: the only
   song of that title crediting any of its names, every main artist of it named; "Artur Rojek i
   Afina" stays apart from Artur Rojek & CatchUp's "Pusty"); "(Single / Album / Original / LP /
   Short Version)" are matching junk (`_releaseVersion`), and so are "[Musikvideo]", a year before the
   title ("1984 - Tora Tora Tora") and a glued catalogue number after it ("Believe Zero056");
   "[Album]" alone names a full album; a stored title that is only "?" and a bracket has the
   bracket as its core; a title crediting guests is the artist's one song of the bare title
   crediting them all, a project's too (`_byGuestCredit`: Nosowska's Męskie Granie "Boję się"
   with Łona); a long artist name (two words or eight letters) repeated at the title's start or
   end is cut (`_withoutArtistAtEdge`, "… Good Wolf Sessions"); a stored "<title> - <translation>"
   matches by either part's core (`_byTitleHalf`, "Barikadn - Barricades"); a version's other
   title holding its marker names it, and a year between the title and a run-on marker doesn't
   count ("… Mine 1976 Extended Meow Mix" — `_titled`); "(English Version)" names the plain song
   when music.db stores it in that language (`_languageOfVersion`); a channel-like uploader gets
   the one song with an exact title of two words and 12+ letters (`_byDistinctiveTitle`,
   "Ружовыя Акуляры" by "lyapisvideo"); a full album whose title's words are the video's but
   the artist's ("David Dean Burkhart Playlist | September 2021" — `_byFullAlbumWords`, video
   title only: the stored title lost "September 2021" to the pipe).
   Eight old playlists (2026-12-23; 455 → 468 of 486 benchmark cases, wrong 2 → 1):
   `_pipePartWithArtist` also takes the later "Artist - Title" part when the first part has a dash
   but no known artist on either side of it, nor the channel's ("GTA: Vice City Stories - Wave
   103 | Frankie Goes to Hollywood - "Relax"", which gave another song of that station; "Known
   Artist - Song | Other Artist - X" stays the first one's); " // " is a pipe (`_doubleSlash`),
   "`<channel's artist> | <title>`" reads like a known artist's (`_knownArtistPipe`), and
   `findByVideoTitle` first tries the title with its "//" kept, for music.db's own "Dead Air //
   Halloween 1998"; "WIDEO" / "NOWOŚĆ" at the end in capitals, or in any case after a junk
   bracket (`_wordAfterJunk`) — never a lowercase "wideo" alone; "(orginal version)"; a channel's
   "(Oficial)" / "Officiel" in brackets or after a space, unless music.db has the artist by the
   channel's whole name only ("Mariachi Vargas Oficial", `_channelArtist`); a slogan before a
   known artist (`withoutSlogan`, for stored artists too; "Panic! At The Disco" stays); " . " with
   a known artist on exactly one side (`_splitSpacedDot`); a "?" before a letter as one lost
   letter (`_byCensoredTitle`). Four old playlists (2026-12-24; 564 → 573 of 612 benchmark cases,
   false hits 1 → 0): junk-only pipe parts after "Artist | 'Title'" go first (`_knownArtistPipe`);
   a self-titled song keeps its name before a bracket (`_stripArtist`: "Last Rhythm (Original
   Club Mix)" — the original recording, `namesRelease`); "Dubwise" is a remix's word; "[Full
   Length]" is junk; "Artist - Title • Channel" by that channel, the artist known
   (`bulletedTitle`); " ー " is a dash; "Heavi Metal #06 - Furiat" is also tried as "Furiat"
   (`_albumTrack`: two digits, for matching only — a request keeps the whole title). Old playlists
   of 2026-12-25 (batch 3: 362 → 366 of 387 benchmark cases, wrong 1 → 0; batch 2 unchanged):
   "`<album> - <track>`" is never the album's title song (`_afterAlbumName`: "Thriller - Wanna Be
   Startin' Somethin'"; the track, or nothing when music.db lacks it; "Billie Jean - Thriller"
   stays the first part); "`<work> Soundtrack | <title> - <artist>`" (`_songOfSoundtrackPipe`: the
   title first, unless the left side is a known artist; for matching also credited to the work,
   none when two songs of the work share the title); "Pt. 4" / "Part 4" (`_partWord`, matching
   only); "w Lyrics" / "w/ Lyrics"; "The Entertainer by Scott Joplin" on an unknown channel, a
   known artist of 8+ letters. A bracket with "Top of the Pops" or "From `<the artist's name>` …"
   ("From Kiss eXposed") stays in the stored and requested title (`_namesOwnTake`), as another
   take; matching still cuts it, so a song music.db has is found. A title that names no song
   ("Official Soundtrack", `isGenericTitle`) never identifies a video's request, rejection or
   settled song by name (`requestNameKey`), only by the video. Not done: "Kiss Strutter",
   "Boston-Smokin" with an artist music.db doesn't know — nothing says which words are the name.
   Batch 4 (444 → 445 of 469, wrong 4; batches 2 and 3 unchanged): a channel music.db doesn't
   know that is the artist and more ("Whitesnake TV") doesn't replace the title's artist
   (`_channelSpelling`); "`<words> [<station>] <known artist> | <title>`" (`_knownArtistPipe`; a
   leading "The" not counting, never after a junk or version bracket); "oficjalne video" /
   "oficjalny teledysk" at the end; "`<a> - <b> -- <translation or upload words>`" loses the note
   (`_withoutDoubleDashNote`); "(LINK)", "(+podkład)", a guest's "@". Not done: "KOF
   XIV｜Main Theme｜FOLLOW ME" (the song is all three parts; one such video). A song crediting an
   artist the video doesn't name stays a match: 30 of 31 such matches in batches 2–4 are right,
   the wrong one (Rod Stewart's 1978 "Da Ya Think I'm Sexy?" as his row with DNCE) has no other
   row to prefer and nearly the same length (279 / 288 s).
   Batch 5 (336 → 343 of 360, wrong 5 → 4, false hits 1 → 0; batch 4: wrong 4 → 3; batches 2
   and 3 unchanged): **a whole album and its title song are told apart by the recording's length**
   (`_asLongAs`, for every `findByName` / `findByVideoTitle` / `readVideo` given a `duration`):
   under 20 minutes never a `full_album` row, from 20 minutes the album first; "(Full Album)" in the
   title wins over the length, and without a length the song comes before the album ("TOTORRO -
   Come to Mexico", 264 s, was the 46-minute album; "Gde ćeš"). "ver." is "version"
   (`versionMarkerKey`: "(Deadwing ver.)" is the row marked "Deadwing version", never the plain
   song; not Spanish "Volver a ver"). "(UK Radio Edit)" — a country before radio / album / single
   edit or version — is the song (`namesRegionalRelease`, MusicDatabase's words), for a stored
   title too, where a plain "(Radio Edit)" still keeps it apart (a video's parse cuts that one).
   "`<band with &>, <artist>`" is the band's song (`_byOneJoinedArtist`), unless a version of it
   credits the other name ("Lilly Wood and The Prick, Robin Schulz" — "Prayer in C" is his remix).
   Members listed in a bracket after a known artist go (`_nameAndBracket`). A Topic channel named
   after a year's line-up holds other years' songs too ("Wataha" on "Męskie Granie Orkiestra 2023
   - Topic" is 2016's, `_byTopicArtistWord`; on no other channel). Not done, only music.db can say
   it: an artist's other names ("Allj" is Элджей, "Humble Buzz"), "Лиш вона..." for "Вона", and
   "Justice" for "Justice VS Simian" (a mashup "A vs B" isn't A's song of that title). An official
   upload on "Free Band" keeps that artist: the description naming it isn't fetched (see below).
   Batch 6 (456 → 464 of 488, wrong 4 → 2, false hits 2 → 1; batches 2–5 unchanged): a bracket
   after an artist music.db doesn't know by the whole name ("Taeko Ōnuki (大貫妙子)", "Cody・Lee(李)",
   "Michael Sembello (The Master)") — the name without it, then the bracket's own name
   (`_artistReadings`; never a version's or cover's bracket); a Latin bracket after a title in
   another alphabet is that title's other name too ("涙を隠して(Boys Don't Cry)",
   `_latinGlossCore`); "`<artist> - <title> | <X> Cover`" keeps the credit,
   "(Cover by X)" for an X music.db knows: a marked cover by either artist, whichever is named
   first, never the original (`_pipedCover`; not on the first artist's own channel); the channel's
   cover without the word "cover" when the title names the song, the performer and the covered
   artist ("Bulletproof - La Roux - Pomplamoose", `_byChannelsCover`);
   the artist's name again in another alphabet goes before a title ("Stray Kids (스트레이키즈) '특
   S-Class'", `_withoutOtherAlphabetName`); "Persona 5" isn't "Persona 5 Strikers OST"
   (`SoundtrackWorks.longerThan` — `local-library.md`). "4:00 AM" / "4:00A.M." needed nothing:
   the normalized keys differ in both programs, `_spacelessKey` meets them once the artist is
   known. Compared over the whole catalog besides (each song as "Artist - Title", "Title -
   Artist", a Topic upload, stored names): no right match lost.
   Batch 7 (276 → 282 of 297, false hits 1 → 0; batch 4 +1, batch 6 +1, the others unchanged; the
   whole catalog compared as above): a match the phone remembered goes through the length check
   too (`SongCatalog.matchedEarlier`: "Out Of Time", 346 s, had stayed the 56-minute album), in
   imports, search results and opened links; "Dua Lipa & BLACKPINK - Kiss and Make Up" isn't
   swapped (`_artistAfterTitle`: a credit of known artists before the dash stays; after it every
   name must be known, or one of two words or more — "Martin Miller & Kirk Fletcher"); a credit
   joined with "&" or a comma is never a channel's handle (`_looksLikeChannel`); "(guitar cover by
   X)" (`_coverBy`: instruments only — "(Radiohead cover by X)" names the original); "Title -
   Artist feat. …" on "ArtistTV" (`_namesTvChannel`), and "Two Words TV" is the known artist "Two
   Words" (`withoutTvSuffix`; "EGO TV" stays); "Zegarek (Wojtek Szumański i MINT.)" on his channel
   (`_titleByChannel`); "[Ultra Music]" on Ultra Records (`_withoutLabelBracket`), "odsłuch", "HD"
   before a bracket; "`<artist> / <title>`" (`slashReading`: one side a known name of two words —
   in matching on every channel, in the parse only on one that isn't a known artist's); "eΧ" with a
   Greek letter (`normalizeForSearch`, the phone's own); "SHOW NAME [S2-E7] OST" after the title
   (`_episodeNote`); an unclosed „; both names again in another alphabet after a junk bracket
   (`_namesAfterJunk`); "florencemachine" for "Florence + the Machine" (`_joinerlessNameKey`, ten
   letters or more).
   Batch 8 (2026-12-26; 439 → 469 of 490, wrong 3 → 1, new-but-hit 5 → 2; batches 3-7 no worse):
   an episode in a soundtrack's pipes ("… Soundtrack | S01E01 | The Walker | FITZ AND THE
   TANTRUMS |", "| S02E04&08 I Can Change by Ezra Furman" — `_songOfSoundtrackPipe`, which now
   says itself which side is the artist); "`<title> by <artist>`" (`titleByKnownArtist`: a known
   name of eight letters or more) only after a soundtrack's name, a listed work or "Ending
   Theme |" — after another artist's name it is a cover; a year in music.db's own title is part
   of it (`titleCoreKey(keepYear:)`, `titleCoreKeys` for the asked title: "Blue Monday" isn't
   "Blue Monday 1988", "SKALINADA 1986" still is "Skalinada"); "outtakes" / "roughs" and
   "[16BIT]" / "[8-bit]" are versions (`version_names.dart`); a cover's performer in a leading
   bracket that starts the channel's name (`_bracketedPerformer`), after a pipe behind "`<title> -
   <original>` (Cover)" (`_namesPerformerAfterCover`) or, for a row marked as that artist's cover,
   in a leading bracket on any channel (`_byChannelsCover`), and "Title - Known Artist (Cover)"
   never names the original; "||" is a pipe; one name of a joined credit again before the title;
   "w/ Guest"; " AMV …" at the end; "[www.…]"; "(Full Album/Ep)"; a channel with the artist's
   name in two alphabets (`_otherAlphabetName`); a project in a bracket cut for its year names
   only that project's song; a project's name with a combining mark ("e" + U+0328,
   `project_names.dart`). A line-up's bracket ("Orkiestra 2019 (Nosowska, Igo)") stays in the
   artist: music.db may credit the song to one of them.
   Batch 9 (2026-12-26; 573 → 581 of 598, new-but-hit 2 → 0; batches 2-8 unchanged): "| Live at /
   in / from …" is a version up to ten words, other pipe parts up to five (`_pipeVersionAsBracket`;
   a live upload of a row not marked live is no longer named by it, only by its video id); a joined
   credit whose first name has songs of its own in music.db, but not this one, isn't the other
   name's song ("Robin Schulz & Wes - Alane" isn't Wes's; Nile Rodgers is only a guest there, so
   "Nile Rodgers & CHIC" stays — `_byOneJoinedArtist`); a capital " X " joins artists only in
   `_byEveryArtist`; after an episode, with no part following, "`<title> by <artist>`" takes a known
   artist of any length; "(<performer> Cover)" on the performer's own channel is their marked cover,
   whatever is before the dash (`_byChannelsCover`); "MV" before 『』; "Anderson Shelter  -Song" for
   "The Anderson Shelter"; "High Quality" and "Remastered 10th Anniversary Edition" at the end, for
   matching only. Left: "`<song> - Single Ver.`" (reading a release's name after the dash as junk
   also took "Moonsong - Cave Story Remastered Soundtrack" for one) and "(Bonus track)" (says
   nothing of a live take).
   Batch 10 (2026-12-27; 745 → 746 of 805, new-but-hit 2 → 1; batches 2-9 unchanged): a joined
   credit whose first name music.db doesn't know at all, before a comma or "x", isn't the other
   name's song either ("Majestic, Boney M. - Rasputin" is a remixer's take —
   `_byOneJoinedArtist`); before "&" / "and" it stays ("Rufus and Chaka Khan",
   "Mateusz Ziółko & Sound’n’Grace" are right matches). The first " - " / " – " / " — " splits,
   whichever it is, unless what follows " - " is a known artist and what precedes the first dash
   isn't ("#1 – WIELKOMIEJSKA BEZSENNOŚĆ - Taco Hemingway"), and " _ " only without any
   (`_splitSpaced`);
   'Sobel & sanah "…"' when music.db knows every name of the credit (`_splitQuoted`); "01 Czajnik"
   loses the number (`_zeroTrackNumber`: the leading zero and a capital after it, never on a Topic
   channel); "@VIZEofficial x …" before the dash is VIZE (`_creditedHandle`); "Incl. Lyrics",
   "Video Song" and "   YouTube" at the end (`_uploadNote`). Left: a bracket with the album or a
   series ("[Drugie Dno]") and "Final Boss song (<artist> - <title>)" (nothing says they aren't
   part of the title), a channel's misspelled name ("NathanEvanss").
   Batch 11 (2026-12-29; 368 → 370 of 392, wrong 3 → 2; batches 9-10 unchanged): a video naming a
   work outside its artist and title names the version on "`<work> OST`" when the original isn't on
   that album too (`_byNamedVersionLabel`: "Compass by Jamie Lidell - Red Dead Redemption
   Soundtrack"); "Doom II OST - Map 23 - …" keeps the work as the artist — only for an unknown name
   ending in a number: "Mafia 2 Radio Soundtrack - The Champs - Tequila" is a band music.db doesn't
   know (`_withoutCompilation`); "`<work> - <song> (episode 26) - <known artist>`"
   (`_withoutLeadingWork`; without the episode it may be a cover); `slashReading` takes a name of
   three CJK characters in a row; "Stop Bajon (Primavera)" is "Primavera (Stop Bajon)"
   (`_byArtistName`, exact both ways), `12"` at the end goes. Left: "Silent Hill 3 OST ~ I Want
   Love (StudioMix)~": split at the "~" it still finds nothing, as music.db's title of that version
   holds the marker too ("I Want Love (Studio Mix)").
   Batch 12 (2026-12-29; 226 → 227 of 236, wrong 0; batches 10-11 unchanged): the channel among
   the names before the dash keeps them the artist ("Alok, The Chainsmokers & Mae Stephens -
   Jungle"; `_namesChannel`, spaces not counting); a " by " in a bracket credits another song
   (`_byWords`); "`<song> (… Version) - <work> Soundtrack`" is the work's — only with that bracket,
   as "Fairy Tail - Main Theme OST" is the other way round; hashtags alone before "|" and the names
   go; "Title/artist" finds only a song of exactly these names (`findByVideoTitle`). Left: "El
   Negro No Puede" on Las Chicas del Can's channel is read as El Negro's (nothing tells it from
   "General Woo U mom zivotu" by a fan's channel).
   Not done:
   "Performer - Song (Unknown Name Cover)" as the
   performer's unmarked row — a fan's "Metallica - One (Drum Cover)" or "(<fan's name> Cover)"
   reads the same and would name the original; MusicDatabase marks the row as a cover instead. Left: "Lucky Star (Live)"
   for a row not marked live (a live upload never names the studio row — MusicDatabase marked
   the row since), "Kto może mi to dać..." / "Kto może to dać" (a word more), Gorillaz's "Every
   Planet We Reach - Demon Days" (the album after a cut title) and "tonight" on "Release - Topic"
   (no artist; 11 songs share the title). `_bySurname` (last step: a one-word artist of 5+ letters = the one
   artist whose longer name ends with it, title core 10+ letters) is the riskiest rule — a
   one-word band could get a person's song of that title. `_byDistinctiveTitle` guesses only for
   an artist that looks like a channel's handle (`_looksLikeChannel`): a stored "Rick Astley"
   track had been linked to The Black Keys' "Never Gonna Give You Up". Not done: a " - Topic" channel with no name ("Melancholia") —
   the "Provided to YouTube by" description would name the artists, but playlist items carry
   no description (NewPipe / youtube_explode) and a call per video isn't worth it; a bare
   "Artist , Title" is read only when the artist is known (`channelVideoReadings`). Stored
   tracks are re-matched by their stored title and artist (`playlistSongByName` →
   `findByName`), never re-parsed from the video title (not stored): a matching fix reaches
   them at once, a parser fix only by a re-import. An artist's comma-separated
   `artists.synonyms` count one by one: "Tiësto & KSHMR feat. Vassy" is #1439 by "DJ Tiesto"
   (synonyms "Tiesto, DJ TI¨STO") and KSHMR. An artist's name also matches with "&" / "+" read
   as "and" (`normalizeWithAnd`): "Florence and the Machine" is "Florence + the Machine", "The
   Ball And Chain" "The Ball & Chain" (`normalizeForSearch` turns the signs into spaces but keeps
   "and"). `normalizeForSearch` drops combining marks as MusicDatabase's NFKD does and folds kana
   with a voiced mark to the plain one: YouTube sent LUCKY TAPES' "レイディ・ブルース" with
   "デ" / "ブ" as "テ" / "フ" + U+3099, which turned into spaces and missed #277 (playlist
   "Скачать (2018.06)", 2026-11-25).
   When the parse could only take the artist from the channel and names no song,
   `channelVideoReadings()` tries a title starting with a whole artist name music.db knows
   ("renata przemyk bo jesli tak ma byc" by "thericeburner"; `SongCatalog.artistNamed`, longest
   name first, also past a second known artist joined by "i / x / & / feat." — "Łona i Webber
   Wyślij sobie pocztówkę" by a label's channel) and an artist in the trailing bracket ("Wonderful Life (Smith & Burrows)" by
   "Peaky Blinders") — MusicDatabase's `name-matching-for-musicdatabaseapp.md`, the owner's real
   misses. A recognised track stores MusicDatabase's own spelling.

Last, after every name step (`SongCatalog.findByLibraryFile`, only for tracks with a YouTube
video): the song whose library file on the server (files.db) is as long as the video (±1 s) and
has every word of its file name, of its tags or of the song's own names among the track's words
(at import the video's own title and channel too; a saved track keeps neither, so "Memories Of
Tokyo-To - 13 - Poison Jam" on 2 Mello's channel is found only by an import). Playlist of 2026-12-22: 17 of 18 tracks
"outside the database" were songs whose mp3s were ripped from those very videos
("Dante2Sparda" / "X/1999 eX dream (opening theme song)" is Myuji's "eX dream"). Two different
words and 7 letters at least ("Koń - Lube"), a number apart from its letters ("72go" is "72 -
go"), exactly one song; a version, project or cover the
track names must be named by the file's name or the song too ("Superstition (Todd Terje Edit)"
isn't the file "Stevie Wonder - Superstition"), and a video marked wrong for the song is none.
"Version" counts only when no other word says which ("extended version" is "Extended 12\"").
A cover credit is the artist's own when the channel is theirs, or when it names the arrangement
the song's title does ("(Industrial Metal Cover)" / "(Industrial Metal)") — never because the
track's artist is the song's: a fan's "Radiohead - Creep (cover)" has Radiohead there.
With no file named alike, an artist music.db doesn't know who is all of one such song's title
("World Of Sloth" / "SMT if... (PSX OST)", 7 letters at least) is that song.
MusicDatabase's `library_file_song()` has a looser rule by the title alone, only offered to the
owner: don't bring it here, where the link is made with nobody asked.

Measured with `test/playlist_match_benchmark_test.dart` (`files.db` and `duration_s` in its
folder; the video ids aren't used) on 2026-12-23: playlist "Ja soldat" 1 → 7 of 15, none wrong;
on 688 past requests this step finds 204 right, 5 wrong (198 and 4 before) — the wrong ones files filed under
the wrong song or a version stored as the plain one. Asked with every length from 1 to 12 min,
the title-as-artist rule still gave only one wrong song, so it isn't only the length that holds it.

**Faults of the owner's playlists, batches 13-16 (2026-12-31;** all 4715 videos of batches 8-16 read
before and after: 71 readings changed, 82 matches). *Length:* a recording a sixth or more
off every known length of the song (its videos', its library file's — `_farFrom` in `_asLongAs`)
isn't that song by name, but another row of the title that fits, else none; found by its video id,
or matched by the phone earlier, it stays. Of 479 right matches of known length 26 were that far,
mostly official clips with an intro: they are asked for, and MusicDatabase settles them. *Versions:*
`version_names.dart` has MusicDatabase's words (sessions, "slowed", "наживо", arrangements…) and the
phone's own "reconstruction", "8D", "pure remastered", "teaser", "reaction"; a junk bracket holding one
keeps it ("(Hansa Session / Audio)" → "(Hansa Session)"), also after a swapped artist ("Dreams -
Fleetwood Mac (Live)"). A concert's place and full date at the end become "(Live in Żywiec 2025)"
(`_concertTail`), the way the owner labels such versions. *Names:* "07 - Artist - Title"
(`_dashedTrackNumber`), "X presents: ", "Metropolis - Part I" on a known artist's channel
(`_dashedPart`), "【Ado】title" on Ado's channel, "Title -Artist", "Title - Artist ft. X". Left, as each
needs guessing: "Organek - ØNA, Renata Przemyk - "Jestem kobietą"" (who hosts, who sings), an album
between artist and title, a "- Topic" upload listed under a channel with another name
("BANGTANTV"), a title starting with a one-word artist music.db knows ("Hey Pretty" by an
unknown Poe), a description after an artist ("… koncert "Maanam i goście"").

When shown, `playlistHit()` also re-checks the video against music.db, so a song MusicDatabase
links later shows as recognised without re-importing; failing that, exact title + artist
(`playlistSongByName`; never for a track without an artist). `PlaylistLibrary.load` also writes
a song found by its video or by name into `main_db_id` and marks the playlist dirty (not `updated_at`, which
would reorder Biblioteka) so MusicDatabase's copy gets it (owner's choice, 2026-10-31) — once
per run per track, so a server dropping the id can't loop syncs. `PlaylistScreen` calls
`SongCatalog.ensureLoaded()` itself: music.db is otherwise only read when search opens, and
without it no track looks recognised.

## Videos YouTube removed (user's decision: keep the track)

YouTube hides removed/private videos from a playlist, so a re-import just doesn't list them.
`PlaylistLibrary.importYouTube(videoExists:)` checks each saved track that's missing now with
`YouTubeSearch.videoExists` (NewPipe / youtube_explode video info): the video still exists → the
owner took it out of the playlist, the track goes; doesn't → the track stays at its old place
(after the fetched track it followed), marked `youtube_removed`; can't tell (no connection) → it
stays unchanged. Tracks already marked aren't checked again; one that comes back is an ordinary
track again. "[Deleted video]" / "[Private video]" entries in a fetch are ignored (treated as
missing). The snackbar adds "YouTube usunął N utw. — zostały na liście…". Without `videoExists`
(tests, old callers) the playlist is simply replaced.

A video that disappears between imports is found out when it's played or cached ahead:
NewPipe answers `ContentNotAvailableException` / `PrivateContentException` /
`AccountTerminatedException` (youtube_explode: `VideoUnavailableException`) — `isVideoGone()` in
`youtube_audio.dart`; age/region/payment limits don't count, the video exists. Then
`YouTubeLibrary.markVideoRemoved` records it in `youtube_removed_videos` (v10), sets
`youtube_removed` on every playlist row with it and drops phone matches to it, and
`TrackPlayer.play` searches another video right away (the dead one is filtered out of search
results); the YouTube app isn't opened for a gone video. Caching ahead that finds a gone video
looks for the replacement at once (`prefetch` recurses), so the queue doesn't stall on it.
MusicDatabase's own link is handled the same way (user's decision, 2026-10-12; first seen with
"… - Topic" videos YouTube answers `UNPLAYABLE` "This video is not available" while oEmbed still
says they exist): `SearchHit.mainVideoRemoved` hides the dead link and the phone's replacement
(`youtube_matches`) plays until MusicDatabase changes the link — see [`youtube.md`](youtube.md)
("Server values win"). The dead link (and the replacement, once found) is reported in the
phone's outbox and sent to MusicDatabase's inbox
([ADR 0005](../decisions/0005-outbox-for-musicdatabase.md)). A re-import that lists the video again clears it (`clearVideosRemoved`).

The detection relies on the bridge reporting the exception's **class name**, so
`proguard-rules.pro` keeps the names of `org.schabi.newpipe.extractor.exceptions.**`. Without it
R8 renamed `ContentNotAvailableException` (to `nf`), release builds saw an ordinary failure and
fell through to the YouTube app — tests (which fake the code) stay green, so check
`build/app/outputs/mapping/release/mapping.txt` after touching R8 rules.

## Spotify import

- Read from the public embed page `open.spotify.com/embed/playlist/<id>` — its `__NEXT_DATA__`
  JSON has the name, the owner (`subtitle`) and `trackList` (title, artists joined by ", ",
  duration, `spotify:track:` uri). No account, no Web API app — the same choice as MusicDatabase's
  `spotify_fetcher.py`, which scrapes the public web player. Unofficial: it may break.
- **At most 100 tracks**: the embed lists no more. When it's full, the playlist's own page is
  fetched for `<meta name="music:song_count">` and the snackbar says how many were left out.
  Reading the rest would need Spotify's API with a token; not done yet. The user's own app key
  ("Spotify API", below) is meant for it, but so far it's only used for search.
- `spotify.link/…` short links are followed (redirects; `parseSpotifyLink` takes the first
  playlist/album/track address in the final address + page).
- **Albums** (`open.spotify.com/album/<id>`, from a link only): the embed page `embed/album/<id>`
  has the same `trackList`, with the artist as `subtitle`; imported as a playlist with
  `PlaylistSource.spotifyAlbum` (`source` 'spotifyAlbum'; shown as "Album • artist", link to the
  album page). No song count check — albums stay under 100 tracks.
- **Tracks** (a link shared/opened, user's decision: play at once): `embed/track/<id>` gives
  `name`, `artists[].name`, `duration` (`fetchTrack`); `hitForSpotifyTrack` (`video_link.dart`)
  recognises it like a playlist track, else it plays through a YouTube search.
- Recognising (`PlaylistLibrary.matchSpotifyTrack`): no video, so exact title + artist only —
  the title as is, then without Spotify's version suffix (`cleanSpotifyTitle`: "- 2011
  Remaster", "- Radio Edit", "- From …"; Live/Remix/Acoustic stay), with all artists joined or
  any single one. Unrecognised tracks are stored with the cleaned title and play through a
  YouTube search (`SearchHit.youTubeOnly` with no video → "potentially available"). The video
  found is remembered in `youtube_track_matches` (`local.db` v6, `YouTubeLibrary.saveTrackMatch`)
  under the normalised artist + title — not on the playlist row, so it survives re-importing
  and serves the same track in other playlists, the queue and "Ostatnie" (`playlistHit`,
  `resolveTrack`, `TrackPlayer._withRememberedVideo`). Phone-only songs never take one: they
  play from their file. Once the track is recognised as a MusicDatabase song, the song's own
  link / `youtube_matches` is used instead. Many Spotify tracks aren't on YouTube at all:
  finding nothing is remembered too (`youtube_not_found`, see [`youtube.md`](youtube.md)).
  Downloading audio from Spotify is not supported (user's decision).
- The Spotify fetcher sits in `YouTubeScope` (`spotifyOf`, optional `spotify:` for tests) — the
  scope holding the online sources, rather than one more scope.

## Searching playlists (song search)

Biblioteka playlists are matched while typing (`searchSavedPlaylists`). YouTube and Spotify
playlists only with the online button, all parts at once (`_searchOnline` in
`song_search_screen.dart`); switches in `SourceSettings`: `playlistSearch` (search filters,
master), `youTubePlaylistSearch` (also needs YouTube search on), `spotifyPlaylistSearch`.

- **YouTube** (`YouTubeSearch.searchPlaylists`): the same methods and order as video search
  (`_firstWorking`): NewPipe's `PLAYLISTS` search filter (`searchPlaylists` on the method
  channel), youtube_explode `searchContent(filter: TypeFilters.playlist)` (no channel name; video
  count capped at 50, so 50 is treated as unknown), Data API `type=playlist`.
- **Spotify** (`SpotifyPlaylists.search`) — user's decision: the user's own app key first, the
  anonymous way as the fallback.
  - Key: client-credentials token from `accounts.spotify.com/api/token`, then
    `/v1/search?type=playlist` (its `items` may contain `null`s).
  - Without a key: the public Web API **refuses** the embed page's anonymous token (429
    "QUOTA_EXCEEDED" — it's shared by everyone). The web player's own search accepts it: POST
    `api-partner.spotify.com/pathfinder/v2/query`, operation `searchPlaylists`, a persisted-query
    sha256 hash. The hash changes with web player versions; on 412 "Invalid query hash"
    `findSpotifySearchHash` reads the current one: `open.spotify.com/search` (only a **desktop**
    user agent gets the web player script) → `web-player.<hash>.js` → the chunk number of
    `xpui-routes-search` and its content hash → `xpui-routes-search.<hash>.js` →
    `"searchPlaylists","query","<sha256>"`. `knownSearchHash` is the last one seen. The token is
    read from a Spotify-owned playlist's embed page ("Today's Top Hits"). Unofficial; may break.
  - Web search (DuckDuckGo/Bing `site:open.spotify.com/playlist`) was tried and returns nothing
    to a script.
- Tapping a found playlist opens `PlaylistScreen.preview` (user's decision: preview, not an
  instant import): fetched like an import, tracks recognised with `PlaylistLibrary.previewYouTube`
  / `previewSpotify` (same matching, nothing saved; `id` -1 — the screen passes `_savedId`, null,
  to the queue and history). "Zapisz w Bibliotece" imports the already-fetched data
  (`importYouTube` / `importSpotify`), then the screen shows the saved playlist.

## A song list from a file ("Dodaj z pliku")

Utwórz › Playlista / Nastrój › "Dodaj z pliku" (`song_list_import_screen.dart`) makes a phone
playlist or the user's own mood from a song list someone wrote or copied from a web page.

- **Reading the file** (`song_list_file.dart`): rows of cells. A `.txt` / `.tsv` is split at
  tabs (web tables pasted into a text file keep them), a `.csv` at `,` or `;`, an `.xlsx` is
  its first sheet (shared and inline strings, empty cells kept so columns stay in place), a
  `.docx` its paragraphs (a `w:tab` in a run splits cells, a `w:br` starts a row) and table
  rows. Both Office formats are zip + XML (`archive`, `xml`); no Office library. Google Docs /
  Sheets come as `.docx` / `.xlsx` downloads.
- **Telling artist from title** (`song_list_parser.dart`): every layout is tried on the *whole*
  list, never per line: "A - T" both ways, `"T" (A)` / `"T" by A`, table columns (a header row
  "Artist / Song" picks them; otherwise every pair of the columns most rows fill), and numbered
  records over several lines (title first, the artist the cell right before the length, writers
  in between left out; a release year glued to most titles, "Give Up2020", is dropped). The
  reading with the most lines read wins; music.db breaks ties on the first 25 lines
  (`CatalogSongListHints`: a song by those names +8, a known artist on the artist side +3, on
  the title side −3), then a quoted side counting as the title. Lengths, "(1992)", a trailing
  "*" and numbering are cleaned off; "[album]" / "(LP)" / "(cały album)" marks an album; "A / B"
  artists are stored as "A, B". The user's seven example lists are the tests' fixtures
  (`test/data/song_lists/`) — a change to the rules keeps them all passing.
- **Matching** (`song_list_import.dart`): a song as a playlist track by name
  (`playlistSongByName`, each of several artists too); an album through
  `SongCatalog.albumSongs` — a full album row first, else its songs by `songs.album`, in album
  order (`songs.disc_number` / `track_number` → `CatalogSong.albumPosition`).
- **Albums music.db has nothing of** go to the outbox as `album_requests` (files of their own,
  once per artist + album; hand-off
  [`musicdatabase-album-requests.md`](../handoffs/musicdatabase-album-requests.md)) when the
  playlist / mood is made — not from "Utwory spoza bazy danych" (a playlist's or own mood's ⋮)
  as first planned: an album with no tracks found leaves nothing in the list to ask from. One
  the owner rejected (`SongCatalog.rejectedAlbumRequests`) is marked and not asked for. If
  the user picks "Wyszukaj i dodaj", `findAlbumOnline` looks it up: Spotify's Web API album
  search only with the user's key (the anonymous web-player search has no album query here),
  else a YouTube playlist search for "<artist> <album> album" whose name is the album
  (`sameAlbumName`: "Album - Rumours", "Rumours (Deluxe)"). Its tracks then also get ordinary
  song requests later; the owner accepted the duplicates.
- **A mood** leaves out songs outside the database with no artist (user's decision): a user's
  mood keeps such songs by artist and title (`Mood.tracks`), and without an artist they couldn't
  be asked for or found in MusicDatabase. The screen says so.

## Sharing

A song's "Udostępnij" (search/Ostatnie ⋮, playlist track ⋮, full player) opens
`showSongShareSheet`: YouTube and Spotify share the song's link through the phone's share sheet,
Plik the audio file the phone has. `SearchHit.spotifyUri` prefers
MusicDatabase's `spotify_url` (`CatalogSong.spotifyTrackId`, only when it's a track page — it may
be an album page) over the Spotify playlist's track. `SearchHit` copies go through
`SearchHit._copy`, so a new field survives `withPhoneYouTube`.

The playlist's share icon and ⋮ › Udostępnij open `showShareSheet` (modelled on the reference
app's sheet: preview card + round buttons): Kopiuj link (clipboard), Otwórz w YouTube / Spotify
(`openInYouTube` / url_launcher), Więcej (`share_plus` → the phone's share sheet). The link is
the source playlist's page; a playlist made on the phone (a saved queue) has no link and says so.

### Albums and Leina Player links

A music.db album (the song list "Przejdź do albumu" opens — `albumSongsRoute` — its ⋮ ›
Udostępnij, and Home's album card's long-press menu) opens `showAlbumShareSheet`: Kopiuj link and
Więcej share its **Leina Player link**, Spotify its `albums.spotify_album_id` (read on demand by
`readAlbumSpotifyLink`; few albums have one). An album with no `albums.id` (only the phone's
files name it) has no link.

The link (`AlbumLink` in `data/album_link.dart`) is
`https://shian1000.github.io/leina/album/?id=<albums.id>&title=…&artist=…` — an https address
because chat apps don't make a custom scheme clickable (user's choice: GitHub Pages). The id is
what the receiving phone opens (every phone's music.db shares it); the title is for a music.db
that renamed the album (`albumTitleIn`, `albumSongs`' fallback) or doesn't have it, and for the
page. `AppShell._onLink` parses it before YouTube / Spotify and pushes the album into the tab
shown; a music.db without it shows `songListScreenAlbumEmpty`.

On Android the link goes to `LinkChooserActivity` (an `autoVerify` filter for the host,
`/leina/` prefix), which passes it straight on to `MainActivity` with its task flags — not to
MainActivity itself, which a chat app could start a second time in its own task. Android 12+
opens it without asking only once it has verified the site: `tool/link_site/` is the site
(the user's `shian1000.github.io` repository — copy it to that repo's root and push):
`.well-known/assetlinks.json` names the release key's SHA-256 (`signing.md`; a debug build's
key doesn't match, so there the link opens the browser), `_config.yml` lets Jekyll publish the
dot folder, and `leina/album/index.html` is what someone without the app sees — the album's
names, "Open in Leina Player" (an `intent:` link, for a phone that didn't verify) and the
releases page. Check the verification with `adb shell pm get-app-links
com.shian1000.music_database_app` (`verified` for the host); `pm verify-app-links --re-verify
<package>` asks again after the site changed.

## Android build

NewPipe pages through playlists with protobuf-lite, which reads message fields by name — the R8
rules in `android/app/proguard-rules.pro` that keep `…youtube.protos.**` and
`GeneratedMessageLite` fields are required ("Field browseId_ … not found" otherwise).

A playlist link (YouTube or Spotify) shared to the app ("Udostępnij") or opened with it goes
through the same import
(`runPlaylistImport` in `playlist_import.dart`) and then opens the playlist in Biblioteka.

Playing: a track tap (or "Odtwórz playlistę" / "Odtwarzanie losowe") fills the `PlaybackQueue`
with the playlist; see [`local-library.md`](local-library.md) for the queue.

Tracks not recognised as MusicDatabase songs are listed by the playlist ⋮ › "Wyświetl utwory,
których nie ma w bazie danych" (`missing_tracks_screen.dart`). Its "Poproś MusicDatabase o
dodanie" asks for all of them at once through the outbox's song requests — the same
`SongRequest.of` / `Outbox.requestSong` decision as playing a song music.db doesn't have, so a
video already asked for or a song rejected isn't asked again (another video of a song asked for is:
MusicDatabase puts them in one case) — and sends the outbox right away. It goes
as one `Outbox.requestSongs` batch: the request files are read once for the whole list and the
new requests written into one file (one `requestSong` per track read every request file each
time — 99 tracks took ~2.5 minutes on 2026-12-01). Rejected
tracks (`rejected_song_requests`) are kept out of the screen's list and count, behind a line
that unfolds them; the list and the button decide it with one helper (`_requestOf`), so they
agree. A request
carries the playlist video's length (`duration_s`, from `PlaylistTrack.duration` through
`SearchHit.duration`), so MusicDatabase sees a 30-minute mix for what it is.

Not done yet: Spotify playlists over 100 tracks, other
sources.
