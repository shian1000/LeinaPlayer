# Hand-off to MusicDatabase: whole albums Leina Player asks for

Written by the MusicDatabaseApp agent (2026-12-02), at the owner's request.

**Status:** both sides built (2026-12-02), not yet run on the real database. The phone writes
`album_requests` (Biblioteka › + › Playlista / Nastrój › "Dodaj z pliku"); MusicDatabase reads
them in "Resolve new requests", has "Fetch albums" and "Fill incomplete albums", and answers in
music.db with `albums.total_tracks` and `rejected_album_requests(id, artist, album,
spotify_album_id, rejected_at)` (migration 0029; its hand-off back is MusicDatabase's
`docs/handoffs/album-requests-for-musicdatabaseapp.md`). **Left on the phone:** reading
`rejected_album_requests` (match on `normalizeForSearch` of artist and album, like
`rejected_song_requests`) so a rejected album isn't asked for again.

## Why

Leina Player can now make a playlist or a mood from a song list in a file (a `.txt`, Excel or
Word document). A line in such a list may name a whole album instead of a song: "Fleetwood Mac -
Rumours [album]". The phone looks in music.db first:

1. a full album (`songs.kind` = full album) by that artist with that name: that row is used;
2. songs by that artist with that `songs.album`: all of them are used;
3. neither: the phone asks MusicDatabase to **find the whole album**. It may also look the
   album up on Spotify / YouTube itself, if the user agrees, and put those tracks in the
   playlist. Those tracks then get ordinary `song_requests` too, so the same songs may arrive
   twice, once per kind of request. The owner accepted that.

## The request table (format 1, files of their own)

Like every other kind of request, it goes in request files of its own, through `PUT
/inbox/<name>` or in the `.zip` package (see `musicdatabase-outbox.md`). The `request` table is
the same.

```sql
CREATE TABLE album_requests (
  artist TEXT NOT NULL,          -- as the list had it (music.db's name when it is one of an artist's synonyms)
  album TEXT NOT NULL,           -- as the list had it, without the "[album]" marker
  year INTEGER,                  -- when the list gave one, else NULL
  spotify_album_id TEXT,         -- the album the phone found on Spotify, if it looked and found one
  youtube_playlist_id TEXT,      -- the album playlist the phone found on YouTube, if any
  source TEXT NOT NULL,          -- 'song_list_file' (only one so far)
  requested_at TEXT NOT NULL     -- ISO 8601 with offset
);
```

- It is written when the playlist or mood is made from the file. A mood has no "Utwory spoza
  bazy danych" screen to ask from later, and an album with no tracks found would leave nothing
  in the playlist to ask from.
- Once per album: an album already in any request file (waiting, sent or refused) with the same
  artist and album (`normalizeForSearch`) isn't asked for again.
- The Spotify / YouTube ids are only hints from the phone's quick lookup. The album there may
  be a deluxe edition or the wrong one.

## What the owner wants in MusicDatabase

### 1. A new function: "Fetch albums"

The owner gives an artist and an album (or it comes from an `album_requests` row). The function
finds every track of that album, adds the songs that are missing, and gives each song its
position on the album (`songs.track_number`, the disc number too where there is one). It should
use the discovery fetchers MusicDatabase already has. The songs get the album as `songs.album` /
`album_id`, like songs found any other way.

`album_requests` from the inbox go through it. As with `song_requests`, the owner approves, skips
or rejects each one first. Rejected albums would need an answer table like
`rejected_song_requests` (e.g. `rejected_album_requests(artist, album, rejected_at)`) so the
phone stops asking. The phone doesn't read one yet; when you add it, write back here and the
phone will read it the way it reads `rejected_song_requests`.

### 2. A new function: "Fill incomplete albums"

From now on, each album in the database knows **how many tracks it has in total** (a new column
on `albums`, e.g. `albums.total_tracks`, filled by the fetchers that know it, with discs counted
in). When music.db has fewer songs of an album than that, the function looks for the missing ones
with the discovery fetchers and adds them, with their track numbers.

It must be one of the steps **"Run all clean-ups and lookups in order" runs automatically**.

### What the phone does with it

Nothing more is needed on the phone for these two. Once music.db has the album's songs, the
playlist's tracks are found by name as before, and the next list naming the album finds them in
step 2 above. If you add `albums.total_tracks` to the public music.db, the phone could later show
when an album is incomplete. Nothing asks for that yet.
