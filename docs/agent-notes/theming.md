# Theming

- A theme is an `AppThemeDef`: a name, an `AppPalette` and an optional `fontFamily`. Only Dummify
  (dark and light) is built in (`lib/src/theme.dart`), so the app always has a look; the rest are
  downloaded ([ADR 0016](../decisions/0016-downloadable-themes.md)).
- A downloaded theme's `theme.json` is kept whole in `shared_preferences`
  (`appearance.downloaded_themes`, so it's read before the first frame and is in the backup), its
  fonts in `<support>/theme_fonts/<id>__<file>`, loaded with `FontLoader` when the theme is used.
  It's only data (`ThemeFile.parse`, `data/theme_repository.dart`): a new look a theme can't get
  from `AppPalette`'s switches needs an app change and a higher `format` — or, when an older app
  may simply leave it out, a new optional switch at the same format (older apps ignore keys they
  don't know; Linamp's switches were added that way). The digital display's font is a family of
  its own (`lcdFont: {fontFamily, fonts}`, `ThemeFile.lcdFonts`, `AppPalette.lcdFontFamily`): a
  theme's `fonts` all load as one family, and an older app doesn't download `lcdFont`'s files. `buildAppTheme()` turns it into `ThemeData` and attaches the palette as a
  `ThemeExtension`.
- Screens never hard-code colours, corner radii or pill/stadium/circle shapes. They use
  `context.palette` (`accent`, `textSecondary`, `colorForSeed()`, `radius()`, `pillShape`,
  `boxShape()`, `buttonShape`, `outlineSide`…) plus the defaults `ThemeData` already applies (list tiles, app bars,
  dividers, snackbars, sheets, switches). A literal `Colors.white` in a screen will look wrong in
  other themes.
- `ThemeController` (`lib/src/theme_controller.dart`) sits above `MaterialApp` and holds the
  chosen light theme, dark theme, the "Przełącz na tryb ciemny" switch and "Systemowe
  przełączanie trybu ciemnego"; `ThemeScope.of(context)` reads/sets them. `MaterialApp` gets
  `theme` (light), `darkTheme` (dark) and `themeMode` (system / dark / light) from it. All of it
  is saved in `shared_preferences` (`appearance.*` keys) and loaded in `main()` before the first
  frame, so the app doesn't flash the default theme on start.
- A light and a dark theme may share a name (both are "Dummify"): names are unique only within
  `lightThemes` / `darkThemes`. Status-bar icon colour follows the active brightness via an
  `AnnotatedRegion` in `MaterialApp.builder`, since tab screens have no AppBar to set it.
- `AppPalette.lerp` switches in one step instead of interpolating, because themes also differ in
  shape and font.

- A theme may propose appearance settings it looks best with: `theme.json`'s optional
  `suggestedSettings` (`ThemeSuggestions`, `lib/src/theme_suggestions.dart`) —
  `playerBackground` (`cover` / `solid`), `coverFilter` (`none` / `lain` / `monochrome`) with
  `coverFilterStrength` (0–1) and `monochromeColor` (`#RRGGBB`), `coverPanel` (bool),
  `coverPanelParts` (`lcd`, `spectrum`, `equalizer`), `coverPanelStart` (`theme` / `last` /
  `cover` / `panel`). They're never applied by themselves: picking the theme (`pickTheme` in
  `widgets/theme_suggestions_dialog.dart` — use it wherever a theme is picked) lists the ones
  that differ from the current settings, all ticked, and the user unticks or turns them all
  down (user's request). A value this app doesn't know is dropped, not an error, so a theme can
  propose a newer setting at the same `format`. Built-in themes propose nothing. A new
  appearance setting a theme could want gets a field and a `SuggestedSetting` row there.

## Themes

Dummify's two variants are here; Lain, Cyberpunk, Redesign, Tuba and Linamp live in the
`shian1000/LeinaThemes` repository, the first three with the ids that were their saved names (a phone that had
one picked downloads it by itself on start, showing Dummify until then — `_restoreMissing`).

- **Dummify** (dark) — modelled on the reference app (black/grey, green accent, rounded).
- **Dummify** (light, `dummifyLightTheme`) — white/light grey with near-black text and a darker
  green accent (`#14A04A`, readable as text on white).
- **Redesign** (light, `redesignLightTheme`) — after the light Home of Juxtopposed's Spotify
  redesign (`docs/ideas/`): soft grey page (`#F2F2F0`), lighter grey cards and chips, deep green
  accent (`#138A43`).
- **Lain** (dark, the default dark theme — user's choice) — after Serial Experiments Lain fan desktops and retro terminal/HUD UIs (user's Pins
  folder): near-black navy, cyan accent, steel-blue window chrome (`outline`), square corners
  (`rounded: false`), section headings as window title bars with "×" (`panelHeaders: true`), and
  Android's built-in `monospace` font (nothing bundled).
- **Cyberpunk** (dark) — after red/cyan cyberpunk HUD phone wallpapers (user's Pins folder; the
  user picked this palette over black/yellow and green ones): near-black page, red frames
  (`outline`) and subtitles (`textSecondary`), cyan accent, `chamfered: true` — `ChamferedBorder`
  cuts the top-left and bottom-right corners of chips, cards, buttons, dialogs and sheets, and
  cards (`boxShape`) get a small accent triangle in the top-right corner; what's clipped with
  `radius()` (covers) stays square. Section headings are a red tab with a cut corner and a line
  to the edge; `uppercaseTitles` puts tab titles in capitals (song, artist and playlist names
  keep their spelling — user's choice; AppBar titles aren't uppercased). Font: Rajdhani
  (in the theme's folder of `LeinaThemes`, SIL OFL, its licence shown in Licencje bibliotek through
  `ThemeController.licenses`); it has Latin Extended but no Cyrillic, which falls back to the system font. The
  native "Otwórz w…" sheet only knows `monospace`, so there it uses the system font.
- **Tuba** (dark) — modelled on YouTube Music's dark look: near-black page (`#030303`), the
  `#212121` / `#272727` greys of its sheets and chips, `#AAAAAA` subtitles, red accent
  (`#FF0033`) with white on it, a light snackbar; the platform font (Roboto), rounded. No light
  variant, as the reference app has none.
- **Linamp** (dark) — after the classic Winamp skin (user's request; its own name and no bitmaps
  of the original — [`ideas/winamp-like-theme.md`](../ideas/winamp-like-theme.md)): blue-grey
  "metal" frames on a near-black page (user's choice, 2026-12-10), black display with green digits, gold grip-striped headings (`badge`), green accent.
  `bevel` (`BevelBorder`: raised edges on chips, cards, buttons, dialogs, sheets — and the full
  player's row of buttons as raised keys, light like play, darker for shuffle / repeat; their
  order stays, user's rule), `gripHeaders`,
  `grooveSlider` (the full player's seek bar as a groove with a raised block), `ledToggles`
  (shuffle / repeat with a lamp), `panelFirst` (the full player opens on its panel under
  "Zaczynaj od: Jak w motywie"), `playlistRows` (Kolejka's rows numbered by their place in the
  whole queue, every row on the display's colours like an old player's playlist window, the
  song playing in `playlistCurrent` (white), ticked rows on `playlistSelected` (navy) — no
  lengths: the phone doesn't know most songs' length before playing them), `thinMiniPlayer` (a low strip, "Artist - Title" on one
  line), `windowTitleBar` (the full player's cover / panel under a window's title bar —
  `WindowTitleBar`: the theme's name between grip stripes, ˅ collapsing the player and a button
  swapping panel and cover; user's pick of two mock-ups), `lcdBackground` / `lcdForeground`, `spectrumBars` (the analyser's bars, bottom to top:
  one colour or a gradient) / `spectrumPeak` (their falling peaks) — both the display's colour
  when left out. Fonts (OFL, one `OFL.txt`
  with the licences): Linamp Pixel in the whole app — Pixelify Sans (user's choice) with its
  digits and most Latin letters redrawn square-cornered, since its cut corners made 2 look like 8,
  Z and 5 like S (user's request, 2026-12-10); built by LeinaThemes' `tools/build_linamp_pixel.py`,
  where the glyphs are drawn as text pixel grids — and Linamp Digits for the display's time
  (chunky pixel clock digits, `tools/build_linamp_digits.py`; digits, ":" and "-" only, so the
  display's names use the theme's font). DSEG7 Classic, its display font up to version 4, stays
  in the folder for phones on that version.

## Adding a theme

1. In `LeinaThemes`, add `themes/<id>/theme.json` (and fonts with their licence beside it) and
   an entry in `index.json`; raise `version` on every change, so phones offer the update.
2. Fill every palette field (`rounded`, `chamfered`, `panelHeaders`, `uppercaseTitles` are
   optional switches); `coverColors` needs at least two entries (the picker previews the
   first two). Colours are `#RRGGBB` or `#AARRGGBB`.
3. Check the Wygląd picker preview and the main screens on the phone before pushing: build with
   `--dart-define=THEMES_BASE=http://127.0.0.1:8765/` (`tool/build_release_apk.sh` passes it
   on), serve the LeinaThemes checkout with `python3 -m http.server 8765 --bind 127.0.0.1` and
   `adb reverse tcp:8765 tcp:8765`, then "Pobierz motyw" takes the local files. Updating the
   theme in use loads its fonts at once (`ThemeController.install`); wide fonts may need
   `FittedBox`/ellipsis in tight spots (see the quick tiles in `settings_screen.dart`).
