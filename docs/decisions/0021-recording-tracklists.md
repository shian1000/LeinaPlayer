# 0021 - The songs inside a recording

## Status

Accepted (2027-01-01), the owner's request. The phone side is built; MusicDatabase's side is in
the [hand-off](../handoffs/musicdatabase-recording-tracklists.md), built the same day (its
answer: MusicDatabase's `recording-tracklists-for-musicdatabaseapp.md`). Tests:
`test/data/recording_tracklists_test.dart`, `test/widgets/tracklist_test.dart`, the tracker's in
`test/listening_log_test.dart`.

## Context

music.db has compilations in one recording (`songs.kind = 'full_album'`), e.g. "Radio: X (GTA San
Andreas) Expanded Radio", 2 h 46 min and 37 songs. The owner wants to note where each song
starts, to get to a song's details and play it, and to have the songs heard counted in the
listening stats instead of the compilation, when it has such a list.

## Decision

- **Per recording**, like trims ([ADR 0019](0019-recording-trims.md)) and for the same reason:
  the times belong to one upload. A list is entries of a start, title, artist, music.db's song id
  when recognised, and `muted` (YouTube silences some songs in such uploads). A song lasts until
  the next one starts; no end times.
- **Set** on "Utwory w nagraniu" (full player's ⋮): a list pasted as people write it under
  videos (`parseTracklist`), or songs added at the position playing. Names are matched with
  `findByName`; a list written "Title - Artist" is turned round when more songs match that way.
  Every change is kept at once in `local.db`'s `recording_tracklists`; MusicDatabase is sent the
  list when the screen closes, as the outbox's `recording_tracklists`.
- **Who sends**: accounts with `edit_recording_trims`, the permission for saying what is where
  in a recording; no permission of its own. MusicDatabase's list wins over the phone's own, except
  one changed since the app started.
- **Shown** as a card (`TracklistCard`) under the full player and in Informacje o utworze: folded,
  the song being heard; a tap plays the recording from a song, ⋮ is the song's own menu with
  "Odtwórz sam utwór" in its top block.
- **Lyrics** under the player are the song's being heard, its synced lines counted from its start;
  none before the first song or for a muted one. The ±0.5 s shift is kept per recording and song
  on the phone only: MusicDatabase reads a shift as the whole recording's.
- The list's screen opens over the full player, not in the tab under it like an artist's page:
  it edits what plays, so Back returns to the player (user's choice).
- **Stats** (`ListeningTracker`): each listed song heard is a play of its own, as long as its
  part of the recording, and the compilation is none. A song starts counting when it is heard,
  not when it is jumped over. What's before the first song, and muted songs, count as nothing.
  Plays from before the list stay the compilation's.
- "Ostatnie" still lists the compilation: it is a list of what to play again, and the queue,
  previous / next and the media notification still see one song.

## Left out

Previous / next inside a recording, the inner song's name in the notification, asking
MusicDatabase for listed songs it lacks (playing one alone asks for it, as any song does), and
reading a list from YouTube by itself.
