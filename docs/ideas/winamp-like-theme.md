# A theme after the old Winamp, and the player's panel

**Status (2026-12-09):** stage 1 built — the panel behind the full player's cover with its
digital display (`widgets/player_panel.dart`, `widgets/lcd_display.dart`; Ustawienia › Wygląd ›
Panel pod okładką); stage 2 built — the theme's switches and the
theme, named **Linamp** (user's choice; [`theming.md`](../agent-notes/theming.md)), with
Pixelify Sans in the whole app; stage 3 built — the equaliser (Ustawienia › Odtwarzanie ›
Korektor, `screens/equalizer_screen.dart`, and the panel's part, `widgets/equalizer_panel.dart`;
how it shares the leveling's effect — [`local-library.md`](../agent-notes/local-library.md));
stage 4 built — the spectrum analyser (`widgets/spectrum_analyser.dart`, `data/spectra.dart`,
`SpectrumAnalyser.kt` — [`local-library.md`](../agent-notes/local-library.md)), and Linamp 3
with its colours. Linamp 5 (2026-12-10): its own fonts (Linamp Pixel, Linamp Digits), the
player's buttons as raised keys, Kolejka in a playlist window's colours and the equaliser's
curve (in the panel between ON and the presets, in Korektor's screen over the sliders). What's
left are ideas set aside.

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
   fields with defaults so old themes look the same: `bevel`, the display's colours and
   `lcdFont`, `gripHeaders` (with `panelHeaders`), `ledToggles`, `grooveSlider`, `panelFirst`
   ("Zaczynaj od: Jak w motywie"), `playlistRows` (Kolejka numbered, the song playing lit; no
   lengths or total time — most songs' length isn't known before they play), `thinMiniPlayer`.
   Done, at format 1 — older apps ignore the new keys. The analyser's `spectrumBars` /
   `spectrumPeak` came with stage 4.
3. **Equaliser** — Ustawienia › Odtwarzanie › Korektor (on/off, 10 bands 60 Hz – 16 kHz, preamp,
   built-in and saved presets), and the panel's part with an ON switch and vertical sliders that
   take the drag from the page's scroll. Built on the `DynamicsProcessing` that volume leveling
   already puts on each player's session (`VolumeLeveling.kt`): its config is fixed at creation
   and is now made with the pre-EQ off (`false, 0`), so it must always be made with the 10 bands
   (flat at 0 dB) and live while leveling **or** the equaliser is on; two effects on one session
   could fight. The preamp adds to the leveling gain. Both players while crossfading. Done:
   presets Płaski, Rock, Pop, Jazz, Klasyczna, Taneczna, Więcej basu / sopranów, Wokal,
   Loudness; ±12 dB in 0.5 dB steps; the panel's part in the display's colours (no colours of
   its own in the theme format yet).
4. **Spectrum analyser — from the file, not the microphone** (user's choice). Android's
   `Visualizer` would need `RECORD_AUDIO` (asked for though it records nothing), so instead the
   file is decoded in the background like `LoudnessMeter.kt` (share its decoder; one pass when
   loudness is wanted too), FFT on the phone (no library), ~16 bands at ~20 frames/s, 1 byte per
   band — ~75 KB per 4-minute song, in a `local.db` table per recording (in `_cacheTables`; size,
   limit and "Wyczyść" in Pamięć podręczna; kept when the analyser is switched off). Only songs
   the phone has whole: a stream's bars stand still until it's cached. Bars drawn by a
   `CustomPainter` from the player's position, with falling peaks, only while shown.
   An oscilloscope mode was set aside (several times the data). Done: 16 bands 40 Hz–16 kHz,
   20 frames/s, the cache 200 MB by default (user's choice) and filled in the background only
   while under it (past it, only the song shown), no bars in the mini player (user's choice);
   in the panel between the display and the equaliser at half their height.
5. **The theme itself** — done with stage 2 (`themes/Linamp/` in LeinaThemes); later stages add
   its switches (the analyser's colours) and raise its `version`.

## Settled with the user

- The analyser cache's default limit: 200 MB.
- No bars in the mini player.
