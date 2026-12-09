# A theme after the old Winamp, and the player's panel

**Status (2026-12-09):** stage 1 of 5 built — the panel behind the full player's cover with its
digital display (`widgets/player_panel.dart`, `widgets/lcd_display.dart`; Ustawienia › Wygląd ›
Panel pod okładką). The rest is planned with the user, in this order.

## What the user asked for

A theme inspired by the classic Winamp: its colours and a few of its panels — a spectrum
analyser whose bars move with the music, an equaliser, its font, its button style and a digital
time display. The features are the app's own, usable by every theme; the theme only styles them.
Its own name, no "Winamp", no bitmaps or logo of the original skin (the repos are public).

The panel (user's idea): a tap on the full player's cover swaps it for one panel holding the
display, the analyser and the equaliser, each switched in Ustawienia; with the analyser off
nothing is computed in the background.

## Stages

1. **Panel + digital display** — done.
2. **Theme format** (`theme_repository.dart`, `theme.json` in `shian1000/LeinaThemes`), optional
   fields with defaults so old themes look the same: `buttonStyle` (`flat` / `bevel`), the LCD's
   colours and font, grip-striped title bars (a variant of `panelHeaders`), the analyser's bar and
   peak colours, LED toggles for shuffle / repeat, a grooved seek bar, the panel's starting view
   ("Zaczynaj od: jak w motywie"). Last: Kolejka as an old playlist editor and a thin mini player
   (Kolejka's rows must keep a song row's height — `AGENTS.md`). Check how an older app version
   treats a theme with unknown fields before publishing one. An addendum to ADR 0016.
3. **Equaliser** — Ustawienia › Odtwarzanie › Korektor (on/off, 10 bands 60 Hz – 16 kHz, preamp,
   built-in and saved presets), and the panel's part with an ON switch and vertical sliders that
   take the drag from the page's scroll. Built on the `DynamicsProcessing` that volume leveling
   already puts on each player's session (`VolumeLeveling.kt`): its config is fixed at creation
   and is now made with the pre-EQ off (`false, 0`), so it must always be made with the 10 bands
   (flat at 0 dB) and live while leveling **or** the equaliser is on; two effects on one session
   could fight. The preamp adds to the leveling gain. Both players while crossfading.
4. **Spectrum analyser — from the file, not the microphone** (user's choice). Android's
   `Visualizer` would need `RECORD_AUDIO` (asked for though it records nothing), so instead the
   file is decoded in the background like `LoudnessMeter.kt` (share its decoder; one pass when
   loudness is wanted too), FFT on the phone (no library), ~16 bands at ~20 frames/s, 1 byte per
   band — ~75 KB per 4-minute song, in a `local.db` table per recording (in `_cacheTables`; size,
   limit and "Wyczyść" in Pamięć podręczna; kept when the analyser is switched off). Only songs
   the phone has whole: a stream's bars stand still until it's cached. Bars drawn by a
   `CustomPainter` from the player's position, with falling peaks, only while shown.
   An oscilloscope mode was set aside (several times the data).
5. **The theme itself** in LeinaThemes: `theme.json`, OFL fonts (a seven-segment one such as DSEG7
   Classic for the display, a pixel one for text) with their licence, an `index.json` entry.
