# Hand-off to MusicDatabase: artists kept off the app's showcase

Written by the MusicDatabaseApp agent (2026-12-02), at the owner's request.

## Why

Leina Player shows songs the user didn't pick in two places: Home's "Nowe w bazie" (the newest
music.db songs) and Odkrywaj (random songs, one at a time). The owner wants those places to stay
decent. This isn't about censoring the database: search, playlists, moods, the queue and every
other list keep every song.

The decision is made per **artist**, never per song or word, and always by the owner. Leina
Player only reads the result.

## What music.db gets

- A column `artists.showcase_hidden` (`INTEGER NOT NULL DEFAULT 0`, 1 = keep off). The phone already
  reads this name, so please keep it.
- It goes into the public music.db (GitHub release) like the other artist columns.
- To start with, these two artists are marked (ids in the owner's music.db today):
  - Dr. ALBONista (5171)
  - Zaczarowany Burdel 3 (5175)
- When two artists are merged, the result is marked if either was. When an artist is divided,
  ask the owner about each new artist.

## The finder: "Find artists to keep off the app's showcase"

1. **A word list kept in MusicDatabase**: English and Polish swear words, in a config file the
   owner can edit. The phone has no list of its own. Three kinds of entries:
   - **stems found anywhere in a word**, so inflected forms are caught: kurw, pierdol, pierdal,
     jeb, chuj, pizd, fuck, bitch, motherf, asshole, arsehole, wank, bullshit, dipshit,
     horseshit;
   - **word beginnings**: shit, cunt, piss, whore, slut, nigg, faggot, bollock, twat, pussy,
     cocksuck, dickhead, sukinsyn, kutas, fiut, dziwk, gowno, gowna, gowni, sperm, cwel, ruchac,
     ruchan, ruchal;
   - **whole words**: ass, cock, tits, dupa, dupy, dupe, dupie, dupka, dupsko, cipa, cipka, cipki,
     srac, suka.

   Titles are compared after `normalize()`: lowercase, no diacritics, "ł" as "l". A word masked
   with asterisks also counts ("Pe****** D***", "f*ck").
   - **Leave out "sex" and "dick"** ("Sex on Fire", "You Sexy Thing", "Moby Dick").
   - **"shit" only at a word's start.** Anywhere in a word it hits romanised Japanese in
     `title_latin` ("namida wo kaku*shit*e", "romansu *shit*ai").
2. **What it checks**: `songs.title` and `songs.title_latin`.
   - A matching song makes each of its artists a candidate: `songs.artist_id` and the song's
     additional artists.
   - An artist already marked is skipped.
   - A song already declined for that artist is skipped too (point 4).
3. **The question**: one list of candidate artists, each shown with the songs that brought it
   up, e.g. "The Prodigy — Smack My Bitch Up". Nothing is ticked at first, and the owner ticks
   the artists to keep off. A ticked artist gets `showcase_hidden = 1`.
4. **Remembering "no"**: an unticked artist is remembered together with the songs it was asked
   about, as `(artist id, song id)` pairs in an ignore file like `full_album_ignore_list`. It
   isn't asked about again for those songs. A **new** song of that artist with a matching word
   asks again, showing only the new song(s).
5. **Taking it back**: a menu entry under Manage database lists the marked artists and lets the
   owner unmark them. It also lets the owner mark an artist by hand, which is how the two starting
   artists get in.
6. **"Run all clean-ups and lookups in order"**: a new step (`showcase_artists`, a clean-up: no
   internet needed), switched in Settings › "Run all: steps" like the others.
   - The owner must approve every artist, so it has **no automation rule**.
   - An unattended run marks nothing and remembers no "no". Its candidates wait until the owner
     answers: run by hand, or through the existing review flow if it can carry the question.
     Silence must never count as "no".

## What the phone does with it (for reference)

- **Reading the flag.** `SongCatalog` reads `artists.showcase_hidden` when the column exists. A
  song counts as kept off when any of its artists is marked, the main one or a featured one.
- **Where it applies.** "Nowe w bazie" and Odkrywaj (all decks, moods too) skip such songs
  before picking, so they stay full.
- **Older music.db.** Without the column, nothing is skipped.

Tell the app when a published music.db (sharing server and GitHub release) has the column.
