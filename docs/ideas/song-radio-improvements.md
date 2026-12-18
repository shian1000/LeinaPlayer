# A better song radio

**Status (2026-12-18):** stage 1 and the settings are built; stage 2 waits for global
playlists. The radio: `radioIds` in `song_radio.dart`, worked out in a background isolate by
`RadioSources` (`radio_sources.dart`) for `SongRadioScreen` ("Przejdź do radia utworu"), with
`playlist_affinity.dart`, `taste_profile.dart` (shared with Odkrywaj's "Dla Ciebie") and the
weights of `RecommendationSettings` (Ustawienia › Radio i Odkrywaj); the endless radio is
`PlaybackQueue.extendRadio` on queues marked `QueueOrigin.radioSeed`; an artist's radio
(`artistRadioIds`, `RadioSources.artistRadio`) is ready for an artist page, not shown yet.
Before: a list of 50 songs scored by shared artist, moods, genres, language, country and
decade, with a little chance and at most 8 songs per artist, worked out in the screen's
`build`.

## What music.db holds now (2026-12-18)

39 268 songs (the radio was written at ~23k). Genre 94 %, year 99.9 %, `album_id` 99.8 %;
language known for only 39 % (the rest `und`), so it rarely helps; `version_of` 1.7 %, covers
0.5 %, 170 `soundtrack_works`, 1 389 `additional_song_artists`. music.db has no playlists: an
account's playlists are in its private `user.db` on the server (the logged-in user's sync to the
phone already).

## Stage 1 — on the phone only (decided: build it)

1. **Playlists the songs share.** Sources: Biblioteka's playlists (made on the phone, synced with
   the account, imported from YouTube / Spotify) and the user's own moods.
   - Song level: songs on a playlist with the seed score; less from big playlists (e.g.
     `1 / log(size)` — 500 songs is a loose bag, 15 a deliberate pick), more for neighbours in
     order (±3 places).
   - Artist level: artists who often share playlists count as alike — works when the seed is on
     no playlist (most of the catalog).
   - Every playlist weighs the same, imported or made in Leina Player (user's decision,
     2026-12-18 — imports weighing more was dropped).
2. **music.db's new fields.**
   - Versions: one place per family (original, live, remix…) — no three "Creep"s in a row.
   - Covers: a cover's original and the other way round score.
   - `soundtrack_works`: the same film / game / anime is a strong bonus.
   - The same album: a small bonus, capped, so the radio doesn't turn into the album.
3. **The listening stats** (one module shared with Odkrywaj's "Dla Ciebie" —
   [`discover-for-you.md`](discover-for-you.md)): often-skipped songs a little down, liked and
   much-heard ones a little up. Only a slight tilt — the radio stays about its seed.
4. **Off the main isolate.** `songRadio` now runs over the whole catalog in the screen's
   `build`; at 39k songs that risks freezing the Huawei. Run it in an isolate / through
   `SongCatalog.derived`, whatever else is built.
5. **An endless radio** (decided: yes, behind a switch — off keeps today's list of 50): when a
   radio's queue nears its end, more songs are added with the last heard ones as new seeds
   (Spotify-like).

## Settings shown to the user (decided)

Every coefficient is the user's to adjust (2026-12-18): a new screen Ustawienia › "Radio i
Odkrywaj" with a section for each, a slider per weight (artist, genres, moods, playlists,
language, country, decade, album, covers / versions, soundtracks, the stats' tilt, chance, the
threshold a song must reach, songs per artist and per album, the radio's length) and "Przywróć domyślne"; the endless radio's switch is there
too. Odkrywaj's section: [`discover-for-you.md`](discover-for-you.md). Phone only, not synced
(in the backup as any `shared_preferences` key).

## Stage 2 — other people's playlists (later)

Assumption (user's): MusicDatabase will one day have **global playlists** — public, findable in
search. Those are a source as they are, no privacy problem: songs that share global playlists
score like in stage 1. Until then, other accounts' private playlists would only ever be used as
an aggregate worked out by MusicDatabase (pairs of songs / artists shared by playlists of at
least 2–3 different people, so no one's playlist can be read back), because music.db is public
(GitHub release). Either way it's MusicDatabase's logic (ADR 0003) and a new kind of data from
it: an ADR, a hand-off and an entry in Prywatność i połączenia / `PRIVACY.md` first.
