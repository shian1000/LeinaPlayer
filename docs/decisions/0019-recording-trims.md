# 0019 - Where a recording's music starts and ends

## Status

Accepted (2026-12-18), the owner's request. The phone side is built; MusicDatabase's side is
in the [hand-off](../handoffs/musicdatabase-recording-trims.md), not passed to its agent yet
(the owner's decision, it was busy). Tests: `test/data/recording_trims_test.dart`.

## Context

Some uploads in music.db, mostly music videos on YouTube, don't start with the music and go on
after it: a 4:01 video whose song ends at 3:45, followed by something added. The owner wants to
set the start and end from the phone, send them to MusicDatabase, and have playback skip the
rest, with a setting to switch it off (on by default).

## Decision

- **Per recording, never per song** (the owner's choice): a YouTube video, a server file
  (`files.id`) or a phone file. Another upload of the same song has other additions, as with
  the lyrics shifts (ADR 0017's addendum).
- **Set** from the full player's ⋮ › "Ustaw początek i koniec" (`widgets/trim_sheet.dart`):
  "Tutaj" takes the playing position, −/+ 0,5 s move it, "Odsłuchaj" plays from the start /
  the last 4 s up to the end, "Zapisz" saves. The whole recording plays while the sheet is open
  (`PlayerController.editingTrim`), so a point can be moved out into what's cut.
- **Kept** in `local.db`'s `recording_trims` (in the backup; both times `NULL` = cleared) and
  sent on "Zapisz" as the outbox's `recording_trims`, in files of their own (ADR 0005), for
  recordings MusicDatabase knows: a server file, or the song's link, music video or one of its
  `additional_youtube_videos`; for a song music.db lacks, its song request's video. Phone files
  stay on the phone. Only a logged-in account with MusicDatabase's `edit_recording_trims`
  permission sends them (`Account.editRecordingTrims`; the owner's decision — a wrong trim would
  cut the song on every phone, and MusicDatabase drops trims from anyone else); without it they
  stay on the phone and the sheet says so. A trim the owner set in MusicDatabase is never
  replaced by a phone's.
- **Given back** where the recording's link already lives (the owner asked where is best):
  - YouTube videos in **music.db**'s `youtube_video_trims`, keyed by the video like
    `youtube_video_durations` — music.db goes to GitHub too, so phones without a server get
    them, and it's only times of a public video;
  - server files in **files.db**'s `file_trims` — files.db is private and stays off GitHub;
    one table in music.db would publish the ids of the owner's library files.
- MusicDatabase's trim wins over the phone's own, except one set since the app started (as with
  lyrics shifts and the server-wins rule, ADR 0003).
- **Playback** (`PlayerController`): starts at the start (also when crossfading in), and at the
  end the queue moves on as if the song had ended, the rest of the upload playing on silenced
  until the next song starts (a pause would let Android freeze the app between songs);
  crossfades end at the trimmed end; seeks stay inside the trim; the listening stats count the
  trimmed length. Downloads and caches keep the whole file.
- **The position bar** shows the whole recording with the cut parts greyed out (the owner's
  choice over showing only the trimmed part); the time left counts to the trimmed end. The
  media notification still shows the whole length.
- Ustawienia › Odtwarzanie › "Pomijaj wstawki przed i po utworze" (`SourceSettings.useTrims`,
  default on) switches all of it off; the times are still kept and sent.
