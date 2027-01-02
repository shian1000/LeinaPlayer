# Menu map

The app's navigation and menus are modelled on the Spotify Android app (layout and naming only — no
Spotify branding, logo or artwork). There are no dummies any more (the `Atrapa: <ID>` snackbar and
`dummy.dart` were removed on 2026-10-16): an element is built or left out, and a button whose
feature is missing only in some setups (no scope in a test, a song with no album) is left out
too.

## How IDs work

An ID is the path to the element, segments joined with ` › `, as this file names it (the last
segment is usually the visible label; the prefix lives in a `_id` constant or `idPrefix:`
argument in the screen file — kept for naming menus, nothing shows it now). Labels that occur
twice on the same screen get a suffix in parentheses, e.g. `(ikona)` vs `(przycisk)`.

Legend: **→** opens another screen/sheet; **implemented** marks what does something itself.

## From outside the app (Android)

The app is called **Leina Player** on the phone (`lib/src/app_name.dart`; package id unchanged).

- "Udostępnij" → Leina Player, or a YouTube link opened with the app (`incoming_links.dart`,
  handled in `AppShell._onLink`): a playlist link (`playlist?list=`) is imported like Playlista ›
  Importuj playlistę (or updated, if imported before) and opened in Biblioteka; a video link
  (`watch?v=`, `youtu.be/`, `shorts/`, also with `&list=`) is recognised as a MusicDatabase song
  where possible (`video_link.dart`: music.db's link, a phone match, then the video's title) and,
  after the native "Jak odtworzyć?" sheet (`LinkChooserActivity`: teraz / jako następny / na koniec
  kolejki — shared and tapped links alike), played from the first source in Odtwarzanie › "Źródła", in the full player. A Spotify playlist
  link (`open.spotify.com/playlist/…`, `spotify.link/…`) is imported and opened the same way; other
  Spotify links (tracks, albums) and anything else → a message. Only YouTube links can be *opened*
  with the app; Spotify ones arrive through "Udostępnij". On Android 12+ YouTube links reach the app only after the user allows it (see
  Informacje i pomoc).

## First start (`first_run_screen.dart`)

A fresh install (no catalog downloaded, "Pobieraj z GitHuba" never set) opens over `AppShell` a
full screen "Witaj w Leina Player" — "Pobierać bazę danych muzyki z GitHuba?", without a way back:
- **Tak, pobieraj z GitHuba** — the switch stays on, the catalog downloads at once.
- **Nie, bez GitHuba** — Ustawienia › Synchronizacja › Baza danych › GitHub is switched off.

## Player (`lib/src/screens/now_playing.dart`, `lib/src/playback/player_controller.dart`)

- Media notification (and lock screen): title, artist, progress, previous / pause-play / next / ♡ —
  the system's media controls (`MediaSession`, an `audio_service` handler); previous/next go to
  the queue like the full player's buttons; ♡ (**implemented**, a custom action — icons
  `ic_favorite*.xml`, kept from resource shrinking by `keep.xml`) likes the song or takes the like
  back, like the players' heart, empty or full; not shown with nothing in the queue. The system
  draws it in one colour and, on Android 13+, places it among the media controls itself. Android
  12 and older show no heart: `audio_service` gives a custom control only to the session's
  `PlaybackState` (what 13+ draws), never as a notification action — it would need another patch
  of `third_party/audio_service` (not done; the user's Pixel has it, that was enough). Headset and car buttons work too.
- Mini player — appears above the bottom bar once something plays: cover, title, artist (no tap of its
  own — the artist page is reached from the full player, user's decision), play/pause, thin progress line. Dragging the song (cover and titles) sideways, like the
  reference app (**implemented**): left — the next song, right — the previous one (always that
  song, not the start of this one, unlike "Poprzedni"); past a quarter of its width it slides
  out and the new one slides in; with nothing that way it only gives a little and springs back.
  After the app restarts it shows the last song paused where it
  was (like the reference app); play carries on from there, with the same queue
  (`QueueSession`). ⊕ before play/pause — Dodaj do playlisty (**implemented**, the same sheet as
  in the song's menu; a filled accent ⊕ when any playlist has the song), then ♡ — Polub (**implemented**, likes the
  song at once, a filled accent heart when liked, tapped again to take it back). Holding it shows four buttons just above it (`Mini odtwarzacz › Szybkie
  akcje › …`), all **implemented**: Nastrój (**→ Dodaj do nastroju**), Na później / Zapisane
  (toggles "Na później"), Playlista (**→ Dodaj do playlisty**) and Więcej (**→ the song's menu**). Tapping it **→ full player** (slides up, covers the bottom bar):
  - Header: ⌄ (collapse), "Odtwarzanie z wyników wyszukiwania / „<query>” w wyszukiwarce" (the
    menu ⋮ is in the bottom row, by the thumb).
  - Big cover, title, artist (tapped **→ the artist page**, several artists — "A feat. B" —
    first a small menu to pick one, `openArtistOf`; the player closes and the page opens in the
    tab under it, with the mini player — as an album from the player's menu does —
    `PlayerNavigation`; a long press still copies the name), Nastrój (**implemented**: the moon, accent when the song is in a
    mood — tapping it **→ Dodaj do nastroju**; where "Polub" was), Dodaj do playlisty (⊕,
    **implemented**: the song menu's sheet; filled as on the mini player) and ♡ — Polub (**implemented**, as on the mini player;
    a liked song is shown by a heart everywhere, empty or full — user's rule).
  - Tapping the cover **→ the panel** in its place (`widgets/player_panel.dart`, **implemented**;
    Ustawienia › Wygląd › Panel pod okładką): the ticked parts one above the other in the
    cover's square; a tap on the panel brings the cover back. Opens on the last view by default
    (`player.cover_panel_shown`). Parts so far: Wyświetlacz cyfrowy (`widgets/lcd_display.dart`)
    — ▶ / ❚❚, the time (tapped: what's left, switched together with the seek bar's), "Artist -
    Title", and "MP3 · 256 kb/s · 44.1 kHz · stereo" (`AudioQuality.short`; the sample rate and
    channels only for a file on the phone, read from its header — no connection for a stream);
    Korektor (`widgets/equalizer_panel.dart`) — ON with a lamp (switches the equaliser), a small
    graph of the bands' gains (`EqualizerCurvePainter`, the analyser's colours), PRESETY
    with the preset's name (**→ the presets menu** of Odtwarzanie › Korektor) and the same
    sliders in the display's colours; a slider takes a drag at once, so the page doesn't scroll
    from it ("Korektor niedostępny na tym telefonie" without DynamicsProcessing);
    Analizator widma (`widgets/spectrum_analyser.dart`, between the two, half their height) — 16
    bars with falling peaks moving with the music, in the theme's `spectrumBars` / `spectrumPeak`
    (else the display's colour), drawn from bars worked out of the song's whole file
    (`spectra.dart`); without them a note: "Analizuję utwór…" (a phone file — asked to be worked
    out next), "Słupki ruszą, gdy cały utwór będzie na telefonie" (a stream), "Nie udało się
    odczytać pliku". Not in the mini player (user's choice).
  - With a theme's `windowTitleBar` (Linamp), the cover / panel sits under a window's title bar
    (`WindowTitleBar`, **implemented**): ˅ — Zwiń (collapses the player) and, on the right, × —
    Pokaż okładkę on the panel / Pokaż panel on the cover; left out with the panel switched off.
  - Otwórz w YouTube (**implemented**, first in the bottom row; opens
    the song in the YouTube app from where this player is (`t=` in the link) — inside its
    YouTube playlist when it plays from an imported one, so YouTube then has the whole playlist;
    pauses this player; disabled when no video is known; with a music video as well —
    `music_video_youtube_id` or one the user set — a sheet asks "Utwór na YouTube" /
    "Teledysk na YouTube", the music video from its start).
  - Seek bar with elapsed/total time; tapping the total switches it to the time left (`-m:ss`) and back, remembered across restarts (**implemented**).
  - Losowo (**implemented**: toggles shuffle, green while on — see the queue below), Poprzedni (**implemented**: within the first 5 s
    (counted from where the song's trim starts) the previous song in the queue, otherwise — or with nothing before it — the song from the start), play/pause
    (**implemented**), Następny (**implemented**: the next song in the queue; disabled at its
    end), Powtarzaj (**implemented**, `PlaybackQueue.setRepeat`, kept with the saved queue): each tap
    goes off → zatrzymaj po tym utworze → wszystkie → utwór (green while on). Zatrzymaj po tym
    utworze (`PlaybackQueue.cycleRepeat`, a stop icon and a short note; user's request,
    2026-12-24): the same state as the sleep timer's Koniec utworu — the next song waits in the
    player and the button goes back to off by itself; not kept with the queue. Wszystkie: with nothing left, the queue's main
    songs (or, with none, everything played) go to its end again, in order or shuffled — ahead
    of time, so they crossfade and are cached; switched off, the rounds not started yet are taken
    out. Utwór: the song plays again when it ends (no crossfade), "Następny" still moves on. The
    sleep timer is in the song's menu. "Poprzedni" walks back through the queue (what
    played before), whatever playlist each song was queued from.
  - Play queue (`PlaybackQueue`): one list — what played, the song playing, what comes next.
    Tapping a playlist track (or Odtwórz) replaces the **whole** queue, songs added by hand
    too, with that playlist at that track (its "main" songs); a search result with just that
    song. Each queue entry remembers where it was queued from (`QueueOrigin`: a playlist, with
    its YouTube list, or a search) — so the full player's "Odtwarzanie z…", the history and
    "Otwórz w YouTube" follow the song playing. A whole playlist added from its ⋮ keeps its
    origin; a single song added from its ⋮ has none, even if it's on a playlist (user's
    decision). "Odtwórz jako następny" puts songs right after the current one — a single song after
    the ones played next this way before it and not played yet (A playing, B then C: A, B, C;
    like the reference app, user's request 2026-11-26), a playlist ahead of them; "Dodaj do
    kolejki" at the very end of the queue, whatever it was filled from (user's decision,
    2026-10-31; only a round "Powtarzaj" queued again and not started yet stays after them);
    with nothing playing the first one starts at once. A queue of more than one song that
    playing something else replaces is kept in Kolejki's "Ostatnie" (`PlaybackQueue.onReplaced`)
    — not when another song of the same playlist / search is tapped with nothing added by hand,
    unless it's a saved queue. Shuffle on: the main songs not played yet
    (also those listed before the tapped one) take the main songs' places in random order;
    off: back to the playlist order after the main song played last; songs added or moved by
    hand stay where they are. When a song ends the next one plays, skipping songs that can't
    be played (without opening the YouTube app). After each song starts, the next N songs are
    cached (see Oszczędzanie danych › Pamięć podręczna › Kolejka). A queue saved by an older
    version is converted on start. With the queue filter on (**→ Filtr kolejki**), songs it
    doesn't allow stay in the queue but are hidden and passed over — by the end of a song,
    Następny, Poprzedni and the notification; a song the user taps still plays, and switching
    the filter off shows them again where they were.
  - Informacje o utworze (`SongInfoCard` in `widgets/song_info.dart`, data from
    `data/song_details.dart`) — **implemented**: the card below the lyrics,
    scrolled to like the reference app's cards. For now **everything** known (user's request; to
    be trimmed later): the whole music.db `songs` row (also columns added later, by their raw
    name), former ids (`song_id_changes`), each artist's row with its role, the album's row with
    MusicBrainz / iTunes / Deezer / Spotify links and its `album_covers`, the YouTube / Spotify
    links (music.db's and the phone's or the playlist's when different; music.db's other uploads of the
    song, `additional_youtube_videos`, and videos it turned down, `bad_youtube_videos`), moods (global and own,
    from `MoodLibrary`) and the other tag.db tags, the files on the phone and what it plays
    from, with its "Jakość" (`audio_quality.dart`: a YouTube stream's format, bitrate and itag —
    `NowPlaying.streamQuality` —, a file's format with its average bitrate from size over the
    player's length, a server file only by its format; each phone file's format, and the cached
    YouTube copy's from a song's menu). Tapping a link opens it (the song's YouTube videos from where the player is, pausing it,
    like Otwórz w YouTube; Spotify can't be told where to start — its app opens a track link as
    the album's page on a free account), a long press copies a value. Songs not in MusicDatabase show
    only what the phone knows. A pencil next to the song's, its artists' and its album's own
    fields (empty ones shown as "—") corrects the value: the correction goes to the outbox for
    MusicDatabase ([ADR 0005](decisions/0005-outbox-for-musicdatabase.md), field corrections)
    and shows under music.db's value until a downloaded music.db changes it. The song's own
    artist's name asks first: "Ten utwór ma innego wykonawcę" (a `songs.artist_id` correction
    with the typed name — only this song changes, hand-off
    [`musicdatabase-song-artist.md`](handoffs/musicdatabase-song-artist.md)) or "Popraw pisownię
    nazwy" (`artists.name`, all the artist's songs); without what the first needs (no song or
    artist id) the name has no pencil — never a rename as its only choice. A new name that
    doesn't resemble the old one (`nameResembles`, lite `title_resembles()`) asks "To nie
    wygląda na poprawkę pisowni…": for the song's own artist "Tak, tylko ten utwór" (sent as
    the `songs.artist_id` correction instead) or "Nie, zmień nazwę we wszystkich utworach"; for
    co-artists and guests a warning with "Anuluj" (MusicDatabase's hand-off
    `artist-rename-guard-for-musicdatabaseapp.md`). Under Linki the
    song's YouTube video and music video ("Teledysk") have a pencil too (link or id); unlike
    the other fields the phone uses the new link at once (see `youtube.md`). Once music.db has
    `songs.kind`, "To jest cały album" is a switch instead of a pencil: a `kind` correction of
    `full_album` or empty (hand-off [`musicdatabase-song-kind.md`](handoffs/musicdatabase-song-kind.md)).
    Once music.db has `songs.covered_artist_id`, "To jest cover" is a switch: on asks for the
    original's artist or title (one is needed — music.db has no bare "cover" mark), off empties
    both. For a cover, "Cover utworu wykonawcy" (whose song it is) follows with a pencil: "Czyj to cover?" sends a `covered_artist_id`
    correction with the typed name, empty = not a cover of an artist, the song's own artist
    refused (MusicDatabase can't store it); "Tytuł oryginału"
    (`covered_title`) is an ordinary text field (hand-off
    [`musicdatabase-cover-songs.md`](handoffs/musicdatabase-cover-songs.md)).
    Once music.db has `songs.version_kind`, "Wersja" has a pencil: "nie" or a kind picked from
    the list, a `version_kind` correction; for a version, "Oznaczenie wersji" (`version_label`)
    is a text field, emptied with the kind (hand-off
    [`musicdatabase-song-versions.md`](handoffs/musicdatabase-song-versions.md)). Shown only:
    "Projekt", "Inne tytuły", "Liczba utworów", and — only when yes — "Cover przetłumaczony" and
    "Pomijany w „Nowe w bazie” i Odkrywaj" (the artist). When music.db has
    its original or other versions (`version_of`), a section **Inne wersje**: the original and
    its versions as song rows (`SongTile`; tap plays, ⋮ is
    `Informacje o utworze › Inne wersje › Utwór › Menu (⋮)`).
  - Bottom row, five icons spread evenly (user's order): Otwórz w YouTube (above), Filtr
    kolejki (**implemented**: filter icon, accent while on, **→ Filtr kolejki**), Udostępnij
    (**→ Udostępnij utwór**, see below; IDs `Odtwarzacz › Udostępnij › …`), Kolejka
    (**implemented**: opens the whole queue at once **→ Kolejka**; it used to show a short list
    in place of the cover first — removed, user's decision 2026-10-31), `Odtwarzacz › Menu (⋮)`
    (**→ the song's menu**, with one more quick entry on top: **Ustaw początek i koniec** —
    "Początek i koniec: 0:12 – 3:45" once set — **→ sheet** (`widgets/trim_sheet.dart`): where
    the music of the recording playing starts and ends, each with −/+ 0,5 s, "Tutaj" (the
    playing position), "Odsłuchaj" (from the start / the last 4 s up to the end, then pause)
    and ✕; "Wyczyść oba", "Anuluj", "Zapisz"; the whole recording plays while it's open, and
    it closes when the song changes. Per recording, sent to MusicDatabase when it knows the
    recording and the account has the `edit_recording_trims` permission — else kept on the
    phone, as the sheet says — `recording_trims.dart`, ADR 0019; **Utwory w nagraniu** ("Utwory w nagraniu: 37" once
    listed) **→ screen** (`tracklist_screen.dart`, over the player, so Back returns to it, with the seek bar and previous / play / next at the bottom): which songs a
    compilation holds and where each starts — "Wklej listę" (lines with a time, as under YouTube
    videos), "Dodaj tutaj" (at the playing position), a tap on a song corrects or deletes it, the
    bin deletes the list; kept and sent like the trim — `recording_tracklists.dart`, ADR 0021;
    and **Odfiltruj podobne
    utwory**, also in the mini player's song menu, **→ sheet** of that name below).
  - The position bar shows the whole recording; what its trim cuts off is greyed out
    (`TrimmedTrackShape`), seeks stay inside it and the time left counts to its end.
  - **Utwory w nagraniu** (a card between Tekst and Informacje o utworze, also in the latter's
    sheet; only for a recording whose songs are listed — `widgets/tracklist_card.dart`): folded,
    the song being heard; a tap on a song plays the recording from there, ⋮ **→ the song's menu**
    with "Odtwórz sam utwór" in its top block.
  - Scrolled down: **Tekst** (**implemented**, a card right under the player, scrolling inside
    itself): the lyrics from MusicDatabase's server (`GET /lyrics/<id>`), else LRCLIB
    (`data/lyrics.dart`, kept in memory for the run; ADR 0017; songs whose language is
    `zxx` — no words — aren't looked up) — time-synced lines follow the song, the current one
    bold and kept in view inside the card, tapping a line jumps there; else the plain text;
    in a recording whose songs are listed, the lyrics of the song being heard, timed from its
    start ("Ten utwór jest wyciszony w tym nagraniu." / "Teraz nie gra żaden utwór z listy."
    when there are none to show);
    "Szukam tekstu…", "Nie znalazłem tekstu tego utworu.", "Utwór instrumentalny." or no
    connection with "Spróbuj ponownie"; "Teksty: <source>" under it ("MusicDatabase (Genius)", "LRCLIB").
    Not shown at all (and neither asked) with Oszczędzanie danych › "Pobieraj teksty piosenek" off.
    With Wygląd › "Transliteracja tekstów piosenek" on "Na życzenie" or "Zawsze", lyrics with a
    non-Latin letter get a "Transliteruj tekst" button (translate icon) in the header: it switches
    to the Latin text MusicDatabase sent with the lyrics (accent icon, "Pokaż oryginalny tekst")
    and back; "Zawsze" opens on the Latin text. Ukrainian lyrics in the method of "Alternatywne
    metody transliteracji › Ukraiński". With no Latin text: "Work in progress :)" when "Przelicz
    na miejscu" is ticked, else "Serwer nie ma tego tekstu w łacince". Synced lines also get
    `−` / the shift / `+` in the header (**implemented**, `widgets/lyrics_panel.dart`,
    `data/lyrics_offsets.dart`): "Tekst wcześniej o 0,5 s" / "Tekst później o 0,5 s" move the
    lines for the recording playing (a server file, a YouTube video, a phone file — kept per
    recording and per the lines in `local.db`), a long press on the shift sets it back to 0;
    MusicDatabase's own shift for the recording (`offsets` of `GET /lyrics/<id>`) wins unless
    changed since the app started; once something else plays, the play's final shift goes to the
    outbox (`lyrics_offsets`) for recordings MusicDatabase knows (MusicDatabase's
    `lyrics-offsets-for-musicdatabaseapp.md`) — not the shift of a song inside a listed recording,
    which stays on the phone. "Tekst na pełnym ekranie" (fullscreen icon)
    opens the lyrics over the whole screen (**implemented**): the song's title and artist, the
    same buttons, bigger text a pinch sizes (remembered on the phone), the current line in the
    middle, the seek bar and previous / play / next under it; "Zwiń" or Back closes it. While
    it's open the screen doesn't go off (`KeepScreenOn`, user's choice: playing or paused).
    Then Informacje o utworze.
  - Kolejka
    (`queue_screen.dart`) — **implemented** (rows show videos found since the queue was filled,
    e.g. by caching ahead): opens at "Teraz odtwarzane"; scrolled up, "Poprzednie" — every
    song before it in the queue (what "Poprzedni" goes back through, so with a playlist
    started mid-way also the songs listed before the tapped one; more than the reference app,
    which shows none — user's choice, all of them since 2026-12-03, the last 5 before), dimmed,
    oldest first; every row has one height (the prototype row's), so opening there builds no
    row above it, and room under the last row lets "Teraz odtwarzane" reach the top; tapping one plays it and puts the
    songs after it, the current one too, back at the front of the queue. Then everything after it with a heading over
    each run of songs queued from the same place: "Następne w kolejce" (single songs added by
    hand), "<name>" (a playlist added as a whole), "<playlist>" / "Następne z: „query” w
    wyszukiwarce" (the main songs; a playlist's heading is just its name — user's request,
    2026-11-27, the longer forms left no room beside the group's buttons). "Wyczyść kolejkę" on the first heading of added
    songs drops everything added by hand. A heading of songs from a playlist (**implemented**) has
    "Losowo w tej grupie" (its songs in random order where they are; shuffle leaves them after
    that), "Powtórz tę grupę" (copies of its songs right after it) and "Usuń tę grupę z kolejki"
    ("Usunięto z kolejki: N utw." with Cofnij) — the button only: a group can't be swiped away
    (user's decision). Tapping any of these headings (**implemented**, chevron on its left)
    folds its songs away ("Zwiń / Rozwiń tę grupę"; the folded heading shows "N utworów");
    folded state is kept while the app runs, not across restarts. A folded group has its own
    drag handle (a bigger one than a row's) and is also picked up by a long press anywhere on
    its heading (user's request: the handle was too small a target), and moves as a whole (`PlaybackQueue.moveGroup`): dropped inside another group
    it goes after it, so groups never split; the main group moved keeps shuffling in its new
    place (not pinned). An open group has no handle — its songs would stay behind while the
    heading moved. Each row has a drag handle (≡) to move it anywhere — one list from the
    oldest of "Poprzednie" to the last song to come (`PlaybackQueue.moveAcross`): a song dropped
    above the one playing counts as played, one from "Poprzednie" dropped below it is to come,
    and the song playing itself moves too, still playing (user's request); a folded group stays
    to come (dropped above, it plays next). A moved song
    keeps its origin, and shuffle no longer moves it. Dragging a row left takes it out
    ("Usunięto z kolejki" with Cofnij — the reference app does the same), right makes it play
    next — or moves it to the end, with Ustawienia › Odtwarzanie › "Przeciągnięcie utworu w
    prawo" set to "Dodaj do kolejki" ("Usunięto z kolejki" is the screen's own SnackBar — it goes after 4 s, even with
    Cofnij, and with the screen). Played songs in "Poprzednie" swipe too (user's request,
    2026-12-09): right queues the song once more as a new entry, as from any song list
    (`queueSwipe`), left takes it out of "Poprzednie" (`PlaybackQueue.removePlayed`, Cofnij puts it
    back); the song playing only swipes right — taking it out would stop the music. Tapping a row plays it (added songs before it are dropped, main songs before it
    count as played). "Losowo: wł./wył.", "Ułóż podobne" (**→ sheet "Ułóż podobne obok siebie"**), "Filtr: wł./wył." (**→ Filtr kolejki**; while on, what's ticked is a row of chips above the buttons, a tap takes one off) and
    "Nagraj nastrój" (**implemented**, `MoodRecorder`, user's request 2026-11-27) at the
    bottom; songs the filter hides aren't listed. "Nagraj nastrój" makes an empty mood of the
    user's own, "Nagrany nastrój <date>, <time>" (shown in Biblioteka at once, renamed on its
    screen like any other; synced like the user's moods, phone-only while logged out), and from
    then on every song heard for a minute — a song shorter than that: 90 % of it — goes into it
    (listened time as the stats count it: seeks and pauses don't count; nothing the YouTube app
    plays; the song playing when it's switched on counts from where it is). The button then reads "Nagrywanie nastroju" (red dot); tapping it stops, with
    "Pokaż" opening the mood. Recording stays on across restarts, and stops by itself once the
    mood is gone (deleted, another account logged in). The moon in the app bar **→ Nastrój dla
    wszystkich utworów** for every song listed ("Poprzednie" too — user's choice).
    "Zapisz kolejkę jako playlistę" (**implemented**, `Icons.playlist_add` in the app bar): asks
    for a name and saves every song listed, in the screen's order, as a new Biblioteka
    playlist (synced with the account like any other); the note "Zapisano w Bibliotece: …" has
    "Pokaż", which opens it. Left of it, the
    bookmark, "Zapisz kolejkę" (**implemented**, `SavedQueues`, user's request 2026-12-22): asks
    for a name (suggested: where the queue is from and the day) and keeps the whole queue in
    Kolejki; filled while the queue is a saved one, whose name then stands under "Kolejka", and
    tapped again ("Przestań zapisywać kolejkę") it leaves the saved queue as it is and the music
    playing. `Icons.restore` opens **→ Kolejki**. "Wyczyść kolejkę" has Cofnij, as a saved
    queue remembers that too.
    A **long press on a song to come** (**implemented**; the song playing and "Poprzednie" keep
    the long press for the song menu) ticks it, as in any song list: taps then tick / untick,
    dragging sideways stops (the handle still moves a row), and the ticking bar takes the place
    of "Losowo" / "Nastroje" with Usuń (out of the queue, "Usunięto z kolejki" with Cofnij), Jako
    następne, Na koniec (both keep the songs' order in the queue), Do playlisty, Pobierz, Na
    USB (with a drive plugged in) and Więcej (a sheet: Do nastroju and, with one song ticked,
    Menu utworu **→ the song menu**). "Wszystkie" ticks every song to
    come; a ticked song that starts playing is unticked.

## Bottom navigation (`lib/src/screens/app_shell.dart`)

After Juxtopposed's Spotify redesign ([`ideas/`](ideas/spotify-redesign-juxtopposed.md)): no
avatar in the tab headers and no profile drawer — the profile is the "Ja" tab; "Utwórz" is
Biblioteka's "+".

| Tab | Behaviour |
|---|---|
| Home | → Home screen |
| Odkrywaj | → Odkrywaj (`discover_screen.dart`) |
| Wyszukaj | → Search screen |
| Biblioteka | → Library screen |
| Ja | → Ja (`profile_screen.dart`) |

Tapping the current tab again returns it to its root screen. Each tab keeps its own back stack;
system Back closes a sheet, then pops the tab, then goes to Home, then exits.

## Odkrywaj (`discover_screen.dart`) — **implemented**

- Category tabs at the top: "Dla Ciebie" (first, selected when Odkrywaj opens — 30 songs not
  heard properly yet, from the listening stats: `forYouDeck` in `discover_deck.dart`, worked out
  in a background isolate by `RadioSources.forYou`, a spinner meanwhile; mixed close / near /
  random as Ustawienia › Podobne i Odkrywaj says; with too few plays all by chance, with the note
  "Za mało odsłuchów — na razie losowo"; its queue is named "Odkrywaj › Dla Ciebie", which the
  taste profile reads back — the full player, Kolejka and Kolejki show it
  and "Odkrywaj" in the app's language, `shownQueueName`; drawn again by 🎲, a new music.db or a change of those settings,
  never by plays, likes or hiding), "Wszystko" (30 random MusicDatabase songs, no full albums)
  and every mood (global, then own; 30 of its songs — with "Nastroje dopasowane do gustu" on,
  the default, the closest to the taste first, `tasteOrder`, worked out in the background with
  a spinner, songs music.db lacks mixed in at random; off, shuffled; with too few plays shuffled too, with
  the same note as "Dla Ciebie"), and
  🎲 "Wylosuj inne". Drawn again
  after a new music.db. Every deck skips songs by artists kept off the showcase
  (`artists.showcase_hidden`, `showcase.dart`).
- One card per song, swiped up for the next (vertical `PageView`): cover with ▶ (plays the
  category's songs from this one as a fragment — about a third in; nothing plays by itself),
  title, artist • album, tags (year, language, moods), "Fragment" and "Od początku". Beside it:
  Artysta (**→ the artist page**, see the song menu), Na później (**implemented**: bookmark,
  accent when saved — `SavedSongs`), Playlista (**→ Dodaj do playlisty**), Udostępnij (**→
  Udostępnij utwór**), Więcej (**→ the song's menu**).

## Ja (`profile_screen.dart`)

- Profile card: avatar, the logged-in MusicDatabase user ("N playlist • M własnych nastrojów") or
  "Nie zalogowano" — tapping **→ Konto** (`account_screen.dart`); ✏ Edytuj profil (**→ Konto**)
  and Udostępnij profil (**implemented**: the latest year's summary
  (`listening_summary_screen.dart`, from its cover board; a note when nothing has been played
  yet).
- Statystyki słuchania **→ Statystyki słuchania** (`listening_stats_screen.dart`) —
  **implemented** (ADR 0012): "Ten tydzień" on top — the week's highlights as cards (milestones,
  Nowe odkrycie, Powrót, Utwór tygodnia, Na zapętleniu; a song's card plays it, an artist's opens
  their songs); "Podsumowania" — a tile per year and season with plays, opening their summary
  (`listening_summary_screen.dart`: magazine-like boards — cover, artists, songs, albums, sound
  — turned by taps or swipes, each with Udostępnij as a picture); chips 4 tygodnie / 6 miesięcy / Rok / Od początku (rolling, ending
  now); a card with the minutes listened, plays (from 30 s), songs and artists, and since when
  it counts when that's inside the period; Utwory (top 5, "Pokaż więcej" up to 50, "Odtwórz"
  queues them), Wykonawcy and Albumy (top 10, sideways, opening the artist's / album's songs),
  Pory dnia (listened time per hour), Dekady, Języki, Kraje wykonawców, Skąd grało (shares).
  Ustawienia **→ Ustawienia**.
- Zaplanowana muzyka ("Uruchomienie o 07:00 • wyłączenie o 23:00", "Uruchomienia o 07:00, 09:30 •
  …", or "Wyłączone") **→** `ScheduledMusicScreen` (`scheduled_music_screen.dart`), with two rows:
  - Zaplanowane uruchomienie (the one switched on — when —, several by their times, or
    "Wyłączone") **→** `ScheduledStartsScreen` — **implemented**, like the phone's alarms: every
    start by the time of day (its time, when it comes next, "<volume>% • <what plays>", a switch;
    dragged left: deleted, "Cofnij" in the snackbar), + "Dodaj uruchomienie" (the time picker,
    the new start switched on), "Nie masz jeszcze zaplanowanych uruchomień…" with none. A tap
    **→** `ScheduledStartScreen` for that start: 🗑 "Usuń uruchomienie" in the app bar, the time
    (tap: picker, which also switches it on) with a switch, days to repeat on (Pn–Nd; none
    ticked: once), Głośność (5–100%, sets the phone's music volume and leaves it there), Co ma
    zagrać: Utwór (→ search, a tap picks) / Playlista (→ list) / Ostatnia kolejka; the app
    starts if it isn't running and the music plays, nothing to confirm. On both screens, while a
    start is on and Android 14+ doesn't let the app open itself: "Muzyka nie włączy się sama"
    (tap: Android's "Powiadomienia pełnoekranowe" screen for the app; switching one on asks the
    same in a dialog, "Pozwól otwierać aplikację").
  - Zaplanowane wyłączenie (when, or "Wyłączone") **→** `ScheduledStopScreen` — **implemented**: the
    time with a switch and the same days; the music fades out and pauses.
- Muzyka w pobliżu ("Nasłuchuje co 3 min" / "Wyłączone") **→** `NearbyMusicScreen`
  (`nearby_music_screen.dart`) — **implemented**: "Włącz" (asks for the microphone, then
  notifications; the line under it says when the last sample was and how it went — rozpoznano /
  wciąż ten sam utwór / nic / nie udało się / Shazam prosi o przerwę, the sample asked about later), the playlist the songs go
  into this time (opens it), Zapisuj do: "Zawsze do nowej playlisty" ("Muzyka w pobliżu
  2.12.2026 22:40", made with the first song, in Biblioteka's folder "Muzyka w pobliżu") / "Do wybranej playlisty" (→ list), Nasłuchiwanie:
  "Co ile nasłuchiwać" (1, 2, 3 — default —, 5, 10, 15 min; 12 s recorded each time),
  Uprawnienia: Mikrofon and Powiadomienia (granted or not; a tap asks, or opens Android's app
  settings), "Ustawienia aplikacji w Androidzie", "Rozpoznane tym razem" (song rows, "<artist>
  • 22:41", "• już był na playliście"), "Jak to działa" (what, the sample and fingerprint,
  saving, privacy, limits). While on, Android's "Muzyka w pobliżu" notification with
  "Zatrzymaj". Off after the app was killed.
- Ostatnie **→ Ostatnie** (`recents_screen.dart`) — **implemented**, modelled on the reference
  app: 🔍 "Szukaj w ostatnich" in the app bar (as within a playlist: title, artist or album, under
  their days; Back closes it first; "Szukaj w całej bazie" carries the query over), 🗑 "Wyczyść
  historię" (confirm dialog), then the history by day ("Dzisiaj", "Wczoraj",
  "5 października", with the year when not this year): the songs played that day, newest first,
  each once per playlist it came from (song rows with the playing animation; ⋮ IDs `Ostatnie ›
  Utwór › Menu (⋮) › <pozycja>`, the same entries as in search). A song played from a playlist
  shows "<artist> • <playlist>" and tapping it opens that playlist scrolled to the song (third
  row); one played on its own (search, "Dodaj do kolejki", a link) — or from a playlist deleted
  since — plays when tapped.
- Na później (with how many are still to listen to) **→ Na później**
  (`later_links_screen.dart`) — **implemented**: links saved from the "Otwórz w…" sheet's
  "Zapisz na później" with who sent them. Chips "Wszyscy" + each person (count; long press:
  Zmień nazwę / Usuń osobę — with their links, asks first), rows newest first (service icon,
  title and artist looked up by the app, else the kind; "od: <osoba>", date; a dot until
  opened). Tap opens it like a link given to the app (plays / imports) and marks it listened;
  ⋮ / long press: Otwórz w Leina Player, Dodaj do kolejki / Odtwórz jako następny (następną
  for a playlist — the song of a video / track, or every track of a playlist / album read like a
  preview, nothing saved; `songsForLaterLink`), Oznacz jako (nie)odsłuchany, Zmień, od kogo jest (incl.
  Nowa osoba), Otwórz w aplikacji YouTube/Spotify, Kopiuj link, Usuń z „Na później”.
  Rows swipe like song rows: right queues the link (as "Przeciągnięcie utworu w prawo" says),
  left removes it ("Usunięto z „Na później”", no Cofnij).
  Ustawienia (gear in the app bar, a sheet): "Po dodaniu do kolejki, oznacz jako odsłuchane" (on
  by default) — a link queued from the menu or by a swipe counts as listened to, unless its song
  couldn't start.
  The links sync with the account (the sender by name; [ADR 0013](decisions/0013-saved-songs-sync.md)).
- Znajomi (people and recommendations, or "Utwory, które polecili Ci znajomi") **→ Znajomi**
  (`friends_screen.dart`) — **implemented**: the people of Na później, alphabetical, each with
  how many recommendations and the last one's date (long press: Zmień nazwę / Usuń osobę — with
  everything from them, asks first). A recommendation is a link given to the "Otwórz w…" sheet
  with someone picked in its "Od kogo" row (also on "Jak odtworzyć?"; whatever it was opened in) or saved for later from
  them (`Recommendation`, natively in `LaterLinks.kt` — phone only for now; links saved before
  became ones once), or a song marked by hand: "Od znajomego" for ticked songs (a whole playlist:
  "Wszystkie") or the song menu's "Polecone przez znajomego ›" (`friend_picker.dart`). Those have
  no link and are song rows here (tap plays, the song menu with "Usuń z poleceń", the usual
  swipes). Tap a person **→ their recommendations** (`FriendScreen`; name copies on a long
  press, ⋮ = the person's menu): rows newest first (service icon, title and artist looked up once
  when first shown and kept — a parser fix doesn't reach them —, else the kind; date). Tap opens it like a link given to the app; ⋮ / long press:
  Otwórz w Leina Player, Dodaj do kolejki, Odtwórz jako następny, Otwórz w aplikacji
  YouTube/Spotify, Kopiuj link, Usuń z poleceń; swipes like Na później's rows (left removes the
  recommendation only). A song's Informacje o utworze shows "Polecili" (each person, the date)
  when a recommendation is that song — by the music.db song it turned out to be, its video or
  Spotify track, or the title and artist for a song music.db lacks (`LaterLinks.recommendersOf`).

## Ustawienia (`settings_screen.dart`)

One list under section headers (user's choice): MusicDatabase, Słuchanie, Wyszukiwanie i
import, Wyświetlanie, Dane, Aplikacja.

- Wyszukaj ustawienie (magnifier in the app bar) — **implemented**: a search screen over every
  entry's name, the parts of its subtitle and its `keywords` (the settings on its screen), and
  the screens under it (`deeper`: Pamięć podręczna), ignoring case and Polish letters; a result
  shows the setting and its path and opens its screen. A new setting gets its name added to
  `keywords` in `settings_screen.dart`.

### MusicDatabase

- Konto **→ Konto** (`account_screen.dart`) — **implemented**, only the two accounts (user's
  decision, 2026-11-20; the sync tiles moved to Synchronizacja): logging in with a MusicDatabase
  user ("Nazwa użytkownika", "Hasło", "Zaloguj"; checked by the server, which hands back a
  token), or the logged-in user and "Wyloguj" (asks first)
  ([ADR 0006](decisions/0006-musicdatabase-login.md)). Right after logging in, phone-only
  playlists, moods and folders are offered to the account ("Dodać playlisty z telefonu do
  konta?" — Nie teraz / Dodaj). Below, once signed in for "Utwórz na YouTube": "Konto Google
  (playlisty na YouTube)" — the Google account's e-mail with **Wyloguj** (the next playlist asks
  for an account again).
- Synchronizacja **→ Synchronizacja** (`sync_settings_screen.dart`, state in `SyncSources` —
  `data/sync_sources.dart`, owned by `DatabaseSync`) — **implemented**: every function the phone
  syncs, each with its own sources (user's decision, 2026-11-20), the subtitle showing the ones it
  tries now ("Prywatny serwer → GitHub • telefon", "Tylko telefon"). On top **"Synchronizuj
  wszystko"** (`SyncEverythingTile` in `sync_tiles.dart`, moved from Konto): the account's library
  (logged in, server switched on for it), the catalog, "Wyślij teraz" of the waiting requests
  (server switched on for them) and the update check (in builds that know their releases), one
  after another — "Synchronizowanie…", then the time or which function failed. The run is kept
  above the screens (`SyncEverything`, `data/sync_everything.dart`), so it goes on and is still
  shown after leaving Synchronizacja and coming back. While it runs, the tile and every row below
  have a progress bar (`SyncBar`, `SyncStepSubtitle`) with "Czeka na swoją kolej",
  "Synchronizowanie…", "Gotowe", "Nie udało się" or "Nic do zsynchronizowania" — always the last
  for Raportowanie błędów, which nothing takes yet; a function syncing by itself shows its bar
  too. Then **Baza danych**, **Biblioteka
  użytkownika**, **Prośby do bazy danych** (long press: the outbox's explanation), **Raportowanie
  błędów**, and in builds that know their releases **Aktualizacje** (`updateCheckTile`, the same
  row as in Informacje i pomoc). Each function **→ `SyncSourcesScreen`**: a short intro, *Źródła* — rows with a switch and a
  ≡ handle to drag them into the order they are tried (`SliverReorderableList`, one scrollable
  with the page), then *Dane na telefonie* — "Telefon" (no switch, no order: the phone always
  keeps its data), and at the very end
  *Ostatnia synchronizacja* (not for Raportowanie błędów), the very tiles of the function's own
  screens: Baza danych — `DatabaseDownloadTiles`; Biblioteka użytkownika — logged in, one row
  **"Synchronizuj konto"** (`AccountSyncTile`: playlists, moods and global-mood changes, folders,
  listening stats, liked and saved songs, links saved for later — "Wszystko zsynchronizowane
  (najpóźniej o HH:MM)", "Synchronizowanie…" or which part failed and why, ⟳ "Synchronizuj
  teraz", a long press explains it) and rows "Playlisty / Nastroje / Foldery tylko na tym
  telefonie: N" that add them when tapped ([ADR 0007](decisions/0007-playlist-sync.md),
  [0008](decisions/0008-moods.md), [0011](decisions/0011-folder-sync.md),
  [0013](decisions/0013-saved-songs-sync.md)); logged out, "Nie zalogowano" → Konto; Prośby do
  bazy danych — `OutboxSendTiles` (from "Czeka na wysłanie" to "Wyeksportuj ponownie ostatnią
  paczkę").
  - Sources: Baza danych — Prywatny serwer, GitHub, Serwer Leina (default order); the other three
    — Prywatny serwer, Serwer Leina. **Serwer Leina** doesn't exist yet: off, its switch and row
    show "Work in progress :)" (user's text; decided for Prośby do bazy danych only —
    [ADR 0020](decisions/0020-leina-server-requests.md)); so does Raportowanie błędów › Prywatny serwer —
    MusicDatabase has no place for problem reports (`SyncSources.works`).
  - What the switches do: Baza danych tries its switched-on sources top down until one gives the
    catalog (GitHub giving nothing newer than the phone's copy counts as nothing and the next is
    asked). Biblioteka użytkownika's Prywatny serwer off — the account's playlists, moods,
    folders, liked / saved songs, later links and plays don't sync (they stay on the phone);
    Prośby do bazy danych's off — the outbox isn't sent to the server ("Wyślij teraz" disabled),
    only "Wyślij paczkę…". `DatabaseSync.serverAddressesFor(feature)` gives no addresses then;
    playing the server's files, lyrics and logging in use the server whatever the switches.
  - **GitHub → GitHub** (`github_source_screen.dart`): the repository `<owner>/<repo>` (default
    `shian1000/LeinaMusicDatabase`; a pasted repository link is accepted, empty brings the
    default back), saved with the keyboard's "done" or on leaving. Only `music.db` / `tag.db`,
    never `files.db`. Its switch keeps the old key `database_sync.github_on` (the first start's
    question).
  - **Prywatny serwer → Prywatny serwer** (`private_server_screen.dart`; the same screen from all
    four; long press on the row: the server's explanation):
    - "Adres serwera (połączenie zdalne)" and "Adres serwera (sieć lokalna)" — two addresses of
      MusicDatabase's `music.db` / `tag.db` / `files.db` (the server's music files, ADR 0010),
      validated and saved with "Zapisz adresy" (which also downloads the catalog right away
      while Baza danych uses the server). An address without a scheme is `https://`; an HTTPS
      server showing a certificate the phone doesn't trust yet first gets "Czy to Twój serwer?"
      with the certificate's code to compare with MusicDatabase's ("Tak, to mój serwer" pins it
      — ADR 0015).
    - "Certyfikat serwera" (only once one is pinned) — "Zaufany certyfikat zapamiętany" with
      "Zapomnij" (after a confirmation), for a server that made a new certificate.
    - "Wi-Fi sieci lokalnej" — the saved home Wi-Fi name (× clears it) and "Użyj bieżącego
      połączenia", which asks for location permission (Android's requirement for reading the
      SSID), saves the current Wi-Fi, then scans the phone's /24 subnet for a server answering
      `music.db` (SQLite) on the remote address's scheme (HTTPS when none), port and path, asks
      about its certificate as above, and saves the first hit as the local address
      (`DatabaseSync.discoverLocalServer`).

    On the saved Wi-Fi the local address is used (falling back to the remote one if it doesn't
    answer), elsewhere the remote one. Leaving the screen also saves the typed addresses when
    all are valid ("Zapisano adresy serwera"), else keeps the old ones ("Nie zapisano adresu
    serwera: jest nieprawidłowy").
  - Baza danych's *Ostatnia synchronizacja* (`DatabaseDownloadTiles` in
    `database_download_tiles.dart`; once a row "Pobierz bazę danych" of its own, removed as a
    duplicate — user's decision, 2026-11-20): "Ostatnie pobranie" (with which source was used:
    sieć lokalna / połączenie zdalne / GitHub), the last error if any, "Serwer udostępnia pustą
    bazę" when the server's music.db has no songs and the phone kept its own (or GitHub's) — with
    "Użyj pustej" (after a confirmation) to take it anyway, "Pobierz teraz". GitHub reads
    `version.json`, downloads only changed files, checks size + SHA-256 before swapping. The
    download also runs automatically once a day on start — see
    [`decisions/0002-database-download.md`](decisions/0002-database-download.md),
    [`decisions/0014-github-database-and-request-packages.md`](decisions/0014-github-database-and-request-packages.md)
    and [`decisions/0018-sync-sources.md`](decisions/0018-sync-sources.md).
  - **Telefon**: Baza danych and Biblioteka użytkownika — "Work in progress :)" for now (user's
    decision: nothing to show there yet); Prośby do bazy danych **→ Zgłoszenia poprawek**;
    Raportowanie błędów **→ Problemy** (`problems_screen.dart`).
  - Zgłoszenia poprawek (`outbox_settings_screen.dart`) — **implemented**:
    "Wysyłaj zgłoszenia poprawek automatycznie" (switch, on by default), "Czeka na wysłanie"
    (requests in the outbox; tapped, the reported songs with the phone's replacement —
    `outbox_contents_screen.dart`; a waiting artist rename that doesn't look like a spelling fix
    says so, with "Tak, tylko ten utwór" turning it into the `songs.artist_id` correction of the
    song it was made from, when that artist is the song's own; then the songs played that
    music.db doesn't have, asked to be added — `song_requests.dart`), "Ostatnie wysyłanie" (sent / refused / why not, "kolejna próba
    jutro" after the server refused), "Wyślij teraz" (needs the server, switched on for Prośby),
    "Wyślij paczkę…" (the
    waiting requests as a `.zip` through the share sheet; asks once for "Podpis paczek" when not
    logged in; afterwards they count as sent — closing the sheet without sharing takes it back),
    "Wyeksportuj ponownie ostatnią paczkę" (only after one; rebuilt from `outbox/sent/`), "Podpis
    paczek" (the account's name when logged in, else the typed one, cleaned to MusicDatabase's
    username pattern; empty — unsigned)
    ([ADR 0005](decisions/0005-outbox-for-musicdatabase.md),
    [ADR 0014](decisions/0014-github-database-and-request-packages.md)).
  - Problemy (`problems_screen.dart`): **Zgłoś problem** (`problem_report_screen.dart`: "Co się
    stało?" field, a note on what the report holds, "Wyślij" → a `.txt` through "Udostępnij",
    "Podgląd raportu" — version, build, commit, small/large APK, phone model, Android, the
    description, the error log, the performance recorder's log when it's on) and **Dziennik błędów** (`error_log_screen.dart`: the last 14
    days newest first, "Wyczyść" after asking; subtitle "Wpisów: N" or "Pusty"), and the switch
    **Rejestrator wydajności** (`perf_log.dart`, off by default; on: the count of stalls kept,
    off: what it records — the last 30 min; switching it off deletes its files; the report
    gets its section).

### Słuchanie

- Odtwarzanie **→ Odtwarzanie** (`playback_settings_screen.dart`) — **implemented**, from the top
  (no section header). Muzyka na telefonie and Sposoby odtwarzania YouTube are reached only
  through Źródła — no longer from Ustawienia's list / Odtwarzanie itself (user's decision,
  2026-11-20):
  - Źródła **→ Źródła** (`playback_sources_screen.dart`; the tile shows the active order, "1.
    Telefon, 2. Prywatny serwer, 3. YouTube") — drag to reorder the playback sources (default:
    1. Telefon, 2. Prywatny serwer, 3. YouTube; Prywatny serwer = the song's file in
    MusicDatabase's music library, streamed — [ADR 0010](decisions/0010-server-files.md)), and a
    switch per source (all on by default; a switched-off source is never used, and with YouTube
    off a song no other source has isn't searched there either). When a song is playable from
    several, the first one in this order is used. A note under the list: the cache of played
    songs is in Oszczędzanie danych › Pamięć podręczna. Tapping a source opens its settings:
    - Telefon **→ Muzyka na telefonie** (`local_music_screen.dart`):
      - Folders to scan, each with × to remove; "Dodaj folder" asks for read access to music files
        and opens Android's folder picker (`file_picker`).
      - "Ostatnie skanowanie" and "Skanuj teraz": finds audio files in the folders (recursively),
        adds new ones to the phone's `local.db` — artist/title from tags, else from the
        "Artist - Title" file name — and links each to MusicDatabase (`main_db_id`) or marks it
        `pending`; drops files that are gone and re-checks earlier pending ones (also done by itself
        after each new music.db).
      - "Utwory zapisane na urządzeniu: X" and "Nowe utwory spoza bazy danych: X" — the latter
        **→ list of pending files** (`PendingSongsScreen`).
    - Prywatny serwer **→ Prywatny serwer** (`private_server_screen.dart`, the same screen as
      Synchronizacja's).
    - YouTube **→ Sposoby odtwarzania YouTube** (`youtube_playback_screen.dart`):
      every `YouTubePlaybackMethod` with a switch and a drag handle; the first switched-on one that
      works plays the video (`YouTubePlayback`). Default order and state: "Pamięć podręczna" (on),
      "Korzystaj z NewPipeExtractor" (on; disabled with "Dostępne tylko na Androidzie"
      elsewhere), "Korzystaj z pakietu youtube_explode" (off — YouTube answers 403), "Korzystaj z
      yt-dlp przez serwer" (off, not implemented), "Otwórz w aplikacji YouTube" (on — the last
      resort: opens the video in the YouTube app — inside its YouTube playlist when the song plays
      from an imported one — or the browser without it, and pauses this app's player; the song
      then shows paused in the players and the notification, "Odtwórz" opens it again). Under the
      list, "Zastępstwo za filmy z ograniczeniem wiekowym" (switch, default on): an age-restricted
      video gives way to another upload of the song found on YouTube (status lines say so);
      switched off, such a video opens in the YouTube app and the stand-ins found are forgotten.
  - Ukryte utwory **→ Ukryte utwory** (`hidden_songs_screen.dart`).
  Then section *Przejścia między utworami*:
  "Przenikanie utworów" — slider Wył.–12 s (1 s steps, default off, saved on release): the
  next queue song starts that long before the current one ends, one fading out as the other
  fades in; only when the queue moves on by itself ("Następny" and tapped songs switch at
  once). See [`agent-notes/local-library.md`](agent-notes/local-library.md).
  "Pomijaj wstawki przed i po utworze" (switch, default on): a recording with its music's
  start and end set (⋮ › Ustaw początek i koniec, or MusicDatabase's) plays only that part
  (ADR 0019). Section
  *Głośność*: "Pauzuj po ściszeniu do zera" (switch, default on): the song pauses once the
  phone's music volume reaches zero or is muted; turned up again, it stays paused, and a song
  started at zero volume plays (`SourceSettings.pauseWhenSilent`, `silence_watch.dart`,
  `SilenceWatch.kt`). "Wyrównywanie głośności" (switch, default on; "Ten telefon tego nie obsługuje"
  and disabled without Android's DynamicsProcessing) and "Intensywność" — slider 10–100 %
  (10 % steps, default 50 %, "Łagodnie"–"Mocno", enabled only with the switch on): how strongly
  loud and quiet songs are pulled to one loudness, every source and crossfades included — one
  steady gain for the whole song, a boost only as far as its peak allows, from its loudness
  measured by the phone or ReplayGain tags; a song not measured yet plays unchanged
  (`volume_leveling.dart`, `recordings.dart`, `loudness_measurer.dart`,
  `VolumeLeveling.kt`, `LoudnessMeter.kt`). Then "Mierz głośność na telefonie" (switch, default
  on, enabled only with leveling on; "Gdy nie ma jej w bazie ani w tagach pliku") with a note on
  what it measures, when, and what it costs (`SourceSettings.levelingMeasure`). Then
  Korektor **→ Korektor** (`equalizer_screen.dart`, **implemented**; subtitle "Włączony · <preset>"
  / "Wyłączony"): "Korektor" (switch, default off; "Ten telefon nie ma efektu dźwięku…" and
  disabled without DynamicsProcessing), "Ustawienie" (the preset the sliders are on, or
  "Własne"; tapped **→ a menu**: Zapisz jako… (a name; one of that name is replaced), Usuń
  zapisane › (the user's presets), Wbudowane › (Płaski, Rock, Pop, Jazz, Klasyczna, Taneczna,
  Więcej basu, Więcej sopranów, Wokal, Loudness — ✓ on the current one; picking one switches the
  equaliser on), Zapisane › (the user's)), the sliders "Wzm." (preamp) and 60 Hz … 16K, −12…+12
  dB in 0.5 dB steps (upright, `widgets/equalizer_bands.dart`; the sound follows a drag, saved
  on release; fainter while off but still movable) under a graph of the bands' gains, "Wyzeruj" (= Płaski) and a note
  (`SourceSettings.equalizer*`, `playback.equalizer*`, `data/equalizer.dart`). Section
  *Przeciągnięcie utworu w prawo*: Odtwórz jako następny (default) / Dodaj do kolejki (na sam
  koniec) — what dragging a song row right does (also in Kolejka: play next / move to the end).
- Podobne i Odkrywaj **→ Podobne i Odkrywaj** (`recommendation_settings_screen.dart`, state in
  `RecommendationSettings`, `recommendation_settings.dart` — phone only, not synced; a
  `shared_preferences` key each, so in the backup) — **implemented**; subtitle "Wagi
  podobieństwa • Podobne bez końca • Dla Ciebie". Each slider
  shows its value on the right and "Domyślnie: …" under its name; saved on release. Section
  *Podobne utwory* (a song's "radio" until 2026-12-30, still so in the code; user's choice): "Podobne bez końca" (switch, default off — a radio's queue gets more songs like
  the last ones heard as it nears its end; off, the radio is its list), "Bez dwóch utworów wykonawcy pod rząd" (switch, default on: songs
  sharing an artist are put apart while there's another to put between them), a note (points per
  likeness, at least the threshold to get in), then the weights: Wspólny wykonawca (0–6, default
  3), Gatunki (0–5, default 2; under it what counts: each shared genre, two at most, a related
  one — a word of one name in the other, not "and" or shorter than 3 letters — half), Nastroje (za każdy
  wspólny, do dwóch; 0–5, 2), Wspólne playlisty i Twoje nastroje (0–5, 2), Język (0–5, 1), Kraj
  (0–5, 1), Dekada i bliskie lata (0–5, 1 — the same decade, and again within 3 years), Ten sam
  album (0–5, 1), Cover i oryginał (0–5, 2), Ten sam film, gra lub anime (0–6, 3), Statystyki
  słuchania (0–3, 1 — the tilt), Przypadek (0–6, 2), Próg wejścia na listę (0–10, 2 — the
  points a song needs, without chance and the stats; explained under it), all in 0.5 steps;
  Utworów jednego wykonawcy (1–30, 4), Utworów z jednego albumu (1–30, 4), Długość listy (10–200 utworów in tens, 50); "Przywróć domyślne" (dialog
  "Czy na pewno?": Anuluj / Przywróć — the endless radio goes off and the artists' songs are kept apart again too). Section *Odkrywaj › Dla
  Ciebie* (used by Odkrywaj's "Dla Ciebie" — `docs/ideas/discover-for-you.md`; the half-life,
  the skip penalty and the learning from Odkrywaj also by the radio's stats tilt): a note, the switch "Nastroje
  dopasowane do gustu" (on; off = a mood's songs in random order),
  Najbliższe Twojemu gustowi (60 %), Obok Twojego gustu (25 %), Zupełnie losowe (15 %) — the
  three stay at 100 %, a change shares the rest between the other two in their proportion — a
  note saying so; group *Co jest blisko Twojego gustu* with a note: Wykonawca (0–6, 3), Gatunki
  (0–5, 2), Nastroje (0–5, 2), Język (0–5, 1), Kraj (0–5, 1), Dekada (0–5, 1), Przypadek (0–6,
  2), in 0.5 steps — Odkrywaj's own, apart from the radio's; group *Uczenie z Odkrywaj* with a
  note: Odtworzony drugi raz, polubiony lub zapisany (0–300 % of a play in 25s, 100 %),
  Fragment przerwany od razu (0–100 % of a play, 25 %), „Od razu”, czyli krócej niż (1–30
  sekund, 10); group *Statystyki słuchania*: Kara za pominięcie (0–100 % of a play, 20 %), Polubiony utwór
  (0–500 % of a play in 25s, 200 %), Utwór zapisany na później (0–500 %, 100 %), Ukryty utwór
  odejmuje (0–1000 % in 50s, 500 %), Okres
  półtrwania odtworzeń (7–365 dni, 90), Już słyszane od (1–10 odtworzeń, 2), Kart jednego
  wykonawcy (1–10, 2), Jak „Wszystko”, gdy odtworzeń mniej niż (0–100, 20); "Przywróć
  domyślne" (the same dialog, every slider of the section, the switch back on).
- Historia odtwarzania **→ Historia odtwarzania** (`history_settings_screen.dart`) —
  **implemented**: "Przechowuj historię" (dialog: 7 / 30 / 90 — default / 180 dni, Rok, Bez
  limitu; older plays are deleted on start and with each new play, `PlayHistory.keepDays`;
  never more than 1000 kept), "Wyczyść historię" (confirm dialog, same as in Ostatnie).
  Section *Statystyki słuchania*: "Nie licz pominięć do statystyk" (switch, off by default — user's
  request; `SourceSettings.countSkips`): a play that ends under 30 s or 30 % of the song is dropped from
  `listens` and never sent to the account; earlier plays and other phones' stay.

### Wyszukiwanie i import

- YouTube **→ YouTube** (`youtube_source_screen.dart`, state in `SourceSettings`)
  section *Wyszukiwanie*:
  - "Włącz szukanie w serwisie YouTube" (on by default, like Spotify's playlist search — owner's
    choice) — turns on the "Wyszukaj na YouTubie" button and
    looking up songs on YouTube when tapped (see song search below).
  - "Korzystaj z NewPipeExtractor" (on; Android only), "Korzystaj z pakietu youtube_explode"
    (on), "Korzystaj z yt-dlp przez serwer", "Korzystaj z API" — the search methods, tried top
    to bottom, the next one only when the previous fails (`YouTubeSearch`). Only selectable while search is on. **yt-dlp przez
    serwer is not implemented** (MusicDatabase's server has no search endpoint; that needs an
    ADR) — it's skipped with a note in the error message.
  - "Kod YouTube API" — dialog for the Data API key, used by "Korzystaj z API"; the tile shows
    only its last four characters, empty input clears it. Stored in plain
    `shared_preferences`.
  section *Playlisty* (below the search methods — user's choice: it's about playlists, not
  songs): "Wyszukuj playlisty na YouTube" (on) — the online button also searches YouTube
  playlists; only selectable while search is on, and only acts while "Wyszukuj playlisty"
  (search filters) is on (the subtitle says so otherwise).
- Spotify **→ Spotify** (`spotify_source_screen.dart`) — section *Wyszukiwanie*: "Wyszukuj
  playlisty na Spotify" (on; the search button also searches Spotify playlists, while
  "Wyszukuj playlisty" in the search filters is on), **Spotify API** (implemented: dialog for
  the Client ID and Client Secret of the user's own Spotify app — with them playlists are
  searched through the Web API, without them or when it fails the way the web player does;
  blank clears; stored in plain `shared_preferences`; the tile shows the id's last four
  characters) and a note on both ways. Section *Importowanie playlist*: a note on the embed
  page's 100-track limit (the key doesn't lift it yet). Spotify is not a playback source.

### Wyświetlanie

- Wygląd **→ Wygląd** (`appearance_screen.dart`) — **implemented**, everything applies at once
  and is remembered after restart:
  - Język **→ Język** (`language_screen.dart`) — "Język telefonu" (the default; Polish when the
    phone's language isn't translated) or one language for good, each named in itself; the
    whole app switches at once, the link sheet and notifications too (`localization.md`).
  - Motyw jasny **→ list of light themes** (Dummify and downloaded ones) — used while dark mode is off.
  - Motyw ciemny **→ list of dark themes** (Dummify — the default — and downloaded ones) — used while dark mode
    is on.
  - Pobierz motyw **→ theme browser** (`theme_browser_screen.dart`) — the themes on GitHub with a
    colour preview: download, update (when GitHub has a newer version), remove; after a download
    a note with "Użyj" switches to it.
  - "Przełącz na tryb ciemny" — switch; off = light theme, on = dark theme. Greyed out (showing
    the system's current mode) while the next switch is on.
  - "Systemowe przełączanie trybu ciemnego" — switch; when on, light/dark follows the phone's
    dark-mode setting.
  - Transliteracja **→ Transliteracja** (`transliteration_screen.dart`; subtitle: the Latin names
    choice) — everything about other alphabets on one screen (user's request, 2026-11-25):
  - "Nazwy w alfabecie łacińskim" — three radios (`LatinNames`) for a title, artist or album in
    another alphabet with its Latin form from music.db: "Pokazuj oryginalny alfabet" ("Кино"),
    "Łacinka w nawiasie" ("Кино (Kino)", the default) and "Łacinka zamiast oryginalnego
    alfabetu" ("Kino"; the name itself where music.db has no form) — song rows, the queue,
    menus, the mini/full player, the stats and the notification (`latin_names.dart`,
    `song_names.dart`; hand-off [`musicdatabase-latin-names.md`](handoffs/musicdatabase-latin-names.md)).
    A switch until 2026-11 (`appearance.latin_names`; off is read as the first radio).
  - "Transliteracja tekstów piosenek" — radios Nigdy / Na życzenie (default; a "Transliteruj
    tekst" button in the lyrics card's header, for lyrics with a non-Latin letter) / Zawsze
    (`lyrics_transliteration.dart`; the button stays in "Zawsze", to show the original).
  - "Metoda transliteracji" — two checkboxes, Pobierz z serwera / Przelicz na miejscu, any of
    them or none, both ticked by default (user's choice, 2026-11-25; `transliteration_methods`,
    an old "none" from the radios before is read as none ticked). None ticked: no button in the
    lyrics card. The server's is built (MusicDatabase's hand-off
    `lyrics-latin-for-musicdatabaseapp.md`; ours:
    [`musicdatabase-lyrics-transliteration.md`](handoffs/musicdatabase-lyrics-transliteration.md));
    the phone's isn't — "Work in progress :)"
    ([`ideas/lyrics-transliteration.md`](ideas/lyrics-transliteration.md)).
  - "Alternatywne metody transliteracji" — "Ukraiński" **→ radios** (subtitle: the one picked):
    Narodowa ("Bazowana na ukraińskim systemie narodowym z 2010 roku", the default: the server's
    usual `plain_latin`; "ALA-LC" for a day, user's correction 2026-11-26) / Słowiańska ("Bazowana na alfabetach słowiańskich": the server's
    `latin_alternatives["uk-slavic"]`, "biľšisť, liudy, Ľviv"; songs it didn't send that for keep
    the usual one) — `UkrainianTransliteration`, `appearance.ukrainian_transliteration`
    (user's request, 2026-11-26). It also picks artists' names: music.db's
    `name_transliterations` (MusicDatabase's `name-transliterations-for-musicdatabaseapp.md`)
    has a Ukrainian artist's `uk-national` and `uk-slavic` forms; Słowiańska shows the
    `uk-slavic` one in place of `name_latin` (`SongCatalog.latinAlternatives`, by the name, through
    `latinNamesOf` and the notification), Narodowa keeps `name_latin` / the Latin synonym and
    falls back to `uk-national` when the artist has neither. Titles and albums work the same way
    (`SongCatalog.latinTitleAlternatives`, by the title and the song's language), showing
    `title_latin` for one music.db has no row for
    ([`musicdatabase-title-transliterations.md`](handoffs/musicdatabase-title-transliterations.md)).
  - "Języki wyłączone z transliteracji" **→ a checkbox list** (subtitle: the ticked ones or
    "Żaden") — `nonLatinLanguages` in `latin_names.dart` (music.db's `songs.language` codes
    written in another alphabet, shown by their names and sorted by them) that music.db has songs in, no counts (user's choice); a song with any
    ticked language ("jpn / eng") shows no Latin form (`ThemeController.latinNamesFor`,
    also the notification and the stats via the song's language) and no lyrics button.
  - Panel pod okładką **→ Panel pod okładką** (`cover_panel_screen.dart`, **implemented**;
    subtitle: the parts shown or "Wyłączony"): "Panel po stuknięciu w okładkę" (switch, off by
    default since 2026-12-11; off, the full player's cover doesn't react to a tap), "Co pokazuje panel"
    (checkboxes: Wyświetlacz cyfrowy, Analizator widma, Korektor — all by default; a part added in a later version
    shows even when the ticks were saved before it, `appearance.cover_panel_known_parts`; nothing ticked — a note that the tap will do nothing),
    "Zaczynaj od" (Jak w motywie — default: the panel when the theme says so (`panelFirst`),
    else the last view / Ostatniego widoku / Okładki / Panelu) — `ThemeController
    .coverPanel*`, `appearance.cover_panel*`.
  - Filtry do albumów **→ Filtry do albumów** (`cover_filter_screen.dart`) — **implemented**: a
    preview on the playing song's cover, then Brak / Lain / Monochromatic (radio); with a filter
    on, "Intensywność" (slider 0–100 % in 5 % steps, default 100 %, kept per filter; the preview
    follows the drag, it's saved on release); with Monochromatic two rows of round swatches:
    "Kolor punktów" (Fosfor — default, Zielony, Bursztyn, Cyjan, Biały, Róż) and "Kolor tła"
    ("A" = automatic, the dot colour dimmed — default; Czarny, Ciemna zieleń, Jasna zieleń
    (Game Boy), Papier), each followed by the user's saved colours (long press forgets one) and
    "+" (colour picker: saved colours, saturation/brightness square, hue bar, hex field —
    `widgets/color_picker.dart`). A picked colour that isn't a preset is saved (newest first, at
    most 8, shared by both rows). Applies to every `SongCover` and the player tint (see
    [`agent-notes/covers.md`](agent-notes/covers.md)).
  - "Jednolite tło odtwarzacza" (switch, off by default) — **implemented**: the full player
    on the theme's `background` and the mini player on its `surfaceHigh`, with no colour from
    the cover (`PlayerBackground`, `appearance.player_background`).
  - Picking a downloaded theme (Motyw jasny / ciemny, or "Użyj" after "Pobierz motyw") whose
    `suggestedSettings` differ from the current ones opens **"Ustawienia do motywu <name>"**
    (`widgets/theme_suggestions_dialog.dart`): one ticked checkbox per differing setting
    (Tło odtwarzacza, Filtry do albumów, Panel pod okładką, Panel pod okładką – zaczynaj od),
    each "Teraz: … → …"; "Nie zmieniaj" turns all down, "Zmień zaznaczone" applies the ticked
    ones. Tapping the theme already chosen doesn't ask; "Użyj" after a download or update
    asks even then (an update may bring new suggestions).

  Themes are defined in `lib/src/theme.dart` (see [`agent-notes/theming.md`](agent-notes/theming.md)).
- Okładki albumów **→ Okładki albumów** (`cover_sources_screen.dart`) — **implemented**: the cover
  sources with switches, drag to reorder (Serwer — the cover inside the song's file in the server's music library or its "Pobierz" copy, read from the file's ID3 tag only; Plik na telefonie; iTunes;
  Deezer; Miniatura z YouTube — also searches YouTube for a catalog song no source has a cover
  for); the cover cache is in Oszczędzanie danych › Pamięć podręczna. See
  [`agent-notes/covers.md`](agent-notes/covers.md).

### Dane

- Oszczędzanie danych i tryb offline **→ Oszczędzanie danych i tryb offline**
  (`data_saver_screen.dart`) — **implemented**: "Zapisuj następne utwory z kolejki tylko przez
  Wi-Fi" (off by default; Wi-Fi = the phone has a Wi-Fi IP address), "Pobieraj okładki tylko
  przez Wi-Fi" (off by default; on cellular only cached covers and covers inside phone files show),
  "Pobieraj teksty piosenek" (on by default; off hides the full player's lyrics card and never
  asks the server or LRCLIB for lyrics — `SourceSettings.lyrics`),
  "Miejsce na pobrane utwory" (`download_folder.dart`, `SourceSettings.downloadFolder`; subtitle:
  "W aplikacji — niewidoczne dla innych aplikacji" or the folder, with "Pamięć telefonu" / "Karta
  SD" for the storage) — a sheet: "W aplikacji" (default) or "Wybierz folder…" (the system folder
  picker; when the app can't write there, a dialog about "all files access", then Android's
  permission screen). Changing it moves the songs downloaded so far (progress dialog; one that
  can't be moved keeps playing from where it is),
  "Pobieraj jako MP3" (on by default; `SourceSettings.downloadsAsMp3` — each new "Pobierz" that
  isn't MP3 is re-encoded as MP3 256 kbps with an ID3 tag, songs downloaded before stay as
  they are; see `local-library.md`),
  "Folder na pamięci USB" (`UsbFolderTiles` in `widgets/usb_copy_sheet.dart`): one row per USB
  drive plugged in or set before, with its folder; a tap opens the system's folder picker on the
  drive (only while it's plugged in). While "Kopiuj na USB" works, a row with how far it is →
  its dialog,
  Pamięć podręczna **→ Pamięć podręczna** (`cache_settings_screen.dart`; subtitle: MB used in
  total) — every cache setting, nowhere else ("Pamięć podręczna" is the one name used in the UI):
  - "Zajęte razem: X MB" (with the downloaded songs).
  - *Pobrane* — "Pobrane utwory" ("N utworów, X MB": songs kept with "Pobierz") **→ Pobrane
    utwory** (`downloaded_songs_screen.dart`: song rows by title with their size; tapping plays
    from there on through the list; ⊖ or a drag left "Usuń z pobranych"; a server file music.db
    no longer has a song for is listed by its file name, only to be removed) and "Usuń
    wszystkie pobrane" (confirm: server copies deleted, YouTube audio back in the cache). They're
    outside the YouTube limit and "Wyczyść" / "Wyczyść wszystko" leave them.
  - *Utwory z YouTube* — "Liczba utworów" (dialog, default 25; lowering it deletes the excess
    at once; disabled with a note while YouTube's "Pamięć podręczna" playback method is off),
    "Zajęte miejsce" ("N utworów, X MB") **→ Utwory z YouTube** (`cache_contents_screen.dart`:
    the cached songs, most recently played first, as song rows with their size — a MusicDatabase
    song where the video is known, else the title the phone saw in a playlist, the history or a
    match; tapping plays from there on through the list, all from the phone; ⊖ "Usuń z pamięci
    podręcznej"), "Wyczyść utwory z YouTube" (confirm dialog).
  - *Kolejka* — "Zapisuj z wyprzedzeniem następne utwory z kolejki" — switch (on by default);
    its subtitle says when YouTube's "Pamięć podręczna" method is off (then nothing is cached).
    "Ile następnych utworów" — dialog, 1–10 next songs (default 3): after each queue song
    starts, the next N in play order (shuffled order when shuffle is on, songs added with
    "Dodaj do kolejki" first) are downloaded to the YouTube cache one by one. Only songs that
    would play from YouTube; a song without a known video is searched and matched first (the
    match is remembered, so playing it later doesn't search again). The cache then keeps at
    least N + 2 songs, whatever "Liczba utworów" says (`SourceSettings.cacheKeep`).
  - *Dopasowania z YouTube* — "Zapomnij filmy dopasowane przez telefon" ("N utworów — zostaną
    wyszukane od nowa"; `youtube_matches` + `youtube_track_matches`) and "Zapomnij „nie
    znaleziono na YouTube”" (`youtube_not_found`), each with a confirm dialog ("Zapomnij") and
    disabled at 0; links and N/A from the database stay. Meant for when a better search method
    arrives. A note says the phone also forgets on its own what each new `music.db` settles,
    and that "nie znaleziono" expires after 30 days.
  - *Okładki* — "Rozmiar" (dialog: 25 / 50 / 100 — default / 200 / 500 MB), "Wyczyść okładki"
    (MB used and image count; confirm dialog).
  - *Analizator widma* — "Rozmiar" (dialog: 50 / 100 / 200 — default, user's choice / 500 /
    1000 MB; a lower one trims at once), "Wyczyść słupki analizatora" ("N utworów, X MB"; confirm
    dialog), a note on how they're made (`SourceSettings.spectrumCacheLimitMb`,
    `spectra.cache_limit_mb`).
  - "Wyczyść wszystko" — YouTube songs, covers and the analyser's bars (confirm dialog; the
    downloaded database and phone music stay).
- Kopia zapasowa **→ Kopia zapasowa** (`backup_screen.dart`, `user_backup.dart`; sharing
  checklist 4.1, for people without a MusicDatabase account) — **implemented**:
  "Zrób kopię zapasową…" (a `.zip` of `local.db` without its cache tables, the outbox, picked
  covers, the settings without secrets / this phone's state — `UserBackup.keptKeys` — and the
  links saved for later, through the share sheet; only the newest kept on the phone),
  "Ostatnia kopia" (date), "Przywróć z pliku…" (file picker → "Przywrócić kopię zapasową?" with
  the backup's date → the backup is unpacked to `backup_restore/`, the links go to
  `LaterLinks.kt` at once, and the app closes (`exit(0)`); `main` puts the rest in place on the
  next start before anything opens it; the subtitle then says which backup was restored). A
  backup from a newer `local.db` version is refused. A note lists what's in and what isn't.

### Aplikacja

- Otwieranie linków **→ Otwieranie linków** (`link_settings_screen.dart`) — **implemented**:
  "Linki z YouTube" / "Linki ze Spotify" (dialog: Pytaj za każdym razem — default, Leina Player,
  Aplikacja YouTube/Spotify, Przeglądarka — the link sheet itself remembers nothing; its "Od kogo"
  row names the friend who sent the link, see Ja › Znajomi; Leina Player for a video or track then asks "Jak odtworzyć?" (with the same "Od kogo" row) — Odtwórz teraz, Odtwórz
  jako następny, Dodaj do kolejki — unless remembered (plays now); "Odtwarzaj w tle" (switch,
  on by default): those three don't bring up a running app — the sheet shows "Szukam utworu…" or
  closes at once, and a toast says what was done; a killed app opens as before; the sheet also has "Zapisz na później" → "Od kogo?", see Ja › Na później), what a link does in the app,
  "Pokazuj nazwę z linku" (switch, on by default: the sheet asks YouTube / Spotify for the link's
  name and shows it instead of the address),
  "Domyślne aplikacje": Domyślna aplikacja YouTube / Spotify, Domyślna przeglądarka (dialog:
  Automatycznie — the service's own app / the phone's default browser — or any app on the phone
  that opens such links, listed with icons and shown by its name; they open the "Aplikacja …" /
  "Przeglądarka" choices, the sheet's rows and links the app sends on itself), how to give the links to the app in the phone settings,
  "Otwieraj linki w Leina Player" (the phone's "Otwieraj domyślnie" for the app — Android 12+;
  app info on older ones). The sheet itself is native (`LinkChooserActivity.kt`, see
  [`agent-notes/youtube.md`](agent-notes/youtube.md)).
- Prywatność i połączenia **→ Prywatność i połączenia** (`privacy_screen.dart`) — **implemented**:
  no ads / analytics / crash reports; what stays on the phone; then one section per service the
  app talks to (Serwer MusicDatabase, GitHub, YouTube, Konto Google, Spotify, Okładki: iTunes,
  Deezer, miniatury YouTube, LRCLIB, Przeglądarka i „Udostępnij”) — why, when, what it gets, a
  "Teraz: …" line in every section — "łączy się z serwerem / z internetem (what for)" in the accent
  colour (plus "zalogowano jako …" for the server and Google), or "nie łączy się …" in the theme's
  error red — and rows that open the screen with its switch (Serwer, Konto, Kolejność
  odtwarzania, YouTube, Pamięć podręczna, Spotify, Źródła okładek, Oszczędzanie danych,
  Informacje i pomoc) or "Tylko gdy sam tego użyjesz"; last "Synchronizacja danych".
- Informacje i pomoc **→ Informacje i pomoc** (`about_screen.dart`) — **implemented**: the
  version at the top ("Leina Player — wersja": `version` from `pubspec.yaml`, the build number
  and commit, e.g. "1.0.0 (kompilacja 26, c11e6c4+zmiany)" — see `tool/build_release_apk.sh`); then,
  only in builds with `tool/release.env`, "Aktualizacje" (the newest GitHub release: "Dostępna
  wersja … — stuknij, żeby pobrać" in the accent colour opens the update dialog, otherwise the
  last check; ⟳ "Sprawdź teraz") and "Sprawdzaj aktualizacje automatycznie" (switch, on — once a
  day). A newer release is also offered once at start in "Dostępna nowa wersja …" (notes,
  "Pobierz" → the APK in the browser, "Później") —
  [`agent-notes/releases.md`](agent-notes/releases.md). "Tylko do
  użytku prywatnego" (YouTube terms, never in an app store, may share with friends together with
  the source), licence GPLv3, "Kod źródłowy" (opens the GitHub repo; copy button), "Licencje
  bibliotek" (Flutter's licence page). See [ADR 0004](decisions/0004-license-and-distribution.md).
  "Zgłoś problem" and "Dziennik błędów" moved to Synchronizacja › Raportowanie błędów › Telefon ›
  Problemy (2026-11-20). Also "Linki z YouTube i Spotify": a pointer to Ustawienia › Otwieranie linków, and "Rozmiar
  aplikacji" (the APK holds three CPU builds, ~22 MB each in use; the cache takes the
  most while used) with "Pamięć podręczna — Zajęte X MB" → Pamięć podręczna.

## Explanations on a long press (`feature_info.dart`, texts in `feature_infos.dart`)

A long press on these opens a sheet — what it is, what it's for, how it works, libraries, what it
connects to, buttons (Prywatność i połączenia; Wyloguj z Google; Konto): the bottom bar's Home
and Odkrywaj; a song menu's "Podobne utwory" (`MenuSheetEntry.onLongPress`);
Ustawienia › Konto › the Google account's e-mail; Synchronizacja › Biblioteka użytkownika › "Synchronizuj konto"; Ja › Statystyki słuchania;
Synchronizacja › Prośby do bazy danych and each Prywatny serwer row (and the Telefon row to
Zgłoszenia poprawek); Odtwarzanie › Źródła › YouTube (Sposoby odtwarzania YouTube) › NewPipeExtractor and
youtube_explode; YouTube › NewPipeExtractor, youtube_explode and "Korzystaj z API"; Spotify ›
Spotify API (both APIs marked "W budowie — jeszcze nie sprawdzone w praktyce").

## Copying a name on a long press (`CopyableName` / `copyName` in `common.dart`)

A long press copies the raw name (not its Latin form, version marker or cover credit) and shows
"Skopiowano: …": the full player's title ("Artist - Title") and artist, the same two over the
lyrics' full screen, the big name of a playlist and of a mood, the app bar title of a song list
(album, artist's songs, Przeglądaj category) and of a dynamic playlist, and the header of a ⋮
menu given a `copyText` (song — "Artist - Title" —, playlist, mood, folder, album, a link and
a person in Na później), which also closes the menu so the note isn't under it. List rows keep
their own long press (menu, ticking songs, explanations); "Informacje o utworze" copies each
value its own way ("Skopiowano do schowka.").

## Home (`home_screen.dart`)

- Filters (**implemented**, not remembered): Wszystko, Utwory (the rows of songs: Ostatnio
  odtwarzane, Polubione utwory, Na później, Nowe w bazie, Zapomniane), Playlisty (Twoje playlisty, rows added from
  a playlist), Nastroje (Twoje nastroje, rows added from a mood); the artists', albums' and
  genres' rows show only with Wszystko. ⚙ (tune icon)
  "Dostosuj stronę główną" **→ Dostosuj stronę główną**.
- Rows in the user's order (`HomeLayout` in `data/home_layout.dart`, phone only): pinned ones
  first (a pin before the title), hidden ones left out. Every row scrolls sideways with all its
  cards (no "Pokaż wszystko"). From the phone (**implemented**; left out while empty):
  Ostatnio odtwarzane (the history's last 12 songs), Polubione utwory (the 12 last liked), Twoje playlisty, Twoje nastroje, Na później
  (saved songs); rows added from Biblioteka (a playlist's / mood's first 12 songs). Song cards
  play the row from the tapped song; playlist / mood cards open it. A long press: a song card
  **→ the song's menu**, a playlist / mood card **→ its Biblioteka menu** (below), an artist /
  album card a menu with Dodaj do kolejki / Odtwórz jako następny for all its songs (an album
  card also Udostępnij — `showAlbumShareSheet`). Then the recommendations
  (**implemented**, ids `rec:…`, `HomeRecommendations` in `data/home_recommendations.dart` from
  the listening stats over everything and music.db; each left out while it has nothing):
  Twoi najczęściej słuchani wykonawcy (round covers of their most played song **→ the artist's
  songs**), Albumy, do których wracasz (**→ the album's songs**), Nowe w bazie (music.db's 12
  highest ids — MusicDatabase numbers songs as they're added —, skipping artists kept off the
  showcase), Twoje gatunki (the genres of
  what was heard, most played first; before any plays the day's genres from Wyszukaj; each with the
  genre's collage, as in Wyszukaj **→ the genre's songs**), Zapomniane (songs heard at least twice but not for 60 days — a line under the
  title says so). The old sample
  rows' `sample:…` ids left in a saved layout are passed over.
- "⋯" on every row (**implemented**): Przypnij na górze / Odepnij, Przenieś wyżej, Przenieś
  niżej, Ukryj sekcję (an added one: Usuń sekcję), Dostosuj stronę główną.
- **Dostosuj stronę główną** (`CustomizeHomeScreen`): "Rekomendacje" switch (the rows above),
  "Dodaj sekcję z Biblioteki" (a sheet of playlists and moods), then every row with a checkbox
  (shown), a pin and ≡ to drag it into order.

## Wyszukaj (`search_screen.dart`)

- Filter icon (top right, where the reference app has a camera; also in the search screen's app
  bar) **→ sheet "Szukaj w"** (`search_fields_sheet.dart`) — **implemented**: checkboxes for the
  fields song search looks at — Tytuł (also `songs.other_titles` and the project's name, so
  "tiny desk" finds Tiny Desk recordings — user's choice), Wykonawca (incl. additional artists
  and the artists' other names / `synonyms`), Album, Nastrój (a mood's name lists its songs;
  these four are the default), Gatunek (`songs.genre`), Rok (also the album's year when it
  differs, and decades: "lata 90", "90s", "1990s"), Język, Pochodzenie wykonawcy — plus "Przywróć
  domyślne". At least one stays ticked; the choice is remembered. Below them the switch
  "Wyszukuj playlisty" (on): Biblioteka playlists while typing, and with the button YouTube /
  Spotify playlists as their own settings allow; and "Wyszukuj albumy" (on). A dot on the icon
  means the selection differs from the default (playlists or albums off counts).
- "Czego chcesz posłuchać?" field **→ song search** (`song_search_screen.dart`) —
  **implemented**: searches as you type — once typing pauses (250 ms), from 3 characters on
  ("Wpisz jeszcze N znaki": 1–2 match most of the catalog; Enter, a recent search or a
  Chinese / Japanese / Korean character searches at once), the last results staying on screen
  meanwhile —, over the fields chosen in "Szukaj w", in both the
  downloaded `music.db` and the phone's own `local.db` (`combined_search.dart`): MusicDatabase
  songs plus phone files not in MusicDatabase. Accents and case are ignored, like MusicDatabase's
  search. Shows a hint with a link to Synchronizacja › Baza danych when there's nothing to search.
  - "Ostatnie wyszukiwania" (`search_history.dart`, phone only — Spotify/YouTube-like): with
    the field empty, the last 10 queries, newest first (one per query regardless of case and
    accents). A query is kept once it's used — submitted with the keyboard, a result tapped
    (anything in the results: a touch that doesn't scroll), the online button or "Utwórz kolejkę
    z wyników" — never just typed. Tapping one puts it in the field; ✕ or dragging the row left
    forgets it; "Wyczyść historię wyszukiwania" at the end forgets all.
  - Each result has one icon on the right (`SourceIcons`, in a slot of cover height and half its
    width): where tapping it plays from first — the first switched-on source in "Kolejność
    odtwarzania" that has the song (phone `smartphone`, server `dns`, YouTube `smart_display`;
    full when MusicDatabase stores the `youtube_video_id` or the phone found a video itself). When
    no source has it, a dimmed YouTube icon if searching YouTube may find it, else no icon: marked
    "N/A" (no video on YouTube) or the phone searched in the last 30 days and found nothing
    (`youtube_not_found`; tapping the song searches again, the queue skips it). Next to it (user's
    design): a "*" in the accent colour at the top when the song isn't in MusicDatabase (later it
    will be offered to be sent there for adding), and an `offline_pin` at the bottom when the song
    plays offline — a file on the phone or its YouTube audio in Pamięć podręczna — whatever the
    main icon is. Icons use the theme's secondary text colour.
  - Results are "Dostępne" (a phone file, pending or not, a file on the server, or a stored
    YouTube video),
    "Potencjalnie dostępne" (dimmed YouTube icon, not on the phone) or "Niedostępne"
    (`SongAvailability`). Tapping a result uses the first source in Odtwarzanie › "Źródła"
    that has it: phone → plays the file (**implemented**, `just_audio`, row highlighted with a
    green title + `PlayingBars`, bars that bounce while it plays and stop while paused, like the
    reference app's); server → streams the song's `files.db` file (`GET /library/<id>`, ADR 0010; the database icon is then a server icon); YouTube → streams the video's audio (**implemented on Android**
    through NewPipeExtractor, `youtube_audio.dart` + `NewPipeBridge.kt`; Opus 251, else AAC 140;
    on iOS only from the cache or via youtube_explode).
    With no such source and a dimmed icon it searches YouTube for "main artists + title" (if
    YouTube search is on), picks the best candidate with the lite matcher
    (`youtube_matcher.dart`), remembers it on the phone (`youtube_matches`; the icon turns full,
    tooltip "Na YouTube (znalezione przez telefon)") and plays it, telling which video it is
    ("Z YouTube: …"); nothing convincing → "Nie znaleziono na YouTube pewnego dopasowania".
    YouTube videos play with the methods from "Sposoby odtwarzania" (see the YouTube settings
    above): from the cache, streamed (and downloaded to the cache meanwhile) or in the YouTube
    app ("Otwarto w aplikacji YouTube.").
    Otherwise "Ten utwór jest niedostępny".
  - While YouTube search or Spotify playlist search is on, the list starts with a button —
    "Wyszukaj na YouTubie", "Wyszukaj na YouTubie i Spotify" or "Wyszukaj playlisty na Spotify".
    Nothing online is searched while typing; the results replace the button and are dropped when
    the query changes. All parts are searched at once, each with its own progress bar (estimated:
    they say nothing of their progress, so it fills by the time the part took last in this run
    of the app, else 2–4 s, and never quite full) / error with
    retry: "Playlisty na YouTube: N" and "Playlisty na Spotify: N" (rows of covers scrolled
    sideways — picture, name, owner, track count when known; tapping one opens its **preview**,
    see Playlista) and "YouTube: N" (up to 15 videos: artist and title read from the video's
    title like a playlist import's — `parseYouTubeTrack()`, so "Бумбокс - Твiй на 100%" from
    channel "familyboombox" is Бумбокс's song — and duration; a video music.db has, by its link
    or that artist and title, is that song (`hitForSearchedVideo` in `video_link.dart`); tapping
    or queueing one plays that very video, never the song's file or music.db's link instead —
    `SearchHit.chosenVideoId`).
  - "Utwórz kolejkę z wyników" (`Icons.playlist_play`, left of the filter icon in the search
    screen's app bar, while something is typed) — **implemented**: replaces the queue with every
    found song (the "Utwory: N" list, not the online results) in the list's order and plays the
    first, like tapping a song does for one (only the full albums while "Całe albumy" is ticked).
  - "Całe albumy: N" chip right of "Utwory: N" (**implemented**, only when some found song is a
    full album — music.db's `songs.kind`): ticked, the list shows only full albums. Full albums
    are marked "Cały album" with a disc icon in every song row, and in the mini / full player and
    the queue panel.
  - "Playlisty w Bibliotece: N" (while "Wyszukuj playlisty" is on): Biblioteka playlists whose
    name or owner contain every word, as you type, above the songs; tapping one opens it.
  - "Albumy: N" (while "Wyszukuj albumy" is on; `searchAlbums` in `combined_search.dart`): albums
    (music.db and phone files; music.db's songs grouped by `songs.album_id`, so "Home" of
    Rudimental and of The Ting Tings are two albums, songs without one — phone files,
    YouTube-only rows — joining the one album of their name, else an album of their own:
    `albumsById`, shared with "Przejdź do albumu") whose name or its
    Latin form contains every word, best name match first, then those found by their main
    artists' names ("alice mountain" → Alice & the Mountain's "Nine Lives"; at least half of the
    album's songs have to be theirs, so compilations and guest parts stay out), as a sideways row of covers (album,
    main artist or "Różni wykonawcy", song count) under the playlists; MusicDatabase's
    "Singles" is left out. Tapping one opens its songs (`openAlbumSongs` with the album's id).
  - Every result (YouTube ones too) has a ⋮ **→ sheet**, IDs `Wyszukaj › Utwór › Menu (⋮) ›
    <pozycja>`: a heart at the right of its heading (full when the song is liked, a tap likes it or
    takes the like back — `LikeButton`), then Dodaj do kolejki (**implemented**), Odtwórz jako następny (**implemented**),
    Dodaj do playlisty (**implemented → sheet "Dodaj do playlisty"** below), Dodaj do nastroju
    (**implemented → sheet "Dodaj do nastroju"** below), Zapisz na później / Usuń z „Na później” (**implemented**),
    Polecone przez znajomego › (**implemented**: the choices of "Kto polecił?", see Ticking songs),
    Przejdź do albumu (**implemented**: the album's songs in a song list, a full album of it
    first — `openAlbumSongs`, by the song's `songs.album_id` when it has one, else by name; left
    out for songs with no album; its ⋮: Dodaj do kolejki, Odtwórz jako następny, Udostępnij →
    `showAlbumShareSheet`: Kopiuj link / Więcej — the album's Leina Player link, opened in the
    app by whoever taps it — and Spotify, `playlists.md`), Przejdź do wykonawców ›, Podobne utwory (**implemented**,
    music.db songs: `SongRadioScreen` (`song_radio_screen.dart`) — the song, then up to 50
    songs like it (`radioIds` in `song_radio.dart`, worked out in a background isolate by
    `RadioSources`, `radio_sources.dart`; a progress indicator meanwhile) by shared artist,
    genres (`songs.genre` — hand-off [`musicdatabase-genres.md`](handoffs/musicdatabase-genres.md)),
    moods, language, country, decade and nearby years, the same album, a cover and its original,
    the same film / game / anime (`soundtrack_works`), the Biblioteka playlists and own moods the
    songs (or their artists) share (`playlist_affinity.dart`) and a slight tilt from the
    listening stats (`taste_profile.dart`), weighted as Ustawienia › Podobne i Odkrywaj says; at
    most 4 per artist and 4 per album (both settings), one place per version family, no full albums or hidden
    songs, the same list for the same song and settings; a song list with Odtwórz / Losowo,
    whose queue is marked as the song's radio (`QueueOrigin.radioSeed`) — with "Podobne
    bez końca" on it gets 20 more songs like the last three heard whenever fewer than 5 of its own
    are left (`PlaybackQueue.extendRadio`). Phone-only logic — MusicDatabase has no radio),
    Udostępnij (**→ Udostępnij utwór**, below), Wyświetl informacje o utworze (**implemented**: the
    full player's "Informacje o utworze" card in a sheet — `showSongInfoSheet` in `song_info.dart`); above them, in a smaller
    block, Pobierz utwór (**implemented**, `downloadEntry`: hidden for a phone file; "Czeka na
    pobranie", then "Pobieram… N%" while it downloads, "Usuń z pobranych" once done; a note when it's done or failed — see
    Playlista › Pobierz for what's kept), Kopiuj na USB (**implemented**, `usbCopyEntry`: only while
    a USB drive is plugged in; asks which drive when there are several, and for the folder the
    first time; a dialog with the progress, "Przerwij" and "W tle", then a note), Wyłącznik czasowy (**implemented → sheet**, `sleep_timer_sheet.dart`:
    5–45 min, 1 godz., Koniec utworu, and Wyłącz while on; the entry shows what's left — "Wyłącznik
    czasowy: 12 min". The time fades the music out over 5 s and pauses; Koniec utworu leaves the
    next song waiting in the player, as after a restart, switches Powtarzaj off and shows on its
    button; not kept across restarts), Ukryj utwór /
    Przestań ukrywać (**implemented**, `HiddenSongs` in `data/hidden_songs.dart`, phone only:
    the queue passes over a hidden song when it moves on by itself — a tapped one still plays —
    Odkrywaj and a song's radio leave it out, its rows are dimmed; a note with Cofnij; the list
    in Ustawienia › Odtwarzanie › Ukryte utwory, `hidden_songs_screen.dart`).
    The same ⋮ is used in
    Ostatnie (`Ostatnie › Utwór › Menu (⋮)`). Entries with › unfold their options under them in
    the same sheet (`MenuSheetEntry.submenu`): Dodaj do playlisty › (Polub / Usuń z polubionych,
    Nowa playlista, then every saved playlist — those in a folder unfolding under its row —, ✓ on
    those holding the song, tapped to add or take it out — see the sheet "Dodaj do playlisty") and Przejdź do wykonawców › (each artist of the song — music.db's
    main artists then guests by their ids, else the credit's names — **→ its page**:
    `openArtistSongs` → [Wykonawca](#wykonawca-artist_screendart--implemented)).
  - **The song menu** (`showSongMenu` in `song_tile.dart`): the same entries as this ⋮ — Dodaj do
    kolejki, Odtwórz jako następny, Dodaj do nastroju, Dodaj do playlisty, the dummies, Udostępnij — open
    with a long press on song rows outside a selection area (YouTube results, Kolejka's
    current and previous songs `Kolejka › Utwór › Menu (⋮)` — and "Więcej" for one ticked song to
    come —, outbox contents), the full player's ⋮ (`Odtwarzacz › Menu
    (⋮)`) and a long press on the mini player (`Mini odtwarzacz › Menu utworu`).
  - **Ticking songs** (`SongSelectionArea` in `widgets/song_selection.dart`; song search,
    playlists, moods, Ostatnie, Pamięć podręczna, Pobrane utwory, Utwory spoza bazy danych): a **long press on a
    song row** ticks it and starts ticking — taps then tick / untick instead of playing, the ⋮
    and the swipe go away, and a bar under the list shows "Zaznaczono: N", ✕, "Wszystkie" /
    "Odznacz" (playlists and moods) and Do kolejki, Jako następne, Do playlisty
    (→ "Dodaj do playlisty"), Pobierz (the ticked songs not on the phone yet, as a playlist's
    Pobierz does), Na USB (only while a USB drive is plugged in — see Kopiuj na USB above),
    Więcej — a sheet with the rest, the songs ticked until one is picked (user's choice: the bar
    was too tight): Do nastroju (→ "Nastrój dla wszystkich utworów"), Od znajomego
    (→ "Kto polecił?": Nowa osoba, then every friend, "już oznaczone: N z M", ✓ on those who
    recommended all of them — tapped, it takes the songs out of their recommendations, links
    included —; not in Kolejka's bar); songs go in the
    order they were ticked. Back (and ✕) unticks everything first. In search the ticks stay
    while the query changes. A list may give the bar buttons of its own
    (`SongSelectionArea.actions`, `SongSelectionAction`; Kolejka — see there).
  - Gestures on song rows (search results — YouTube ones too —, playlists, Ostatnie, every
    `SongTile`; `SwipeActions` in `swipe_actions.dart`): dragging a row right queues the song,
    like the reference app — "Odtwórz jako następny" by default, or "Dodaj do kolejki" (Ustawienia
    › Odtwarzanie › "Przeciągnięcie utworu w prawo", `SourceSettings.swipePlaysNext`,
    `queueSwipe`); past a quarter of the row (at most 120 px) the strip under it fills with the
    accent colour and the phone ticks; letting go there does it, the row slides back either
    way. Dragging left (red strip, `removeSwipe`) takes the song out where the list can lose it:
    a saved playlist ("Usunięto z playlisty", like "Usuń z tej playlisty" — no Cofnij), a mood
    the user may edit ("Usunięto z nastroju" with Cofnij), Na później and Polubione utwory;
    Ja › Na później's link rows swipe the same way (`later_links_screen.dart`);
    elsewhere it does nothing (`SongTile.onSwipeRemove`).
  - Adding to the queue (gesture, ⋮ of a song or playlist) says so in a note right above the
    mini player, like the reference app's (`QueueToast` in `queue_toast.dart`, not a
    SnackBar): just "Dodano do kolejki" / "Zagra jako następny" (a playlist: "następna"),
    no title, short like the reference app (user's wish), with **Otwórz**
    (→ Kolejka). It goes after 3 s, or at once when the mini player or the bottom bar is
    touched, or the full player / Kolejka opens — it never stays over the full player.
    A song added outside the queue filter says instead (for 5 s) "Utwór dodany do kolejki jest
    poza filtrem kolejki: wyłączam filtr" (the default: the filter goes off and is cleared)
    or "…: będzie pominięty" (added hidden) — as set in Filtr kolejki; with several songs
    "Utwory dodane… są…" / "Część utworów dodanych…". With nothing playing the first added song
    starts anyway and doesn't count.
  - **Udostępnij utwór** (`showSongShareSheet` in `share_sheet.dart`; also from the playlist
    track ⋮ and the full player): a card with the song's cover, title and artist over three round
    buttons — YouTube (**implemented**: the
    song's video link — music.db's, else one the phone found or the playlist's — to the phone's
    share sheet), Spotify (**implemented**: the track link — MusicDatabase's `spotify_url` when
    it's a track page, else the Spotify playlist's track), Plik (**implemented**: the audio file the
    phone has — its own, a server file downloaded with "Pobierz", or YouTube audio in the cache —
    to the phone's share sheet; not "MP3", since YouTube audio is webm/m4a). Each without a link
    or file is dimmed; tapping it says why. ("Leina Player" was removed — user's decision.)
- Odkryj coś nowego (**implemented**, `discoverGenres`): up to six of music.db's genres
  (`songs.genre`), another draw each day, as `#genre` cards **→ the genre's songs**; left out
  while music.db has no genres. Each with the genre's collage (as Gatunki's tiles below).
- "Przeglądaj" grouped under headings (**implemented**, from music.db and the moods; the
  biggest first, at most 12 per group): Nastroje (**→ Nastrój**), Gatunki, Dekady (years to come
  left out; "Lata 80." only for the 1900s, other decades as "1890–1899"), Języki, Kraje
  wykonawców (the first part of `artists.origin`) — each **→ a song list** (Odtwórz, Losowo,
  song rows); full albums aren't counted or listed in them (nor do their genres alone make Odkryj coś
  nowego's or Home's "Twoje gatunki"). A Gatunki tile shows a collage of four covers picked by the
  listening stats (`GenreCollages`, `GenreCover`; [covers.md](agent-notes/covers.md)), a disc until it's picked.
- Inne kategorie (**implemented**, each **→ a song list**): Ostatnio dodane (music.db's 100
  highest ids), Całe albumy (music.db's full albums — only when it has some), Najczęściej
  słuchane (the listening stats over everything, most played first), Bez nastroju (music.db
  songs in no mood), Bez linku YouTube (music.db knows no video), Tylko na telefonie (phone
  files not in MusicDatabase).

## Biblioteka (`library_screen.dart`)

- Wyszukaj w Bibliotece (**implemented**, 🔍 ↔ ×): a field; playlists, moods and folders (also
  those in folders) and dynamic playlists whose name holds every word typed, then "Utwory w
  Bibliotece: N" — the library's songs (`library_songs.dart`: saved playlists' tracks, Spotify
  albums too, the user's own moods, liked songs, downloads and the phone's files; not global
  moods or "Na później", user's choice), music.db's found as song search finds them (the "Szukaj
  w" fields, set with the same filter button at the field's end; its "Wyszukuj playlisty" switch
  doesn't hide playlists here), the others by title, artist and album; searched like song search,
  once typing pauses, from 3 characters or Enter. Above the songs "Albumy: N" (while "Wyszukuj
  albumy" is on): the albums song search finds that have a song in the library, whole; next to the
  songs' count the chip "Całe albumy: N" when there are any.
- Utwórz (+) **→ sheet "Utwórz"** with prefix `Biblioteka › Utwórz (+)` (see below)
- Categories (rows with counts, each **→ its own list**, `LibraryCategoryScreen` with the sort
  button and "+"): Polubione utwory **→ Polubione utwory** (`SavedSongsScreen.liked`: liked songs
  newest first, "Odtwórz", song rows (dragged left: taken out), ⋮: Dodaj do kolejki /
  Odtwórz jako następny (every song)), Playlisty (not albums), Albumy (Spotify album imports), Nastroje ("Brak
  nastrojów" and how to add one when there are none), Foldery (only folders), Wykonawcy
  (**implemented**, `ArtistsScreen`: every artist in music.db and of the phone's songs not in it,
  with song counts, alphabetically, a field to narrow it — **→ the artist's songs**), Dynamiczne playlisty **→
  Dynamiczne playlisty** (`smart_playlist_screen.dart`, below). A category shows its playlists /
  moods outside folders plus the folders holding any of them (inside, only those). No Na później
  category: songs saved with the song menu's "Zapisz na później" or Odkrywaj's bookmark
  (`SavedSongs`, synced, ADR 0013) show only in Home's "Na później" row, so they aren't mixed
  up with Ja › Na później's links (user's decision).
- Below the categories: everything — folders, playlists and moods outside folders, mixed in the
  sort order — and over it the **filter chips** (**implemented**): Playlisty, Albumy, Nastroje,
  Foldery. Any of them together, none ticked shows everything, remembered on the phone
  (`LibraryFolders.filters`, not synced). Lists the kinds ticked, with the folders holding them
  (inside, only those); with Foldery every folder, whole, and outside folders only the other kinds
  ticked. The search above ignores them.
- **Kolejki** (`saved_queues_screen.dart`, `SavedQueues`, phone only — **implemented**), also from
  Kolejka: "Zapisane" — queues the user saved, the one heard last first — and "Ostatnie", the last
  10 something else replaced. A row: the cover and name of the song it stopped on, "12 z 48 •
  song, 2:14" ("Teraz • …" for the saved one playing, "Wysłuchana" for one played to its end).
  A tap plays it from there (a finished one from the beginning; opened from Kolejka it goes back
  there), and the queue it replaces goes to "Ostatnie". A saved queue works like a bookmark: it
  goes on remembering its place and the songs added or taken out (user's choice). The pin moves
  one of the last to the saved ones. ⋮: Odtwórz od początku, Dodaj do kolejki / Odtwórz jako
  następną, Zmień nazwę / Zapisz na stałe, Zapisz kolejkę jako playlistę, Usuń. Swipes: right
  queues its songs, left deletes it (Cofnij). Biblioteka's category counts the saved ones, and
  its search finds them.
- **Dynamiczne playlisty** (`SmartPlaylists` in `data/smart_playlists.dart`, phone only): a
  saved filter — a song-search field (Tytuł, Wykonawca, Album, Gatunek, Rok, Język, Pochodzenie
  wykonawcy, Nastrój) and a value; its songs are searched in music.db and on the phone each time
  it opens. "Nowa" asks for the field, value and name. A playlist: rule and count, Odtwórz,
  Losowo, song rows; ⋮: Dodaj do kolejki, Odtwórz jako następną, Dodaj do playlisty, Usuń
  dynamiczną playlistę.
- Sort button (shows current order) **→ sheet "Sortuj wg"** — **implemented**
  (`LibraryFolders` in `data/library_folders.dart`, remembered on the phone; also in a folder,
  where it sets that folder's own order — `LibraryFolders.sortOf` — or "Jak w Bibliotece",
  the default, to follow Biblioteka's; not synced):
  - Ostatnie: last opened (playlist, mood or folder; a folder also by its newest item), else
    last changed; never-opened global moods last
  - Ostatnio dodane: when saved on the phone / made (global moods last)
  - Alfabetycznie: name, case and Polish letters aside, numbers by value ("2." before "10.")
  - Twórca: folders first, then the playlist's owner ("Ty" for ones made here; a mood: "Ty" or
    "MusicDatabase"), then name
- **Folders** — **implemented**, synced with the MusicDatabase account like playlists
  ([ADR 0011](decisions/0011-folder-sync.md); phone-only while logged out; Konto shows "Foldery"
  with ⟳ and offers to add phone-only ones); made from
  Utwórz › Folder or "Nowy folder" in "Przenieś do folderu"; row "Folder • N playlist, M
  nastrojów" **→ Folder** (`FolderScreen`: its items in the same order, sort button, ⋮ = the
  folder menu, "Pusty folder…" when empty). A **long press** on a playlist / mood row (here or in
  a folder) **→ its menu** (`showLibraryEntryMenu`: Dodaj do kolejki, Odtwórz jako następną /
  następny — the whole playlist or mood, queued from it — and Przenieś do folderu **→ sheet
  "Przenieś do folderu"** (`folder_sheet.dart`: Nowy folder, Bez folderu,
  every folder by name, the current one ticked)); on a folder row **→ folder menu**
  (`Biblioteka › Folder › Menu (⋮)`: Zmień nazwę, Usuń folder — its items go back to
  Biblioteka). Folders don't nest; an item is in one folder at most.
- **Playing playlist / mood** — **implemented**: the row of the playlist or mood the playing
  song was queued from as a whole (its `QueueOrigin`: tapped there, or the whole playlist added
  to the queue; not a single song added from its ⋮) has a green title with `PlayingBars`, like
  the playing song in a list (also inside folders).
- Widok siatki / Widok listy (right of "Sortuj wg", also in categories and folders) —
  **implemented**: three covers per row with the name under them; remembered on the phone
  (`LibraryFolders.grid`), not synced.
- Covers show what a row is (`CollectionFrame`): a playlist has a stack of edges above its cover,
  an album (Spotify album import) one edge, a mood rounder corners and a crescent in the corner.
- Library items: the user's playlists (`PlaylistLibrary`, newest first; cover — the picked one
  or the collage, see Playlista › Header — name,
  "Playlista • <owner>") **→ Playlista** — the logged-in account's (synced with MusicDatabase,
  incl. ones made there, e.g. folder playlists) and the phone-only ones. No sample items any more; with no playlists the list
  shows "Brak playlist" and how to add one. Albums/artists don't exist yet.
- Moods (`MoodLibrary`, [ADR 0008](decisions/0008-moods.md)): the user's own ("Nastrój • Twój"),
  then the global ones ("Nastrój • globalny"), each by name **→ Nastrój**.

## Nastrój (`mood_screen.dart`) — **implemented**

- 🔍 in the app bar: a field in place of the name; the songs whose title or artist hold every
  word typed (× closes it). With a query typed, **Szukaj w całej bazie** (left of ×) opens song
  search with the same query, as in a playlist.
- App bar with the name and ⋮ **→ sheet**, IDs `Nastrój › Menu (⋮) › <pozycja>`: Dodaj do
  kolejki / Odtwórz jako następny (the whole mood), **Nastrój dla wszystkich utworów**, Dodaj do
  playlisty (every song), Przenieś do folderu (see Biblioteka), and for
  the user's own mood **Wyświetl utwory, których nie ma w bazie danych** (the playlist's screen,
  `MissingTracksScreen.mood`, with "Poproś MusicDatabase o dodanie"), Zmień nazwę
  (dialog) and Usuń nastrój (asks first; deleted on every device of the account, MusicDatabase
  archives it). For every mood, global ones too: **Dodaj okładkę** / **Zmień okładkę** (an
  image from the phone, synced with the account — a global mood's cover is the user's own) and **Usuń okładkę** (back to the collage).
- Header: cover (the picked one, else a collage like a playlist's — `MoodCover`), name, "Twój nastrój" / "Nastrój globalny" • "N utworów".
- **Odtwórz losowo**: the whole mood shuffled into the queue. A note when some of its songs
  aren't in the phone's music.db yet.
- Songs by title (tapping one plays on through the mood); ⋮ **→ sheet**, IDs `Nastrój › Utwór ›
  Menu (⋮) › <pozycja>`: Dodaj do kolejki, Odtwórz jako następny, Dodaj do nastroju, Usuń z tego
  nastroju (own mood, or a global one with the `edit_global_moods` permission), Udostępnij.

## Sheet "Dodaj do playlisty" (`playlist_picker.dart`)

- Header with the song (or "N utworów"); "Polubione utwory" (heart cover, song count; an empty heart, or a
  full accent one when all these songs are liked — tapping likes them, or unlikes them when all are
  liked; `LikedSongs`, synced with the account); "Nowa
  playlista" (name dialog; a new playlist of these songs); then every saved playlist, imported ones too — tapping one puts the songs at its
  end, synced like any change (in an imported one marked as added by hand, so its next import
  keeps them — `playlists.md`). A playlist already holding all these songs has an accent ✓ (else ⊕;
  several songs, some there: "już tu: 3 z 5" — `PlaylistLibrary.playlistsWith`). Tapping is a toggle
  (`togglePlaylist`, user's decision): only the songs it lacks are added, never a second copy, and a
  playlist with ✓ loses them ("Usunięto z playlisty", no Cofnij). Playlists in a Biblioteka folder
  aren't listed on their own: the folder is one row (folder cover, "Folder • 3 playlisty", "· już w 1"
  when some of them have all these songs) where its first playlist would be, tapped to unfold its
  playlists under it (user's request, 2026-11-12). The song menu's "Dodaj do playlisty ›" submenu
  works the same way, a folder unfolding one level deeper.

## Sheet "Dodaj do nastroju" (`mood_sheet.dart`)

- Header with the song; "Szukaj nastroju" (a search field kept on top, narrowing both lists by
  name — words in any order, case and accents ignored; "Żaden nastrój nie pasuje…" when none
  does); "Nowy nastrój" (name dialog, filled in with what was searched; the new mood gets the song); "Twoje
  nastroje" with a checkbox each (ticking adds / removes right away), for any song; "Globalne" the
  same, only for MusicDatabase songs and with the `edit_global_moods` permission. Moods show a crescent moon (`moodIcon`) everywhere.

## Sheet "Nastrój dla wszystkich utworów" (`showMoodPickerForAll` in `mood_sheet.dart`)

From the playlist ⋮, the mood ⋮ and Kolejka (moon icon). The same search and lists as "Dodaj do nastroju",
each mood ticked when all the songs are in it, a dash and "N z M" when some are. Tapping one asks
"Czy na pewno? Dodać N utworów do nastroju „…”?" (the missing ones) — or, when all are in,
"Usunąć N utworów z…" — and changes them at once. "Nowy nastrój" makes one with all of them.
Global moods leave out songs not in MusicDatabase (the sheet says how many).

## Sheet "Filtr kolejki" (`showQueueFilterSheet` in `queue_filter_sheet.dart`)

From the full player (filter icon) and Kolejka ("Filtr: wł./wył."); kept across restarts. A
switch with how many of the songs to come will play ("Zagra 23 z 118 następnych utworów", a
warning in red when none does) and "Wyczyść" (switches off, clears the ticks). Then chips with
how many of the songs to come each has: Polubione, Dostępne offline; Lata (decades, in order),
Gatunek, Język, Nastroje, Od znajomych (the most common first; ten, the rest under "Więcej") — only what those
songs have, except moods, all of which are listed, what's ticked, and what the song playing now
has: that comes first in its section, with an accent border and a small icon (a line above says
what the mark means; Polubione and Dostępne offline get the border only). "Bez roku" / "Bez gatunku" /
"Nieznany język" / "Bez nastroju" are songs without one (also songs not in MusicDatabase).
A chip's first tap means "tylko to" (filled), the second "bez tego" (struck through, red, a "block"
icon), the third takes it off; a line under the switch says so. Od znajomych (Ja › Znajomi's
recommendations; only with such songs to come): "Od kogokolwiek" first — "bez tego" there is
songs nobody sent — then the people.
"Tylko to" chips of one section add up ("rock or pop"), sections narrow each other down ("and the 90s"),
"bez tego" always wins ("rock without grunge");
ticking anything switches the filter on, the ticks stay while it's off; a ticked mood or friend
that's gone doesn't count. "Odfiltrowane podobne do" (only when there are any): what the sheet below or skipping
took out, a chip per song with how many went; a tap puts them back. "Po pominięciu odfiltruj
podobne" (folded; user's request): Wyłączone (default) or 1–5 — after that many songs alike skipped
in a row ("Następny" before 30 s or 30 % of the song; a song heard in between starts the count
again) the songs like them go out of the queue, with a note and "Cofnij"; with 2–5 picked, a slider
for how many similarity points skipped songs need with the last one to count as alike (2–8, default 4;
user's request, `QueueFilter.skipsAlikeFrom`); with 1–5, a slider below
sets how much of the queue may go (the same strength as in the sheet "Odfiltruj podobne do", `SimilarShareSlider`)
and "Jak liczone jest podobieństwo" (**→ the sheet below**). "Utwór dodany spoza filtra" (folded): **Wyłącz filtr** (default — switches off and
clears the ticks) or **Pomiń utwór** (added hidden).
"Dodaj pasujące" (beside "Wyczyść"; only with something ticked) → the sheet below. It adds more of what
the queue already has: values no song to come has stay unlisted for it too (user's decision — ticking one
would hide the whole queue).

## Sheet "Dodaj pasujące do kolejki" (`showMatchingSongsSheet` in `matching_songs_sheet.dart`)

music.db's songs that fit the filter and aren't in the queue (nor another version of one that is;
no full albums or hidden songs): how many there are, a slider for how many to add (5–50, 20 at
first), and their list, the closest to the user's taste first (as Odkrywaj orders a mood —
`RadioSources.moodOrder`; by chance with too few plays). ✕ or a swipe left takes one out and the
next one takes its place; "Pokaż inne" goes on to the next ones. **Jako następne** / **Na koniec**
add them and close the filter too.

## Sheet "Odfiltruj podobne do „…”" (`showFilterSimilarSheet` in `similar_songs_sheet.dart`)

From the playing song's menu (full and mini player) › "Odfiltruj podobne utwory" (not for a song
music.db doesn't have, nor with nothing left to play). A slider 5–50 % (default 15, remembered, also used after
skipping): at most that share of the songs to come, the most alike first; "Zniknie 12 z 80
następnych utworów" and the list of them, then **Odfiltruj**. They're hidden like any song the queue
filter passes over, until taken off in Filtr kolejki or Kolejka's chips or another list is played.
"Jak liczone jest podobieństwo" under the slider (user's request; `SimilarityInfoTile`) opens an explanation
(`FeatureInfos.similarity`): what gives points and the weights as they're set now, with "Zmień wagi"
→ Ustawienia › Podobne i Odkrywaj; back from there the preview is worked out again.

## Sheet "Ułóż podobne obok siebie" (`showSimilarOrderSheet` in `similar_songs_sheet.dart`)

From Kolejka's "Ułóż podobne" (only the songs to come; each run queued from one place by itself,
songs played next and hidden ones stay; "Cofnij" after it) and a playlist's ⋮ or **Sortuj ›
Podobne obok siebie** (phone only like every sort — the playlist itself doesn't change). A slider
of five strengths (bardzo lekko – max), how far the songs usually move, **Ułóż**.

## Playlista (`playlist_screen.dart`) — **implemented** for imported playlists

- **Preview** (`PlaylistScreen.preview`, from a YouTube/Spotify playlist found by search): the
  same screen, fetched from YouTube or Spotify (tracks recognised like on import) but not saved —
  playable, shareable. Instead of the Pobierz icon and the Dodaj/Edytuj/Sortuj chips there's one
  chip **"Zapisz w Bibliotece"** ("Zaktualizuj w Bibliotece" when it was imported before): it
  imports the fetched playlist and the screen becomes the saved one. Its ⋮ has only
  Udostępnij, Dodaj do kolejki / Odtwórz jako następną, Nastrój dla wszystkich utworów, the same save entry and "Wyświetl utwory, których nie ma w bazie danych". A failed
  fetch shows the error and "Spróbuj ponownie".

- Transparent app bar over the header; once the header scrolls away it turns solid and shows
  the playlist name (as in the reference app). Back arrow pops.
- Szukaj w playliście (search icon next to ⋮, **implemented**): the app bar turns into a search
  field and only the tracks whose title, artist or album contain every word of the query are
  listed (normalised like song search; "Brak wyników dla „…”" otherwise). Tapping one plays on
  through the whole playlist from it. Back (arrow or system) closes the search first — it's a
  local history entry of the route — and returns to the playlist where it was.
  With a query typed, **Szukaj w całej bazie** (globe-search icon, left of ×) opens song search
  (`SongSearchScreen(initialQuery:)`) with the same query; Back returns to the playlist's search.
- Header: the cover picked with "Dodaj okładkę", else a 2×2 collage of the covers of the first
  four different albums (the first track's cover with fewer; a Spotify album always just one) —
  `CollectionCover`, also in Biblioteka, search and the menus; name, owner
  avatar + name (the YouTube channel / Spotify user; "YouTube"/"Spotify" when unknown,
  "MusicDatabase" for a folder; made on the phone: the account it syncs with, else "Leina
  Radio"), source icon
  (YouTube / Spotify) + "N utworów • X godz. Y min" (sum of the known lengths — a track's own,
  else music.db's video length, else its library file's; "ponad X godz. Y min" while some are
  unknown).
- Menu (⋮) **→ sheet**, IDs `Playlista › Menu (⋮) › <pozycja>`: **Udostępnij** (implemented, the
  same sheet as the icon below), **Dodaj do kolejki** / **Odtwórz jako następną** (implemented:
  the whole playlist into the queue, remembered as played from it; also in a preview's ⋮),
  **Nastrój dla wszystkich utworów** (also in a preview's ⋮),
  **`Usuń z
  Biblioteki`** (implemented: confirm dialog, deletes the playlist — not the songs), **Zmień
  nazwę** (implemented: synced like any change; importing the playlist again keeps the phone's
  name), **Dodaj do tej playlisty** (every saved playlist) / **Edytuj playlistę** (made on the phone
  only) (implemented — the chips below), **Dodaj okładkę** / **Zmień okładkę** and **Usuń okładkę**
  (implemented, like a mood's), **Wyświetl utwory, których nie ma w bazie danych**
  (implemented **→ Utwory spoza bazy danych**, `missing_tracks_screen.dart`: the playlist's
  tracks not recognised as MusicDatabase songs, "Poza bazą danych: N z M", rows like the
  playlist's — tapping plays on through the playlist from there; a note instead when music.db
  isn't downloaded. Tracks whose song request MusicDatabase's owner rejected (music.db's
  `rejected_song_requests`, decided as the button below does — `_requestOf`) are left out of the
  rows and of N — when they're all that's left, "Pozostałe utwory tej playlisty są w bazie
  danych." — and a small accent line under the summary, "Baza danych odrzuciła X utworów z tej
  playlisty. Kliknij, by wyświetlić" (implemented), unfolds them in place under it, same rows,
  tapping one plays as above; tapped again ("… Kliknij, by ukryć") it folds them back;
  **Poproś MusicDatabase o dodanie** (implemented; shown only while some track not rejected is
  still to be asked for — none of the outbox's request files, waiting, sent or refused, asks for
  it by name or video: `Outbox.allSongsRequested`, checked again when the outbox changes, so
  after the tap and on the screen opened again it's gone) puts every track outside the database into the outbox as a song request, as playing
  it would — not again when already asked for or rejected; all in one `Outbox.requestSongs`,
  which reads the request files once — then sends the outbox at once like
  "Wyślij teraz", a snackbar counting new / already-asked / rejected requests and saying whether
  they were sent), Dodaj do innej playlisty
  (**implemented**: every track → "Dodaj do playlisty"), Przenieś do folderu (**implemented**, see
  Biblioteka).
- Pobierz (ikona, **implemented**, saved playlists): downloads every song not on the phone yet,
  one at a time (`Downloads` in `playback/downloads.dart`, `TrackPlayer.download`) — from the
  first source in the play order that has it: a file of MusicDatabase's library is copied to
  `<support>/downloads/` (`ServerDownloads`; it then plays from there, the server not asked),
  else the YouTube audio is kept in the cache, `pinned` (local.db v18), outside the limit; with
  the server out of reach YouTube is tried. A note "Pobieram N utworów…", then done / how many
  failed. A circle filling up with how much of the playlist is on the phone while it works; filled and green once every song is offline (a phone file
  counts) — tapped then, "Usunąć pobrane?" takes them off; green outline when only some are.
  Each song's row shows a circle where the offline pin goes: grey and empty while it waits, filling
  up while it downloads and is made an MP3 (`Downloads.progressOf`); then the pin ("Dostępne
  offline (pobrane)"). A song that failed shows nothing and can be asked for again. The songs waiting are kept in
  `local.db`'s `download_queue` (v19) and the run goes on after the app was frozen or killed:
  on start and on every return to the app (`Downloads.resume`); a song that failed 3 runs is
  given up. While it runs, `DownloadService.kt` (a `dataSync` foreground service, notification
  "Pobieranie utworów: N z M" with a progress bar) keeps Android from freezing the app, so it
  goes on with the screen off. Not done: songs added to a downloaded playlist later aren't
  downloaded by themselves.
- Udostępnij (ikona, **implemented → Udostępnij sheet**,
  `share_sheet.dart`: a card with the playlist's mosaic, name and "Playlista • <owner>" over three
  round buttons — Kopiuj link, Otwórz w YouTube/Spotify, Więcej (the phone's share sheet). The
  link is the playlist's page where it was imported from: `youtube.com/playlist?list=…` or
  `open.spotify.com/playlist/…`. A playlist with no link — made on the phone, or a MusicDatabase
  folder — has Kopiuj link / Więcej dimmed and **Utwórz na YouTube** in the middle
  (`youtube_export_dialog.dart`: "Utworzyć playlistę na YouTube?" → Google sign-in → an unlisted
  YouTube copy, progress with Przerwij, then what was skipped and "Otwórz w YouTube"); after that
  the sheet shows the copy's link, or **Dokończ na YouTube** when it stopped half-way, e.g. at
  YouTube's daily limit — see [`youtube.md`](agent-notes/youtube.md)), Odtwarzanie losowe
  (**implemented**: queues the playlist shuffled, from a random track), Odtwórz playlistę
  (**implemented**: queues the playlist from its first track, shuffle off),
  chips (**implemented**):
  - **Dodaj** — every saved playlist; **Edytuj** — only on a playlist made on the phone (`source`
    NULL): an imported one's order comes from its source. Dodaj **→ `playlist_add_screen.dart`**: song search (music.db
    and the phone), ⊕ puts a song at the end at once (`PlaylistLibrary.addSongs`), ✓ when it's
    already there (tapped again: a note). Edytuj **→ `playlist_edit_screen.dart`**: the tracks in
    their own order, dragged by the handle, ⊖ takes one out; nothing changes until "Zapisz"
    (`PlaylistLibrary.rearrange`, synced), Back drops the edit without asking (`AppShell` pops tab
    routes past a `PopScope`).
  - **Sortuj** — every saved playlist: Własna kolejność, Ostatnio dodane (made on the phone only:
    its own order backwards — added songs go at the end, so after an Edytuj it's the edited order
    backwards), Tytuł, Wykonawca, Liczba odtworzeń (most played
    first by the listening stats' plays — 30 s heard, from anywhere, not just this playlist —, ties
    in the playlist's own order; counted on opening and when picked, `PlayCounts`), Podobne obok siebie (**→ sheet "Ułóż podobne
    obok siebie"**, also in ⋮; the order is kept in `playlist.sort.similar.<uid>`, tracks added since go at the end), Losowo (drawn
    anew each time it's picked, then kept, also after reopening). The list and what plays follow it; kept on the phone per playlist
    (`shared_preferences` `playlist.sort.<uid>`, Losowo's draw in `playlist.sort.seed.<uid>`), not synced; the chip shows the pick.
- Tracks: the same rows as song search (`SongTile`: cover, title highlighted while playing,
  source icons) but with just the artist under the title, plus a ⋮. Tapping queues the whole
  playlist at that track and plays it like in search (phone file / YouTube in the user's order);
  the full player says "Odtwarzanie z playlisty <name>". A recognised track is its MusicDatabase song (database icon, phone icon if the file is
  on the phone); every YouTube-imported track has its video, so the YouTube icon is full; an
  unrecognised Spotify track has none (empty icon) and is searched on YouTube when played; the
  video found is remembered (full icon from then on). Opening the
  playlist that's playing jumps to the song playing, third row under the app bar (as far as the
  list can scroll; the entry playing, when queued from this playlist, knows its place in it).
  The song last played from a saved playlist has an accent bookmark before its source icon
  ("Ostatnio odtwarzany z tej playlisty"; `PlaylistBookmarks` in `playlist_bookmarks.dart` —
  the row it was queued at, else the same song where it is now; phone only, not synced), and
  with nothing from the playlist playing, opening it jumps to that song the same way.
- Track ⋮ **→ the song's menu** (the same as search's, `showSongMenu`), IDs `Playlista › Utwór ›
  Menu (⋮) › <pozycja>`, with Usuń z tej playlisty (**implemented**, every saved playlist; synced;
  an imported one's next import leaves the track out) after the queue entries.

## Utwórz sheet (`create_sheet.dart`)

Opened from Biblioteka's "+" (prefix `Biblioteka › Utwórz (+)`), also on a category's screen:

- Playlista (submenu, unfolds in place like Nastrój — `playlistCreateEntries` in
  `playlist_import.dart`):
  - Utwórz nową playlistę (**implemented**): name dialog, then an empty Biblioteka playlist to
    fill with "Dodaj do playlisty".
  - Importuj playlistę **→ dialog** for a YouTube playlist link (or bare id) or a Spotify one
    (`open.spotify.com/playlist/…`, `spotify:playlist:…`, `spotify.link/…`; anything else is
    refused in the dialog), then "Importuję playlistę…" with a bar and what it's doing (`ImportProgress`) and a snackbar
    "Zaimportowano/Zaktualizowano „<name>”: N utw., w bazie danych M." The playlist appears in
    Biblioteka. Importing the same playlist again replaces its tracks; YouTube tracks whose
    video YouTube removed stay (dimmed YouTube icon, searched again when played), and the
    snackbar adds "YouTube usunął N utw. — zostały na liście i zostaną wyszukane od nowa." Spotify: at most 100
    tracks; the snackbar then adds "Spotify pokazuje bez logowania tylko pierwsze 100 z N."
  - Dodaj z pliku (**implemented**) → the song list import below.
- Nastrój (submenu, unfolds in place):
  - Nowy nastrój (**implemented**): name dialog, then a new mood — the logged-in user's, or one
    only on this phone while logged out ([ADR 0008](decisions/0008-moods.md)).
  - Dodaj z pliku (**implemented**) → the song list import below.
- Folder (**implemented**): name dialog, then an empty Biblioteka folder.

### Dodaj z pliku (`song_list_import_screen.dart`)

The system file picker (`.txt`, `.csv`, `.tsv`, `.xlsx`, `.docx`; `.doc` / `.xls` refused with
"zapisz jako…"), then a screen "Playlista z pliku" / "Nastrój z pliku" with the file's name:

1. "Czy dobrze odczytałem wykonawców i tytuły?" — "Odczytano N z M pozycji" and the first three
   songs as Wykonawca / Tytuł (Album for a line marked "[album]"); Tak, dalej · Zamień
   wykonawcę z tytułem (when that reading exists) · Inny sposób odczytu (unfolds the other
   readings, each with its first three songs; a tap picks one).
2. The list: the name field, "W bazie · Spoza bazy · Albumy spoza bazy · Nieodczytane", every
   entry with its status (W bazie danych / Spoza bazy danych / Album · N utworów w bazie /
   Album spoza bazy danych / Nie odczytano); a tap opens "Popraw pozycję" (Wykonawca, Tytuł,
   Cały album), ✕ or a left swipe removes it. A mood leaves out songs outside the database
   with no artist, and says why. Utwórz playlistę / Utwórz nastrój.
3. Albums music.db has nothing of: dialog "Album spoza bazy danych" — Anuluj · Tylko poproś
   (an `album_requests` row for MusicDatabase) · Wyszukaj i dodaj (also looks the album up on
   Spotify with the user's key, else YouTube, and puts its tracks in its place). Snackbar
   "Utworzono playlistę „…” (N utworów)", plus the albums asked for / not found online.

## Wykonawca (`artist_screen.dart`) — **implemented**

The artist page (`docs/ideas/artist-page.md`), kept by music.db's `artists.id` (`ArtistRef`,
`artist_page.dart`); an artist music.db doesn't have goes by its name. Reached from a song's menu
(Przejdź do wykonawców ›), Odkrywaj's Artysta, Biblioteka's and Home's artists, the listening
stats' Wykonawcy, the players' artist line and Informacje o utworze (an artist section's heading
›, or the artist field of a song music.db doesn't have).
- App bar: the artist's shown name (Latin form as set; a long press copies the raw name), ⋮ —
  `<name> › Menu (⋮)`: Dodaj do kolejki / Odtwórz jako następny (all its songs), "Zmień kanał
  YouTube" (with YouTube search on: the channel search again, to pick from; the remembered channel
  or "Bez kanału" under it), "Zapomnij kanał YouTube" (once one is remembered).
- "Wykonawca • N utw.", Odtwórz / Losowo (its own songs), "Podobne do wykonawcy" (with music.db songs:
  **→** a song list of `RadioSources.artistRadio`, `ArtistRadioScreen`).
- "Najczęściej słuchane przez Ciebie" — up to 5 of its songs most played in the listening stats.
- Albumy / EP-ki / Single / Kompilacje / Ścieżki dźwiękowe — music.db's albums of its songs
  (`songs.album_id`, `albums.type`), newest first, sideways; a tap **→ the album's songs**.
- "Wszystkie utwory" (music.db's songs it is a main artist of, and the phone's files music.db
  lacks that credit it), "Występuje też w" (music.db's songs it's a guest on,
  `additional_song_artists` role `feat`) — `SongTile`s with selection and swipes.
- "Szukaj na YouTube" (with YouTube search on) / "Szukaj na Spotify" (with a Spotify API key) —
  online only on these buttons (`artist_online.dart`): "Z kanału <channel>" (its releases and
  playlists as rows opening a preview, then its videos that are the artist's songs music.db
  lacks), or the question "Czy „<channel>” to kanał wykonawcy <artist>?" (Tak / Nie / Wybierz
  inny), or "Nie znaleziono kanału…" with "Wybierz kanał"; "Z wyszukiwania" (YouTube Music's
  songs); "Ze Spotify" (its albums, then its top tracks music.db lacks). Rows not in music.db show
  "*".
- "O wykonawcy": Pochodzenie, Zapis łacińskimi literami, Inne nazwy (a long press copies).

## Deliberately left out

- Spotify-branded entries ("Spotify Singles", "Netflix" category, "Pokaż kod Spotify").
- Removed (user's decision, 2026-10-16): Utwórz › Współtworzone playlisty and Blend (they need
  friends' accounts on MusicDatabase — back to it with those), Pokaż kod playlisty (the link is
  in Udostępnij), Udostępnij › Leina Player, Home's Podcasty filter and sample rows, Wyszukaj's
  Spotify categories.
- Removed at the user's request: settings entries "Reklama", "Kontrola rodzicielska",
  "Prywatność i funkcje społecznościowe", "Wyświetlane treści", "Aplikacje i urządzenia", the
  "Darmowe konto" header with its Premium button, the camera icon on Wyszukaj and the whole
  Premium tab. Never built: ads and the reaction (emoji) button on tracks.
- Ustawienia: Spotify's quick tiles (Tryb
  oszczędzania danych, Sesja prywatna), Powiadomienia, Jakość zawartości multimedialnej and the
  "Wyloguj" button at the bottom were removed (user's decision; logging out is in Konto).
