# Odkrywaj › "Dla Ciebie": a deck from the listening stats

**Status (2026-12-18):** agreed with the user, not built. Odkrywaj today draws 30 random songs
("Wszystko") or a mood's songs shuffled (`discover_screen.dart`, `discoverableSongs`); nothing
looks at what the user listens to.

## Decisions (user's)

- **A new tab "Dla Ciebie"**, first in Odkrywaj's category bar. "Wszystko" stays pure chance,
  as it is now (variant A; the other option — "Wszystko" itself following the taste — was
  turned down).
- **Skips lower a weight only slightly.** Likes, "Na później" and full listens count for;
  "Ukryj utwór" and skips against, a skip much less than the rest.
- **No reason shown on the card** ("Bo słuchasz: …" was proposed and turned down).
- **The mix 60 / 25 / 15** is the default (below).
- **Every coefficient is the user's to adjust** (2026-12-18): Ustawienia › "Radio i Odkrywaj",
  shared with the radio ([`song-radio-improvements.md`](song-radio-improvements.md)) — sliders
  for the mix, the skip penalty, the half-life of plays, the "already heard" threshold, songs per
  artist; "Przywróć domyślne".

## How it would work

1. **A taste profile** from `listens` (`listening_log.dart`): weights for artists, genres
   (`songs.genre`), languages, countries, decades and moods, from the time really heard, newer
   plays counting more (e.g. a half-life of ~90 days). Liked / saved songs add, hidden ones and
   skips (heard < ~30 % or < 30 s of `duration`) take away — skips only a little.
2. **Discover means new**: songs already heard properly (≥ 2 plays over
   `ListeningStats.playThreshold`) are left out — Home's "Zapomniane" is for those.
3. **The deck of 30**: ~60 % the closest to the profile (score + a little chance, as
   `songRadio` ranks), ~25 % next to it (a related genre, a neighbouring decade, same language
   but another genre), ~15 % pure chance as in "Wszystko"; at most 2 cards per artist. Full
   albums and artists kept off the showcase are left out, as everywhere in Odkrywaj.
4. **Odkrywaj learns from itself**: plays from its queue (`Listen.playlistName` "Odkrywaj") are
   a clear signal — "Fragment" then "Od początku", a like or a save count for; a fragment
   stopped after a few seconds counts (slightly) against. A card swiped past without playing
   counts for nothing — seen, not judged.
5. **Mood tabs** may use the same ordering within the mood (to be confirmed when building).
6. **Cold start**: with fewer than ~20 listens "Dla Ciebie" works like "Wszystko" and says so.
7. **Cost**: one pass over ~23k songs per drawn deck — in an isolate / `SongCatalog.derived`,
   never on the main isolate (the Huawei freezes otherwise — `agent-notes/startup.md`).

Reusable parts: `HomeRecommendations` (genres heard, "forgotten" songs), `ListeningStats`,
`songRadio`'s scoring. No new connection and nothing new synced (the stats already sync), so
Prywatność i połączenia doesn't change. A long-press explanation (`feature_infos.dart`) would
need the user's text review.
