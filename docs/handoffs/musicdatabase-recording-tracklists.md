# Hand-off to MusicDatabase: the songs inside a recording

Written by the MusicDatabaseApp agent (2027-01-01), at the owner's request. Built in
MusicDatabase as asked (2027-01-01) — its answer: `recording-tracklists-for-musicdatabaseapp.md`;
it also matches entries sent without a `song_id`, and again after later imports. Decision record on the app's side:
[ADR 0021](../decisions/0021-recording-tracklists.md). It follows the
[recording trims](musicdatabase-recording-trims.md) closely: same recordings, same permission,
same way in and out.

## Why

Compilations in one recording (`songs.kind = 'full_album'`) hold songs music.db often has as rows
of their own. With a list of which song starts when, Leina Player shows them, opens and plays each
one, and counts them in the listening stats instead of the compilation.

## What the phone sends: the `recording_tracklists` table

A new table of the request file (format 1), in files of its own:

```sql
CREATE TABLE recording_tracklists (
  song_id        INTEGER,          -- the compilation's songs.id; NULL = it isn't in music.db
  title          TEXT NOT NULL,    -- the compilation's title
  artist         TEXT,
  recording_kind TEXT NOT NULL,    -- 'youtube' / 'server'
  recording_id   TEXT NOT NULL,    -- the video id / files.id as text
  tracks         TEXT NOT NULL,    -- JSON, below; "[]" = the user cleared the list
  duration_ms    INTEGER,          -- the recording's length as the phone played it; may be NULL
  set_at         TEXT NOT NULL,    -- ISO-8601
  PRIMARY KEY (recording_kind, recording_id)
)
```

`tracks` is the whole list, sorted by `start_ms`, no two entries starting at once:

```json
[{"start_ms": 20000, "title": "In Bloom", "artist": "Nirvana", "song_id": 39075, "muted": false}]
```

- `song_id`: what the phone recognised, `null` when nothing. `title` / `artist` are as the user
  typed or pasted them (`artist` may be `null`), not music.db's.
- `muted`: the upload has no sound there.
- Rows come only for the recordings a trim may come for, from accounts with
  `edit_recording_trims`. A row replaces the recording's whole list; the latest `set_at` wins.

## What the phone reads back

music.db (public, also in the GitHub release — times and names of a public video):

```sql
CREATE TABLE youtube_video_tracks (
  video_id TEXT NOT NULL,
  start_ms INTEGER NOT NULL,
  song_id  INTEGER,               -- songs.id; NULL = not in music.db
  title    TEXT NOT NULL,
  artist   TEXT,
  muted    INTEGER,               -- 1 = no sound there, else NULL / 0
  PRIMARY KEY (video_id, start_ms)
)
```

files.db (private): `file_tracks`, the same with `file_id INTEGER` (`files.id`) for `video_id`.

These names are what the phone already reads (`SongCatalog._readTracklists`); more columns are
fine (`set_at`, `set_by_owner`). Older files without the tables are fine too.

## Rules for MusicDatabase

- `song_id` has to follow merges and deletions of songs (a deleted song: `NULL`, the names stay).
  The phone also looks ids up through `song_id_changes`.
- Entries without `song_id` are worth matching again when songs are added. Whether to offer the
  owner to add the missing ones is MusicDatabase's call; the phone doesn't ask for them by itself.
- A list the owner set in MusicDatabase is never replaced by one from a phone.

## The first list: "Radio: X (GTA San Andreas) Expanded Radio"

`songs.id` 5414, video `3bely60C2WQ` (9957 s). The uploader's own list, from their comment under
the video; times as they gave them, not checked by ear. By exact names, about half of the songs
are in music.db.

```text
* = muted

0:20 Nirvana - In Bloom
4:38 Pearl Jam - Even Flow
9:30 Danzig - Mother
13:03 Faith No More - Midlife Crisis
17:26 Beastie Boys - No Sleep Til Brooklyn
21:38 Red Hot Chili Peppers - Give It Away
26:31 Pantera - Walk
31:49 Jane’s Addiction - Been Caught Stealing
35:21 Stone Temple Pilots - Plush
40:44 The Stone Roses - Fools Gold
45:11 Alice In Chains - Man In The Box
50:08 Metallica - Enter Sandman
55:31 Depeche Mode - Personal Jesus
* 59:08 Ozzy Osbourne - Hellraiser
1:04:09 White Zombie - Thunder Kiss ‘65
1:08:28 Primal Scream - Movin’ on Up
1:12:05 Beastie Boys - So What’Cha Want
1:15:51 Nine Inch Nails - Head Like A Hole
1:21:03 L7 - Pretend We're Dead
1:25:50 Alice In Chains - Them Bones
1:28:25 Jane’s Addiction - Stop
1:33:06 Soundgarden - Rusty Cage
1:37:45 Nirvana - Lithium
1:42:06 Primus - John The Fisherman
1:45:47 Rage Against The Machine - Killing In The name
1:51:13 Sonic Youth - Kool Thing
1:55:18 Megadeth - Symphony Of Destruction
1:59:15 Motörhead - Bad Religion
2:04:29 Depeche Mode - Enjoy The silence
2:08:46 Helmet - Unsung
2:12:53 EMF - Unbelievable
2:16:22 Jane’s Addiction - Mountain Song
* 2:20:31 Ozzy Osbourne - No More Tears
2:27:54 Living Colour - Cult of Personality
2:32:46 Faith No More - Epic
2:37:40 Alice In Chains - Would?
2:41:23 Guns N’ Roses - Welcome to the Jungle
```
