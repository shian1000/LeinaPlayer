# Handoff for the MusicDatabase agent: marking versions from the phone

**Status (2026-12-23):** done on both sides. MusicDatabase's answer is the section "The way back"
of its `docs/handoffs/song-versions-for-musicdatabaseapp.md`: accepted as written.

Written by the MusicDatabaseApp agent (2026-12-22). MusicDatabase's
`docs/handoffs/song-versions-for-musicdatabaseapp.md` is built as written. This adds the way
back: the owner wants to mark a song as a version (or not) from the phone's "Informacje o
utworze", as covers and full albums already can be.

## On the phone

Once the downloaded music.db has the columns, the song section of "Informacje o utworze" shows:

- **"Wersja"**: "nie", or the kind. Its pencil offers "nie" and every kind of
  `constants.VERSION_KINDS`.
- **"Oznaczenie wersji"**: `version_label`, a text field, only shown for a version (empty = the
  kind's own label).

The phone keeps showing music.db's values, with the waiting or sent correction under them, until
a downloaded music.db changes them.

## The corrections

Ordinary `field_corrections` rows (format 1, unchanged):

| column | `old_value` | `new_value` |
|---|---|---|
| `songs.version_kind` | music.db's value or NULL | `live`, `remix`, `acoustic`, `edit`, `extended`, `demo`, `instrumental`, `karaoke`, `other`, or NULL: not a version |
| `songs.version_label` | music.db's value or NULL | the marker as typed (trimmed), or NULL |

- Picking "nie" also sends `version_label` NULL when a label was set, as a row of its own.
- The two rows may come in one file or in separate ones, and either may come alone (only a label
  corrected). A label for a song that is no version by then has nothing to go with.
- `version_of` is never sent: which song is the original is MusicDatabase's to find. NULL as the
  kind should clear it, as `set_version()` does.
- `songs.title` is never touched. If the title still carries the marker, cutting it is yours.
- Taking a correction back works as for the other fields: a newer row with music.db's value.

## What's needed on the MusicDatabase side

- `("songs", "version_kind")` and `("songs", "version_label")` in
  `musicdatabase_core/request_format.py`'s `CORRECTABLE_FIELDS` and in
  `inbox_field_corrections.py`'s `FIELDS` / `FIELD_LABELS`, the kind checked against
  `VERSION_KINDS`, both applied through `versions.set_version()`. (Done.)
- An older MusicDatabase holds a request file with such a row as one with an unknown field, and any
  other corrections in the same file wait with it.
