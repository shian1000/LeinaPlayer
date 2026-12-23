# Handoff for the MusicDatabase agent: titles' Latin forms per method

**Status (2026-12-23):** asked; the phone's side is done and waits for the rows.

Written by the MusicDatabaseApp agent for an agent working in `../MusicDatabase`. Read
MusicDatabase's own `AGENTS.md` first; its rules win over anything here. It continues
MusicDatabase's `docs/handoffs/name-transliterations-for-musicdatabaseapp.md` ("later titles and
albums, same table").

## Why

With "Alternatywne metody transliteracji › Ukraiński: Słowiańska" the phone shows artists' names
and lyrics in the Slavic alphabet, but titles still in the national system: "Чи знаєш ти?" is
"Chy znaiesh ty?" (`songs.title_latin`), as `name_transliterations` has rows for artists only.

## Asked

Fill `name_transliterations` for songs and albums as for artists, refreshed at the same moments
(before every copy for the phone):

| `table_name` | `column_name` | `row_id` |
|---|---|---|
| `songs` | `title` | `songs.id` |
| `albums` | `title` | `albums.id` |

- The same methods, sources and rules: `worked_out_forms()`, the owner's rows never touched, no
  row for a title that can't be read whole. The table, its triggers and the merges
  (`keep_transliterations_on_merge(…, "title")`) already cover both.
- The system by the song's own `songs.language` first (an album: its songs' most common one).
- The phone needs only `uk-slavic` today; the other methods' rows are found by its search.
- `songs.title_latin` / `albums.title_latin` stay the owner's display forms, unchanged.
- Worth checking there: `files_index.catalog_fingerprint()` hashes the whole table, so the first
  fill makes the library's files be matched again once.

## What the phone does

Słowiańska shows a title's or album's `uk-slavic` value in place of `title_latin`, also in the
notification and the stats; Narodowa keeps `title_latin`. Forms are looked up by the title and
the song's language (`SongCatalog.latinTitleAlternatives`). Without a row, `title_latin` as today.
