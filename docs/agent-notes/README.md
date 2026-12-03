# Agent notes

- [`covers.md`](covers.md) — album covers: sources, matching, rate limits, the cover cache,
  filters, avoiding placeholder flashes, last start's covers, the MusicDatabase hand-off.
- [`local-library.md`](local-library.md) — phone library scan, matching, `local.db`, search
  availability, playback order, crossfade, background playback.
- [`playlists.md`](playlists.md) — Biblioteka playlists: tables, YouTube and Spotify import,
  recognising songs, videos YouTube removed, searching YouTube/Spotify playlists and previews,
  Spotify albums and track links, sharing playlists and songs, adding songs, phone-only folders.
- [`startup.md`](startup.md) — a cold start: what waits for what and why, ideas left for later,
  measuring a start on the Huawei.
- [`signing.md`](signing.md) — the release key outside the repo, `android/key.properties`, why it
  must never change, its SHA-1 in Google Cloud.
- [`localization.md`](localization.md) — the UI's languages: ARB files, the global `l10n`,
  keys, plurals, what stays Polish, tests, the Kotlin side.
- [`releases.md`](releases.md) — making a GitHub release and the app's update check.
- [`theming.md`](theming.md) — how themes work and how to add one.
- [`ui-sizing.md`](ui-sizing.md) — calibrated font sizes and spacing, no screen-size scaling.
- [`youtube.md`](youtube.md) — YouTube search methods, lite matcher + benchmark, NewPipe playback,
  remembered matches, "not found" and removed videos, server-wins rule, the audio cache, links
  given to the app and the native "Otwórz w…" sheet with "Zapisz na później", making a YouTube
  playlist (Google sign-in, signing key SHA-1, daily limit).
- [`nearby-music.md`](nearby-music.md) — Ja › Muzyka w pobliżu: the microphone service, the
  SongRec port of Shazam's signature and how to check it against Shazam without a phone.

Add one short file per non-obvious subsystem here as the app grows (e.g. how the
backend client is structured, caching behavior, platform-specific quirks) — not a running log of
changes, just what a future agent would need to not rediscover from scratch.
