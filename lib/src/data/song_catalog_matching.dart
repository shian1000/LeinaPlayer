part of 'song_catalog.dart';

/// Which music.db song names read from elsewhere are — a playlist's track, a file's tags, a
/// video's title. The entries are [findExact], [findByName] and [findByVideoTitle]; each step
/// they try is a `_by…` method giving a song or `null`, and the order of the steps, from the
/// surest to the loosest, is the order of the `??` in [_findByName], [_pastExactNames] and
/// [_byOtherReadings]. A new reading is a new step there.
mixin _SongMatching on ChangeNotifier {
  List<CatalogSong> get _songs;

  /// The files of files.db that are a song's, by their length in seconds.
  Map<int, List<_LibraryFile>> get _libraryFiles;
  BadVideos get badVideos;
  Map<String, int> get _additionalVideos;
  Duration? videoDuration(String? videoId);
  CatalogSong? byId(int id);
  CatalogSong? current(int id);
  List<Project> get _projects;
  SoundtrackWorks get _soundtrackWorks;
  String? get _musicDbPath;
  String get _filesDbPath;
  DatabaseSync get _sync;
  String get nameMatchesBuild;
  bool get _disposed;

  Map<String, List<CatalogSong>>? _byTitle;
  Map<String, List<CatalogSong>>? _byMarkedTitle;
  Map<String, List<CatalogSong>>? _byEveryTitle;
  Map<String, List<CatalogSong>>? _byEveryMarkedTitle;
  Map<String, String?>? _artistByName;
  Map<String, List<CatalogSong>>? _titleCoreIndex;
  Map<String, List<CatalogSong>>? _looseTitleCoreIndex;
  Map<String, List<CatalogSong>>? _spacelessTitleCoreIndex;
  Map<String, List<CatalogSong>>? _titleHalfIndex;
  Map<String, List<CatalogSong>>? _songsByArtist;

  @visibleForTesting
  bool get videoReaderStarted => _videoReader != null;

  /// Whether a name was looked up on the main isolate, building the slow indexes there.
  @visibleForTesting
  bool get nameIndexesBuilt => _artistByName != null || _titleCoreIndex != null;

  /// music.db was read again: the indexes are built from it when next needed.
  void _dropIndexes() {
    _byTitle = null;
    _byMarkedTitle = null;
    _byEveryTitle = null;
    _byEveryMarkedTitle = null;
    _artistByName = null;
    _titleCoreIndex = null;
    _looseTitleCoreIndex = null;
    _spacelessTitleCoreIndex = null;
    _titleHalfIndex = null;
    _songsByArtist = null;
  }

  /// The song with exactly this title and artist (both compared after normalization, so case,
  /// accents and punctuation don't matter), or `null`. The artist may be any of the song's
  /// artists, the whole "A, B feat. C" label, or one of the artists' other names, "&" and "+"
  /// read as "and" too ("Florence and the Machine" is "Florence + the Machine"). Names read
  /// from elsewhere go through [findByName], which tries this first. A title with a cover credit
  /// ("Creep (Radiohead cover)") is also a song music.db marks as a cover, titled without it —
  /// only such a song: "Radiohead - Creep (cover)" uploaded by a fan isn't Radiohead's row.
  /// Versions are kept apart as [_titled] says: "Boję się (Live)" is only a live "Boję się".
  /// Only songs of [project] count (`null`: of no project) — [findByName] reads it from the names.
  /// Only the song's own title counts here (a file's tags are exact); [findByName] also tries
  /// the Latin form and other titles, after every reading of the main one.
  CatalogSong? findExact({
    required String title,
    required String artist,
    String? project,
  }) => _exact(title, artist, project);

  CatalogSong? _exact(
    String title,
    String artist,
    String? project, {
    bool everyTitle = false,
  }) {
    if (normalizeForSearch(artist).isEmpty) return null;
    final byArtist = _creditsArtist(artist);
    if (_titled(
          title,
          project,
          everyTitle: everyTitle,
        ).where(byArtist).firstOrNull
        case final exact?) {
      return exact;
    }
    final credit = readCoverCredit(title);
    if (credit == null) return null;
    final performer = credit.performer == null
        ? null
        : normalizeForSearch(credit.performer!);
    final covers = _titled(credit.title, project, everyTitle: everyTitle);
    bool markedCover(CatalogSong s) =>
        s.coverOf != null &&
        (byArtist(s) || s._normalizedArtists.contains(performer));
    if (covers.where(markedCover).firstOrNull case final cover?) {
      return cover;
    }
    // "Dragostea Din Tei (Numa Numa) (Medieval Cover)" by Middle Ages (playlist "Ну пиздець!",
    // 2026-12-18): the song's other name in a bracket — the performer's cover of the title
    // without it, only a row marked as a cover.
    if (_trailingAltTitle.firstMatch(credit.title) case final alt?
        when alt.start > 0 &&
            versionKindOf(alt[1]!) == null &&
            !namesRelease(alt[1]!)) {
      final bare = credit.title.substring(0, alt.start).trim();
      if (_titled(
            bare,
            project,
            everyTitle: everyTitle,
          ).where(markedCover).firstOrNull
          case final cover?) {
        return cover;
      }
    }
    // "The Edge of Glory (Lady Gaga cover)" by Walk off the Earth: their song of that title not
    // marked as a cover yet — only when the credit names an artist music.db knows, and not the
    // song's own ("Radiohead - Creep (cover)" or "(jazz cover)" by a fan never is Radiohead's
    // row).
    final covered = _coveredName.allMatches(title).lastOrNull?.group(1);
    if (credit.performer != null || covered == null) return null;
    final original = artistNamed(covered);
    if (original == null) return null;
    final keys = {normalizeForSearch(original), normalizeForSearch(covered)};
    return covers
        .where(
          (s) =>
              s.coverOf == null &&
              byArtist(s) &&
              !s._normalizedArtists.any(keys.contains),
        )
        .firstOrNull;
  }

  static final _trailingAltTitle = RegExp(r'\s*[(\[]([^()\[\]]*\S)[)\]]\s*$');

  // "(Lady Gaga Cover)": the artist a cover credit names.
  static final _coveredName = RegExp(
    r'[(\[]\s*([^()\[\]]*\S)\s+cover\s*[)\]]',
    caseSensitive: false,
  );

  /// Whether a song credits [artist] by any name its artists go by, "&" read as "and" too, and
  /// a leading "The" either side not counting ("Velvet Underground" is "The Velvet
  /// Underground" — MusicDatabase's `name_key()`), and a soundtrack's suffix not counting either
  /// ("Golden Sun Soundtrack" is "Golden Sun OST" — [soundtrackArtistKey]).
  bool Function(CatalogSong song) _creditsArtist(String artist) {
    final normalized = normalizeForSearch(artist);
    final withAnd = normalizeWithAnd(artist);
    final bare = _withoutThe(normalized);
    final soundtrack = soundtrackArtistKey(artist);
    final spaceless = spacelessNameKey(normalized);
    return (s) =>
        s._normalizedArtists.contains(normalized) ||
        s._normalizedArtists.contains(withAnd) ||
        s._normalizedArtists.any((name) => _withoutThe(name) == bare) ||
        (spaceless != null &&
            s._normalizedArtists.any(
              (name) =>
                  spacelessNameKey(name) == spaceless ||
                  _joinerlessNameKey(name) == spaceless,
            )) ||
        (soundtrack != null &&
            s._normalizedArtists.any(
              (name) => soundtrackArtistKey(name) == soundtrack,
            ));
  }

  /// [normalized] (a name, [normalizeForSearch]ed) without its spaces and "_", for names
  /// spaced or joined otherwise ("wirsind helden" is "Wir sind Helden", "Pokemon FireRed/Leaf
  /// Green" "Pokémon FireRed/LeafGreen", "Pokémon HeartGold_SoulSilver" "Pokémon
  /// HeartGold/SoulSilver" — playlist "ффф (2020-02)", 2026-12-11); `null` under six letters,
  /// where another name is too likely.
  static String? spacelessNameKey(String normalized) {
    final key = normalized.replaceAll(_spaceOrUnderscore, '');
    return key.length < 6 ? null : key;
  }

  /// A name's [spacelessNameKey] without the "and" / "the" inside it, for a channel's handle:
  /// "florencemachine" is "Florence + the Machine" (2026-12-26); `null` for a name without such a
  /// word, or under ten letters.
  static String? _joinerlessNameKey(String normalized) {
    final bare = normalized.replaceAll(_innerJoiner, '');
    final key = bare == normalized ? null : spacelessNameKey(bare);
    return key == null || key.length < 10 ? null : key;
  }

  static final _innerJoiner = RegExp(r'(?<=\S)\s(?:and|the)(?=\s)');
  static final _spaceOrUnderscore = RegExp(r'[\s_]+');

  static String _withoutThe(String normalized) =>
      normalized.startsWith('the ') && normalized.length > 4
      ? normalized.substring(4)
      : normalized;

  /// The songs [title] may name, in the order to try them — a lite version of MusicDatabase's
  /// rule for versions in `songs_for_entry()` (`src/utils/common/song_kinds.py`; ADR 0003): a
  /// title marking a version ([readVersion]) names only versions of that kind, the same marker
  /// first, and rows still titled with the marker (not looked at by MusicDatabase's "Find
  /// versions" yet); any other title never names a version. A plain "(Version)" may be anything
  /// ("Taylor's Version"), so it narrows nothing: such a version first, then songs titled so,
  /// and for one naming only an edition ("US Version" — [_namesEdition]) the song without it.
  /// A title with the marker run on, no bracket or dash ("Dancing Shoes KAMP! REMIX"), can't be
  /// cut by [readVersion]; it names the version whose title and marker together read so, after
  /// any song titled so.
  /// Projects the same way: only songs of [project] (`songs.project_id`), and for `null` only
  /// songs of none — a Męskie Granie recording isn't the studio song of that title.
  /// With [everyTitle] a song's Latin title and other titles count as its title too.
  List<CatalogSong> _titled(
    String title,
    String? project, {
    bool everyTitle = false,
  }) {
    final byTitle = everyTitle
        ? _byEveryTitle ??= _indexBy(
            'wszystkie tytuły',
            (song) => song._normalizedTitles,
          )
        : _byTitle ??= _indexBy('tytuły', (song) => song._ownTitleKeys);
    Iterable<CatalogSong> titledSo(String title) =>
        (byTitle[normalizeForSearch(title)] ?? const <CatalogSong>[]).where(
          (song) => song.project == project,
        );
    final titled = [
      for (final song in titledSo(title))
        if (song.version == null) song,
    ];
    final wanted = readVersion(title);
    if (wanted == null) {
      Iterable<String> markedTitles(CatalogSong song, List<String> titles) => [
        if (song.version case final version?)
          for (final title in titles)
            normalizeForSearch('$title ${version.marker}'),
      ];
      final byMarkedTitle = everyTitle
          ? _byEveryMarkedTitle ??= _indexBy(
              'wszystkie tytuły z wersją',
              (song) => markedTitles(song, [
                song.title,
                ?song.titleLatin,
                ...song.otherTitles,
              ]),
            )
          : _byMarkedTitle ??= _indexBy(
              'tytuły z wersją',
              (song) => markedTitles(song, [song.title]),
            );
      final key = normalizeForSearch(title);
      // "You'll Never Find Another Love Like Mine 1976 Extended Meow Mix" (playlist "Nowa
      // rzeczywistość", 2026-12-19): a year between the title and the run-on marker.
      final yearless = key.replaceAll(_yearWord, '');
      return [
        ...titled,
        // "I Want Your Love 1978 Disco Purrfection Version": a version's own other title,
        // holding its marker, names that version.
        if (everyTitle)
          for (final song in titledSo(title))
            if (song.version case final version?
                when key.contains(version.markerKey) &&
                    song.otherTitles.any((t) => normalizeForSearch(t) == key))
              song,
        ...?byMarkedTitle[key]?.where((song) => song.project == project),
        if (yearless != key)
          ...?byMarkedTitle[yearless]?.where((song) => song.project == project),
      ];
    }
    final marker = versionMarkerKey(wanted.label ?? wanted.kind.label);
    final language = wanted.kind == VersionKind.other
        ? _languageOfVersion(wanted.label)
        : null;
    final versions = [
      for (final song in titledSo(wanted.title))
        if (song.version?.kind == wanted.kind) song,
    ];
    return [
      // The same marker, whichever kind MusicDatabase's owner filed it under.
      for (final song in titledSo(wanted.title))
        if (song.version?.markerKey == marker) song,
      ...titled,
      if (wanted.kind != VersionKind.other)
        ...versions.where((s) => s.version!.markerKey != marker),
      // "In the Shadows (US Version)" (playlist "Ну пиздець!", 2026-12-18): a plain "version"
      // naming only an edition or a region's release never narrows the match — last, the song
      // without it. Any other ("Love Version", "Disco Version") still names another recording.
      if (wanted.kind == VersionKind.other && _namesEdition(wanted.label))
        for (final song in titledSo(wanted.title))
          if (song.version == null) song,
      // "I Just Smile (English Version)" (playlist "Nowa rzeczywistość", 2026-12-19): a
      // language's version names the song without it when music.db has it in that language.
      if (language != null)
        for (final song in titledSo(wanted.title))
          if (song.version == null &&
              languagesOf(song.language).contains(language))
            song,
    ];
  }

  static final _yearWord = RegExp(r' (?:19|20)\d{2}(?= )');

  /// The language code a plain "version" marker [label] names ("English Version", "wersja
  /// polska" → eng, pol), `null` when it names none.
  static String? _languageOfVersion(String? label) {
    final words = versionMarkerKey(label).split(' ')
      ..removeWhere((w) => w.isEmpty || w == 'version' || w == 'wersja');
    if (words.length != 1) return null;
    final code = languageValueOfTyped(words.single);
    return code != null &&
            code != unknownLanguage &&
            languageCodes.contains(code)
        ? code
        : null;
  }

  /// Whether a plain "version" marker [label] names only which edition or region's release
  /// it is ("US Version", "Single Version", "Deluxe Edition Version"), every word of it but
  /// "version" one of [_editionWords]. A language's version ("English Version") may be sung
  /// otherwise, so it isn't one.
  static bool _namesEdition(String? label) {
    final words = versionMarkerKey(label).split(' ')
      ..removeWhere((w) => w.isEmpty || w == 'version' || w == 'wersja');
    return words.isNotEmpty && words.every(_editionWords.contains);
  }

  static const _editionWords = {
    'us', 'usa', 'uk', 'eu', 'euro', 'european', 'american', 'international', //
    'jp', 'japan', 'world', 'worldwide', 'single', 'album', 'ep', 'lp', 'cd',
    'vinyl', 'digital', 'deluxe', 'standard', 'special', 'edition', 'bonus',
    'video', 'mv', 'original', 'release', 'censored', 'uncensored',
    'edited', 'mono', 'stereo', 'promo',
  };

  /// Every song under each of its [keys], once per key.
  Map<String, List<CatalogSong>> _indexBy(
    String name,
    Iterable<String> Function(CatalogSong song) keys,
  ) => PerfLog.span('indeks: $name', () {
    final index = <String, List<CatalogSong>>{};
    for (final song in _songs) {
      for (final key in keys(song).toSet()) {
        (index[key] ??= []).add(song);
      }
    }
    return index;
  });

  /// The songs of the album [album] by [artist], for a song list naming a whole album ("Dodaj
  /// z pliku"): music.db's full album of it (`songs.kind`, titled or with `songs.album` so)
  /// when there is one, else its songs by `songs.album`, in album order where music.db knows
  /// it; empty when music.db has neither. The artist is compared like [findByName] does (a
  /// featured artist, "The", "&" or "and"); names after normalization, also the album's Latin form.
  List<CatalogSong> albumSongs({
    required String artist,
    required String album,
  }) {
    final name = normalizeForSearch(album);
    if (name.isEmpty) return const [];
    final byArtist = _creditsArtist(artist);
    bool named(String? value) =>
        value != null && normalizeForSearch(value) == name;
    bool onAlbum(CatalogSong s) => named(s.album) || named(s.albumLatin);
    final full = _songs
        .where(
          (s) => s.isFullAlbum && byArtist(s) && (named(s.title) || onAlbum(s)),
        )
        .firstOrNull;
    if (full != null) return [full];
    final songs = [
      for (final s in _songs)
        if (!s.isFullAlbum && onAlbum(s) && byArtist(s)) s,
    ];
    return songs..sort(
      (a, b) =>
          (a.albumPosition ?? 1 << 30).compareTo(b.albumPosition ?? 1 << 30),
    );
  }

  /// The song a title and artist read from somewhere else name (a video title, a playlist, a
  /// file's tags): [findExact], else with the featured-artist credits left out of the title
  /// ("Tamagotchi feat. Dawid Podsiadło" is music.db's "Tamagotchi" — [withoutFeatCredits]) or
  /// the artist ("Organek feat. Ralph Kaminski" is music.db's "Ørganek"), else read the other
  /// way round, for an upload titled "Title - Artist" ("skeletons - easy life" read as artist
  /// "skeletons"). A joined credit, "Dawid Podsiadło i Kaśka Sochacka", names the song crediting
  /// each of them ([_byEveryArtist]). A version's marker keeps a track apart: "(Live)" names
  /// only a live version, never the studio song. A project the names
  /// say they're from ([readProject]: "Boys (Like a Version)", "Kaunas Acoustics : Liūdni
  /// slibinai") is cut out of them and names only that project's songs; names that say none
  /// never name a project's song — a lite version of MusicDatabase's `songs_for_entry(...,
  /// project)`, which doesn't guess either: a song of no project may be that recording not
  /// marked yet, and nothing in its names tells.
  /// Then, with the exact title: a band named after [artist] ("Krzysztof Klenczon" is
  /// "Krzysztof Klenczon I Trzy Korony" — [_byLeadArtist]) and an artist named with a channel's
  /// junk after the name ("Miki Matsubara Official …" is 松原みき, Latin form "Miki Matsubara" —
  /// [_byNameWithJunk]).
  /// Last, for an artist that is a film, game or anime ([_creditedToWork]): "Nana - Kuroi
  /// Namida" is Anna Tsuchiya's song on "Nana OST". Then, loosest, by the titles' cores
  /// ([_byTitleCore]: "The Foggy Dew" is "Foggy Dew", "Ill Ray (The King)" "Ill Ray") and by
  /// another Latin spelling of the names ("Khrystyna Soloviy") or spacing ("rokenrol" is "rok en
  /// rol"), a title censored with "*" ([_byCensoredTitle]), and names that are one title split at
  /// its dash ([_byJoinedNames]: "В Питере" — "пить" is Ленинград's "В Питере — пить").
  /// A title with junk left in it ("… ending theme", "Bloom lyrics", "I Follow Rivers
  /// (Original)", "Czarne lustra prod. White House" — [titlesToMatch]) is also tried without it,
  /// after the title as it is: a playlist track keeps the title it was imported with.
  /// Each of those readings is tried with the songs' own titles first, then with their Latin
  /// forms and `songs.other_titles` too ("Shunkan Sentimental" is "瞬間センチメンタル"), so a
  /// song whose own title says so wins over one only known by another title.
  /// Names stored the wrong way round (a "Title - Artist" upload read before the parser knew
  /// it: artist "Since I've Been Lovin' You", title "Led Zeppelin") are tried swapped by the
  /// exact steps, and by the titles' cores when [title] is an artist music.db knows and [artist]
  /// isn't one.
  /// Last, readings of names that say more than music.db's ([_byOtherReadings]): an artist with
  /// a transliteration, a channel's junk, a quoted title or a joined credit after the name, an
  /// artist named in the title, a cover credited to its performer, and — for an artist music.db
  /// doesn't know — a title only one song has.
  /// Answers are kept for this music.db ([_nameMatches]): every saved playlist's tracks are
  /// looked up on each reading of the playlists, and those music.db lacks went through every
  /// reading below each time — seconds of the main isolate on start and on coming back to the app.
  /// With [orLater] a name it has no answer for yet is looked up in a background isolate
  /// ([_matchInBackground]) and `null` returned for now; [notifyListeners] tells when the
  /// answers are in ([nameMatchesVersion]). For what is only shown or linked by itself (a
  /// playlist's tracks): the first lookup builds the name indexes, ~9 s of the main isolate on
  /// the Huawei on the first start with a new music.db. What the user waits for (an import)
  /// asks without it.
  /// [duration], when known, tells a whole album from its title song ([_asLongAs]).
  CatalogSong? findByName({
    required String title,
    required String artist,
    Duration? duration,
    bool orLater = false,
  }) => _asLongAs(
    duration,
    title,
    _kept('$artist\u0000$title', orLater: orLater),
  );

  /// [song], found by [title], unless it is a whole album and the recording a song, or the other
  /// way round: then the artist's row of the same title that fits ("TOTORRO - Come to Mexico",
  /// 264 s, was taken for their 46-minute album; 2026-12-25). A recording of 20 minutes
  /// ([fullAlbumMinutes]) or more, or a title saying so ([withoutFullReleaseMarker]), is an album.
  /// Without such a row: a long recording of a song of unknown length stays the song (a long
  /// file may be a mix kept as one), a short one is never the album, and one of unknown length
  /// still is — the phone's own, as the names say nothing else; MusicDatabase's
  /// `songs_for_entry()` (`src/utils/database/song_kinds.py`) gives none. A project's whole sets
  /// go by the title alone.
  ///
  /// A recording far from every known length of [song] ([_farFrom]) isn't silently that song
  /// either: another row of the title that fits, else none, so it is asked for or checked
  /// (batches 15-16 of the owner's playlists, 2026-12-31) — unless [anyLength].
  CatalogSong? _asLongAs(
    Duration? duration,
    String title,
    CatalogSong? song, {
    bool anyLength = false,
  }) {
    if (song == null || withoutFullReleaseMarker(title) != null) return song;
    final known = duration != null && duration > Duration.zero;
    final whole = known && duration.inMinutes >= fullAlbumMinutes;
    bool far(CatalogSong s) =>
        known && !anyLength && !s.isFullAlbum && _farFrom(s, duration);
    final songFar = far(song);
    if (!songFar &&
        (song.isFullAlbum == whole ||
            song.version != null ||
            song.project != null)) {
      return song;
    }
    // Not by an index made here: this also runs while a screen is drawn.
    final fitting = (_byTitle?[song._normalizedTitle] ?? _songs)
        .where(
          (s) =>
              s._normalizedTitle == song._normalizedTitle &&
              s.isFullAlbum == whole &&
              s.version?.kind == song.version?.kind &&
              s.project == song.project &&
              (s.coverOf == null || song.coverOf != null) &&
              s.artistIds.any(song.artistIds.contains) &&
              !far(s),
        )
        .firstOrNull;
    return fitting ?? (songFar || known && song.isFullAlbum ? null : song);
  }

  /// Whether [duration] differs from every known length of [song] — its videos', its library
  /// file's — by a sixth of the longer or more: 380 s for the 291 s "Flota Zjednoczonych Sił",
  /// 217 s of a radio concert for a 275 s song. A clip's intro or an edit is mostly nearer: of
  /// 479 right matches of known length 26 were this far (2026-12-31). MusicDatabase asks its
  /// owner from 0.3 on (`SONG_REQUEST_FAR_LENGTH_RATIO`).
  bool _farFrom(CatalogSong song, Duration duration) {
    bool? near(Duration? length) {
      if (length == null || length <= Duration.zero) return null;
      final longer = length > duration ? length : duration;
      return (length - duration).abs() * 6 < longer;
    }

    var far = false;
    for (final length in [
      videoDuration(song.youtubeVideoId),
      song.serverFile?.duration,
    ]) {
      if (near(length) case final isNear?) {
        if (isNear) return false;
        far = true;
      }
    }
    return far &&
        !_additionalVideos.entries.any(
          (e) => e.value == song.id && (near(videoDuration(e.key)) ?? false),
        );
  }

  /// The song [id] the phone matched to a video earlier (`YouTubeLibrary.songForVideo`) — by its
  /// [title] and [duration] now, as a match remembered before [_asLongAs] may be a whole album
  /// for one track ("Out Of Time" by Hugo Kant, 346 s, was the 56-minute one; 2026-12-26). A
  /// clip longer than the song stays: it was matched to it on purpose.
  CatalogSong? matchedEarlier(int? id, String title, Duration? duration) =>
      id == null ? null : _asLongAs(duration, title, byId(id), anyLength: true);

  /// The kept answer for [key] ([_nameMatches]), else worked out now or, with [orLater], in the
  /// background.
  CatalogSong? _kept(String key, {required bool orLater}) {
    if (_nameMatches[key] case final id?) {
      if (id < 0) return null;
      if (current(id) case final song?) return song;
    }
    if (orLater && _musicDbPath != null) {
      _matchLater(key);
      return null;
    }
    final song = _answer(key);
    _nameMatches[key] = song?.id ?? -1;
    _saveNameMatchesSoon();
    return song;
  }

  /// What [key] asks: "artist\u0000title" [findByName], with "\u0000seconds" after it
  /// [findByLibraryFile].
  CatalogSong? _answer(String key) => switch (key.split('\u0000')) {
    [final artist, final title, final seconds] => _byLibraryFile(
      [title],
      artist,
      int.parse(seconds),
    ),
    [final artist, final title] =>
      _findByName(title, artist) ?? _byOtherReadings(title, artist),
    _ => null,
  };

  /// Counts the batches of [findByName]'s answers that came in from the background.
  int get nameMatchesVersion => _nameMatchesVersion;
  int _nameMatchesVersion = 0;

  /// Completes once the names asked for with `orLater` so far have their answers.
  Future<void> namesLookedUp() async {
    for (
      var matching = _matchingLater;
      matching != null;
      matching = _matchingLater
    ) {
      await matching;
    }
  }

  /// The keys ([_answer]) waiting for [_matchInBackground].
  final _namesLater = <String>{};
  Future<void>? _matchingLater;

  void _matchLater(String key) {
    if (!_namesLater.add(key)) return;
    _matchingLater ??= _matchNamesLater();
  }

  Future<void> _matchNamesLater() async {
    try {
      // The rest of what is being worked out now asks too: one isolate for all of it.
      await Future<void>.delayed(Duration.zero);
      while (_namesLater.isNotEmpty) {
        final keys = _namesLater.toList();
        final databases = (_nameMatchesDatabase, _nameMatchesFilesDb);
        final path = _musicDbPath!;
        final filesPath = _filesDbPath;
        Map<String, int> found;
        try {
          final measure = PerfLog.instance.enabled;
          final (matched, steps) = await PerfLog.spanAsync(
            'nazwy w isolate (${keys.length})',
            () => _matchInBackground(path, filesPath, keys, measure: measure),
          );
          found = matched;
          PerfLog.steps('isolate', steps);
        } catch (e) {
          if (_disposed) return;
          debugPrint('Matching names in the background failed: $e');
          found = {for (final key in keys) key: _answer(key)?.id ?? -1};
        }
        if (_disposed) return;
        _namesLater.removeAll(keys);
        // The files were read again meanwhile: whatever needs a name now asks the new ones.
        if (databases != (_nameMatchesDatabase, _nameMatchesFilesDb)) continue;
        _nameMatches.addAll(found);
        _nameMatchesVersion++;
        _saveNameMatchesSoon();
        notifyListeners();
      }
    } finally {
      _matchingLater = null;
    }
  }

  /// The answers ([_answer]) for [keys], worked out from music.db and files.db read again in an
  /// isolate of its own (a static closure: nothing of this catalog goes along), its indexes
  /// built there.
  /// With [measure], also how long each of its steps took (the recorder's `S` lines: an isolate
  /// has no recorder of its own).
  static Future<(Map<String, int>, List<(String, int)>)> _matchInBackground(
    String musicDb,
    String filesDb,
    List<String> keys, {
    bool measure = false,
  }) => Isolate.run(() async {
    final steps = measure ? PerfLog.collectSteps() : null;
    final read = await PerfLog.spanAsync(
      'odczyt music.db',
      () => _CatalogReader._readCatalog(musicDb, filesDb),
    );
    final catalog = SongCatalog._matching(DatabaseSync()).._use(read);
    if (measure) {
      // Apart from the indexes, which would otherwise each take a share of it.
      PerfLog.span('normalizacja nazw', () {
        for (final song in catalog._songs) {
          song._normalizedTitles;
          song._normalizedArtists;
        }
      });
    }
    final watch = Stopwatch()..start();
    final found = {for (final key in keys) key: catalog._answer(key)?.id ?? -1};
    if (steps != null) {
      final indexes = steps
          .where((s) => s.$1.startsWith('indeks: '))
          .fold(0, (sum, s) => sum + s.$2);
      steps.add((
        'szukanie ${keys.length} nazw bez indeksów',
        watch.elapsedMilliseconds - indexes,
      ));
    }
    return (found, steps ?? const <(String, int)>[]);
  });

  /// What the videos' titles and channels were read as, by "title\u0000channel", with the
  /// music.db file they were looked up in. Kept when music.db is read again: rows on the screen
  /// would otherwise build the new indexes while drawn; [readVideos] asks the new file.
  final _videoReadings = <String, ({String? database, VideoReading reading})>{};
  _VideoReader? _videoReader;

  static const _videoReadingsKept = 1000;

  static String _videoKey(String title, String channel) =>
      '$title\u0000$channel';

  /// The song (`null`: none) and the names a YouTube video's title and channel give
  /// ([findByVideoTitle], [parseYouTubeTrack]). What [readVideos] hasn't read is worked out here
  /// and now: with the first one the name indexes, 6–7 s of a frozen Huawei (40k songs).
  /// The song is one as long as [duration], when known ([_asLongAs]).
  VideoReading readVideo(String title, String channel, {Duration? duration}) {
    final key = _videoKey(title, channel);
    var reading = _videoReadings[key]?.reading;
    if (reading == null) {
      reading = _readVideoNow(title, channel);
      _keepVideoReading(key, reading);
    }
    final songId = reading.songId;
    if (duration == null || songId == null) return reading;
    return (
      songId: _asLongAs(duration, title, current(songId))?.id,
      title: reading.title,
      artist: reading.artist,
    );
  }

  void _keepVideoReading(String key, VideoReading reading) {
    _videoReadings.remove(key);
    _videoReadings[key] = (database: _nameMatchesDatabase, reading: reading);
    if (_videoReadings.length > _videoReadingsKept) {
      _videoReadings.remove(_videoReadings.keys.first);
    }
  }

  VideoReading _readVideoNow(String title, String channel) {
    final parsed = parseYouTubeTrack(title, channel, artistNamed: artistNamed);
    return (
      songId: findByVideoTitle(title, channel)?.id,
      title: parsed.title,
      artist: parsed.artist,
    );
  }

  /// Starts the isolate [readVideos] uses ahead of the videos (Wyszukaj: once a query is typed).
  void prepareVideoReader() => _readerOfVideos();

  _VideoReader? _readerOfVideos() {
    final path = _musicDbPath;
    if (path == null || _disposed) return null;
    final reader = _videoReader;
    if (reader != null &&
        !reader.closed &&
        reader.database == _nameMatchesDatabase) {
      return reader;
    }
    reader?.close();
    return _videoReader = _VideoReader(
      path,
      _filesDbPath,
      _nameMatchesDatabase,
    );
  }

  /// Reads [videos] for [readVideo] in an isolate of its own: awaited before a list of them is
  /// shown.
  Future<void> readVideos(
    Iterable<({String title, String channel})> videos,
  ) async {
    final database = _nameMatchesDatabase;
    final missing = [
      for (final v in videos)
        if (_videoReadings[_videoKey(v.title, v.channel)] case final kept
            when kept == null || kept.database != database)
          v,
    ];
    if (missing.isEmpty) return;
    final reader = _readerOfVideos();
    if (reader == null) return;
    try {
      final readings = await PerfLog.spanAsync(
        'filmy w isolate (${missing.length})',
        () => reader.read(missing),
      );
      if (_disposed || database != _nameMatchesDatabase) return;
      for (final (i, v) in missing.indexed) {
        _keepVideoReading(_videoKey(v.title, v.channel), readings[i]);
      }
    } catch (e) {
      if (!_disposed) debugPrint('Reading videos in the background failed: $e');
    }
  }

  /// [findByName]'s answers for the music.db file [_nameMatchesDatabase] (its time and size —
  /// not [DatabaseSync.lastSync], often not read yet when the catalog loads on start) — a song's
  /// id, -1 for none — by [_answer]'s keys; those of [findByLibraryFile] hold only for the
  /// files.db [_nameMatchesFilesDb]. Kept in a file beside music.db, so a cold start
  /// doesn't build the name indexes for tracks music.db doesn't have (~9 s on the Huawei, 23k
  /// songs).
  Map<String, int> _nameMatches = {};
  String? _nameMatchesDatabase;
  String? _nameMatchesFilesDb;
  Timer? _nameMatchesSave;

  static const _nameMatchesFile = 'name_matches.json';

  Future<Map<String, int>> _readNameMatches(
    String database,
    String filesDb,
  ) async {
    if (nameMatchesBuild.isEmpty) return {};
    try {
      final file = await _sync.localFile(_nameMatchesFile);
      if (!await file.exists()) return {};
      final json = jsonDecode(await file.readAsString());
      if (json is! Map ||
          json['build'] != nameMatchesBuild ||
          json['database'] != database) {
        return {};
      }
      return {
        for (final MapEntry(:key, :value) in (json['found'] as Map).entries)
          if (json['files'] == filesDb ||
              '\u0000'.allMatches(key as String).length == 1)
            key as String: value as int,
      };
    } catch (e) {
      debugPrint('Reading the name matches failed: $e');
      return {};
    }
  }

  void _saveNameMatchesSoon() {
    if (nameMatchesBuild.isEmpty || _nameMatchesDatabase == null) return;
    _nameMatchesSave?.cancel();
    _nameMatchesSave = Timer(const Duration(seconds: 2), _saveNameMatches);
  }

  Future<void> _saveNameMatches() async {
    final database = _nameMatchesDatabase;
    if (database == null) return;
    try {
      final file = await _sync.localFile(_nameMatchesFile);
      final part = File('${file.path}.part');
      await part.writeAsString(
        jsonEncode({
          'build': nameMatchesBuild,
          'database': database,
          'files': _nameMatchesFilesDb,
          'found': _nameMatches,
        }),
      );
      await part.rename(file.path);
    } catch (e) {
      debugPrint('Saving the name matches failed: $e');
    }
  }

  /// The song whose file in the server's music library (files.db) is this YouTube video's
  /// sound: as long as the video, give or take a second, and every word of the file's name, of
  /// its tags or of the song's own names is in the video's ([_byLibraryFile]). For a video no
  /// other step recognised: 17 of a playlist's 18 tracks "outside the database" were songs whose
  /// mp3s were ripped from those very videos (2026-12-22) — "Dante2Sparda", "X/1999 eX dream
  /// (opening theme song)" is Myuji's "eX dream". MusicDatabase's `library_file_song()`, which
  /// only offers the song to the owner; its rule by the title alone is left out here, where the
  /// song is linked with nobody asked. [videoTitle] and [channel] are the video's own, when
  /// known (an import): a saved track has only its artist and title.
  /// `null` without a [duration], and for a [videoId] marked wrong for the song. [orLater] as in
  /// [findByName].
  CatalogSong? findByLibraryFile({
    required String title,
    required String artist,
    required Duration? duration,
    String? videoTitle,
    String? channel,
    String? videoId,
    bool orLater = false,
  }) {
    final seconds = duration?.inSeconds ?? 0;
    if (_filesAsLongAs(seconds).isEmpty) return null;
    final song = videoTitle == null
        ? _kept('$artist\u0000$title\u0000$seconds', orLater: orLater)
        : _byLibraryFile(
            [title, videoTitle],
            artist,
            seconds,
            channel: channel,
          );
    if (song == null) return null;
    return videoId != null && badVideos.isWrongFor(song.id, videoId)
        ? null
        : song;
  }

  List<_LibraryFile> _filesAsLongAs(int seconds) => [
    if (seconds > 0)
      for (var s = seconds - 1; s <= seconds + 1; s++) ...?_libraryFiles[s],
  ];

  /// [findByLibraryFile] by every title known of the track: the one song found, none when
  /// several are. A name counts with two different words and seven letters or more ("Koń -
  /// Lube"). Kept apart as in the other steps: a version, a project or a cover the track names
  /// but neither the file's name nor the song does, and a full album unless the track is one by
  /// its title or length.
  ///
  /// When no file is named alike: a video title naming the song, then what it's from, whose song was read
  /// as the artist ("World Of Sloth" / "SMT if... (PSX OST)", playlist "Ja soldat", 2026-12-23) —
  /// an artist music.db doesn't know who is all of one song's title, seven letters or more.
  CatalogSong? _byLibraryFile(
    List<String> titles,
    String artist,
    int seconds, {
    String? channel,
  }) {
    final asked = _nameWords([artist, ...titles, ?channel].join(' '));
    final apart = {
      for (final title in titles) ...[
        ..._versionWordsOf(title),
        if (readProject(artist, title, _projects) case final reading?)
          ..._nameWords(reading.project.name),
      ],
    };
    final whole =
        seconds >= fullAlbumMinutes * 60 ||
        titles.any((title) => withoutFullReleaseMarker(title) != null);
    final artistCore = titleCoreKey(artist);
    final artistAsTitle =
        artistCore != null &&
            artistCore.replaceAll(' ', '').length >= 7 &&
            artistNamed(artist) == null
        ? artistCore
        : null;
    final found = <CatalogSong>{}, titledAsArtist = <CatalogSong>{};
    for (final file in _filesAsLongAs(seconds)) {
      final song = current(file.songId);
      if (song == null || song.isFullAlbum && !whole) continue;
      final names = file.namesWith(song);
      final named = {...names.file, ...names.song};
      if (!named.containsAll(apart) ||
          song.coverOf == null &&
              !named.contains('cover') &&
              _saysCoverByAnother(titles, artist, channel, song)) {
        continue;
      }
      if ([names.file, names.tags, names.song].any((words) {
        final needed = _withoutBareVersion(words);
        return needed.length > 1 &&
            needed.join().length >= 7 &&
            asked.containsAll(needed);
      })) {
        found.add(song);
      } else if (artistAsTitle != null &&
          _titleCoresOf(song).contains(artistAsTitle)) {
        titledAsArtist.add(song);
      }
    }
    final songs = found.isEmpty ? titledAsArtist : found;
    return songs.length == 1 ? songs.single : null;
  }

  /// The words of [title] that make it another recording than the plain song: a version's
  /// marker ([readVersion]) and any of [_versionWords], a release's ("Radio Edit") left out.
  /// "Version" alone counts only when nothing else says which ("Extended version" is "Extended").
  static Set<String> _versionWordsOf(String title) {
    final version = readVersion(title);
    final marker = version?.label ?? version?.kind.label ?? '';
    final words = {
      // "[Full ver.]" is the song itself.
      if (_nameWords(marker.replaceAll(_releaseWords, ' ')).isNotEmpty)
        ..._nameWords(marker),
      for (final m in _versionWords.allMatches(
        title.replaceAll(_releaseWords, ' '),
      ))
        ..._nameWords(m[0]!),
    }.difference(const {'remaster', 'remastered', 'cover', 'ver'});
    return _withoutBareVersion(words);
  }

  /// A name's or marker's [words] without "version" when another of them says which version it
  /// is: "Lost Again (extended version)" is a video's "Lost Again - Extended 12\"", whose 12
  /// inches say no more than "extended" either.
  static Set<String> _withoutBareVersion(Set<String> words) =>
      words.any(_versionKindWords.contains)
      ? words.difference({
          'version',
          'wersja',
          if (words.contains('extended')) ...const {'12', 'inch'},
        })
      : words;

  static const _versionKindWords = {
    'live', 'remix', 'mix', 'edit', 'acoustic', 'unplugged', 'instrumental', //
    'karaoke', 'demo', 'session', 'rework', 'bootleg', 'mashup', 'extended',
    'piano', 'orchestral',
  };

  static final _releaseWords = RegExp(
    r'\b(?:radio|album|single|original|official|full|clean|explicit)\s+'
    r'(?:edit|version|ver|mix)\b',
    caseSensitive: false,
  );

  /// The track says it's a cover, and not that [song]'s artist plays it: "Radiohead - Creep
  /// (cover)" is a fan's, "Wolf Alice cover Charli XCX 'Boys'" Wolf Alice's. So is one on the
  /// artist's own [channel], and one whose credit names the arrangement [song]'s title does:
  /// "Here Comes The Sun (Industrial Metal Cover)" is Melodicka Bros' "Here Comes The Sun
  /// (Industrial Metal)". The track's artist being [song]'s isn't enough: the fan's "Radiohead -
  /// Creep (cover)" has Radiohead's name there.
  static bool _saysCoverByAnother(
    List<String> titles,
    String artist,
    String? channel,
    CatalogSong song,
  ) => titles.any((title) {
    if (!_coverWordInTitle.hasMatch(title)) return false;
    if (channel != null &&
        channelNamesArtist(channel, song._normalizedArtists)) {
      return false;
    }
    if (_coverBracket.firstMatch(title) case final credit?) {
      final how = _nameWords(credit[1]!)..remove('cover');
      if (how.isNotEmpty &&
          _nameWords(song.title).containsAll(how) &&
          _nameWords(title.replaceFirst(credit[0]!, ' '))
              .intersection(how)
              .isEmpty) {
        return false;
      }
    }
    if (readCoverCredit(title) != null) return true;
    final text = ' ${normalizeForSearch('$artist $title')} ';
    return !song._normalizedArtists.any(
      (name) =>
          RegExp(' ${RegExp.escape(name)} cover (?!by )[^ ]').hasMatch(text),
    );
  });

  static final _coverBracket = RegExp(
    r'[(\[]([^()\[\]]*\bcover\b[^()\[\]]*)[)\]]',
    caseSensitive: false,
  );

  CatalogSong? _findByName(String title, String artist) {
    if (_byFullRelease(title, artist) case final song?) return song;
    final titles = {
      ...titlesToMatch(title),
      for (final bare in _withoutArtistAtEdge(title, artist))
        ...titlesToMatch(bare),
    }.toList();
    for (final everyTitle in [false, true]) {
      for (final title in titles) {
        if (_byArtistName(title, artist, everyTitle: everyTitle)
            case final song?) {
          return song;
        }
      }
    }
    if (_byTitlePart(title, artist) case final song?) return song;
    if (_byGuestCredit(title, artist) case final song?) return song;
    if (_pastExactNames(titles, artist) case final song?) return song;
    if (artistNamed(title) != null && artistNamed(artist) == null) {
      return _byTitleCore(titlesToMatch(artist), title);
    }
    return null;
  }

  /// [title] without [artist]'s name at its end or start, as whole words ("Miette Hope "My
  /// Love" Good Wolf Sessions" by Good Wolf Sessions — the channel naming itself after the song;
  /// playlist "Nowa rzeczywistość", 2026-12-19); a name of two words or eight letters or more,
  /// never all of the title. Tried after the title as it is.
  static List<String> _withoutArtistAtEdge(String title, String artist) {
    final key = normalizeForSearch(artist);
    // "Queen" of "Killer Queen" is too short a name to be told from a title's word.
    if (!key.contains(' ') && key.length < 8) return const [];
    final words = title.trim().split(_whitespace);
    final found = <String>[];
    for (var n = 1; n < words.length; n++) {
      for (final atEnd in [true, false]) {
        final name = atEnd ? words.sublist(words.length - n) : words.take(n);
        if (normalizeForSearch(name.join(' ')) != key) continue;
        final rest = _trimSeparators(
          (atEnd ? words.take(words.length - n) : words.skip(n)).join(' '),
        );
        if (normalizeForSearch(rest).isNotEmpty) found.add(rest);
      }
    }
    return found;
  }

  /// A title crediting guests ("Boję się feat. Łona" on Nosowska's Topic channel): the one song
  /// of [artist] titled without the credit, versions kept apart, crediting every guest — of a
  /// project too, which no name says here (the Męskie Granie recording; playlist "Nowa
  /// rzeczywistość", 2026-12-19), but only when no song of no project fits the names. Several
  /// fitting: none. For an artist music.db doesn't know: the song whose
  /// every main artist is one of them ("13 balles (feat. Kofs, Moh, …)" by 13 Organisé, in
  /// music.db as Moh's; playlist "Czornobajiwka", 2026-12-22).
  CatalogSong? _byGuestCredit(String title, String artist) {
    final bare = withoutFeatCredits(title);
    final guests = [
      for (final guest in featCredits(title)) normalizeForSearch(guest),
    ]..removeWhere((g) => g.isEmpty);
    if (bare == null || guests.isEmpty) return null;
    final credits = [
      for (final name in {artist, ?withoutFeatCredits(artist)})
        _creditsArtist(name),
    ];
    final byGuests = artistNamed(artist) == null;
    final byTitle = _byTitle ??= _indexBy(
      'tytuły',
      (song) => song._ownTitleKeys,
    );
    final found = {
      for (final song
          in byTitle[normalizeForSearch(bare)] ?? const <CatalogSong>[])
        if (song.version == null &&
            (credits.any((c) => c(song))
                ? guests.every(song._normalizedArtists.contains)
                : byGuests && _creditsOnly(song, guests)))
          song,
    };
    return found.length == 1 ? found.single : null;
  }

  static bool _creditsOnly(CatalogSong song, List<String> names) {
    final artists = song.youTubeTarget.mainArtists;
    return artists.isNotEmpty &&
        artists.every(
          (a) => a.names.any((n) => names.contains(normalizeForSearch(n))),
        );
  }

  /// A whole release's upload ("What's Paradise (Full Album)", "Skinshape LP [Full Album]" —
  /// [withoutFullReleaseMarker]): the song music.db marks as a full album of that title, before
  /// a song of that title (playlist "ффф (2020-02)", 2026-12-11).
  CatalogSong? _byFullRelease(String title, String artist) {
    final artists = {artist, ?withoutFeatCredits(artist)};
    if (withoutFullReleaseMarker(title) case final release?) {
      for (final name in artists) {
        final credits = _creditsArtist(name);
        for (final everyTitle in [false, true]) {
          if (_titled(
                release,
                null,
                everyTitle: everyTitle,
              ).where((s) => s.isFullAlbum && credits(s)).firstOrNull
              case final song?) {
            return song;
          }
        }
      }
    }
    return null;
  }

  /// The exact steps on a part of [title] (playlist "ффф (2020-02)", 2026-12-11):
  /// - a game's or film's name before a colon ("Mafia 2: Lucille", "Mafia 2: (Bonus: Cut):
  ///   Catch a Falling Star") goes — the part after the last colon outside brackets;
  /// - a medley "Miód/Nazywam się niebo" names the one of its two songs music.db has, none when
  ///   it has both; so does a title in two alphabets split by a fullwidth slash ("PARACHUTE
  ///   LIMIT／パラシュート・リミット" — both halves name PSY・S's one song, the Latin one by its
  ///   `title_latin`; playlist of 2026-12-18);
  /// - a title in several languages split by " / " ("Štefan / Stephen / Штефан") names the one
  ///   song its pieces name, never when a piece reads as a version.
  CatalogSong? _byTitlePart(String title, String artist) {
    title = title.replaceAll('／', '/');
    CatalogSong? exactly(String title) {
      for (final everyTitle in [false, true]) {
        for (final t in titlesToMatch(title)) {
          if (_byArtistName(t, artist, everyTitle: everyTitle)
              case final song?) {
            return song;
          }
        }
      }
      return null;
    }

    final colons = _outsideBracketsAll(title, ': ');
    if (colons.isNotEmpty) {
      final rest = title.substring(colons.last + 2).trim();
      if (normalizeForSearch(rest).isNotEmpty &&
          normalizeForSearch(title.substring(0, colons.first)).isNotEmpty) {
        if (exactly(rest) case final song?) return song;
      }
    }
    // "Štefan / Stephen / Штефан" (Hrdza, playlist "Pidvallia", 2026-12-20): the title in
    // several languages — the one song any piece names, none when pieces name several songs.
    // Never when a piece reads as a version: "Dance With Somebody / Long Before Rock 'N' Roll
    // (Live @ Summer Sonic '09)" is a live medley, not the studio song.
    final spaced = _outsideBracketsAll(title, ' / ');
    if (spaced.isNotEmpty) {
      final parts = <String>[];
      var from = 0;
      for (final at in [...spaced, title.length]) {
        parts.add(title.substring(from, at).trim());
        from = at + 3;
      }
      if (parts.every(
            (p) => normalizeForSearch(p).replaceAll(' ', '').length >= 3,
          ) &&
          !parts.any((p) => readVersion(p) != null)) {
        final found = {for (final part in parts) ?exactly(part)};
        if (found.length == 1) return found.single;
      }
    }
    final slashes = _outsideBracketsAll(title, '/');
    if (slashes.length == 1 && !title.contains(' / ')) {
      final parts = [
        title.substring(0, slashes.single).trim(),
        title.substring(slashes.single + 1).trim(),
      ];
      if (parts.every(
        (p) => normalizeForSearch(p).replaceAll(' ', '').length >= 3,
      )) {
        final found = {for (final part in parts) ?exactly(part)};
        if (found.length == 1) return found.single;
      }
    }
    return null;
  }

  /// Where [separator] stands outside any bracket in [text].
  static List<int> _outsideBracketsAll(String text, String separator) {
    final at = <int>[];
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if ('([{'.contains(c)) {
        depth++;
      } else if (')]}'.contains(c)) {
        if (depth > 0) depth--;
      } else if (depth == 0 && text.startsWith(separator, i)) {
        at.add(i);
      }
    }
    return at;
  }

  /// [findByName]'s steps after the exact ones (and [findByVideoTitle]'s, on its first reading):
  /// a band named after the artist, an artist with a channel's junk, a film's or game's song,
  /// the titles' cores, a censored title, names split at a title's dash (or quotes), the title
  /// with an upload's own words after it ([_byTitlePrefix]), last a cover the performer's upload
  /// names inside its title ([_byCoverInTitle]).
  CatalogSong? _pastExactNames(List<String> titles, String artist) {
    for (final everyTitle in [false, true]) {
      for (final title in titles) {
        if (_byLeadArtist(title, artist, everyTitle: everyTitle) ??
                _byNameWithJunk(title, artist, everyTitle: everyTitle)
            case final song?) {
          return song;
        }
      }
    }
    for (final title in titles) {
      if (_creditedToWork(title, artist) case final song?) return song;
    }
    if (_byTitleCore(titles, artist) ?? _byTitleHalf(titles, artist)
        case final song?) {
      return song;
    }
    for (final title in titles) {
      if (_byCensoredTitle(title, artist) case final song?) return song;
    }
    for (final title in titles) {
      if (_byJoinedNames(title, artist) case final song?) return song;
    }
    for (final title in titles) {
      if (_byTitlePrefix(title, artist) case final song?) return song;
    }
    return _bySimilarTitle(titles, artist) ??
        _bySurname(titles, artist) ??
        _byCoverInTitle(titles, artist);
  }

  /// "If Pumped Up Kicks was an 80s song... (Synthwave Cover)" by Philipp, "GTA 4 Theme Song
  /// Piano Cover (Liberty City Nocturne)" by GTA Series Videos (playlist "Pidvallia",
  /// 2026-12-20): an upload saying "cover", whose title holds one of the performer's titles as
  /// whole words — the only one of their songs it holds, and a song music.db marks as a cover
  /// ([CatalogSong.coverOf]). Only an artist music.db knows, a title of eight letters or more;
  /// never a version, a project's song or a full album.
  CatalogSong? _byCoverInTitle(List<String> titles, String artist) {
    if (!titles.any(_coverWordInTitle.hasMatch)) return null;
    final names = {artist, ?withoutFeatCredits(artist)};
    final named = {for (final name in names) ?artistNamed(name)};
    if (named.isEmpty) return null;
    final credits = [for (final name in names) _creditsArtist(name)];
    final byArtist = _songsByArtist ??= _indexBy(
      'wykonawcy utworów',
      (s) => s._normalizedArtists,
    );
    final songs = {
      for (final name in named)
        for (final song
            in byArtist[normalizeForSearch(name)] ?? const <CatalogSong>[])
          if (credits.any((c) => c(song))) song,
    };
    for (final title in titles) {
      final key = ' ${normalizeForSearch(title)} ';
      final inside = {
        for (final song in songs)
          for (final own in song._normalizedTitles)
            if (own.replaceAll(' ', '').length >= 8 && key.contains(' $own '))
              song,
      };
      if (inside.isEmpty) continue;
      final song = inside.length == 1 ? inside.single : null;
      return song != null &&
              song.coverOf != null &&
              song.version == null &&
              song.project == null &&
              !song.isFullAlbum
          ? song
          : null;
    }
    return null;
  }

  /// "Abba - Gimme Gimme Gimme Cover in Attic Greek (BRONZECORE)" on "the_miracle_aligner"
  /// (playlist "Czornobajiwka", 2026-12-22): the channel's own cover ([_byCoverInTitle]) of the
  /// artist the title names, both artists music.db knows. Without the word "cover", "Bulletproof -
  /// La Roux - Pomplamoose" on "PomplamooseMusic" (2026-12-25): the one cover of the channel's
  /// artist whose title, performer and covered artist the video's title all names, and no word of
  /// another recording ([_versionWords]). On another channel the performer may be named in the
  /// leading bracket: "[16BIT] Plastic Love - Mariya Takeuchi" (2026-12-26).
  CatalogSong? _byChannelsCover(
    ({String artist, String title}) parsed,
    String videoTitle,
    String channel,
  ) {
    final byChannel = artistNamed(channel.replaceAll('_', ' '));
    final inBracket = _leadingBracket.firstMatch(videoTitle)?.group(1);
    final performer =
        byChannel ?? (inBracket == null ? null : artistNamed(inBracket));
    if (performer == null) return null;
    if (byChannel != null && _coverWordInTitle.hasMatch(parsed.title)) {
      final covered = artistNamed(parsed.artist);
      // "Naruto - Sadness And Sorrow (Gingertail Cover)" (2026-12-26): the credit names the
      // channel's artist, what is before the dash needn't be an artist.
      final credit = _coverBracket.firstMatch(parsed.title)?[1];
      if (covered == performer ||
          covered == null &&
              artistNamed(credit?.replaceAll(_coverWordInTitle, '') ?? '') !=
                  performer) {
        return null;
      }
      final song = _byCoverInTitle(titlesToMatch(parsed.title), performer);
      return covered == null || song?.coverOf?.name == covered ? song : null;
    }
    final video = ' ${normalizeForSearch(videoTitle)} ';
    bool named(String name) => video.contains(' ${normalizeForSearch(name)} ');
    if (byChannel != null && !named(byChannel) ||
        _versionWords.hasMatch(videoTitle.replaceAll(_coverWordInTitle, ''))) {
      return null;
    }
    final byArtist = _songsByArtist ??= _indexBy(
      'wykonawcy utworów',
      (s) => s._normalizedArtists,
    );
    final found = {
      for (final song
          in byArtist[normalizeForSearch(performer)] ?? const <CatalogSong>[])
        if (song.coverOf case final covered?
            when song.version == null &&
                song.project == null &&
                [covered.name, ?covered.latin].any(named) &&
                song._normalizedTitles.any(named))
          song,
    };
    return found.length == 1 ? found.single : null;
  }

  static final _leadingBracket = RegExp(r'^\s*[\[【［]([^\[\]【】［］]+)[\]】］]');
  static final _coverWordInTitle = RegExp(r'\bcover\b', caseSensitive: false);

  /// For an artist named by one word, a surname ("Chopin - Prelude in E Minor op 28 no 4" —
  /// music.db's "Fryderyk Chopin"; playlist of 2026-12-18): the song titled so (versions kept
  /// apart as [_titled] says) of the one artist with a name of two words or more ending in it.
  /// Only a name of five letters or more and a title whose core has ten letters or more, never
  /// for names reading a project; several artists: none.
  CatalogSong? _bySurname(List<String> titles, String artist) {
    final key = normalizeForSearch(withoutFeatCredits(artist) ?? artist);
    if (key.contains(' ') || key.length < 5) return null;
    for (final title in titles) {
      if (readProject(artist, title, _projects) != null) return null;
      final core = titleCoreKey(title);
      if (core == null || core.replaceAll(' ', '').length < 10) continue;
      for (final everyTitle in [false, true]) {
        final found = _titled(title, null, everyTitle: everyTitle)
            .where(
              (s) => s._normalizedArtists.any((name) => name.endsWith(' $key')),
            )
            .toList();
        if (found.isEmpty) continue;
        return {for (final s in found) s.artistLabel}.length == 1
            ? found.first
            : null;
      }
    }
    return null;
  }

  /// The one song of [artist] (or of it without a "feat.") whose title's core ([titleCoreKey])
  /// differs from one of [titles]' by a typo in one word: "Noveau Americain" is Brazilian
  /// Girls' "Nouveau Americain" (playlist "ффф (2020-02)", 2026-12-11). As many words, all
  /// equal but one, both of five letters or more and one edit apart (two from eight letters);
  /// the title at least ten letters, the digits alike ("Part 1" / "Part 2" stay apart). In a
  /// title of three words or more and fifteen letters or more, a four-letter word may differ by
  /// one letter in its place too: "boonika bata doba" is Zdob și Zdub's "Boonika bate doba".
  /// Never a version, a project's song or a full album; several songs fitting: none.
  CatalogSong? _bySimilarTitle(List<String> titles, String artist) {
    final cores = {for (final title in titles) ...titleCoreKeys(title)};
    if (cores.isEmpty) return null;
    final credits = [
      for (final name in {artist, ?withoutFeatCredits(artist)})
        _creditsArtist(name),
    ];
    // Only an artist music.db knows, whose songs are looked through.
    final named = {
      for (final name in {artist, ?withoutFeatCredits(artist)})
        ?artistNamed(name),
    };
    if (named.isEmpty) return null;
    final byArtist = _songsByArtist ??= _indexBy(
      'wykonawcy utworów',
      (s) => s._normalizedArtists,
    );
    final candidates = {
      for (final name in named) ...?byArtist[normalizeForSearch(name)],
    };
    final found = <CatalogSong>{};
    for (final core in cores) {
      if (core.replaceAll(' ', '').length < 10) continue;
      final words = core.split(' ');
      final digits = core.replaceAll(_notDigit, '');
      for (final song in candidates) {
        if (!credits.any((c) => c(song))) continue;
        for (final other in _titleCoresOf(song)) {
          if (other == core || other.replaceAll(_notDigit, '') != digits) {
            continue;
          }
          final otherWords = other.split(' ');
          if (otherWords.length != words.length) continue;
          var differing = 0;
          var alike = true;
          final long =
              words.length >= 3 && core.replaceAll(' ', '').length >= 15;
          for (var i = 0; i < words.length && alike; i++) {
            final (a, b) = (words[i], otherWords[i]);
            if (a == b) continue;
            differing++;
            final shorter = math.min(a.length, b.length);
            final longer = math.max(a.length, b.length);
            final allowed = shorter >= 8 ? 2 : 1;
            alike =
                differing == 1 &&
                (shorter >= 5 &&
                        (1 - levenshteinSimilarity(a, b)) * longer <=
                            allowed + 0.001 ||
                    long &&
                        a.length == 4 &&
                        b.length == 4 &&
                        _oneLetterApart(a, b));
          }
          if (alike && differing == 1) found.add(song);
        }
      }
    }
    return found.length == 1 ? found.single : null;
  }

  static final _notDigit = RegExp(r'\D');

  /// [a] and [b], as long, differ in exactly one letter, in the same place.
  static bool _oneLetterApart(String a, String b) {
    var differing = 0;
    for (var i = 0; i < a.length; i++) {
      if (a.codeUnitAt(i) != b.codeUnitAt(i)) differing++;
    }
    return differing == 1;
  }

  /// The one song of [artist] (or of it without a "feat.") whose title's core is [title]'s
  /// start, cut where an upload's own words begin ([titlePrefixReadings]): "Hora Din Moldova -
  /// Moldova - Official Music Video - Eurovision 2009" is Nelly Ciobanu's "Hora Din Moldova",
  /// "Tubthumping Officiel official Soundtrack World Cup 98" Chumbawamba's "Tubthumping". A
  /// lite version of MusicDatabase's `LocalSongMatcher._title_prefix()`, stricter: a core of
  /// four letters or more, and several songs fitting (at different cuts) is none, where
  /// MusicDatabase takes the longest. Never for a version ("Superstition (Todd Terje Edit)" isn't
  /// "Superstition"), names reading a project, or words after the cut naming a version or cover.
  /// "Thriller - Wanna Be Startin' Somethin'" (2026-12-25) names the album first
  /// ([_afterAlbumName]).
  CatalogSong? _byTitlePrefix(String title, String artist) {
    if (readVersion(title) != null ||
        readProject(artist, title, _projects) != null) {
      return null;
    }
    final readings = titlePrefixReadings(title);
    if (readings.isEmpty) return null;
    final credits = [
      for (final name in {artist, ?withoutFeatCredits(artist)})
        _creditsArtist(name),
    ];
    final byCore = _titleCoreIndex ??= _indexBy(
      'rdzenie tytułów',
      _titleCoresOf,
    );
    if (_afterAlbumName(title, artist, credits) case final track?) {
      if (_versionWords.hasMatch(track)) return null;
      final songs = {
        for (final core in titleCoreKeys(track))
          for (final song in byCore[core] ?? const <CatalogSong>[])
            if (credits.any((c) => c(song))) song,
      };
      return songs.length == 1 ? songs.single : null;
    }
    final found = <CatalogSong>{};
    for (final (head, rest) in readings) {
      if (_versionWords.hasMatch(rest)) return null;
      for (final core in titleCoreKeys(head)) {
        if (core.replaceAll(' ', '').length < 4) continue;
        for (final song in byCore[core] ?? const <CatalogSong>[]) {
          if (credits.any((c) => c(song))) found.add(song);
        }
      }
    }
    return found.length == 1 ? found.single : null;
  }

  /// What follows the first dash of "`<album> - <track>`": the part before it is an album (of
  /// more than its title song) by [artist] ([credits]), and the part after it neither one nor
  /// an upload's own words ("Thriller - Official Video"). `null` for any other title.
  String? _afterAlbumName(
    String title,
    String artist,
    List<bool Function(CatalogSong song)> credits,
  ) {
    final dash = _spacedDash.firstMatch(title);
    if (dash == null) return null;
    final head = normalizeForSearch(title.substring(0, dash.start));
    final track = title.substring(dash.end).trim();
    final rest = normalizeForSearch(track);
    if (head.isEmpty ||
        rest.isEmpty ||
        titlePrefixReadings('x $track').any((r) => r.$1 == 'x')) {
      return null;
    }
    final named = artistNamed(withoutFeatCredits(artist) ?? artist);
    final byArtist = _songsByArtist ??= _indexBy(
      'wykonawcy utworów',
      (s) => s._normalizedArtists,
    );
    final songs = byArtist[normalizeForSearch(named ?? artist)] ?? const [];
    bool isAlbum(String name) => songs.any(
      (s) =>
          normalizeForSearch(s.album) == name &&
          s._normalizedTitle != name &&
          credits.any((c) => c(s)),
    );
    return isAlbum(head) && !isAlbum(rest) ? track : null;
  }

  // Words after a title that make it another recording than the song itself.
  static final _versionWords = RegExp(
    r'\b(?:live|remix|mix|edit|acoustic|unplugged|instrumental|cover|karaoke|'
    r'remaster(?:ed)?|demo|version|session|rework|bootleg|mashup|sped|slowed|'
    r'nightcore|reverb|8d|teaser|reaction|extended|piano|orchestral|a\s?cappella|na\s+żywo)\b',
    caseSensitive: false,
  );

  /// [findByName]'s readings of names saying more than music.db's, each tried by its steps:
  /// - the artist with more after the name: a transliteration ("Тінь Сонця (Tin' Sontsya)" —
  ///   [withoutLatinGloss]), any other bracket when music.db has no artist of the whole name
  ///   ("Cody・Lee(李)": the name without it, then the bracket's), a channel's junk after a
  ///   separator ("Kollektivet: Music Video"), the title in quotes ("JENNIFER PAIGE 'CRUSH'",
  ///   the title then an upload's "Original Version") or a joined credit whose first name is the
  ///   artist ("Fkj & Tom Misch" — Fkj; the other way round from [_byLeadArtist]); each only
  ///   when music.db knows that artist;
  /// - a title of parts between bullets naming the artist, the part before it ("• WOLNYM TEMPEM
  ///   • Agnieszka Musiał • błogo" — [bulletedTitle]);
  /// - an artist named in the title ([_byArtistInTitle]);
  /// - for an artist music.db doesn't know (a channel's name, "KianLowes"), the one song with a
  ///   distinctive title ([_byDistinctiveTitle]).
  /// Not [byTitleAlone] (a YouTube video's names, [findByVideoTitle]): without that last guess —
  /// a fan's upload of another song of that title is too likely there.
  CatalogSong? _byOtherReadings(
    String title,
    String artist, {
    bool byTitleAlone = true,
  }) {
    final known = artistNamed(artist) != null;
    for (final (title, artist) in _artistReadings(title, artist, known)) {
      if (artistNamed(artist) == null) continue;
      if (_findByName(title, artist) case final song?) return song;
    }
    if (!known) {
      if (_byGuestCredit(title, artist) case final song?) return song;
      if (_byOneJoinedArtist(title, artist) case final song?) return song;
    }
    if (_byArtistInTitle(title, artist, known) case final song?) return song;
    if (!known) {
      // "Плач Єремії" by a fan's channel: the title is a band music.db knows, its self-titled
      // song (playlist "ффф (2020-02)", 2026-12-11).
      if (artistNamed(title) case final band?) {
        if (_findByName(title, band) case final song?) return song;
      }
    }
    if (_bySoundtrackTitle(titlesToMatch(title), artist) case final song?) {
      return song;
    }
    return known || !byTitleAlone || !_looksLikeChannel(artist)
        ? null
        : _byDistinctiveTitle(titlesToMatch(title), artist);
  }

  /// A joined credit music.db doesn't know as one ("Nile Rodgers & CHIC" — Chic's "Good Times";
  /// playlist "Nowa rzeczywistość", 2026-12-19): the song titled [title] (versions kept apart as
  /// [_titled] says) of the credit's names, when it is the only one of that title crediting any
  /// of them and the credit names its every main artist. "Artur Rojek i Afina" isn't Artur Rojek
  /// & CatchUp's "Pusty" (CatchUp not named), nor "Tiësto & The Weeknd" either one's "Secrets".
  CatalogSong? _byOneJoinedArtist(String title, String artist) {
    final credit = withoutFeatCredits(artist) ?? artist;
    Set<String> keysOf(Iterable<String> names) => {
      for (final name in names)
        if (_withoutThe(normalizeForSearch(name)) case final key
            when key.replaceAll(' ', '').length >= 3)
          key,
    };
    final parts = keysOf(artistCreditParts(credit) ?? const []);
    if (parts.isEmpty) return null;
    // "Big Brother & The Holding Company, Janis Joplin" (2026-12-25): a band's own "&", told by
    // the commas.
    final listed = parts.union(keysOf(credit.split(', ')));
    final credits = [for (final name in listed) _creditsArtist(name)];
    bool namedEach(CatalogSong song, Set<String> names) =>
        song.youTubeTarget.mainArtists.isNotEmpty &&
        song.youTubeTarget.mainArtists.every(
          (a) => a.names.any(
            (name) => names.contains(_withoutThe(normalizeForSearch(name))),
          ),
        );
    for (final everyTitle in [false, true]) {
      final found = {
        for (final t in titlesToMatch(title))
          for (final song in _titled(t, null, everyTitle: everyTitle))
            if (credits.any((c) => c(song))) song,
      };
      if (found.isEmpty) continue;
      if (found.length > 1) return null;
      final song = found.single;
      // "Robin Schulz & Wes - Alane" (2026-12-26) is his own take, not Wes's song: the first
      // name has songs of its own and this isn't one. Nile Rodgers is only ever a guest.
      // "Majestic, Boney M. - Rasputin" (2026-12-27) isn't Boney M.'s either: a name music.db
      // doesn't know, before a comma or "x". Not before "&" or "and": "Rufus and Chaka Khan".
      final lead = normalizeForSearch(artistCreditParts(credit)!.first);
      if (!_creditsArtist(lead)(song) &&
          (credit.contains(_commaOrX) &&
                  artistNamed(lead) == null &&
                  artistNamed(credit.split(_commaOrX).first) == null ||
              _songs.any(
                (s) =>
                    s._normalizedArtists.contains(lead) &&
                    _creditsOnly(s, [lead]),
              ))) {
        return null;
      }
      if (namedEach(song, parts)) return song;
      if (!namedEach(song, listed)) return null;
      // "Lilly Wood and The Prick, Robin Schulz" — "Prayer in C" is his remix, though its title
      // doesn't say so: a version of the song credits a name the song doesn't.
      final others = credits.where((c) => !c(song)).toList();
      return _byTitle![song._normalizedTitle]!.any(
            (s) => s.version != null && others.any((c) => c(s)),
          )
          ? null
          : song;
    }
    return null;
  }

  static final _commaOrX = RegExp(r',\s+|\s+x\s+');

  /// Whether [artist] reads like a YouTube channel's handle rather than a performer's name: a
  /// digit, words glued in camel case ("KianLowes", "BlasphemousFilms"), "_" or "." inside, one
  /// word all in small letters ("thericeburner"), or a channel's word ("official", "vevo").
  /// "Rick Astley" (playlist "Ну пиздець!", 2026-12-18) names its performer: another artist's
  /// song of the title (The Black Keys' "Never Gonna Give You Up") is never it.
  /// Nor is a credit joined with "&" or a comma a channel: "Alle Farben & YouNotUs & Kelvin
  /// Jones" (2026-12-26).
  static bool _looksLikeChannel(String artist) {
    final name = artist.trim();
    if (_joinedCredit.hasMatch(name)) return false;
    return _digitOrGlue.hasMatch(name) ||
        _camelCase.hasMatch(name) ||
        (!name.contains(_whitespace) && name == name.toLowerCase()) ||
        normalizeForSearch(name).split(' ').any(_channelJunkWords.contains);
  }

  static final _joinedCredit = RegExp(r'\S\s+&\s+\S|\S,\s+\S');
  static final _digitOrGlue = RegExp(r'[\d_]|\p{L}\.\p{L}', unicode: true);
  static final _camelCase = RegExp(r'\p{Ll}\p{Lu}', unicode: true);

  /// For an uploader's "`<work> Soundtrack - <title>`" whose work music.db doesn't credit
  /// ("Fifa 11 Soundtrack - W.A.R.R.I.O.R.", "Mafia Soundtrack - Tiger rag" — playlist "ффф
  /// (2020-02)", 2026-12-11: the game's licensed songs, in music.db under their own artists):
  /// the one song, by anyone, titled [titles] (own, Latin or other title) — none when several
  /// are, or the title is under four letters. Never a version, a project's song, a full album,
  /// nor a song credited to another work's soundtrack (an artist or album named "… OST").
  CatalogSong? _bySoundtrackTitle(List<String> titles, String artist) {
    if (!_soundtrackCredit.hasMatch(artist.trim())) return null;
    final byTitle = _byEveryTitle ??= _indexBy(
      'wszystkie tytuły',
      (song) => song._normalizedTitles,
    );
    for (final title in titles) {
      final key = normalizeForSearch(title);
      if (key.replaceAll(' ', '').length < 4) continue;
      final songs = byTitle[key] ?? const <CatalogSong>[];
      if (songs.length != 1) continue;
      final song = songs.single;
      // Another work's soundtrack isn't this one's licensed song ("Golden Sun 2 Soundtrack"
      // isn't "Golden Sun OST").
      final given = soundtrackArtistKey(artist);
      bool otherWork(String? name) {
        final key = soundtrackArtistKey(name);
        return key != null && key != given;
      }

      if (song.version != null ||
          song.project != null ||
          song.isFullAlbum ||
          otherWork(song.album) ||
          song._normalizedArtists.any(otherWork)) {
        continue;
      }
      return song;
    }
    return null;
  }

  // "Fifa 11 Soundtrack", "Mafia Soundtrack", "Tekken 5 OST": an uploader's credit to a work.
  static final _soundtrackCredit = RegExp(
    r'\S\s+(?:original\s+)?(?:soundtracks?|ost|o\.s\.t\.?)$',
    caseSensitive: false,
  );

  Iterable<(String, String)> _artistReadings(
    String title,
    String artist,
    bool known,
  ) sync* {
    if (withoutLatinGloss(artist) case final bare?) yield (title, bare);
    // "TheCranberriesTV": a track stored with the artist's old channel's name (playlist "Ну
    // пиздець!", 2026-12-18).
    if (withoutTvSuffix(artist) case final bare?) yield (title, bare);
    if (bulletedTitle(title, artist) case (artist: _, title: final song)) {
      yield (song, artist);
    }
    if (_artistJunk.firstMatch(artist) case final m?) {
      yield (title, m.group(1)!.trim());
    }
    // '"Minsk-Mensk" - new video by N.R.M.', read before the parser knew it.
    if (withoutUploaderPhrase(artist) case final bare?) yield (title, bare);
    if (withoutSlogan(artist, artistNamed) case final bare?) {
      yield (title, withoutFeatCredits(bare) ?? bare);
    }
    // "Taeko Ōnuki (大貫妙子)", "Michael Sembello (The Master)", "Męskie Granie Orkiestra 2016
    // (Organek, O.S.T.R., Podsiadło)" (2026-12-25): another name of the artist, or who plays in it.
    if (_nameAndBracket.firstMatch(artist.trim()) case final m?
        when !known &&
            versionKindOf(m.group(2)!) == null &&
            readCoverCredit(artist) == null) {
      yield (title, m.group(1)!);
      yield (title, m.group(2)!);
    }
    // "Группа КИНО" (the band's channel, playlist "Nowa rzeczywistość", 2026-12-19): the word
    // "band" before its name.
    if (_bandWord.firstMatch(artist.trim()) case final m? when !known) {
      yield (title, artist.trim().substring(m.end));
    }
    if (_artistQuotedTitle.firstMatch(artist.trim()) case final m?) {
      yield (m.group(2)!.trim(), m.group(1)!.trim());
    }
    // Only when no other name of the credit is an artist music.db knows: "Tiësto & The Weeknd"
    // — "Secrets" is The Weeknd's song, not Tiësto's.
    if (!known) {
      // "С. Шнуров": an initial before the surname, which music.db has as a name or synonym
      // ("Шнуров" of Ленинград — playlist of 2026-12-18).
      if (_leadingInitials.firstMatch(artist.trim()) case final m?) {
        yield (title, artist.trim().substring(m.end));
      }
      if (_creditFirst(artist) case final first?) yield (title, first);
      // "Duke Ellington with Ivie Anderson": the singer named after the band leader's credit
      // (playlist "ффф (2020-02)", 2026-12-11).
      if (_withSinger.firstMatch(artist) case final m?) {
        yield (title, m.group(1)!.trim());
      }
    }
    if (known) return;
    // Playlist "ффф (2020-02)", 2026-12-11: "Farrell ''Rusty'' Draper" (a nickname in quotes),
    // "Гимн БНР (1920)" (a year), "Gospel 02" / "Knytt Stories OST 7" (a track number), and a
    // compilation, game or radio station named before the artist ("Shrek Soundtrack 9. Smash
    // Mouth", "GTA Liberty City Stories (Radio Del Mundo) Asha Bhosle", "The Liberty Jam Big Pun
    // & Fat Joe").
    for (final name in nicknameReadings(artist)) {
      yield (title, name);
    }
    if (_trailingYear.firstMatch(artist) case final m? when m.start > 0) {
      yield (title, artist.substring(0, m.start).trim());
    }
    if (_trailingNumber.firstMatch(artist) case final m? when m.start > 0) {
      yield (title, artist.substring(0, m.start).trim());
    }
    final words = artist.trim().split(_whitespace);
    for (var i = 1; i < words.length; i++) {
      final prefix = words.take(i).join(' ');
      final rest = words.skip(i).join(' ');
      if (normalizeForSearch(rest).replaceAll(' ', '').length < 3) continue;
      final marked = _workMarker.hasMatch(prefix);
      if (_joinerAtStart.hasMatch(rest)) continue;
      if (!marked &&
          (words.length - i < 2 ||
              _joinerAtEnd.hasMatch(prefix) ||
              !RegExp(r'[\p{L}\p{N}]$', unicode: true).hasMatch(prefix))) {
        continue;
      }
      if (artistNamed(rest) != null) {
        yield (title, rest);
        return;
      }
      if (marked) {
        if (_creditFirst(rest) case final first?) {
          yield (title, first);
          return;
        }
      }
    }
  }

  /// The first name of a joined credit ("Fkj & Tom Misch", "Pablopavo \\ Iwanek \\ Praczas")
  /// when it is an artist music.db knows and no other name of it is; `null` otherwise.
  String? _creditFirst(String artist) {
    final parts = artist.split(_creditJoiner).map((p) => p.trim()).toList();
    if (parts.length > 1 &&
        parts.first.isNotEmpty &&
        artistNamed(parts.first) != null &&
        parts.skip(1).every((p) => artistNamed(p) == null)) {
      return parts.first;
    }
    return null;
  }

  static final _nameAndBracket = RegExp(
    r'^(.*\S)\s*[(\[（]([^()\[\]（）]+)[)\]）]$',
  );
  static final _bandWord = RegExp(
    r'^(?:группа|гурт|гурту|group|grupa|gruppa|zespół|zespol|band)\s+(?=\S)',
    caseSensitive: false,
    unicode: true,
  );
  static final _leadingInitials = RegExp(
    r'^(?:\p{Lu}\.\s*)+(?=\p{L}{3})',
    unicode: true,
  );
  static final _withSinger = RegExp(
    r'^(.+?)\s+with\s+\S',
    caseSensitive: false,
  );
  static final _trailingYear = RegExp(r'\s*\((?:19|20)\d{2}\)$');
  static final _trailingNumber = RegExp(r'\s+\d{1,2}$');
  // A work or broadcast named before the artist: a digit, a bracket, "Soundtrack", "OST", "FM",
  // "Radio".
  static final _workMarker = RegExp(
    r'[\d()\[\]]|\b(?:soundtracks?|ost|fm|radio)\b',
    caseSensitive: false,
  );
  static final _joinerAtStart = RegExp(
    r'^(?:&|\+|and|i|x|×|with|vs\.?|feat\.?|ft\.?|featuring|,)(?:\s|$)',
    caseSensitive: false,
  );
  static final _joinerAtEnd = RegExp(
    r'(?:\s|^)(?:&|\+|and|i|x|with|feat\.?|ft\.?|the)$',
    caseSensitive: false,
  );

  // "Kollektivet: Music Video": a channel's junk after a separator.
  static final _artistJunk = RegExp(
    r'^(.*\S)\s*(?:[:|]|\s[-–—])\s*(?:(?:official|officiel|oficial|music|video|'
    r'videos|videoclip|clip|channel|topic|vevo|lyrics?|audio|hd|hq)\s*)+$',
    caseSensitive: false,
  );
  // "JENNIFER PAIGE 'CRUSH'": the artist, then the title in quotes.
  static final _artistQuotedTitle = RegExp(
    r'''^(.+?)\s+['"‘“«„]([^'"‘’“”«»„]+)['"’”»]$''',
  );
  // "Fkj & Tom Misch", "A x B", "A feat. B", "A, B".
  static final _creditJoiner = RegExp(
    r'\s+(?:&|\+|and|x|×|with|vs\.?|feat\.?|ft\.?|featuring|\\+)\s+|\s*,\s*',
    caseSensitive: false,
  );

  /// The song of an artist music.db knows named in [title], read as that artist and the rest of
  /// the title: a cover credited in brackets to its performer ("Африка (Africa Ukrainian Cover)
  /// [UkrTrashDub]", given as Toto's — UkrTrashDub's "Африка"), and — only when [artist] isn't a
  /// known one (a channel's name) — the artist's whole name at the title's start or end
  /// ("ВАЛЬС Евгений Дога", "12 Aria Skoluby (Straszny dwór, III akt) Stanisław Moniuszko",
  /// "The Armed Man - Karl Jenkins" for "L'homme armé"): the rest as it is, without a leading
  /// track number, joined to [artist] by a dash ("L'homme armé - The Armed Man"), or a bracket of
  /// it ("Kakegurui S2 OP FULL [Kono Yubi Tomare] JUNNA" — Junna's "Kono yubi tomare").
  CatalogSong? _byArtistInTitle(String title, String artist, bool known) {
    if (_coverCreditedInBrackets.firstMatch(title.trim()) case final m?
        when _coverWord.hasMatch(title)) {
      final performer = m.group(2)!.trim();
      final rest = m
          .group(1)!
          .replaceAllMapped(
            _bracketed,
            (b) => _coverWord.hasMatch(b.group(0)!) ? ' ' : b.group(0)!,
          )
          .trim();
      if (rest.isNotEmpty && artistNamed(performer) != null) {
        if (_findByName(rest, performer) case final song?) return song;
      }
    }
    if (known) return null;
    for (final cleaned in {title, ...titlesToMatch(title)}) {
      if (_byNameAtTitleEdge(cleaned, artist) case final song?) return song;
    }
    // "04 - Free Yourself [feat. Raff] (L Marie)": the artist in the trailing bracket (playlist
    // "ффф (2020-02)", 2026-12-11).
    if (_coverCreditedInBrackets.firstMatch(title.trim()) case final m?) {
      if (artistNamed(m.group(2)!.trim()) case final name?) {
        final rest = m.group(1)!.trim().replaceFirst(_leadingTrackNumber, '');
        if (rest.isNotEmpty) {
          if (_findByName(rest, name) case final song?) return song;
        }
      }
    }
    // "IF99 - International Funk Fela Kuti- Zombie": a radio station's name, then "Artist-
    // Title" with the dash glued to the artist.
    if (_gluedArtistDash.firstMatch(title.trim()) case final m?) {
      final words = m.group(1)!.trim().split(_whitespace);
      final rest = m.group(2)!.trim();
      for (var i = 0; i < words.length; i++) {
        final name = words.skip(i).join(' ');
        if (normalizeForSearch(name).replaceAll(' ', '').length < 3) continue;
        if (artistNamed(name) != null) {
          if (_findByName(rest, name) case final song?) return song;
          break;
        }
      }
    }
    return null;
  }

  static final _gluedArtistDash = RegExp(r'^(.+?\S)[-–—]\s+(\S.*)$');

  /// [_byArtistInTitle]'s artist's whole name at [title]'s start or end, the rest its title;
  /// a work's name at the start also as music.db's "`<work> OST`" ("Soul Blade Khan Super
  /// Session P.N.K.N."), and "Paulina by No Doubt" (playlist "ффф (2020-02)", 2026-12-11).
  CatalogSong? _byNameAtTitleEdge(String title, String artist) {
    final words = title.trim().split(_whitespace);
    for (var n = math.min(5, words.length - 1); n >= 1; n--) {
      for (final atEnd in [true, false]) {
        final name = _trimSeparators(
          (atEnd ? words.sublist(words.length - n) : words.take(n)).join(' '),
        );
        if (normalizeForSearch(name).replaceAll(' ', '').length < 3) continue;
        final named =
            artistNamed(name) ??
            (atEnd || n < 2 ? null : artistNamed('$name OST'));
        if (named == null) continue;
        var rest = _trimSeparators(
          (atEnd ? words.take(words.length - n) : words.skip(n)).join(' '),
        );
        if (atEnd) rest = rest.replaceFirst(_trailingBy, '');
        if (rest.isEmpty) continue;
        final bare = rest.replaceFirst(_leadingTrackNumber, '').trim();
        for (final candidate in {
          rest,
          bare,
          '$artist - $bare',
          for (final b in _bracketed.allMatches(bare)) b.group(1)!.trim(),
        }) {
          if (candidate.isEmpty) continue;
          if (_findByName(candidate, named) case final song?) return song;
        }
      }
    }
    return null;
  }

  static final _trailingBy = RegExp(r'\s+by$', caseSensitive: false);

  static String _trimSeparators(String text) =>
      text.trim().replaceAll(_edgeSeparators, '').trim();

  static final _edgeSeparators = RegExp(r'^[-–—|:,\s]+|[-–—|:,\s]+$');
  static final _whitespace = RegExp(r'\s+');
  // "12 Aria", "04 - Free Yourself", "Disc 1 [06]  Etna Boogie": a track number first.
  static final _leadingTrackNumber = RegExp(
    r'^(?:(?:disc|cd)\s*\d+\s+)?[(\[]?\d{1,3}(?:-\d{1,3})?[)\]]?(?:\s*[-–—.)])?\s+(?=\p{L})',
    caseSensitive: false,
    unicode: true,
  );
  static final _bracketed = RegExp(r'[(\[]([^()\[\]]+)[)\]]');
  static final _coverWord = RegExp(r'\bcover\b', caseSensitive: false);
  static final _coverCreditedInBrackets = RegExp(
    r'^(.*\S)\s*[(\[]([^()\[\]]+)[)\]]$',
  );

  /// For an artist music.db doesn't know (a channel that uploaded the song: "KianLowes" — "Do
  /// You Feel The Same"): the one song, by anyone, one of whose titles has the core
  /// ([titleCoreKey]) of one of [titles] — only a distinctive one, three words and 15 characters
  /// or more (MusicDatabase's `is_distinctive_title()`, `NAMELESS_AUTO_ACCEPT_MIN_*`), so
  /// "Tomorrow" by a channel isn't guessed at. Never a version, a project's song or a full album,
  /// nor a song one of whose artists shares a word with [artist]: that is a name the steps before
  /// kept apart on purpose ("The Ball" isn't "The Ball & Chain", "Golden Sun 2 Soundtrack" not
  /// "Golden Sun OST", "Krzysztof" not "Krzysztof Klenczon I Trzy Korony").
  CatalogSong? _byDistinctiveTitle(List<String> titles, String artist) {
    final byCore = _titleCoreIndex ??= _indexBy(
      'rdzenie tytułów',
      _titleCoresOf,
    );
    Set<String> wordsOf(String name) => {
      for (final w in normalizeForSearch(name).split(' '))
        if (w.length >= 3 && w != 'the' && w != 'and') w,
    };
    final given = wordsOf(artist);
    for (final core in titles.expand(titleCoreKeys)) {
      if (core.length < 15 || core.split(' ').length < 3) continue;
      if (byCore[core] case [final only]
          when !only._normalizedArtists.any(
            (name) => wordsOf(name).any(given.contains),
          )) {
        return only;
      }
    }
    // "Ружовыя Акуляры" by "lyapisvideo" (playlist "Nowa rzeczywistość", 2026-12-19): a shorter
    // title, two words and twelve letters or more, as one song alone has it, case aside.
    final byTitle = _byEveryTitle ??= _indexBy(
      'wszystkie tytuły',
      (song) => song._normalizedTitles,
    );
    for (final title in titles) {
      final key = normalizeForSearch(title);
      if (key.split(' ').length < 2 || key.replaceAll(' ', '').length < 12) {
        continue;
      }
      if (byTitle[key] case [final only]
          when only.version == null &&
              only.project == null &&
              !only.isFullAlbum &&
              !only._normalizedArtists.any(
                (name) => wordsOf(name).any(given.contains),
              )) {
        return only;
      }
    }
    return null;
  }

  /// The song titled [title] whose artist is a band named after [artist], joined to more by
  /// "i", "and", "&" or "+" ("Krzysztof Klenczon" — "10 w Skali Beauforta" is music.db's
  /// "Krzysztof Klenczon I Trzy Korony" — "10 w skali Beauforta"; "Tom Petty" is "Tom Petty and
  /// the Heartbreakers"): only the name the band's starts with, so "Trzy Korony" doesn't count,
  /// and only a name of two words or more (a person's) — "The Ball" isn't "The Ball & Chain",
  /// nor "Simon" "Simon & Garfunkel". Nothing for names reading a project.
  CatalogSong? _byLeadArtist(
    String title,
    String artist, {
    bool everyTitle = false,
  }) {
    final key = _withoutThe(normalizeForSearch(artist));
    if (!key.contains(' ') || readProject(artist, title, _projects) != null) {
      return null;
    }
    return _titled(
      title,
      null,
      everyTitle: everyTitle,
    ).where((song) => song._leadArtistKeys.contains(key)).firstOrNull;
  }

  /// The one song titled [title] crediting the artist [artist] starts with, when a word that is
  /// never part of a name follows it — a channel's "Official" ("Miki Matsubara Official "stay
  /// with me"" — "真夜中のドア〜stay with me" is 松原みき's "真夜中のドア/Stay With Me", her
  /// Latin form "Miki Matsubara"; the "〜" and "/" are both a space once normalized). The name
  /// before it at least four letters; several songs (another artist of that name): none.
  CatalogSong? _byNameWithJunk(
    String title,
    String artist, {
    bool everyTitle = false,
  }) {
    final words = normalizeForSearch(artist).split(' ');
    final at = words.indexWhere(_channelJunkWords.contains, 1);
    if (at < 1) return null;
    final name = _withoutThe(words.take(at).join(' '));
    if (name.replaceAll(' ', '').length < 4) return null;
    final found = {
      for (final song in _titled(title, null, everyTitle: everyTitle))
        if (song._normalizedArtists.any((n) => _withoutThe(n) == name)) song,
    };
    return found.length == 1 ? found.single : null;
  }

  static const _channelJunkWords = {
    'official',
    'oficial',
    'officiel',
    'vevo',
    'topic',
    'channel',
  };

  /// The one song of [artist] whose title [title] is with letters censored by runs of "*"
  /// ("Bułgarskie centrum hu***y" is Pidżama Porno's "Bułgarskie Centrum Hujozy"): each run any
  /// one or more letters, the rest compared as normalized. Only [artist]'s own songs (or of it
  /// without a "feat."), never a version's or a project's, at least three letters not censored;
  /// several songs: the one censored at the same letters ("J_BIĘ TO WSZYSTKO", a file name's
  /// "_", beside "Jebię to wszystko"; playlist "Czornobajiwka", 2026-12-22), else none. By no
  /// [artist] (YouTube Music's "Release - Topic", which names none: "F**K PUTIN!"): the one song
  /// of all censored at the same letters. A "?" right before a letter is one letter an old upload
  /// lost ("Dzisiaj jest ?adna pogoda" is Voo Voo's "Dzisiaj jest ładna pogoda", 2026-12-23),
  /// only with an [artist].
  CatalogSong? _byCensoredTitle(String title, String? artist) {
    final lost = !title.contains('*');
    if (lost && (artist == null || !title.contains(_lostLetter))) return null;
    final pattern = normalizeForSearch(
      title
          .replaceAll('_', ' ')
          .replaceAll(lost ? _lostLetter : _censored, '_'),
    );
    if (!pattern.contains('_') ||
        pattern.replaceAll(RegExp(r'[_\s]'), '').length < 3) {
      return null;
    }
    final censored = RegExp(
      '^${pattern.split('_').map(RegExp.escape).join(lost ? '[^ ]' : '[^ ]+')}\$',
    );
    final credits = [
      if (artist != null)
        for (final name in {artist, ?withoutFeatCredits(artist)})
          _creditsArtist(name),
    ];
    final found = {
      for (final song in _songs)
        if (song.version == null &&
            song.project == null &&
            (artist == null || credits.any((c) => c(song))) &&
            (_censoredAs(song.title, pattern) ||
                song._normalizedTitles.any(censored.hasMatch)))
          song,
    };
    if (artist == null || found.length > 1) {
      found.removeWhere((song) => !_censoredAs(song.title, pattern));
    }
    return found.length == 1 ? found.single : null;
  }

  static final _censored = RegExp(r'\*+');
  static final _lostLetter = RegExp(r'\?(?=\p{L})', unicode: true);
  static final _masks = RegExp('[*_]+');

  /// Whether [title] ("F__K PUTIN!" or "F**K PUTIN!") is censored where [pattern] ("f_k putin") is.
  static bool _censoredAs(String title, String pattern) =>
      normalizeForSearch(title.replaceAll(_masks, '_')) == pattern;

  /// The one song whose title is [artist] and [title] joined by a dash ("В Питере" — "пить" is
  /// Ленинград's "В Питере — пить": an older import split the video title of "Ленинград -
  /// Topic" there). Its own, Latin or other title must have a spaced dash or a quoted last part
  /// ("Intro Theme" — "This Life" is 'Intro Theme "This Life"'); and [artist] must be no artist
  /// music.db knows ([artistNamed]), unless the song credits it.
  CatalogSong? _byJoinedNames(String title, String artist) {
    if (normalizeForSearch(artist).isEmpty ||
        normalizeForSearch(title).isEmpty) {
      return null;
    }
    final key = normalizeForSearch('$artist $title');
    final known = artistNamed(artist) != null;
    final credits = _creditsArtist(artist);
    final found = {
      for (final song in _titled('$artist - $title', null, everyTitle: true))
        if ([song.title, ?song.titleLatin, ...song.otherTitles].any(
              (t) =>
                  (_spacedDash.hasMatch(t) || _quotedPart.hasMatch(t)) &&
                  normalizeForSearch(t) == key,
            ) &&
            (!known || credits(song)))
          song,
    };
    return found.length == 1 ? found.single : null;
  }

  static final _spacedDash = RegExp(r'\s[-–—]\s');
  // 'Intro Theme "This Life"': a title whose second part is quoted, split there too.
  static final _quotedPart = RegExp(r'\s["“„«][^"“”„«»]+["”»]\s*$');

  /// [findByName]'s last step, a lite version of MusicDatabase's `find_song_loosely()` and its
  /// artist lookup (`LocalSongMatcher.match_exact()`, `src/utils/discoveries/import_engine.py`):
  /// the song of [artist] (or of it without a "feat." credit) one of whose titles has the core
  /// ([titleCoreKey]) of one of [titles] — any bracket but a version's, a release's, a cover's
  /// or a full album's dropped on both sides, "&" read as "and", a leading "The" not counting.
  /// Else the same compared in loose Latin letters ([looseLatinKey]), the artist's every name
  /// too: "Khrystyna Soloviy" is music.db's "Христина Соловій" (Latin form "Khrystyna Solovii"),
  /// as MusicDatabase's artist lookup takes a name that similar. Else that with the spaces left
  /// out, for a core of eight letters or more ("rokenrol" / "rok en rol" — [_spacelessKey]). Only songs that aren't a
  /// version, a project's or a full album, and nothing for names reading a project
  /// ([readProject]) — those need the exact steps.
  CatalogSong? _byTitleCore(List<String> titles, String artist) {
    if (titles.any((title) => readProject(artist, title, _projects) != null)) {
      return null;
    }
    final cores = {for (final title in titles) ...titleCoreKeys(title)};
    if (cores.isEmpty) return null;
    final artists = {artist, ?withoutFeatCredits(artist)};
    final byCore = _titleCoreIndex ??= _indexBy(
      'rdzenie tytułów',
      _titleCoresOf,
    );
    for (final core in cores) {
      for (final artist in artists) {
        final credits = _creditsArtist(artist);
        if (byCore[core]?.where(credits).firstOrNull case final song?) {
          return song;
        }
      }
    }
    // Spaces and "_" don't count either: "wirsind helden" is "Wir sind Helden".
    String looseArtist(String name) =>
        looseLatinKey(_withoutThe(normalizeForSearch(name)))
            .replaceAll(_spaceOrUnderscore, '');
    final looseArtists = {for (final artist in artists) looseArtist(artist)}
      ..remove('');
    final byLooseCore = _looseTitleCoreIndex ??= _indexBy(
      'rdzenie w luźnej łacinie',
      (song) => _titleCoresOf(song).map(looseLatinKey),
    );
    // "Golden Boy - Nix (with Miss Kitten)" is "Golden Boy With Miss Kittin"'s.
    final withGuest = [
      for (final artist in artists)
        if (normalizeForSearch(artist) case final key when key.contains(' '))
          '$key with ',
    ];
    bool byLooseArtist(CatalogSong song) => song._normalizedArtists.any(
      (name) =>
          looseArtists.contains(looseArtist(name)) ||
          withGuest.any(name.startsWith),
    );
    for (final core in cores) {
      for (final song in byLooseCore[looseLatinKey(core)] ?? const []) {
        if (byLooseArtist(song)) return song;
      }
    }
    // "Igra rokenrol cela Jugoslavija" is "Igra rok en rol cela Jugoslavija": spaced otherwise.
    final bySpaceless = _spacelessTitleCoreIndex ??= _indexBy(
      'rdzenie bez spacji',
      (song) => _titleCoresOf(song).map(_spacelessKey).nonNulls,
    );
    for (final core in cores) {
      final key = _spacelessKey(core);
      if (key == null) continue;
      for (final song in bySpaceless[key] ?? const []) {
        if (byLooseArtist(song)) return song;
      }
    }
    return null;
  }

  /// The one song of [artist] (or of it without a "feat.") one of whose titles is two parts
  /// joined by a spaced dash — a title and its translation, "Barikadn - Barricades" — the core
  /// ([titleCoreKey]) of one part being one of [titles]' (The Klezmatics' "Barikadn"; playlist
  /// "Nowa rzeczywistość", 2026-12-19). A lite part of MusicDatabase's `_title_phrases()`; parts
  /// of four letters or more, never a version, a project's song or a full album; several: none.
  CatalogSong? _byTitleHalf(List<String> titles, String artist) {
    final cores = {for (final title in titles) ...titleCoreKeys(title)};
    if (cores.isEmpty) return null;
    final credits = [
      for (final name in {artist, ?withoutFeatCredits(artist)})
        _creditsArtist(name),
    ];
    final byHalf = _titleHalfIndex ??= _indexBy('połowy tytułów', (song) {
      if (song.version != null || song.project != null || song.isFullAlbum) {
        return const <String>[];
      }
      return [
        for (final title in [song.title, ?song.titleLatin, ...song.otherTitles])
          if (_spacedDash.allMatches(title).toList() case [final dash])
            for (final part in [
              title.substring(0, dash.start),
              title.substring(dash.end),
            ])
              if (titleCoreKey(part, keepYear: true) case final core?
                  when core.replaceAll(' ', '').length >= 4)
                core,
      ];
    });
    final found = {
      for (final core in cores)
        for (final song in byHalf[core] ?? const <CatalogSong>[])
          if (credits.any((c) => c(song))) song,
    };
    return found.length == 1 ? found.single : null;
  }

  /// [core]'s [looseLatinKey] without spaces, `null` under eight letters: a short one
  /// ("a bc" / "ab c") may well be another title.
  static String? _spacelessKey(String core) {
    // The spaces first: loose Latin reads "dj" as one letter, "d j" (D.J.) as two.
    final bare = core.replaceAll(' ', '');
    final key = looseLatinKey(bare);
    // "4:00 A.M." / "4:00A.M." (playlist "ффф (2020-02)", 2026-12-11): a time or a number
    // tells a short title apart well enough.
    final shortest = key.contains(_digit) ? 5 : 8;
    return bare.length < shortest ? null : key;
  }

  static final _digit = RegExp(r'\d');

  static List<String> _titleCoresOf(CatalogSong song) => song._titleCores;

  static List<String> _workOutTitleCores(CatalogSong song) =>
      song.version != null || song.project != null || song.isFullAlbum
      ? const []
      : [
          for (final title in {
            song.title.replaceFirst(remasterSuffix, ''),
            ?song.titleLatin,
            ...song.otherTitles,
          }) ...[
            ?titleCoreKey(title, keepYear: true),
            ?_waveDashSubtitleCore(title),
            ?_latinGlossCore(title),
          ],
        ];

  /// The core of the part of [title] after a wave dash, a Japanese title's English subtitle
  /// ("悲しみがとまらない 〜I CAN'T STOP THE LONELINESS" — 杏里's song is uploaded as "ANRI - I
  /// Can't Stop The Loneliness"; playlist of 2026-12-18); `null` without one or for a part
  /// under six letters.
  static String? _waveDashSubtitleCore(String title) {
    final at = _waveDash.firstMatch(title);
    if (at == null || at.start == 0) return null;
    final part = title.substring(at.end).replaceFirst(_trailingWaveDash, '');
    final core = titleCoreKey(part, keepYear: true);
    return core == null || core.replaceAll(' ', '').length < 6 ? null : core;
  }

  /// The core of [title]'s bracket when it is a Latin name after a title in another alphabet
  /// ([withoutLatinGloss]): Cody・Lee(李)'s "涙を隠して(Boys Don't Cry)" is uploaded as "Boys Don't
  /// Cry" (2026-12-25); `null` without one, for a guest's credit or under six letters.
  static String? _latinGlossCore(String title) {
    if (withoutLatinGloss(title) == null || withoutFeatCredits(title) != null) {
      return null;
    }
    final core = titleCoreKey(
      _nameAndBracket.firstMatch(title.trim())!.group(2)!,
      keepYear: true,
    );
    return core == null || core.replaceAll(' ', '').length < 6 ? null : core;
  }

  static final _waveDash = RegExp(r'\s*[〜～]\s*|\s+~\s*');
  static final _trailingWaveDash = RegExp(r'\s*[〜～~]\s*$');

  CatalogSong? _byArtistName(
    String title,
    String artist, {
    bool everyTitle = false,
  }) {
    final reading = readProject(artist, title, _projects);
    final project = reading?.project.name;
    final pairs = reading == null
        ? [(title, artist), (artist, title)]
        : [(reading.title, reading.artist), (reading.artist, reading.title)];
    CatalogSong? exact(String title, String artist) =>
        _exact(title, artist, project, everyTitle: everyTitle);
    for (final (title, artist) in pairs) {
      final bareTitle = withoutFeatCredits(title);
      final bareArtist = withoutFeatCredits(artist);
      final song =
          exact(title, artist) ??
          (bareTitle == null ? null : exact(bareTitle, artist)) ??
          (bareArtist == null ? null : exact(bareTitle ?? title, bareArtist)) ??
          _byEveryArtist(
            bareTitle ?? title,
            bareArtist ?? artist,
            project,
            everyTitle: everyTitle,
          ) ??
          // "Stop Bajon (Primavera)" is music.db's "Primavera (Stop Bajon)" (2026-12-29).
          switch (_nameAndBracket.firstMatch(bareTitle ?? title)) {
            final m? when readVersion(m[0]) == null => exact(
              '${m[2]} (${m[1]})',
              bareArtist ?? artist,
            ),
            _ => null,
          };
      if (song != null) return song;
    }
    return null;
  }

  /// The song a YouTube video's title and channel name: [findByName]'s steps on what
  /// [parseYouTubeTrack] reads, else on its other readings with an artist music.db knows
  /// ([channelVideoReadings]) — own titles first, then Latin and other titles. The video itself
  /// (`songs.youtube_video_id`, a match the phone made) is looked up first, by the caller: a
  /// name never overrides a song the video names. Last, [findByName]'s readings of names saying
  /// more ("JENNIFER PAIGE 'CRUSH' - Original Version"), but never a guess by the title alone.
  /// [duration] as in [findByName].
  CatalogSong? findByVideoTitle(
    String videoTitle,
    String channel, {
    Duration? duration,
  }) => _asLongAs(duration, videoTitle, _byVideoTitle(videoTitle, channel));

  CatalogSong? _byVideoTitle(String videoTitle, String channel) {
    final parsed = parseYouTubeTrack(
      videoTitle,
      channel,
      artistNamed: artistNamed,
    );
    final readings = [
      // "Dead Air // Halloween 1998": a title music.db has with its "//", before the part after
      // it is cut as after a pipe.
      if (videoTitle.contains('// '))
        parseYouTubeTrack(
          videoTitle.replaceAll('// ', '/ '),
          channel,
          artistNamed: artistNamed,
        ),
      parsed,
      ...channelVideoReadings(videoTitle, channel, artistNamed),
      ?_quotedTitleOfArtist(videoTitle, parsed.artist),
      // "Cyberpunk 2077 — Afterlife by Thai McGrath" (2026-12-26): the game before the names.
      if (_soundtrackWorks.creditedWork(parsed.artist) != null)
        ?titleByKnownArtist(parsed.title, artistNamed),
    ];
    if (_byFullRelease(parsed.title, parsed.artist) ??
            _byFullAlbumWords(videoTitle, parsed.artist) ??
            _byNamedVersionLabel(readings, videoTitle, channel) ??
            _byChannelsCover(parsed, videoTitle, channel)
        case final song?) {
      return song;
    }
    // 'Lao Che - Automaty (z albumu "Męskie Granie 2019")' (2026-12-26): the project was in a
    // bracket cut for its year; never the studio song.
    if (readProject(parsed.artist, parsed.title, _projects) == null) {
      if (readProject(
            '',
            _bracketed.allMatches(videoTitle).map((m) => m[0]).join(' '),
            _projects,
          )
          case final reading?) {
        return _byArtistName(
          '${parsed.title} (${reading.project.name})',
          parsed.artist,
        );
      }
    }
    for (final everyTitle in [false, true]) {
      for (final r in readings) {
        // Each reading also without the junk only matching cuts ("ZBUDUJE CI DOM [LNT
        // BLEND]" — playlist of 2026-12-18), as [findByName] tries a stored title.
        for (final title in titlesToMatch(r.title)) {
          if (_byArtistName(title, r.artist, everyTitle: everyTitle)
              case final song?) {
            return song;
          }
        }
      }
    }
    for (final r in soundtrackPipeReadings(videoTitle, channel, artistNamed)) {
      if (_creditedToWork(r.title, r.artist) case final song?) return song;
    }
    if (_byTopicArtistWord(parsed, channel) case final song?) return song;
    if (_byTitlePart(parsed.title, parsed.artist) case final song?) {
      return song;
    }
    return _pastExactNames(titlesToMatch(parsed.title), parsed.artist) ??
        _byOtherReadings(parsed.title, parsed.artist, byTitleAlone: false) ??
        _byDescribedTitle(parsed.title, parsed.artist) ??
        (normalizeForSearch(channel) == 'release topic'
            ? _byCensoredTitle(parsed.title, null)
            : null) ??
        switch (slashReading(videoTitle, artistNamed)) {
          (:final artist, :final title) => _findByName(title, artist),
          null => null,
        } ??
        // "Ai Wo Tsutaetaidatoka/aimyon" (2026-12-29): only a song of exactly these names.
        switch (parsed.title.split('/')) {
          [final title, final artist] => _byArtistName(title, artist),
          _ => null,
        } ??
        // 'ПАД ДУБАМ ("The Hanging Tree" cover)': the original's title, not an artist's cover.
        (_quotedCover.hasMatch(videoTitle)
            ? _byVideoTitle(videoTitle.replaceFirst(_quotedCover, ''), channel)
            : null);
  }

  static final _quotedCover = RegExp(
    r'\s*[(\[]\s*["“„«][^"“”„«»]+["“”»]\s+cover\s*[)\]]',
    caseSensitive: false,
  );

  /// "Ki czort- videoklip", '"Czeczenia" (Chechnya) - Polish song about the war in Chechnya'
  /// (playlist "Czornobajiwka", 2026-12-22): a title saying only what the upload is
  /// ([_describesUpload]) — the one song titled as [artist] (what it quotes, else all without
  /// brackets), when music.db knows no such artist; seven letters or more, never a version, a
  /// project's song or a full album. MusicDatabase's `_song_titled_as_artist()`.
  CatalogSong? _byDescribedTitle(String title, String artist) {
    if (!_describesUpload.hasMatch(title.trim())) return null;
    final name =
        _doubleQuoted.firstMatch(artist)?.group(1) ??
        artist.replaceAll(_bracketed, ' ');
    final key = normalizeForSearch(name);
    if (key.replaceAll(' ', '').length < 7 || artistNamed(name) != null) {
      return null;
    }
    final byTitle = _byEveryTitle ??= _indexBy(
      'wszystkie tytuły',
      (song) => song._normalizedTitles,
    );
    final songs = byTitle[key] ?? const <CatalogSong>[];
    if (songs.length != 1) return null;
    final song = songs.single;
    return song.version == null && song.project == null && !song.isFullAlbum
        ? song
        : null;
  }

  // Only the word for a clip, or "<nation / kind> song[ about …]" — never "Love Song".
  static final _describesUpload = RegExp(
    r'^(?:video\s?[ck]lip|teledysk|(?:music|official)\s+video|[ck]lip|клип|кліп|видеоклип|'
    r'відеокліп)$'
    r'|^(?:(?:\p{L}{2,}(?:ish|ian|nese)|german|french|greek|czech|slovak|serb|patriotic|folk|'
    r'traditional|national|old|war|military|partisan)\s+){1,3}(?:song|anthem|hymn)'
    r'(?:\s+about\s.+)?$',
    caseSensitive: false,
    unicode: true,
  );

  /// The full album ([CatalogSong.isFullAlbum]) of [artist] — an artist music.db knows — whose
  /// title's words are the video title's but the artist's, in another order: "David Dean
  /// Burkhart Playlist | September 2021" is his "September 2021 Playlist" (playlist "Nowa
  /// rzeczywistość", 2026-12-19). Two words or more; several: none.
  CatalogSong? _byFullAlbumWords(String videoTitle, String artist) {
    final named = artistNamed(artist);
    if (named == null) return null;
    final name = ' ${normalizeForSearch(artist)} ';
    final words = ' ${normalizeForSearch(videoTitle)} '.replaceFirst(name, ' ');
    final sorted = _sortedWords(words);
    if (sorted.split(' ').length < 2) return null;
    final byArtist = _songsByArtist ??= _indexBy(
      'wykonawcy utworów',
      (s) => s._normalizedArtists,
    );
    final found = {
      for (final song
          in byArtist[normalizeForSearch(named)] ?? const <CatalogSong>[])
        if (song.isFullAlbum && _sortedWords(song._normalizedTitle) == sorted)
          song,
    };
    return found.length == 1 ? found.single : null;
  }

  /// '10 років кліпу "Люди"' on Бумбокс's channel (familyboombox, playlist of 2026-12-18): the
  /// only title in double quotes, by [artist] — an artist music.db knows — when the rest of the
  /// video's title says nothing of another recording ([_versionWords]). `null` otherwise.
  ({String artist, String title})? _quotedTitleOfArtist(
    String videoTitle,
    String artist,
  ) {
    if (artistNamed(artist) == null) return null;
    final quoted = _doubleQuoted.allMatches(videoTitle).toList();
    if (quoted.length != 1) return null;
    final rest = videoTitle.replaceRange(
      quoted.single.start,
      quoted.single.end,
      ' ',
    );
    final title = quoted.single.group(1)!.trim();
    if (_versionWords.hasMatch(rest) || normalizeForSearch(title).isEmpty) {
      return null;
    }
    return (artist: artist, title: title);
  }

  static final _doubleQuoted = RegExp(r'["“„«]([^"“”„«»]+)["“”»]');

  /// For a YouTube Music "`<Artist> - Topic`" channel naming an artist music.db doesn't know by
  /// that name: the song titled so (versions kept apart as [_titled] says) of the one artist
  /// one of whose names starts or ends with it as whole words — "Utada - Topic" is 宇多田ヒカル,
  /// her Latin forms "Hikaru Utada" / "Utada Hikaru" (playlist "Ну пиздець!", 2026-12-18). A
  /// Topic channel's name is the artist YouTube credits, so a part of a name is safe enough
  /// there, with the title to agree; a name under four letters, or several artists: none.
  /// A yearly line-up's channel is renamed each year, its old uploads too: "Wataha" on "Męskie
  /// Granie Orkiestra 2023 - Topic" (2026-12-25) is "Męskie Granie Orkiestra 2016"'s. So a
  /// name with a year at its end is also the same one with another year.
  CatalogSong? _byTopicArtistWord(
    ({String artist, String title}) parsed,
    String channel,
  ) {
    if (!_topicChannel.hasMatch(channel)) return null;
    final artistKey = normalizeForSearch(parsed.artist);
    final key = artistKey.replaceFirst(_yearAtEnd, '');
    final yearly = key != artistKey;
    if (key.replaceAll(' ', '').length < 4 ||
        !yearly && artistNamed(parsed.artist) != null) {
      return null;
    }
    bool namesPart(CatalogSong s) => s._normalizedArtists.any(
      (name) => yearly
          ? name != key && name.replaceFirst(_yearAtEnd, '') == key
          : name.startsWith('$key ') || name.endsWith(' $key'),
    );
    final title = parsed.title;
    final project = yearly
        ? readProject(parsed.artist, title, _projects)?.project.name
        : null;
    for (final everyTitle in [false, true]) {
      for (final title in {
        ...titlesToMatch(title),
        if (yearly) ?withoutFeatCredits(title),
      }) {
        final found = _titled(
          title,
          project,
          everyTitle: everyTitle,
        ).where(namesPart).toList();
        if (found.isEmpty) continue;
        return {for (final s in found) s.artistLabel}.length == 1
            ? found.first
            : null;
      }
    }
    return null;
  }

  static final _yearAtEnd = RegExp(r' (?:19|20)\d{2}$');
  static final _topicChannel = RegExp(r'\s-\s*topic$', caseSensitive: false);

  /// The one version ([CatalogSong.version]) of a reading's title and artist whose own label
  /// (`songs.version_label`) the video names — in its title, past the song's own name, or as
  /// the channel: "Signals - Paraesthesia - Secret Sessions" by Secret Sessions is Signals'
  /// "Paraesthesia (Secret Sessions)" (playlist "SSメテリク (2020-11)", 2026-12-17). A label of
  /// four letters or more, as whole words, never one the title or artist itself holds; a title
  /// that reads a version itself ([readVersion]) is left to [_titled]; several fitting: none.
  /// Without the label named, a plain title keeps naming the original ([_titled]) — but for the
  /// work the video names: "Compass by Jamie Lidell - Red Dead Redemption Soundtrack" (2026-12-29)
  /// is the version on "Red Dead Redemption OST", when the original isn't on that album too.
  CatalogSong? _byNamedVersionLabel(
    List<({String artist, String title})> readings,
    String videoTitle,
    String channel,
  ) {
    final video = ' ${normalizeForSearch(videoTitle)} ';
    final channelKey = normalizeForSearch(channel);
    final byTitle = _byTitle ??= _indexBy(
      'tytuły',
      (song) => song._ownTitleKeys,
    );
    final found = <CatalogSong>{};
    for (final r in [
      ...readings,
      // "Compass (Red Dead Redemption)": the work in the title's own bracket.
      for (final r in readings)
        if (r.title.contains(_bracketed) &&
            readVersion(r.title) == null &&
            readCoverCredit(r.title) == null)
          (artist: r.artist, title: r.title.replaceAll(_bracketed, ' ')),
    ]) {
      if (readVersion(r.title) != null) continue;
      final titleKey = normalizeForSearch(r.title);
      final named = ' $titleKey ${normalizeForSearch(r.artist)} ';
      final credits = [
        for (final name in {r.artist, ?withoutFeatCredits(r.artist)})
          _creditsArtist(name),
      ];
      final songs = [
        for (final song in byTitle[titleKey] ?? const <CatalogSong>[])
          if (song.project == null && credits.any((c) => c(song))) song,
      ];
      String? workOf(CatalogSong song) =>
          _soundtrackWorks.creditedWork(soundtrackWork(song.album));
      bool namesWorkOf(CatalogSong song) {
        final work = workOf(song);
        if (work == null) return false;
        final spellings = _soundtrackWorks.spellingsOf(work);
        return !namesWork(named, spellings) &&
            namesWork(
              videoTitle,
              spellings,
              _soundtrackWorks.longerThan(spellings),
            ) &&
            !songs.any((s) => s.version == null && workOf(s) == work);
      }

      for (final song in songs) {
        if (song.version == null) continue;
        final key = normalizeForSearch(song.version!.label);
        if (key.replaceAll(' ', '').length >= 4 &&
                !named.contains(' $key ') &&
                (video.contains(' $key ') || channelKey == key) ||
            namesWorkOf(song)) {
          found.add(song);
        }
      }
    }
    return found.length == 1 ? found.single : null;
  }

  /// For names crediting a film, game or anime instead of who sings it — a listed work, one of
  /// an `"<work> OST"` album, a name ending in "OST" ([SoundtrackWorks.creditedWork]): the one
  /// song of that title (or Latin or other title), by any artist, whose album or artists name
  /// the work as whole words — "Anna Tsuchiya Inspi' Nana (Black Stones)" —, not only another
  /// work's longer name ("Persona 5" isn't "Persona 5 Strikers OST"). `null` when no song
  /// or several do. Versions, covers and projects as in [findExact]. A lite version of
  /// MusicDatabase's `LocalSongMatcher.match_work()` (`src/utils/discoveries/import_engine.py`).
  CatalogSong? _creditedToWork(String title, String artist) {
    final reading = readProject(artist, title, _projects);
    final project = reading?.project.name;
    if (reading != null) (title, artist) = (reading.title, reading.artist);
    final work = _soundtrackWorks.creditedWork(artist);
    if (work == null) return null;
    final spellings = _soundtrackWorks.spellingsOf(work);
    if (spellings.isEmpty) return null;
    final longer = _soundtrackWorks.longerThan(spellings);
    bool named(String? text) => namesWork(text, spellings, longer);
    bool namesTheWork(CatalogSong song) =>
        named(song.album) ||
        named(song.albumLatin) ||
        song._normalizedArtists.any(named);
    for (final title in {title, ?withoutFeatCredits(title)}) {
      final credit = readCoverCredit(title);
      final found = {
        for (final song
            in credit == null
                ? _titled(title, project, everyTitle: true)
                : _titled(
                    credit.title,
                    project,
                    everyTitle: true,
                  ).where((song) => song.coverOf != null))
          if (namesTheWork(song)) song,
      };
      if (found.isNotEmpty) return found.length == 1 ? found.single : null;
    }
    return null;
  }

  /// The song titled [title] that credits every artist of the joined credit [artist]
  /// ([artistCreditParts]), or whose artists' names stand side by side in it without a
  /// separator ("Fisz Emade Tworzywo", the trio's channel, is Fisz, Emade and Tworzywo
  /// Sztuczne, "Tworzywo" by its synonym); nothing for a credit of one artist, or naming someone
  /// the song doesn't credit — "Simon & Garfunkel" stays a name of its own.
  CatalogSong? _byEveryArtist(
    String title,
    String artist,
    String? project, {
    bool everyTitle = false,
  }) {
    // A capital "X" joins too ("Coldplay X BTS", 2026-12-26), only here, where the song has to
    // credit every name: elsewhere it may be a name's own.
    final parts = artistCreditParts(artist.replaceAll(' X ', ' x '))
        ?.map(normalizeForSearch)
        .toList();
    if (parts != null) {
      if (parts.any((part) => part.isEmpty)) return null;
      final titled = _titled(title, project, everyTitle: everyTitle);
      // "MARO & NASAYA" is music.db's "NASAYA & MARO" (playlist "Nowa rzeczywistość",
      // 2026-12-19): one artist row of the same names in another order.
      final sorted = _sortedWords(parts.join(' '));
      return titled
              .where((s) => parts.every(s._normalizedArtists.contains))
              .firstOrNull ??
          titled
              .where(
                (s) =>
                    s._normalizedArtists.any((n) => _sortedWords(n) == sorted),
              )
              .firstOrNull;
    }
    final words = normalizeForSearch(artist).split(' ');
    if (words.length < 2) return null;
    return _titled(
      title,
      project,
      everyTitle: everyTitle,
    ).where((s) => _namesInRow(words, s._normalizedArtists)).firstOrNull;
  }

  static String _sortedWords(String normalized) =>
      (normalized.split(' ')
            ..removeWhere((w) => w.isEmpty)
            ..sort())
          .join(' ');

  /// music.db's name of the artist that goes by [name]: its name, its Latin form or one of its
  /// `artists.synonyms` (a channel name — "familyboombox" is "Бумбокс"), compared after
  /// normalization, else with "&" / "+" read as "and" on both sides ([normalizeWithAnd]: "Sonny
  /// and Cher" is "Sonny & Cher" — the playlist "America (2018-12)", 2026-12-09), else with a
  /// soundtrack's suffix not counting ([soundtrackArtistKey]: "Golden Sun Soundtrack" is "Golden
  /// Sun OST" — the playlist "Playlista dla Olejnika (2019-06)", 2026-12-09). `null` when no
  /// artist goes by it, or more than one does.
  String? artistNamed(String name) {
    final byName = _artistByName ??= PerfLog.span<Map<String, String?>>(
      'indeks: nazwy wykonawców',
      () {
        final index = <String, String?>{};
        void put(String key, String name) {
          if (key.isEmpty) return;
          index[key] = index.containsKey(key) && index[key] != name
              ? null
              : name;
        }

        for (final song in _songs) {
          final target = song.youTubeTarget;
          for (final artist in [...target.mainArtists, ...target.featArtists]) {
            for (final other in artist.names) {
              put(normalizeForSearch(other), artist.name);
              // Apart from the plain keys, so "A & B" and another artist "A and B" stay found.
              put('&${normalizeWithAnd(other)}', artist.name);
              if (soundtrackArtistKey(other) case final soundtrack?) {
                put('ost:$soundtrack', artist.name);
              }
              if (spacelessNameKey(normalizeForSearch(other)) case final key?) {
                put('~$key', artist.name);
              }
              if (_joinerlessNameKey(normalizeForSearch(other))
                  case final key?) {
                put('-$key', artist.name);
              }
            }
          }
        }
        return index;
      },
    );
    final key = normalizeForSearch(name);
    if (byName.containsKey(key)) return byName[key];
    if (key.isEmpty) return null;
    final withAnd = '&${normalizeWithAnd(name)}';
    if (byName.containsKey(withAnd)) return byName[withAnd];
    final soundtrack = soundtrackArtistKey(name);
    if (soundtrack != null && byName.containsKey('ost:$soundtrack')) {
      return byName['ost:$soundtrack'];
    }
    final spaceless = spacelessNameKey(key);
    if (spaceless == null) return null;
    return byName.containsKey('~$spaceless')
        ? byName['~$spaceless']
        : byName['-$spaceless'];
  }
}

/// [words] (from [from] on) are two or more of [names] one after another, nothing left over:
/// "fisz emade tworzywo" of {"fisz", "emade", "tworzywo", …}.
bool _namesInRow(
  List<String> words,
  Set<String> names, [
  int from = 0,
  int count = 0,
]) {
  if (from == words.length) return count >= 2;
  for (var end = from + 1; end <= words.length; end++) {
    if (names.contains(words.sublist(from, end).join(' ')) &&
        _namesInRow(words, names, end, count + 1)) {
      return true;
    }
  }
  return false;
}

final _wordBreak = RegExp(r'[/_|]');

// Words that only join artists' names, as MusicDatabase's `_CO_CREDIT_WORDS`.
const _joiningWords = {
  'and', 'und', 'et', 'i', 'y', 'і', 'и', 'та', //
  'with', 'feat', 'ft', 'featuring', 'x', 'vs',
};

final _digitsEdge = RegExp(
  r'(?<=\d)(?=[^\W\d]|[^\x00-\x7F])|(?<=[^\W\d]|[^\x00-\x7F])(?=\d)',
);

/// The normalized words of [text], without those only joining artists; a number apart from the
/// letters written with it ("72go" is "72 - go").
Set<String> _nameWords(String text) => {
  for (final word in normalizeForSearch(
    text.replaceAll(_wordBreak, ' '),
  ).replaceAll(_digitsEdge, ' ').split(' '))
    if (word.isNotEmpty && !_joiningWords.contains(word)) word,
};

/// A song's file in the server's music library, as [_SongMatching.findByLibraryFile] compares it.
class _LibraryFile {
  _LibraryFile({
    required this.songId,
    required this.path,
    required this.artist,
    required this.title,
  });

  final int songId;
  final String path;

  /// Its tags.
  final String? artist;
  final String? title;

  ({Set<String> file, Set<String> tags, Set<String> song})? _comparedNames;

  /// The words of the file's name, of its tags (none unless both are there) and of [song]'s
  /// names — with a version's marker and a project, which the song's title leaves out.
  ({Set<String> file, Set<String> tags, Set<String> song}) namesWith(
    CatalogSong song,
  ) => _comparedNames ??= (
    file: _nameWords(path.split('/').last.replaceFirst(_extension, '')),
    tags: (artist ?? '').trim().isEmpty || (title ?? '').trim().isEmpty
        ? const {}
        : _nameWords('$artist $title'),
    song: _nameWords(
      [
        song.artistLabel,
        song.title,
        ?song.version?.marker,
        ?song.project,
      ].join(' '),
    ),
  );

  static final _extension = RegExp(r'\.[^.]*$');
}

/// What a YouTube video's title and channel name ([_SongMatching.readVideo]).
typedef VideoReading = ({int? songId, String title, String artist});

/// An isolate with music.db and its name indexes, reading videos' titles. Kept for a while after
/// the last question: getting ready takes seconds, and one search is often followed by another.
class _VideoReader {
  _VideoReader(String musicDb, String filesDb, this.database) {
    _answers.listen(_answered);
    unawaited(_start(musicDb, filesDb));
  }

  /// The music.db file it read ([_SongMatching._nameMatchesDatabase]).
  final String? database;

  static const _keptFor = Duration(minutes: 2);

  final _answers = ReceivePort();
  final _questions = Completer<SendPort>();
  final _waiting = <int, Completer<List<VideoReading>>>{};
  var _asked = 0;
  Isolate? _isolate;
  bool closed = false;

  Future<void> _start(String musicDb, String filesDb) async {
    try {
      final isolate = await Isolate.spawn(
        _run,
        (_answers.sendPort, musicDb, filesDb),
        onError: _answers.sendPort,
        onExit: _answers.sendPort,
      );
      if (closed) return isolate.kill(priority: Isolate.immediate);
      _isolate = isolate;
    } catch (e) {
      close(e);
    }
  }

  Future<List<VideoReading>> read(
    List<({String title, String channel})> videos,
  ) {
    final id = _asked++;
    final answer = _waiting[id] = Completer<List<VideoReading>>();
    _questions.future.then((port) => port.send((id, videos)));
    return answer.future;
  }

  void _answered(Object? message) {
    switch (message) {
      case final SendPort port:
        _questions.complete(port);
      case (final int id, final List<VideoReading> readings):
        _waiting.remove(id)?.complete(readings);
      // An uncaught error, or `null` when the isolate ended.
      default:
        close(message is List ? message.first : 'the isolate ended');
    }
  }

  void close([Object? error]) {
    if (closed) return;
    closed = true;
    _answers.close();
    _isolate?.kill(priority: Isolate.immediate);
    for (final answer in _waiting.values) {
      answer.completeError(error ?? 'closed');
    }
    _waiting.clear();
  }

  static Future<void> _run((SendPort, String, String) start) async {
    final (answers, musicDb, filesDb) = start;
    final questions = ReceivePort();
    final catalog = SongCatalog._matching(DatabaseSync())
      .._use(await _CatalogReader._readCatalog(musicDb, filesDb));
    // Builds the indexes: a title no step knows goes through all of them.
    catalog._readVideoNow('zzqx vvkw - qqzx wwkv', 'zzqx');
    answers.send(questions.sendPort);
    // Ends the isolate, which tells [_answered].
    var idle = Timer(_keptFor, questions.close);
    await for (final message in questions) {
      final (id, videos) =
          message as (int, List<({String title, String channel})>);
      idle.cancel();
      answers.send((
        id,
        [for (final v in videos) catalog._readVideoNow(v.title, v.channel)],
      ));
      idle = Timer(_keptFor, questions.close);
    }
  }
}
