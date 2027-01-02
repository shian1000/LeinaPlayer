# Muzyka w pobliżu (recognising music around the phone)

Ja › Muzyka w pobliżu samples the microphone every 1–15 minutes and saves each song Shazam
recognises into a playlist. User's choice (2026-12-02): SongRec's way into Shazam only — no
ShazamKit (needs a paid Apple developer token), ACRCloud / AudD or a fingerprint index on the
server; Android only.

## How the pieces split

- `NearbyMusic.kt` — `NearbyMusicService`, a `microphone` foreground service with a "Zatrzymaj"
  action. Its thread records 12 s at 16 kHz mono (`AudioSource.VOICE_RECOGNITION`: Android's CDD
  keeps automatic gain and noise suppression off for it, which would bend the spectrum), makes the
  signature and hands only the signature to Dart; the samples never leave the process. Signatures
  Dart didn't answer wait in `NearbyMusicBridge.pending` (last 20), taken at Dart's `load()`.
- `ShazamSignature.kt` — a port of SongRec's `fingerprinting/algorithm.rs` and
  `signature_format.rs` (github.com/marin-m/SongRec, `songrec/src/core/fingerprinting/`, GPLv3).
  Shazam only matches what its own algorithm makes, so every constant there is SongRec's; change
  nothing without re-checking against Shazam (below). Pure Kotlin on purpose.
- `song_recognition.dart` — the HTTP request (SongRec's `communication.rs`: `amp.shazam.com/
  discovery/v5/…/tag/<UUID>/<uuid>`, a Dalvik user agent, the signature as a
  `data:audio/vnd.shazam.sig;base64,` URI), reading the answer, and finding the music.db song by
  name (`songOfListedNames`, i.e. `findByName`, which reads "A feat. B" / "A & B"). In Dart so it
  logs through the error log and is unit-tested. Unofficial: no key; HTTP 429 means asked too often.
- `playback/nearby_music.dart` — on/off, the interval, where songs go (a new playlist made with
  the first song of each switch-on, or a picked one; a deleted pick falls back to a new one). New
  playlists go into Biblioteka's folder "Muzyka w pobliżu", found by name in the app's language
  and made when missing (`LibraryFolders.moveToNamed`); a picked playlist stays where it is, and
  ones made before the folder existed aren't moved (user's decision, 2027-01-02). The
  same song twice in a row or already in the playlist isn't added again. After an HTTP 429 (seen
  for most samples of an evening at the default 3 min) the sample waits, in memory only, and
  Shazam is left alone for 5 min, doubled up to 30 while it keeps refusing; then the waiting ones
  are asked about 20 s apart, oldest first, also after switching off (PRIVACY.md and
  Prywatność i połączenia say so). A new start drops them.

Not resumed after the app was killed: Android 14+ starts a microphone service only while the app
is on screen, and a microphone switching itself back on would surprise (decided here, not asked).

## Checking the signature without a phone

The port was verified this way (2026-12-02: "Evig Pint", and "Nostalgia" with pink noise mixed
in, both recognised). Compile `ShazamSignature.kt` with a small `main` that reads raw 16 kHz
s16le, using the Kotlin compiler jars Gradle already cached:

```bash
G=~/.gradle/caches/modules-2/files-2.1; J=/snap/android-studio/current/jbr/bin
CP=$(ls $G/org.jetbrains.kotlin/{kotlin-compiler-embeddable,kotlin-script-runtime,kotlin-reflect,kotlin-daemon-embeddable}/2.2.21/*/*.jar \
  $G/org.jetbrains.kotlin/kotlin-stdlib/2.2.21/*/kotlin-stdlib-2.2.21.jar $G/org.jetbrains.intellij.deps/trove4j/*/*/trove4j*.jar \
  $G/org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.8.0/*/*.jar $G/org.jetbrains/annotations/13.0/*/*.jar | grep -v sources | tr '\n' :)
$J/java -Xmx700m -cp "$CP" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib \
  -cp $G/org.jetbrains.kotlin/kotlin-stdlib/2.2.21/*/kotlin-stdlib-2.2.21.jar -d out ShazamSignature.kt Main.kt
ffmpeg -i song.mp3 -ac 1 -ar 16000 -f s16le song.raw
```

Then POST the base64 signature as `song_recognition.dart` does (any HTTP client) and look for
`matches` and `track.title` / `track.subtitle` in the answer. On the phone: play a song from the
app itself and switch the mode on — the microphone hears the speaker; the first sample comes
~15 s after switching on.
