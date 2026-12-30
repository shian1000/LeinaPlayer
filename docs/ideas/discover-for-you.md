# Odkrywaj › "Dla Ciebie": a deck from the listening stats

**Status (2026-12-19):** built and checked on the Huawei. The tab "Dla Ciebie" in `discover_screen.dart` (first, the
default); the deck is `forYouDeck` in `lib/src/data/discover_deck.dart`, worked out in a
background isolate by `RadioSources.forYou` (`radio_sources.dart`) over the radio's
`RadioFeatures`, from `TasteProfile` (`taste_profile.dart`) with the weights of
`RecommendationSettings.discoverWeights`; tests in `test/data/discover_deck_test.dart` and
`test/discover_screen_test.dart`. Mood tabs are matched to the taste by default (`tasteOrder`),
behind a switch.

## Decisions (user's)

- **A new tab "Dla Ciebie"**, first in Odkrywaj's category bar. "Wszystko" stays pure chance,
  as it is now (variant A; the other option — "Wszystko" itself following the taste — was
  turned down).
- **Skips lower a weight only slightly.** Likes, "Na później" and full listens count for;
  "Ukryj utwór" and skips against, a skip much less than the rest.
- **No reason shown on the card** ("Bo słuchasz: …" was proposed and turned down).
- **The mix 60 / 25 / 15** is the default (below).
- **Every coefficient is the user's to adjust** (2026-12-18): Ustawienia › "Podobne i Odkrywaj",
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

## As built

- **Close** ranks every song left by how much it has of what the user likes — its artist, genre,
  moods, language, country and decade, each of the profile's weights scaled so the strongest
  liking is 1 — weighed by Odkrywaj's own sliders (Ustawienia › Podobne i Odkrywaj › "Co jest
  blisko Twojego gustu": Wykonawca 3, Gatunki 2, Nastroje 2, Język 1, Kraj 1, Dekada 1 — the
  radio's values when they were split off), plus its own "Przypadek" (2) as the chance.
- **Near** = next to the taste, not in it: a genre sharing a word with a liked one ("indie rock"
  by "rock") that the user hasn't liked or disliked itself; a decade beside a liked one when the
  song's own decade isn't liked; a liked language when none of the song's genres is liked. Ranked
  by those, weighed by the same sliders, plus the same chance.
- **Random**: any song left, by chance, as "Wszystko".
- Shares rounded from the settings (60/25/15 of 30 = 18/8/4); a part short of songs passes the
  rest on to the next. At most `perArtist` cards per artist and one per version family in the
  whole deck; the parts shuffled together. The dice's seed makes it repeatable.
- Left out: songs heard `heardPlays` times or more over 30 s, hidden songs, full albums, artists
  kept off the showcase.
- **Odkrywaj's own signal**: its queue is named "Odkrywaj › Dla Ciebie" (`forYouQueueName`,
  stored with every play, Polish; screens show it through `shownQueueName`, "Discover › For
  you" in English). A song played from there twice ("Fragment", then "Od początku") or liked /
  saved adds `keptBonus` % of a play (100); one whose plays from there all stopped under
  `briefSeconds` (10 s) takes away `droppedPenalty` % (25) on top of the skip — "Uczenie z
  Odkrywaj" in the settings. A card swiped past leaves no play, so counts for nothing. The
  radio's stats tilt reads the same taste profile, so these settings reach it too.
- **Likes, saves, hidden songs**: `likeBonus` 200 %, `savedBonus` 100 %, `hiddenPenalty` 500 % of
  a play (sliders).
- **Cold start**: fewer than `coldStartListens` plays heard properly — every card by chance,
  and a note "Za mało odsłuchów — na razie losowo"; a mood tab matched to the taste shows the
  same note while it's shuffled for lack of plays (user's decision), and a small mood fills back
  up with the songs the per-artist cap held back rather than staying shorter (user's decision).
- **Where it runs**: the main isolate only gathers the plays, liked / saved / hidden ids and
  moods as typed lists (`TastePlays.gather`, current ids looked up in chunks of 2 000); the taste
  profile is built in the background isolate over `RadioFeatures` (`TastePlays.profile`), for
  "Dla Ciebie" and the radio's tilt alike (`RadioInputs.withTaste`).
- Cost (desktop, 39 315 songs; the Huawei ~5×): the deck with its profile ~210 ms for 2 000
  plays, ~480 ms for 20 000, the main isolate held up at most ~8 / ~19 ms (before the move:
  ~38 / ~300 ms).

## Decided after building (2026-12-18)

- Mood tabs: a switch, "Nastroje dopasowane do gustu" (Ustawienia › Podobne i Odkrywaj, section
  Odkrywaj), on by default. On: a mood's deck is its songs ranked by the close part's scoring
  with Odkrywaj's sliders and chance (seeded like "Dla Ciebie", the dice draws again), at most
  "Kart jednego wykonawcy" per artist while other songs are left (a small mood then fills up
  with the rest), songs already heard kept (the mood is the user's pick), `fitForShowcase` as
  before; songs of a user's mood music.db lacks (`Mood.tracks`) mixed in at random places
  (`tasteOrder`, `mixedIn` in `discover_deck.dart`, `RadioSources.moodOrder` in an isolate, a
  spinner meanwhile). Below the cold-start threshold, or off: shuffled as before. Changing the
  switch draws the deck again.
- Likes, "Na później" and hidden songs got sliders too (group "Statystyki słuchania": 200 %,
  100 % and 500 % of a play), reaching the radio's tilt as the rest of the taste profile.
- Odkrywaj got its own sliders for the close part and for the learning from Odkrywaj.
- Odkrywaj's stored queue names are shown in the app's language.
- The taste profile moved off the main isolate.
