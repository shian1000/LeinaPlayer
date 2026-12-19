# The artist page ("Inne utwory wykonawcy")

**Status (2026-12-19):** built — `screens/artist_screen.dart` (the page, `ArtistRadioScreen`,
`openArtistOf`), `data/artist_page.dart` (`ArtistRef`, its songs, albums, top songs),
`data/artist_online.dart` (the remembered channel `ArtistChannels`, recognising the channel,
filtering online results), the channel / YouTube Music calls in `NewPipeBridge.kt`,
`newpipe.dart` and `youtube_search.dart`, and Spotify's artist in `spotify_playlist.dart`.
Subscriptions are for later, not part of it. Checked on the Huawei (2026-12-19). Decided after
building: a channel of an artist music.db lacks is kept by name (no id to key it by); a channel
is sure from 3 matching songs, up to 3 candidates checked, or when YouTube verified a channel named
exactly like the artist (a big artist's newest 100 uploads may hold none of music.db's older songs —
seen with Kylie Minogue on the phone); Spotify's market is the phone's
country (`US` when unknown).

## Reaching it

- **A tap on the artist** in the full player (the long press keeps copying the name —
  `CopyableName`); one artist opens the page at once, several ("A feat. B") a small menu to pick
  one. Likewise the heading of Informacje o utworze — not the mini player, which only opens
  the full player (user's decision, 2026-12-19).
- **By `artist_id`, not by name.** Names drift ("Кино" / "Kino", `artists.synonyms`,
  `name_latin`); subscriptions later need a stable key anyway. Songs only on the phone (no
  music.db artist) still go by name.

## What the page shows (Spotify-like, from our own data)

1. **"Najczęściej słuchane przez Ciebie"** — from the listening stats, on top (there is no
   global popularity; the "popular" ones are the user's).
2. **Albums** from music.db (`album_id`, year, `albums.type`), grouped; versions and covers in
   sections of their own or marked.
3. **"Występuje też w"** — songs where the artist is a guest (`additional_song_artists`).
4. **"Radio wykonawcy"** — the artist-level alikeness of the radio's stage 1
   ([`song-radio-improvements.md`](song-radio-improvements.md)).
5. **A short info block** — origin, Latin form, other names.
6. **Online, on a button only** (as Wyszukaj's online search — never by itself): YouTube, see
   below; **Spotify only with the user's Web API key** (its track / artist search needs it; the
   web player's anonymous search has a changing hash, too fragile). Without a key, YouTube alone.

Songs found online that music.db lacks show "*" as everywhere, and playing one sends a song
request to MusicDatabase as any such play does.

## YouTube: the artist's channel and a search — both (user's choice)

NewPipeExtractor 0.26.5 (the app's) can search channels and YouTube Music and read a channel's
tabs; `NewPipeBridge.kt` exposes only video search (`YoutubeSearchQueryHandlerFactory.VIDEOS`)
today, so the bridge grows.

**The channel** — the cleanest and fullest source when the artist has one: official, VEVO, or
"Artist - Topic" (YouTube Music's channels: clean titles, whole albums). Its tabs: releases /
albums (ready albums as playlists, also ones music.db lacks), videos, playlists.
- Finding it surely: search channels by the name, take candidates (exact name, "- Topic",
  "VEVO", "Official"), check how many of a candidate's videos match the artist's music.db songs —
  several matching means it's theirs; unsure → ask the user ("Czy to kanał X?").
- Remembered per artist on the phone, by `artist_id`. Later it may go to MusicDatabase as a
  field correction of the artist (the phone fills a gap, MusicDatabase's value wins — ADR 0003;
  needs a hand-off and a music.db field).
- Non-music uploads (interviews, vlogs, shorts, trailers) are left out by
  `parseYouTubeTrack()` and the length.

**The search** — for artists with no channel (small, old, only fans' uploads) and songs missing
from the channel. YouTube Music's "songs" filter (NewPipe has it) rather than plain videos: the
results carry the artist and often the album, less guessing from titles; plain videos as the
fallback. Only results whose artist is this artist stay, through `artistNamed` — a fan's channel
must never pass as the artist (it happened with search results before — AGENTS.md).

**Together**: music.db first, then "Z kanału X", then "Z wyszukiwania"; duplicates against
music.db (the matcher) and between the sources dropped.

Prywatność i połączenia already lists YouTube with "Tylko gdy sam tego użyjesz"; it and
`PRIVACY.md` gain that the artist's name is searched and the channel's contents fetched.

## Later: subscribing to an artist (not now)

- **"Nowe w bazie od X"**: after a sync the phone compares new music.db songs of subscribed
  artists — no new connection.
- **"X wydał coś nowego"**: real new releases — better found by MusicDatabase, which already
  looks albums up on MusicBrainz / iTunes; the phone only reads it (ADR 0003). The remembered
  YouTube channel also gives a cheap source: its RSS feed (`feeds/videos.xml?channel_id=…`, no
  key, one request per artist) — an automatic connection, so it gets a switch.
- To be decided then: syncing subscriptions with the account, the notifications, the privacy
  entry. Keeping the channel by `artist_id` from the start is what this needs now.
