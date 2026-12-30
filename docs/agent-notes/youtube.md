# YouTube: search, matching, playback

Settings: Ustawienia › YouTube (search) and Ustawienia › Odtwarzanie (playback) (`SourceSettings`). Decisions: the phone may find
missing links itself ([ADR 0003](../decisions/0003-app-supports-musicdatabase.md)); GPLv3 /
private use only ([ADR 0004](../decisions/0004-license-and-distribution.md)).

## What MusicDatabase gives us

`songs.youtube_video_id`: a video id (linked), `N/A` (MusicDatabase's `NO_VIDEO_SENTINEL`:
confirmed not on YouTube — never search), NULL/empty (unknown — the phone may search).

`additional_youtube_videos` (migration 0018, MusicDatabase's hand-off
`additional-videos-for-musicdatabaseapp.md`): other uploads of a song (a Topic upload, a live
reupload), only for recognising a video — `SongCatalog.findByYouTubeId` looks there after the
songs' own links (a `bad_youtube_videos` mark for that song wins), so such a video is the known
song and no song request goes for it. Never the song's link: what is about the link itself (a
dead link, a bad mark not to drop) uses `findByOwnYouTubeId`. N/A songs can have rows too.
Shown in Informacje o utworze as "YouTube (inne wydanie w MusicDatabase)".

## Search (`youtube_search.dart`)

Methods tried in order, the next only when one fails: NewPipeExtractor (Android only, `search` on
the same method channel as playback, videos filter; `newpipe.dart`), `youtube_explode` (pure
Dart, also iOS),
yt-dlp via server (**not implemented** — MusicDatabase's server has no endpoint; needs an ADR),
Data API (needs a key; ~100 searches/day of quota). YouTube is only searched on an explicit action
(the "Wyszukaj na YouTubie" button, or tapping a song no source has), never per keystroke.

A result of Wyszukaj's search that is a music.db song still plays the video tapped
(`SearchHit.chosenVideoId`), before any file and over music.db's link: the row shows that video's
length, and the song's own recording may be another one (CHVRCHES' "Forever" played a 9-minute
file and link of two songs instead of the 3-minute video picked). The one exception to "music.db's
link wins", for that play only: the queue keeps the picked video across a restart
(`TrackRef.of(…, keepChosenVideo: true)`), playlists, likes and history don't, and nothing is
reported to MusicDatabase. Removed from YouTube, or with YouTube switched off, the song plays from
its usual sources.

### The artist page's YouTube (`artist_online.dart`, `docs/ideas/artist-page.md`)

Only on its "Szukaj na YouTube" button. Three more NewPipe calls on the same channel:
`searchChannels` (`YoutubeSearchQueryHandlerFactory.CHANNELS` → `ChannelInfoItem`s: the id read
from `/channel/UC…`, else `YoutubeChannelLinkHandlerFactory.getId`), `searchMusicSongs`
(`MUSIC_SONGS` → YouTube Music's `StreamInfoItem`s, uploader = the artist) and `channel`
(`ChannelInfo.getInfo` → its `tabs`, each `ListLinkHandler`'s first content filter a
`ChannelTabs` name; `ChannelTabInfo.getInfo` / `getMoreItems` for `videos` — up to 100 —,
`albums` (releases) and `playlists`; a missing tab is skipped, a failing one too unless all
failed). `YouTubeSearch.searchChannels` / `channel` try NewPipe then youtube_explode (channel
search; uploads only, no releases), never the Data API; `searchSongs` falls back to plain video
search without NewPipe. All three are swappable in tests (`newPipeChannels`, `newPipeChannel`,
`newPipeMusicSongs`…).

The channel is recognised (`recogniseChannel`): channels named after any of the artist's names
(name, Latin form, synonyms — after dropping "- Topic", "VEVO", "Official", "Music", "TV"…;
verified first, Topic channels last) are candidates; the videos of up to three are read and the
ones music.db credits to the artist's id counted (by the video, the phone's match, then
`findByVideoTitle`). Three (or all of an artist with fewer songs) → it's theirs, remembered;
so is a channel YouTube verified that's named exactly like the artist, whatever it uploaded —
a big artist's channel lists its newest videos first, so the 100 read may hold none of the older
songs music.db has (Kylie Minogue's official channel: only Christmas and recent singles, while
music.db has her 2000–2003 albums; checked on the phone 2026-12-19), and the channel search
returns a dozen fan channels of exactly that name, none verified;
fewer, or an artist music.db doesn't have → the page asks "Czy „X” to kanał wykonawcy?" (Tak /
Nie — remembered as no channel / Wybierz inny). The answer is kept per `artists.id`
(`ArtistChannels`, the `shared_preferences` key `artist_page.youtube_channels`, so it's in the
backup), changed or forgotten from the page's ⋮.

Results: only videos that look like music (`looksLikeMusic`: no interview / vlog / trailer /
shorts… in the title, 1–20 min unless a full album or concert), read through `hitForSearchedVideo`
(`parseYouTubeTrack` with `artistNamed`; a channel video is read with the artist as its channel,
YouTube Music's songs as a "- Topic" channel), music.db's songs dropped (they're on the page),
only those whose main credit is the artist, and each title once across the page, the channel,
the search and Spotify.

## Matching a song to a video (`youtube_matcher.dart`)

`pickYouTubeVideo()` is a lite version of MusicDatabase's `score_result()`: title gate (whole
words, bracketed part optional but worth +3), artist gate (main artist or synonym in the title or
the channel name), rejects (karaoke, reaction, behind the scenes, <45 s or ≥20 min, ...), and
points for Topic channels / "official audio", minus for live, remixes, videos/lyrics. Keyword
lists are normalized (`normalizeForSearch`, no diacritics); a keyword in the song's own title
never counts against a candidate. A bracket that only says where the song comes from —
Spotify's "(from Cyberpunk: Edgerunners Season 2)" — isn't a version marker and earns no +3: a
game's or fan's video copies it word for word (a "DEAD AS DISCO" gameplay upload beat the
official one that way); a label's VEVO channel counts like the artist's own (+1), and "Original
(Series) Soundtrack" like "official". Returns `null` rather than a doubtful pick. A full album
(`MatchTarget.fullAlbum`, music.db's `songs.kind`) is the other way round: the query gets
"full album", only videos of ≥20 min with a known duration pass, and "full album" in the title
is a plus (hand-off [`musicdatabase-song-kind.md`](../handoffs/musicdatabase-song-kind.md)).
A version (`MatchTarget.version`, music.db's `songs.version_kind` — MusicDatabase's hand-off
`song-versions-for-musicdatabaseapp.md`) gets its marker in the query ("Artur Rojek Boję się
Live") and counts as the bracketed part of the title, so "(Live)" in a video title is a plus and
not the live penalty; without it the search finds the studio original. A cover's credit goes
into the query the same way (`coverOf`).

Another version the song's title doesn't name (remix, edit, cover, acoustic… — `_otherVersion`)
is **rejected** when a bracket or the part after the last spaced dash names it, and otherwise
(a run-on "Song Space Cat Remix") costs −6 and loses the Topic +3. Before 2026-11-25 it cost
only −3 against the Topic +3, so "Nemreš Bolivit (Space Cat Remix)" by "Renman - Topic" tied with
the original upload, views decided, and the remix went to MusicDatabase as song #5965's found
link. Not counted: a release marker ("Radio Edit", "Album Version", "Remastered" —
`namesRelease()` in `version_names.dart`; still −3 as before), a cover's own credit for a cover
("Acoustic Cover"), and a word that is only an artist's name ("Dub FX"). The song's album is
never part of the target, so an album named "… The Remixes" makes no remix acceptable.

A duet with someone the song doesn't name — the artist part before the first spaced dash names
one of the song's artists and someone else ("Ceca & Goran Bregović - Đurđevdan"; joining words
like "&", "x", "i", brackets, track numbers, a source before a colon and a "feat." guest, who
usually sings on the studio recording too, don't count) — costs −3 (`_otherPerformer`; the
benchmark kept 45/36/15, only live and duet uploads lost points), and TV words ("program",
"Eurosong", "Eurovision") count as live (2026-11-27: a TV duet was picked for Bregović's
"Đurđevdan"). "đ" is often written "dj": the matcher reads "dj" as "d" on both sides, so
"Djurdjevdan", "Durdevdan" and "Đurđevdan" meet.

A concert recording with no live word (2026-12-16, Myslovitz's "Wszystkie narkotyki świata": a
fan's "... - NOWOŚĆ 2021 - Forty Kleparz 04.07.2021" went to MusicDatabase over the band's lyric
video) — `readsAsConcert()`: a full date (04.07.2021, 12/05/1998, 2021-07-04), "NOWOŚĆ <year>" or
a live word — costs −3 for a song that isn't live. "<artist>official" / "official<artist>" /
"<artist>oficjalny" channels count as the artist's own. A live song (`MatchTarget.live`, set from
`version_kind` 'live' in `song_catalog.dart`, else read from the version label) turns it round: a
candidate that doesn't read as a concert is another version, −3 and no Topic +3 (Alabama Shakes'
"Gimme All Your Love (Live from the Artists Den)" lost to the studio "- Topic" upload without it).

Cyrillic (2026-11-28, the "GTA: Криминальная Россия" Spotify playlist: 25 of 38 tracks found
nothing). Spotify names Russian acts in Latin letters ("Mikhail Krug", "Garyk Krichevsky",
"Butyrka") while their uploads say "Михаил Круг"; the artist gate turned every one down. When the
song or the video has Cyrillic, the title and artist gates (and the own-channel +1) also compare
both sides in loose Latin letters (`_loose`: transliterated, then the spellings
transliterations disagree on — kh/h, ts/c, y/j/i, w/v, "ii" — made one), so "Garyk Krichevsky"
and "Гарик Кричевский" are both "garik krichevski", and "Obozhayu (Обожаю)" finds "Обожаю". Only a
matching key, never shown (names are never transliterated on the phone). Latin against Latin is
compared as before (the benchmark gave the same picks before and after: 48 same / 34 other / 12
none of 94). The keyword lists have Russian words too
(normalized: "й" is "и"): "концерт", "вживую" are live, "версия", "ремикс", "кавер" another
version, "караоке", "минусовка", "реакция" not the song, "клип", "текст" a video — before them the
phone played "Водочку пьем (Версия)" and a "(Юбилейный концерт)" for studio songs. Still missed:
names that sound alike but aren't spelled alike ("Car-Man" / "Кар-Мэн").

A track known only by name (`SearchHit.youTubeOnly`, a Spotify track not in music.db) has its
artists joined ("Way Out West, Eelke Kleijn"); each of them is also one of the artist's names
(`MatchArtist(label, label)` reads them as synonyms), so the label's own "Way Out West - Surrender
(Eelke Kleijn Remix)" passes the artist gate. The query is unchanged.

An album's short, common titles (2026-12-08, Alice & the Mountain's "Nine Lives", no links in
music.db yet: 4 of 12 songs not found). "Alice & the Mountain Red" gave mountain-bike videos in
Alice Springs — the Topic upload wasn't among the results at all, though it turned up in another
song's search. When the plain query finds nothing, `TrackPlayer.pickVideo` searches once more
with the album after the artists (`MatchTarget.albumQuery`: none without an album, for a full
album, or when the album is the title); that put Red, Like in a Dream, Big Cities and Resting
Place first. On 65 random linkless songs with short titles the plain query missed only 3, and
the album query never rescued a right one — it's for acts with common words in their name. The
wider search brought a "DRUMMER REACTS" video once: "reacts" / "reacting" are now not the
song. Under 45 s still means a teaser or a Short, except the artist's own Topic upload of
exactly the title — an album's intro ("Dreamwave", 21 s).

"Not found" results from before the matcher last learned to find more are searched again:
`youTubeMatcherChangedAt` in `youtube_matcher.dart`, checked when `YouTubeLibrary` loads (a clock
still before it, as in tests, keeps them). Move it forward with every such change. The other way
round, `youTubeMatcherStricterAt`: videos the phone found itself before the matcher learned to
turn more down are searched again — only those whose title or channel is in Cyrillic (the
2026-11-28 Russian keywords) or whose title `readsAsConcert` (2026-12-16); widen it for a change
that affects other videos. Finding the same video again reports nothing new to MusicDatabase (the outbox skips a
song + video already reported).

Benchmark against MusicDatabase's own picks (plain Dart, no phone; candidates come from
youtube_explode, whose results look like NewPipe's — both read YouTube's web search):

```bash
dart run tool/youtube_match_benchmark.dart <music.db> 120            # searches, then scores
dart run tool/youtube_match_benchmark.dart <music.db> 120 --offline  # cached results only
```

Search results are cached in `build/youtube_match_benchmark/candidates.json`, 4 s apart — tune
offline instead of re-querying YouTube. The sample is every k-th song of the given music.db, so
it shifts whenever that file gains songs (MusicDatabase's automation adds them every few minutes)
and `--offline` then scores only the few cached ones ("Songs: 2"): benchmark a snapshot
(`sqlite3 <music.db> ".backup <copy>"`), run once online to fill the cache, then compare the old
and new matcher on it offline with the same sample size. On 113 songs (2026-10-11): 56% the same video as
MusicDatabase, 39% another one (mostly as good or better: official audio instead of a fan
re-upload MusicDatabase picked), 5% none; MusicDatabase's video wasn't in the results at all for
17%. Known wrong picks left: an artist name contained in another's ("Aurora" in "Aurora Olivas").

## Playback on Android (`youtube_audio.dart` → `NewPipeBridge.kt`)

- NewPipeExtractor (JitPack, `com.github.teamnewpipe:NewPipeExtractor`) behind the
  `music_database_app/newpipe` method channel; returns the audio streams, Dart prefers itag 251
  (Opus 160k), then 140 (AAC 128k), unconverted, for playing and for the cache / "Pobierz" alike (no quality setting; the ~256k streams are Premium-only). `just_audio` streams the URL directly — URLs are tied to the
  phone's IP, so they can't be resolved on a server for the phone.
- A video with YouTube's automatic dubbing has each itag once per language; the bridge sends
  NewPipe's `audioTrackType` and `_best` keeps only the `ORIGINAL` track (else the ones not
  marked dubbed / descriptive) — taking the first 251 played a talk in German. A copy cached
  before that fix stays dubbed until it leaves the cache.
- `youtube_explode` can still search but its stream downloads get 403 (no PO tokens/challenge
  solving) — don't use it for playback.
- NewPipe currently returns `c=VISIONOS` stream URLs, which work with a plain GET from just_audio.
  If YouTube starts rejecting them, NewPipe's own player sends client-specific User-Agents and a
  POST with `rn`/`range` parameters (`YoutubeHttpDataSource` in the NewPipe app).
- Build needs core library desugaring with `desugar_jdk_libs_nio` (minSdk < 33) and R8 rules in
  `android/app/proguard-rules.pro` (Rhino; `-dontwarn` for desktop-JDK classes) — the release
  build fails without them.
- YouTube regularly answers 403 for one video's stream address for a while (seen often, also
  after many requests for the same video from one IP) while a freshly resolved address works:
  `YouTubePlayback` resolves and tries once more before giving up, and so does a download to the
  cache (`YouTubeLibrary.download`'s `freshUrl`). Test with varied videos.
- Age-restricted videos (NewPipe's `AgeRestrictedContentException`, `isAgeRestricted`) can't
  be streamed without a signed-in Google account, and NewPipe has no login: yt-dlp with every
  player client (embedded, TV, iOS, VR, creator…) got the same "Sign in to confirm your age"
  (2026-11, Russell Nash - Tuono). Such a video is remembered (`youtube_age_restricted`) and
  another upload of the song plays in its place — usually the "Topic" channel's audio or a lyric
  video, which have no age check: `TrackPlayer.findStandIn` takes a playlist's video, else the
  matcher's pick from a search, never one known to be age-restricted (user's request,
  2026-11-27, for people without the server). Its own switch, on by default, under the playback
  methods (`SourceSettings.ageRestrictedStandIn`) — not "Włącz szukanie w serwisie YouTube",
  which the Huawei had off. Switching it off forgets the stand-ins found (`forgetStandIns`), so
  a wrong one is picked again. The search for a stand-in also takes the channel of the
  age-restricted video (in the same results) as another name of the artist
  (`MatchTarget.withArtistAlias`): music.db's "Goran Bregović - Đurđevdan" was uploaded by
  "Bijelo Dugme", whose name the song's other uploads carry. The stand-in is phone-only: music.db's link stays,
  nothing goes to the outbox (the video is right, just not playable here), and "Pobierz" /
  caching ahead keep the stand-in's audio. The other streaming methods are skipped once one met
  the age check. Only when no stand-in is found (remembered for `notFoundFor`) or it fails does
  the YouTube app open the original; the status line says so before ("szukam innego wgrania…",
  "otwieram aplikację YouTube…") and the outcome after (`YouTubePlayedVia.youtubeAppAgeRestricted`).
  A file (the server's library or the phone) still plays before any of this.
- A queue song handed to the YouTube app is parked in the player (`PlaybackQueue._play` →
  `PlayerController.park`, `AudioBackend.showParked` for the notification): the full and mini
  player and the notification show it, paused, and "Odtwórz" opens it again — before
  2026-11-27 they kept showing the song paused before it while Kolejka was on the new one.

## What the phone remembers (`youtube_library.dart`, tables in `local.db` v2, v6, v7)

- `youtube_matches` (`main_db_id` → `video_id`): videos the phone matched itself. Kept after the
  file leaves the cache; `SearchHit.youtubeVideoId` prefers music.db's own link. Since
  2026-10-14 (owner's request) a video found for a song music.db has **no** link for goes to the
  outbox as `found_youtube_links` — when `TrackPlayer.findVideo` finds it, and after each
  music.db load for older or otherwise-made matches (a shared video recognised as a song,
  `video_link.dart`) — see [ADR 0005](../decisions/0005-outbox-for-musicdatabase.md). The phone
  keeps playing its match until music.db settles the song, as before.
  Before searching, `findVideo` tries the videos Biblioteka's playlists have for the song
  (`PlaylistLibrary.videosOf`, `TrackPlayer.playlistVideosOf`): the first one not removed, not
  turned down and accepted by the matcher for the track's stored names ("Artist - Title", no
  channel — the video's own title isn't kept) is used and reported instead, with
  `video_title` = those names and `video_channel` NULL. Played from the playlist itself the
  track's video was always used (`playlistHit` gives it as `phoneMatch`), but a song played
  from anywhere else (search, a radio, an album) searched afresh — that's how song #5965 got
  a Topic remix while "ダウンロード (2020.08)" held the original (2026-11-25).
- `youtube_track_matches` (v6): the same for tracks that aren't MusicDatabase songs (Spotify
  playlists), keyed by normalised artist + title — see [`playlists.md`](playlists.md).
- `youtube_not_found` (v7): a search that found no sure match (`TrackPlayer._findVideo`; a failed
  search — offline, errors — doesn't count). Gives `YouTubeLink.notFound`: no YouTube icon, the
  queue and caching ahead skip the song without searching, but a **tap** (`allowExternal`)
  searches again. Expires after `YouTubeLibrary.notFoundFor` (30 days — the video may be
  uploaded later); a found video clears it. Keyed `db:<id>` or `track:<artist>\n<title>`.
- `youtube_age_restricted` (v25): videos with YouTube's age check, each with its stand-in
  (`stand_in_id`; NULL with `checked_at` = searched and none found, `checked_at` 0 = not looked
  for yet). A stand-in removed or age-restricted itself is looked for again at once.
- `youtube_removed_videos` (v10): videos YouTube no longer has — see
  [`playlists.md`](playlists.md) ("Videos YouTube removed"). `withPhoneYouTube` drops such a
  video from a row — music.db's own link too (`SearchHit.mainVideoRemoved`), so the song is
  matched on the phone like one without a link. Anything reading a row's `playlistVideoId`
  straight from the queued row (`TrackPlayer.youTubeUri` — "Otwórz w YouTube" inside the
  playlist) checks `isVideoRemoved` itself and falls back to the replacement.
- **Videos MusicDatabase found bad** (music.db's `bad_youtube_videos`, since 2026-10-14 —
  [hand-off](../handoffs/musicdatabase-bad-videos.md)): read by `SongCatalog.badVideos` and handed
  to `YouTubeLibrary.useBadVideos` on every music.db load (`main.dart`, `_forgetSettledMatches`).
  "Every song" rows count as removed (`isVideoRemoved`), "one song" rows only for that song
  (`isWrongFor` — skipped in `TrackPlayer._findVideo`, dropped by `withPhoneYouTube`, not saved
  from a shared link); the phone's matches to them are deleted, so those songs are searched
  again. Held **in memory only**, not in `youtube_removed_videos`: MusicDatabase takes a video off
  the list when the owner picks it, and a stored mark would then hide music.db's own link (and
  report it dead). Also never applied to a video that is some song's music.db link. Shown under
  "Linki" in "Informacje o utworze" (per-song rows, `SongDetails.badVideos`).
- **Links the user set by hand** (2026-10-15): "Informacje o utworze" › Linki has a pencil on
  "YouTube (music.db)" and "Teledysk (music.db)" (a link or a bare id; empty = none; "N/A" for
  the song). They're field corrections in the outbox, and the only corrections the phone uses
  at once: `main.dart` `_useUserYouTubeLinks` reads the corrections still against music.db's
  current value (`Outbox.correctionOf`) into `YouTubeLibrary.useUserLinks` (in memory — the
  outbox is the store), and `withPhoneYouTube` puts them into the row's song
  (`CatalogSong.withUserLinks`; `fromMusicDb` gives music.db's own). They beat music.db's link
  and phone matches, aren't subject to `isWrongFor`, and aren't reported as dead music.db links
  (`TrackPlayer._reportIfMainLink` checks `fromMusicDb`) nor as `found_youtube_links`. A
  downloaded music.db with another value drops them. [Hand-off](../handoffs/musicdatabase-youtube-links-by-hand.md).
- **Music video** (`songs.music_video_youtube_id`, `CatalogSong.musicVideoId`): only opened —
  the full player's YouTube button asks "Utwór na YouTube" (from the player's position) /
  "Teledysk na YouTube" (from its start) when a song has both; never played or matched.
- **Server values win, phone values fill gaps** (user agreed): a music.db link or "N/A" always
  beats anything the phone found. So after each new `music.db` is loaded,
  `YouTubeLibrary.forgetSettled` (called from `main.dart`, `_forgetSettledMatches`, once per
  download) deletes `youtube_matches` / `db:` not-found rows of songs music.db now settles — or no
  longer has. A music.db link in `youtube_removed_videos` settles nothing: the phone's replacement
  stays until MusicDatabase puts a different link there (or "N/A"). Name-keyed track entries (Spotify) aren't touched: they have no song id.
  Pamięć podręczna › *Dopasowania z YouTube* forgets all phone matches or all not-founds by hand
  (`forgetPhoneMatches`, `forgetNotFound`), to re-search with a better method. Cached audio
  isn't deleted with them. Expired not-found rows are deleted on load.
- Rows are made once (a queue keeps its songs as they were, a playlist screen builds them on
  load), so `withPhoneYouTube()` (`combined_search.dart`) re-applies all of the above wherever a
  row is shown or played: `playlistHit`, `resolveTrack`, `searchEverywhere`, the Kolejka screen
  and `TrackPlayer`. Showing a stored row without it gives stale icons (the Kolejka bug: videos
  found by caching ahead didn't show there).
- `youtube_cache` + files in `<support dir>/youtube_cache/<id>.webm|m4a`: up to
  `SourceSettings.cacheLimit` (default 25), least recently played deleted first. `.part` files
  left by interrupted downloads are deleted on start. A video downloaded with "Pobierz" stays in
  the same table with `pinned` = 1 (local.db v18): outside the limit, left by "Wyczyść", and
  `YouTubePlayback` plays it from the phone whatever the playback methods are (cache method off
  included). `download(pin: true)` pins also a video already cached or being downloaded by
  caching ahead — a second `download` of a video waits for the first one's future. With a
  download folder set (`SourceSettings.downloadFolder`) a pinned file moves there as
  `Artist - Title.<ext>` (`file_name` then a full path) and back to `youtube_cache/` when
  unpinned — see `download_files.dart` and [`local-library.md`](local-library.md).

Playback (`lib/src/playback/youtube_playback.dart`, `YouTubePlayback`): the switched-on
`YouTubePlaybackMethod`s in the user's order (Ustawienia › Odtwarzanie › Źródła › YouTube — the screen "Sposoby odtwarzania YouTube";
default cache → NewPipe → youtube_explode → yt-dlp server → YouTube app), first that works wins.
The YouTube app method opens `https://www.youtube.com/watch?v=<id>` — on Android by naming the
YouTube app's package (`openInYouTubeApp` → `MainActivity.kt`, then a browser that isn't this
app), never through url_launcher's "whatever handles the link": the app handles YouTube links
itself now, so that would open Leina Player again. Elsewhere url_launcher (`openInYouTube`) — for a song played from an imported YouTube
playlist, `watch?v=<that playlist's video>&list=<playlist id>` instead (`TrackPlayer.youTubeUri`;
the playlist's video may differ from music.db's, and only it opens at the song's place in the
playlist). It pauses our player and ends — it can't report whether the video
then plays. A streamed song is cached by `YouTubeLibrary.download()` **next to** playback, with
1 MB `Range` requests. Don't switch to just_audio's `LockCachingAudioSource`: it fetches with one
long request, which YouTube throttles to about playback speed, so the file was only complete at
the end of the song (and never when skipped) — tried on the Huawei, nothing got cached. The cost
of the separate download is fetching each new song twice (~4 MB).

NewPipe also offers a YouTube Music songs filter (`YoutubeSearchQueryHandlerFactory.MUSIC_SONGS`)
with cleaner artist/title results; not used, because the matcher and its benchmark are tuned on
plain video search.

## Links given to the app (`incoming_links.dart`, `video_link.dart`, `MainActivity.kt`, `LinkChooserActivity.kt`, `LinkTargets.kt`, `LaterLinks.kt`)

YouTube and Spotify links alike (Spotify's side: [`playlists.md`](playlists.md)).

- `SEND text/plain` ("Udostępnij") also goes to `LinkChooserActivity` — sharing to the app is
  the choice already, so a video or Spotify track gets only "Jak odtworzyć?" (with "Anuluj", not
  "Wróć"; user's request, 2026-11-01) and anything else (playlists, albums, `spotify.link`, other
  text) is passed on to `MainActivity` as the same `SEND`. `VIEW` (a tapped link: youtube.com / m. / music. / youtu.be, open.spotify.com,
  spotify.link, spotify.app.link) goes to `LinkChooserActivity` (user's decision): a native,
  translucent activity with a half-screen sheet "Otwórz w…" — Leina Player (hidden for paths the
  app can't use, e.g. a channel), the service's app (only if installed), the default browser —
  plus "Od kogo" (user's decision, 2026-12-17; it took the place of a "Zapamiętaj wybór" checkbox
  — the default choice is set only in Ustawienia › Otwieranie linków): the friend who sent it,
  prefilled with the person picked in the last 15 minutes (`LaterLinks.recentPerson`; friends
  send several at once — the sender can't be read from the link: YouTube's `is=` and Spotify's
  `si=` are new random values on every share, checked 2026-12-17). Whatever the link is then
  opened in (or saved for later, at once, with no "Od kogo?" page) becomes their
  recommendation (`LaterLinks.recommend`, Ja › Znajomi); a remembered choice shows no sheet and
  records none. Native so it shows at once over the app the link was tapped in,
  without starting Flutter. Leina Player forwards the link to `MainActivity` (NEW_TASK |
  CLEAR_TOP | SINGLE_TOP → `onNewIntent` on a running app). For a video or Spotify track it
  first asks "Jak odtworzyć?" — Odtwórz teraz / Odtwórz jako następny / Dodaj do kolejki (user's
  request), with the "Od kogo" row there too (user's request, 2026-12-22: the three options record
  the friend, but the page didn't show whether one was picked); the answer rides as the `EXTRA_PLAY` extra (`next` / `end`, none = now), and
  `LinksBridge` hands Dart each link as `{url, play}` (`IncomingLink`, `LinkPlay`). Queued songs
  go through `queueSongs` (the "Dodano do kolejki" toast) and leave the app's screen as it was.
  A remembered Leina Player choice skips the question and plays now, as before.
- The sheet shows the link's name, not its address (`LinkNames.kt`; user's request): natively,
  as Flutter isn't running, from YouTube's oEmbed and Spotify's embed page (Spotify's oEmbed
  names no artist), asked when the sheet opens and only by the id in the link. The name replaces
  the kind's line and the kind + channel / artist the address's, so no row moves when the answer
  comes. No answer, a channel or a `spotify.link`: the address stays. Switch: "Pokazuj nazwę z
  linku" (`show_names` in `link_chooser`, on by default), also counted in Prywatność i
  połączenia's "Teraz: …" lines.
- "Odtwarzaj w tle" (Ustawienia › Otwieranie linków, native pref `play_in_background`, on by
  default; user's request and choice, 2026-12-16): the three answers (and a remembered Leina
  Player choice for a video / track) don't start `MainActivity` but go to the Dart already
  running — `MainActivity.sendLinkInBackground` → `LinksBridge.sendInBackground` → the
  `backgroundLink` call, an `IncomingLink` with a `reply` that `AppShell._playInBackground`
  completes with a note (no route, sheet or snackbar touched). With audio_service's service in
  the foreground (`LinkTargets.musicServiceInForeground` — music playing or paused) Dart
  replies at once (`atOnce`), the chooser closes (a remembered choice shows no sheet at all)
  and the note comes later as `showLinkToast`. Otherwise the chooser shows "Szukam utworu…"
  until the work is done and closes with the note as a toast. It waits on purpose: while its
  activity is visible Android 12+ lets the app start that foreground service, which the hidden
  app can't, and doesn't freeze it mid-lookup. No engine
  (`links` null — the process was killed) or no listener yet (`null` reply): the app opens as
  without the switch. A cold start without a screen (a headless engine) was left for later.
  Playlists and albums always open the app (import and preview need it). A killed app that
  opens takes the link only once the saved queue is back (`_incomingLinks.start()` waits for
  `_sessionRestored` in `main.dart`): taken after the first frame, "Dodaj do kolejki" went into
  the still empty queue, played, and the saved queue was never put back — it was lost (seen on
  the Pixel). Tried on the Huawei (Android 10) and the Pixel (Android 17): queued and played
  from the launcher / YouTube, and with the app killed all three answers open it, keeping the
  queue ("Odtwórz teraz" leaves it in Kolejki's "Ostatnie"). Testing a killed app:
  with paused music `am kill` doesn't stop it (the foreground service), `am crash <package>`
  does and keeps the scheduled-music alarms, which `am force-stop` would cancel.
- Remembered choices (ask / leina / app / browser, per service) live in native
  SharedPreferences `link_chooser`, read and set from Dart over the links channel
  (`readLinkChoices` / `saveLinkChoice`; Ustawienia › Otwieranie linków). Which app "app" and
  "browser" mean is picked there too ("Domyślna aplikacja YouTube / Spotify", "Domyślna
  przeglądarka" — `DefaultApp`, keys `default_<youtube|spotify|browser>`, none = the service's
  own app / the phone's default browser): `LinkTargets.appsFor` asks Android which apps open a
  sample link (the manifest's `<queries>` lists the YouTube and Spotify hosts, else Android 11+
  hides them). `serviceApp` / `browserPackage` use the picked app while it's installed, so the
  sheet's rows, remembered choices and `openYouTube` / `openSpotify` (links the app sends on)
  all follow it. The old "Inna aplikacja…" (`other`, key `other_<service>`, until 2026-12) is
  turned into "app" with that app as the service's default the first time it's read. The sheet takes the
  app's theme: `main.dart` sends both themes' colours + `themeMode` (`setLinkChooserLook`) on
  every theme change; until the app has run once it uses a plain light/dark look.
- "Zapisz na później" (supported links only) swaps the sheet to "Od kogo?" — people picked most
  recently first, "Nowa osoba" types a name in place (`adjustResize` + IME insets keep it above
  the keyboard). Saved natively in SharedPreferences `later_links` (`LaterLinks.kt`) because
  Flutter isn't running; Dart (`later_links.dart`, `LaterLinks` notifier) reads and changes them
  over the links channel (`laterLinks`, `addLaterPerson`, `updateLaterLink`, …) and re-reads on
  every resume. Shown in Ja › Na później (`later_links_screen.dart`),
  which looks up titles for untitled links once per opening (`describeLaterLink`, the same
  recognition as opening the link) and stores them back. A remembered choice skips the sheet, so
  nothing can be saved then. Phone-only, not synced with MusicDatabase.
- Opening outside the app always names the package (`LinkTargets.openInApp` /
  `openInBrowser`) — the system's choice for these links may be this app, which would loop.
  Both app packages are in `<queries>`.
- Not `autoVerify` — only YouTube/Spotify can verify their domains, so on Android 12+ their apps
  keep the links until the user turns off "Otwieraj obsługiwane linki" for them and allows the
  links for Leina Player (Otwieranie linków explains it and opens the settings screen). Older
  Android (the Huawei) shows the system chooser first, unless an app was set as "always".
- Delivery: `AudioServiceActivity` keeps one cached engine, so a link can arrive (a) on a cold
  start — `LinksBridge` keeps it and Dart asks with `initialLink` after the first frame, when
  `AppShell` listens — or (b) to a new activity / `onNewIntent` on a running engine — pushed with
  `invokeMethod('link')`, which falls back to `initialLink` if Dart isn't listening yet. Intents
  redelivered when the app is reopened from Recents (`FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY`) are
  ignored. Flutter's own deep linking stays off (`flutter_deeplinking_enabled` = false on
  `MainActivity`): on, it also pushed every forwarded link as a named route, and with no routes
  the app crashed in `_onUnknownRoute` (Pixel, 2026-10-22).
- A video is recognised like a playlist track (music.db's video, a phone match, then title →
  `findByVideoTitle`); a song found by title gets the video saved as a phone match unless MusicDatabase
  says something about its video (incl. N/A). Reading the title costs one request (NewPipe
  `video`, else youtube_explode `videos.get`); a song known by its video needs none.
- Testing with adb: target the activity (`am start -n com.shian1000.music_database_app/.LinkChooserActivity
  -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT <link>`; a tapped
  link: `-n …/.LinkChooserActivity -a android.intent.action.VIEW -d <link>`). Don't
  `am start -a android.intent.action.CHOOSER` with a made-up `EXTRA_INTENT`: on the Huawei it
  started an endless loop of invisible chooser activities that blocked the screen until
  `am force-stop com.android.systemui`.

Not done yet: PO tokens (not needed so far), iOS streaming without youtube_explode, yt-dlp via
the server.

## Making a YouTube playlist (`youtube_account.dart`, `youtube_api.dart`, `youtube_export.dart`)

A Biblioteka playlist with no link (made on the phone, or a MusicDatabase folder) gets "Utwórz na
YouTube" ("Dokończ na YouTube" when stopped half-way) in its share sheet (`youtube_export_dialog.dart`). The phone does it itself
with the YouTube Data API — MusicDatabase isn't involved (user's choice; its own
`create_yt_playlist()` uses the owner's token on the server).

- **Sign-in:** `google_sign_in` (Credential Manager) with the Google account picked on the phone
  — separate from the MusicDatabase login; only its e-mail is kept (Ustawienia › Konto shows it,
  with "Wyloguj"). Google Cloud project with YouTube Data API v3, OAuth consent screen in
  "Testing" (testers listed there), scope `auth/youtube`. Two OAuth clients: **Android**
  (package `com.shian1000.music_database_app` + SHA-1 of the signing key) and **Web**, whose id
  is `serverClientId` — `GOOGLE_WEB_CLIENT_ID` in the git-ignored `tool/release.env`, passed as a
  `--dart-define` by `tool/build_release_apk.sh`; without it "Utwórz na YouTube" is left out
  (`YouTubeAccount.supported`). The release is signed with the release key ([`signing.md`](signing.md),
  SHA-1 `D7:1B:8B:4C:8C:50:0D:6C:80:04:C5:07:5C:20:17:59:B7:9B:76:47`): building with another key
  (another machine's debug key) breaks sign-in (often reported as "canceled") until its SHA-1 is
  added to the Android client. Android only; iOS would need its own client.
- **Quota:** 10 000 units a day per project, 50 per playlist and per added video — ~200 songs.
  Videos come from what playback would use, else the phone's own search (no API quota).
  Progress is saved after each song (`playlists.youtube_copy_id` / `youtube_copy_done`,
  `local.db` v15, phone only, not synced), so a run stopped by the limit, a lost connection or
  "Przerwij" is finished from the same sheet ("Dokończ…"); a playlist deleted on YouTube
  meanwhile is made again.
- **Unlisted** (user's choice), and a copy: later changes to the Biblioteka playlist don't reach
  it (user: maybe later). Once finished, the share sheet shows its link like an imported one.
