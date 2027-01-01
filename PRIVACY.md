# Privacy — Leina Player

As of 21 October 2026. The same, shorter, is in the app: **Ustawienia › Prywatność i
połączenia** — there each entry shows whether the app connects to it right now, with a way to
the switch that turns it off. (The app's interface is in Polish; screen names below are quoted
as they appear in it.)

## In short

- **No ads, no analytics, no crash reporting.** The app contains no library that sends data on
  its own (such as Firebase or Crashlytics).
- **Your data stays on the phone**: your library (playlists, moods, folders, liked songs, songs
  saved for later), listening stats, history and settings — unless you log in to a MusicDatabase
  server yourself.
- **The app only connects when a feature needs it** — one you use or one you have switched on.
  Almost every automatic connection can be switched off.
- **Every service the app connects to sees the phone's IP address** — as with any connection on
  the internet. It gets nothing that identifies you unless stated otherwise below.

## What the app connects to, and why

| Who | What for | When | What it gets | How to turn it off |
|---|---|---|---|---|
| **MusicDatabase server** (if you set one) | the song catalog, music files from the server's library (and the covers inside them, read from the start of the file), song lyrics (with their Latin-letter versions), correction reports, account sync | once a day and on changes; lyrics while the full player is open | correction reports (also how far you shifted a song's synced lyrics for a recording the server knows, with the lyrics' LRCLIB record when the phone found them there, where a recording's music starts and ends when you set it, and the songs you list inside a recording); for lyrics, the song's id; at login, the phone's model; **only when logged in**: playlists, moods, folders, covers, liked songs, songs and links saved for later (with the name of whoever sent the link) and every play (what, when, for how long, from where) | don't set a server, switch it off per function, or don't log in (Ustawienia › Synchronizacja, › Konto) |
| **GitHub** | the public copy of the song catalog (after the server, unless you move it first); checking for a new version of the app; downloadable themes | once a day when the app opens; themes only in Wygląd › "Pobierz motyw", and once for a theme picked before themes became downloads | nothing beyond the request itself | Ustawienia › Synchronizacja › Baza danych › GitHub; Informacje i pomoc › "Sprawdzaj aktualizacje automatycznie" |
| **YouTube (Google)** | searching videos, matching songs to videos, importing playlists, looking up albums named in a song list added from a file, looking for an artist's channel and songs on the artist's page and reading that channel's videos, releases and playlists, and playback, and the name of a YouTube link you open with the app | when you search, import, add a song list with albums you agree to look up, tap "Szukaj na YouTube" on an artist's page, or play a song from YouTube, or open a YouTube link with the app | video, channel and playlist ids, the text you search for (title, artist, or the artist's name) — no account, no login | playback sources (Ustawienia › Odtwarzanie), search (Ustawienia › YouTube), searching another upload for an age-restricted video (Ustawienia › Odtwarzanie › Źródła › YouTube); names of links (Ustawienia › Otwieranie linków) |
| **YouTube Data API (Google)** | official search | only if you enter your own API key | the text you search for and your key | don't enter a key |
| **Google account** | "Utwórz na YouTube" — a playlist on your YouTube account | only when you use it | the playlist's name and its videos; Google knows which account signed in. The app keeps only the e-mail address | Ustawienia › Konto › "Wyloguj" |
| **Spotify** | importing playlists, albums and tracks from links; searching Spotify playlists; with your own API key, looking up albums named in a song list added from a file and an artist's top tracks and albums on the artist's page; the name of a Spotify link you open with the app | when you open a Spotify link, search for playlists, agree to look up a list's albums or tap "Szukaj na Spotify" on an artist's page | the playlist / album / track id or the text you search for (for an album: its artist and name; for an artist: its name; and your API key, if you enter one) | Ustawienia › Spotify; names of links (Ustawienia › Otwieranie linków) |
| **iTunes (Apple), Deezer, YouTube thumbnails** | album covers | for songs without a cover in the file (the result is cached) | artist and album (or title), or a video id; for a catalog song with no cover anywhere and no link, a YouTube search by artist and title | Ustawienia › Okładki albumów (each source separately); Oszczędzanie danych › Wi-Fi only |
| **LRCLIB** (a community project) | song lyrics the MusicDatabase server doesn't have (or with no server answering) | while the full player is open | title, artist, album and length of the song | Oszczędzanie danych › "Pobieraj teksty piosenek" |
| **Shazam (Apple)** | recognising the song playing around the phone (Ja › "Muzyka w pobliżu") | only while you have that mode on: every few minutes (1–15, your choice); when Shazam asks for a break, the fingerprints that wait it out go later, also after you switch it off | a fingerprint of 12 seconds heard by the microphone — a list of frequency peaks, from which the sound can't be rebuilt; the recording itself never leaves the phone. No account, no location | switch "Muzyka w pobliżu" off (also the notification's "Zatrzymaj"); it's off unless you turn it on, and after the app is closed, which also deletes the waiting fingerprints |
| **Browser and "Udostępnij" (share)** | links (MusicBrainz, Apple Music, Deezer, Spotify, GitHub), the correction-report package, a problem report ("Zgłoś problem": app version, phone model, Android version, your description, the error log and, if switched on, the performance recorder's log), shared links and summaries | only when you tap them | whatever you choose | — |

## Who sees your data

- **The owner of the MusicDatabase server** you connect to: your correction reports and, if you
  log in, your library and listening history. If you don't set a server, nobody.
- **Whoever you send a correction-report package to** ("Wyślij paczkę…"): the reports, signed
  with the name you typed.
- **Wherever you put a backup** (Ustawienia › Kopia zapasowa — a `.zip` you share yourself:
  Google Drive, e-mail, a computer): your playlists, moods, listening stats and history, liked
  and saved songs, links saved for later and songs friends recommended, with their senders'
  names, and settings. Never the
  login, Google account or API keys.
- **Nobody else.** The names of people who sent you links stay on the phone (and, for links saved
  for later when logged in, on the server) — those people receive nothing.

## Where the data is and how to delete it

- On the phone, in the app's data: Android Settings › Apps › Leina Player › Storage › "Clear
  data" deletes everything (as does uninstalling). The cache alone (songs, covers) is cleared in
  the app: Oszczędzanie danych › Pamięć podręczna.
- Songs downloaded with "Pobierz" into a folder you picked (Oszczędzanie danych › Miejsce na
  pobrane utwory) are ordinary files there: other apps on the phone can see them, and they stay
  after the app is uninstalled. Writing there needs Android's "all files access", asked for only
  when you pick such a folder.
- The error log ("Dziennik błędów") — what went wrong in the app over the last 14 days, for
  problem reports — is kept only on the phone, with tokens, passwords, server addresses (IP
  addresses, Tailscale and home-network names), your account name and YouTube's stream
  addresses cut out, and phone files named without their folders; it still names songs you
  played or searched for when something went wrong with them. It leaves the
  phone only in a report you send yourself. Ustawienia › Synchronizacja › Raportowanie błędów ›
  Telefon › Dziennik błędów shows and clears it.
- The performance recorder ("Rejestrator wydajności", off unless you switch it on in the same
  place, under Problemy) keeps the last 30 minutes of how long frames and the app's heavy steps
  took, with the name of the screen open, whether music played and the app's memory use, and
  each stall of a second or more for 7 days. It names no songs. It is kept only on the phone,
  goes into a problem report you send yourself, and is deleted when you switch it off.
- On a MusicDatabase server: with its owner — deleting an account's data is arranged with them.

## Keys and passwords

- The MusicDatabase account password is not stored on the phone — the server returns a token
  instead. Logging in also sends the phone's model (e.g. "Google Pixel 7a"), which the server
  keeps with the token so its owner can tell devices apart when revoking one. With a server serving HTTPS (MusicDatabase's own certificate, confirmed once by its
  code), the password, the token and the account's data travel encrypted on any network.
- YouTube and Spotify API keys, if you enter them, stay on the phone only.
- Google sign-in is handled by Google Play services; the app never sees the password or token.

Questions and changes: open an issue in this app's GitHub repository.
