# Hand-off to MusicDatabase: where a recording's music starts and ends

Written by the MusicDatabaseApp agent (2026-12-18), at the owner's request. Not passed to
MusicDatabase's agent yet: the owner hands it over when that agent is free. Decision record on
the app's side: [ADR 0019](../decisions/0019-recording-trims.md).

## Why

Some uploads, mostly music videos on YouTube, don't start with the music and go on after it
(a 4:01 video whose song ends at 3:45, then something added). Leina Player lets the user set,
per **recording**, where the music starts and ends (full player › ⋮ › "Ustaw początek i
koniec") and skips the rest while playing. The times are sent to MusicDatabase, and once
MusicDatabase stores them every phone uses them — its value wins over the phone's own.

A trim belongs to one recording, never to the song: another upload of the same song has other
additions. Recordings are the ones the lyrics offsets already use: `youtube` (a video id) and
`server` (a `files.id` of the music library). Phone files are never sent.

## What the phone sends: the `recording_trims` table

A new table of the request file (format 1, the outbox as for the other kinds), **in files of its
own** — a file holds no other table:

```sql
CREATE TABLE recording_trims (
  song_id        INTEGER,          -- songs.id as the phone's music.db has it; NULL = the song isn't in music.db
  title          TEXT NOT NULL,    -- the song's title (music.db's, or the song request's)
  artist         TEXT,
  recording_kind TEXT NOT NULL,    -- 'youtube' / 'server'
  recording_id   TEXT NOT NULL,    -- the video id / files.id as text
  start_ms       INTEGER,          -- where the music starts; NULL = at the very start
  end_ms         INTEGER,          -- where it ends; NULL = at the very end
  duration_ms    INTEGER,          -- the recording's length as the phone played it, for checking; may be NULL
  set_at         TEXT NOT NULL,    -- ISO-8601, when the user saved it
  PRIMARY KEY (recording_kind, recording_id)
)
```

- Both `start_ms` and `end_ms` `NULL`: the user **cleared** the trim — drop MusicDatabase's.
- Times are whole milliseconds, in steps the user picked (tenths or halves of a second);
  `end_ms > start_ms` when both are set. `duration_ms` lets a check refuse an end past the
  recording's length (a different video under the same id never happens, but the server's
  file may have been re-encoded).
- The phone sends a row only for recordings MusicDatabase knows:
  1. **The song is in music.db**: a `server` file (any), or a `youtube` video that is the song's
     `youtube_video_id`, its `music_video_youtube_id` or one of its `additional_youtube_videos`.
  2. **The song isn't in music.db**: `song_id` NULL, a `youtube` video that is the video of
     the song request the phone sent for that song (same `title` / `artist`), or a `server`
     file. Waits like lyrics.db's `waiting_lyrics_offsets` until the request is settled; a rejected request
     drops it.
- A later file may hold a newer row for the same recording: the latest `set_at` wins.

MusicDatabaseWired checks the table like the others (`vetting.py`): a `recording_kind` neither
value, a negative time, an end not after the start, an id of the wrong shape — refuse the row
(or the file, as for the other tables).

## What the phone reads back

Kept where each recording's link already lives:

### music.db: `youtube_video_trims` (public, also in the GitHub release)

```sql
CREATE TABLE youtube_video_trims (
  video_id TEXT PRIMARY KEY NOT NULL,  -- a YouTube video id
  start_ms INTEGER,                    -- NULL / 0 = at the very start
  end_ms   INTEGER,                    -- NULL = at the very end
  set_at   TEXT NOT NULL               -- when it was set (the request's set_at, or the owner's)
)
```

Keyed by the video, not the song — like `youtube_video_durations`: a changed link never brings
the old video's trim along, and merges or deletions of songs don't touch it (a row of a video
no song uses any more may stay). A cleared trim deletes the row. Only times of a public video,
so it can go into the public music.db.

### files.db: `file_trims` (private, never on GitHub)

```sql
CREATE TABLE file_trims (
  file_id  INTEGER PRIMARY KEY NOT NULL,  -- files.id
  start_ms INTEGER,
  end_ms   INTEGER,
  set_at   TEXT NOT NULL
)
```

A table of its own rather than columns of `files`, so the library scan never touches it.
`files.id` is never reused; a moved or renamed file is a new row and loses its trim (as its
lyrics offsets do). Please don't put these into music.db: that would publish ids of the owner's
library files on GitHub.

The phone reads both tables if they're there (older files simply have none) and ignores a row
with neither time. Names and columns above are what the phone already reads
(`SongCatalog._readVideoTrims`, `_readFileTrims`) — please keep them, or tell the app's agent.

## Rules for MusicDatabase

- MusicDatabase's value always wins once it has one: the phone keeps its own only until then
  (except a trim the user changed since the app started).
- Trims are accepted only from a logged-in user with the `edit_recording_trims` permission,
  listed in `GET /users/<name>`'s `permissions` like `edit_global_moods`; the phone sends them
  only with it (owner's decision). A trim the owner set in MusicDatabase is never replaced by
  one from a phone.
- The owner may want to see and correct trims in MusicDatabase itself (e.g. in the song's
  actions, per video / file) and to review the incoming ones like other requests; how is
  MusicDatabase's call.
- Nothing else changes: the audio files and videos are never cut, the trim only tells players
  what to play.
