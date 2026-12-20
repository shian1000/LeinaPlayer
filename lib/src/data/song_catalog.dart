import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../l10n.dart';
import 'cover_credit.dart';
import 'database_sync.dart';
import 'feat_credit.dart';
import 'language_codes.dart';
import 'latin_names.dart';
import 'lyrics_transliteration.dart';
import 'playlist_library.dart';
import 'project_names.dart';
import 'recording_trims.dart';
import 'recordings.dart';
import 'song_requests.dart';
import 'soundtrack_works.dart';
import 'text_normalizer.dart';
import 'version_names.dart';
import 'youtube_matcher.dart';
import 'youtube_playlist.dart';
import 'perf_log.dart';

/// What song search can look at, chosen with the filter icon on the Wyszukaj tab.
enum SearchField {
  title,

  /// Main and additional (`additional_song_artists`) artists, including their other names
  /// (`artists.synonyms`, e.g. channel names).
  artist,
  album,

  /// `songs.genre`, each of its genres.
  genre,

  /// The song's year, its album's when that differs (`albums.year`) and their decades in
  /// every app language ("Lata 90.", "90s", "1990s").
  year,
  language,

  /// `artists.origin` of all the song's artists ("Kraj - Region - Miasto").
  origin,

  /// The names of the moods the song is in (global and the user's own; see
  /// [SongCatalog.setMoodNames]), so typing a mood lists its songs.
  mood;

  String get label => switch (this) {
    title => l10n.songCatalogFieldTitle,
    artist => l10n.songCatalogFieldArtist,
    album => l10n.songCatalogFieldAlbum,
    genre => l10n.songCatalogFieldGenre,
    year => l10n.songCatalogFieldYear,
    language => l10n.songCatalogFieldLanguage,
    origin => l10n.songCatalogFieldOrigin,
    mood => l10n.songCatalogFieldMood,
  };

  static const defaults = {title, artist, album, mood};
}

/// How well a (normalized) title matches the (normalized) query, lower is better: exact title,
/// then title starting with the query, then title containing it, then anything else (the query
/// matched other fields). Shared by MusicDatabase and phone results so they sort the same way.
int titleMatchRank(String normalizedTitle, String normalizedQuery) {
  if (normalizedTitle == normalizedQuery) return 0;
  if (normalizedTitle.startsWith(normalizedQuery)) return 1;
  if (normalizedTitle.contains(normalizedQuery)) return 2;
  return 3;
}

/// What MusicDatabase knows about a song on YouTube (`songs.youtube_video_id`).
enum YouTubeLink {
  /// A video id is stored.
  linked,

  /// Nothing stored — the song may still be found by searching YouTube.
  unknown,

  /// Marked by hand as not on YouTube at all (MusicDatabase's `NO_VIDEO_SENTINEL`, "N/A").
  notOnYouTube,

  /// Not stored, and the phone searched YouTube lately without finding it
  /// (`YouTubeLibrary.notFoundSong` / `notFoundTrack`); a tap searches again.
  notFound,
}

/// YouTube links of a song the user set by hand in "Informacje o utworze" — sent to MusicDatabase
/// as field corrections (`Outbox.correctField`), and used on the phone meanwhile
/// ([CatalogSong.withUserLinks]). `null` leaves music.db's value; otherwise the value as music.db
/// would store it: a video id, "" (no link) or, for [video] only, "N/A".
class UserYouTubeLinks {
  const UserYouTubeLinks({this.video, this.musicVideo});

  /// For `songs.youtube_video_id`.
  final String? video;

  /// For `songs.music_video_youtube_id`.
  final String? musicVideo;

  @override
  bool operator ==(Object other) =>
      other is UserYouTubeLinks &&
      other.video == video &&
      other.musicVideo == musicVideo;

  @override
  int get hashCode => Object.hash(video, musicVideo);
}

/// The song's audio file in the music library on MusicDatabase's server: a row of the
/// downloaded `files.db` (MusicDatabase's `files_index.py`), played over HTTP as
/// `GET /library/<id>` (hand-off `musicdatabase-server-files.md`).
class ServerFile {
  const ServerFile({required this.id, required this.path, this.duration});

  /// `files.id`; never reused for another file.
  final int id;

  /// Relative to the library folder, with `/` separators ("Artist/Album/01 Song.mp3").
  final String path;

  /// `files.duration_s`; `null` when the index couldn't read it.
  final Duration? duration;

  String get fileName => path.split('/').last;
}

/// What a row of `songs` is (`songs.kind`, hand-off `musicdatabase-song-kind.md`).
enum SongKind {
  /// An ordinary song: `NULL`, and any value the phone doesn't know yet (MusicDatabase may add
  /// some, e.g. a live set).
  song,

  /// `'full_album'`: a whole album in one recording (a "full album" video, the album in one
  /// file) — filed under the album it plays. Left out of the radio, Odkrywaj and other
  /// automatic picks.
  fullAlbum;

  static SongKind of(Object? value) =>
      value == fullAlbumValue ? fullAlbum : song;

  /// `songs.kind` of a [fullAlbum].
  static const fullAlbumValue = 'full_album';
}

/// The genres in `songs.genre`: comma-separated, the main one first, each once.
List<String> genresOf(String? genre) => [
  ...{
    for (final part in (genre ?? '').split(','))
      if (part.trim() case final name when name.isNotEmpty) name,
  },
];

/// The artists in a song's label ("A, B feat. C" → A, B, C).
List<String> artistNamesOf(String label) => [
  ...{
    for (final part in label.split(
      RegExp(r',| feat\. | ft\. | & ', caseSensitive: false),
    ))
      if (part.trim() case final name when name.isNotEmpty) name,
  },
];

typedef _SearchNames = ({
  String? titleLatin,
  String? albumLatin,
  int? albumYear,
  List<String> artistNames,
  List<String> synonyms,
  List<String> origins,
});

/// One row of MusicDatabase's `songs` table, with its artists already joined in.
class CatalogSong {
  CatalogSong({
    required this.id,
    required this.title,
    required this.artistLabel,
    this.album,
    this.albumId,
    this.year,
    this.language,
    String? genre,
    this.kind = SongKind.song,
    String? youtubeVideoId,
    String? musicVideoId,
    this.spotifyTrackId,
    MatchTarget? youTubeTarget,
    List<String> artistNames = const [],
    List<String> origins = const [],
    List<String> synonyms = const [],
    String? titleLatin,
    String? albumLatin,
    int? albumYear,
    this.artistLatin,
    this.otherTitles = const [],
    this.coverOf,
    this.version,
    this.project,
    this.serverFile,
    this.keptOffShowcase = false,
    this.albumPosition,
    this.artistIds = const [],
    this.guestArtistIds = const [],
  }) : countries = [
         ...{
           for (final origin in origins)
             if (origin.split(' - ').first.trim() case final country
                 when country.isNotEmpty)
               country,
         },
       ],
       genres = genresOf(genre),
       titleLatin = latinFormOf(title, titleLatin),
       albumLatin = latinFormOf(album, albumLatin),
       youTubeTarget =
           youTubeTarget ??
           MatchTarget(
             title: title,
             mainArtists: [MatchArtist(artistLabel)],
             fullAlbum: kind == SongKind.fullAlbum,
             coverOf: coverOf?.name,
             version: version?.marker,
             live: version?.kind == VersionKind.live,
             album: album,
           ),
       youtubeVideoId = _videoIdOf(youtubeVideoId),
       youTube = _youTubeLinkOf(youtubeVideoId),
       musicVideoId = _videoIdOf(musicVideoId),
       userLinks = null,
       _fromMusicDb = null,
       _names = (
         titleLatin: titleLatin,
         albumLatin: albumLatin,
         albumYear: albumYear,
         artistNames: artistNames,
         synonyms: synonyms,
         origins: origins,
       );

  /// [song] with the YouTube links the user set on the phone ([links]) in place of music.db's.
  CatalogSong._withUserLinks(CatalogSong song, UserYouTubeLinks links)
    : id = song.id,
      title = song.title,
      artistLabel = song.artistLabel,
      album = song.album,
      albumId = song.albumId,
      titleLatin = song.titleLatin,
      artistLatin = song.artistLatin,
      otherTitles = song.otherTitles,
      coverOf = song.coverOf,
      version = song.version,
      project = song.project,
      albumLatin = song.albumLatin,
      year = song.year,
      language = song.language,
      genres = song.genres,
      kind = song.kind,
      countries = song.countries,
      youtubeVideoId = links.video == null
          ? song.youtubeVideoId
          : _videoIdOf(links.video),
      youTube = links.video == null
          ? song.youTube
          : _youTubeLinkOf(links.video),
      musicVideoId = links.musicVideo == null
          ? song.musicVideoId
          : _videoIdOf(links.musicVideo),
      spotifyTrackId = song.spotifyTrackId,
      serverFile = song.serverFile,
      keptOffShowcase = song.keptOffShowcase,
      albumPosition = song.albumPosition,
      artistIds = song.artistIds,
      guestArtistIds = song.guestArtistIds,
      youTubeTarget = song.youTubeTarget,
      userLinks = links,
      _fromMusicDb = song,
      _names = null;

  static String? _videoIdOf(String? value) =>
      const {null, '', 'N/A'}.contains(value) ? null : value;

  static YouTubeLink _youTubeLinkOf(String? value) => switch (value) {
    null || '' => YouTubeLink.unknown,
    'N/A' => YouTubeLink.notOnYouTube,
    _ => YouTubeLink.linked,
  };

  /// The song with the user's own YouTube links in place of music.db's, or as music.db has it
  /// with `null`.
  CatalogSong withUserLinks(UserYouTubeLinks? links) {
    final song = fromMusicDb;
    return links == null ? song : CatalogSong._withUserLinks(song, links);
  }

  /// The song as music.db has it, without [userLinks].
  CatalogSong get fromMusicDb => _fromMusicDb ?? this;
  final CatalogSong? _fromMusicDb;

  /// [SongCatalog._titleCoresOf], worked out once: three of the catalog's name indexes are
  /// built from it, and each working it out again cost ~1.5 s on the Huawei (39k songs).
  late final List<String> _titleCores =
      _fromMusicDb?._titleCores ?? SongCatalog._workOutTitleCores(this);

  /// The YouTube links the user set in "Informacje o utworze", used in place of music.db's
  /// until a downloaded music.db changes the value they correct; `null` for music.db's own.
  final UserYouTubeLinks? userLinks;

  final int id;
  final String title;

  /// music.db's `artists.id` of its main artists (`songs.artist_id` first, then the
  /// `additional_song_artists` of role `main`) — the artist page's key, names drift.
  final List<int> artistIds;

  /// `additional_song_artists` of role `feat`: the artists who are guests on it.
  final List<int> guestArtistIds;

  /// Main artist(s), then featured ones: "A, B feat. C".
  final String artistLabel;
  final String? album;

  /// `songs.album_id`: the `albums` row of [album], telling apart albums that share a title
  /// ("Home" of Rudimental and of The Ting Tings); `null` before music.db has the column.
  final int? albumId;

  /// The Latin form of [title] (`songs.title_latin`), when the title is in another alphabet.
  final String? titleLatin;

  /// [artistLabel] with each artist's Latin form (`artists.name_latin`, else a Latin synonym),
  /// when some artist is in another alphabet and all of them have one.
  final String? artistLatin;

  /// The Latin form of [album] (`albums.title_latin` of `songs.album_id`).
  final String? albumLatin;

  /// `songs.other_titles` (MusicDatabase's migration 0023): the title in other languages, a
  /// wrong title people know it by. [SongCatalog.findByName] counts them (with [titleLatin]) after
  /// the song's own title; empty before the column.
  final List<String> otherTitles;

  /// What this song is a cover of, `null` for most songs. A covered artist is never one of
  /// its artists: [artistLabel] stays the performer.
  final CoverOf? coverOf;

  /// What kind of version of another song this row is (live, a remix…), `null` for most songs
  /// (and before music.db has the columns). [title] stays without the marker.
  final SongVersion? version;

  /// The name of the project this recording was made for (`songs.project_id`, MusicDatabase's
  /// migration 0019: Tiny Desk, Męskie Granie), `null` for most songs and before the column.
  /// [title] and [artistLabel] stay without it.
  final String? project;
  final int? year;
  final String? language;

  /// `songs.genre` split into its genres, the main one first; empty without one (or before
  /// music.db has the column — hand-off `musicdatabase-genres.md`).
  final List<String> genres;

  /// `songs.kind`: an ordinary song, or a whole album in one recording.
  final SongKind kind;

  bool get isFullAlbum => kind == SongKind.fullAlbum;

  /// Where it is on its album, to sort an album's songs: disc × 1000 + track (music.db's
  /// `songs.disc_number` / `track_number`, MusicDatabase's migration 0007); `null` when not known.
  final int? albumPosition;

  /// One of its artists, main or featured, is marked `artists.showcase_hidden`: the owner keeps
  /// it off the rows the phone fills by itself (`showcase.dart`); always false before music.db
  /// has the column (hand-off `musicdatabase-showcase-artists.md`).
  final bool keptOffShowcase;

  /// The countries its artists come from: the first part of each `artists.origin` ("Kraj -
  /// Region - Miasto"), for Wyszukaj's "Przeglądaj".
  final List<String> countries;

  /// Set only when [youTube] is [YouTubeLink.linked].
  final String? youtubeVideoId;

  /// `songs.youtube_video_id` as stored: the video id, "N/A" or `null`.
  String? get youtubeValue =>
      youtubeVideoId ?? (youTube == YouTubeLink.notOnYouTube ? 'N/A' : null);

  /// The song's music video (`songs.music_video_youtube_id`), when it has one apart from
  /// [youtubeVideoId] — which is the audio the phone plays. Only opened in YouTube.
  final String? musicVideoId;

  /// The song's Spotify track, when MusicDatabase's `spotify_url` (set by hand) is a track page —
  /// it may also be an album page, which isn't the song.
  final String? spotifyTrackId;
  final YouTubeLink youTube;

  /// The song's file on MusicDatabase's server (`files.db`), `null` when it has none or the
  /// server shares no `files.db`.
  final ServerFile? serverFile;

  /// What to look for when the phone searches YouTube for this song itself.
  final MatchTarget youTubeTarget;

  /// The names the texts below are made from, as music.db gives them; `null` with
  /// [_fromMusicDb], which has the texts. The texts are made on first use: normalizing every
  /// song's names as music.db loaded held the restored queue up for seconds on a slow phone.
  final _SearchNames? _names;

  String get _normalizedTitle =>
      _fromMusicDb?._normalizedTitle ??
      (_preparedTitle ??= normalizeForSearch(title));

  /// [_normalizedTitle] once worked out, here or by [SongCatalog.prepareSearch].
  String? _preparedTitle;

  /// [title] as search compares it ([normalizeForSearch]), worked out once.
  String get searchTitle => _normalizedTitle;

  /// [title] normalized, and without a remaster named after a dash ("Beautiful World -2021
  /// Remastered" — [remasterSuffix]): music.db's older rows still hold it (MusicDatabase cuts it
  /// now), and it never makes another recording. For the title indexes only.
  List<String> get _ownTitleKeys {
    final bare = title.replaceFirst(remasterSuffix, '');
    return bare == title || bare.trim().isEmpty
        ? [_normalizedTitle]
        : [_normalizedTitle, normalizeForSearch(bare)];
  }

  /// [title], [titleLatin] and [otherTitles], normalized, each once.
  Set<String> get _normalizedTitles => {
    ..._ownTitleKeys,
    for (final other in [?titleLatin, ...otherTitles])
      normalizeForSearch(other),
  }..remove('');

  /// Every name the song's artists go by (label, each artist, synonyms), normalized — for
  /// matching a file's "artist" against this song in [SongCatalog.findExact].
  late final Set<String> _normalizedArtists =
      _fromMusicDb?._normalizedArtists ?? _artistTexts(_names!);

  /// The names the song's artists' names start with before a joining "i", "and", "&" or "+"
  /// ("krzysztof klenczon" of "Krzysztof Klenczon I Trzy Korony"), normalized, without a
  /// leading "The" — for [SongCatalog._byLeadArtist].
  late final Set<String> _leadArtistKeys =
      _fromMusicDb?._leadArtistKeys ??
      {
        for (final name in {artistLabel, ..._names!.artistNames})
          if (_bandJoin.firstMatch(name) case final m?)
            if (SongCatalog._withoutThe(normalizeForSearch(m.group(1)))
                case final key when key.isNotEmpty)
              key,
      };

  static final _bandJoin = RegExp(
    r'^(.+?)\s+(?:i|and|und|et|y|и|і|та|&|\+)\s+\S',
    caseSensitive: false,
  );

  // `artists.synonyms` is comma-separated: "Tiesto, DJ TI¨STO" is two names, and only one of
  // them matches a credit naming "Tiësto" (#1439 "Secrets").
  // Each name also with "&" / "+" read as "and" ([normalizeWithAnd]).
  Set<String> _artistTexts(_SearchNames names) => {
    for (final name in [
      artistLabel,
      ...names.artistNames,
      for (final synonyms in names.synonyms) ...[
        synonyms,
        ...synonyms.split(','),
      ],
    ]) ...[normalizeForSearch(name), normalizeWithAnd(name)],
  }..remove('');

  /// Normalized text of each [SearchField], indexed by `SearchField.index`.
  List<String> get _fieldTexts =>
      _fromMusicDb?._fieldTexts ??
      (_preparedFieldTexts ??= _fieldTextsOf(
        _fieldSource,
        languageText(language),
        yearText(year, _names!.albumYear),
      ));

  /// [_fieldTexts] once worked out, here or by [SongCatalog.prepareSearch].
  List<String>? _preparedFieldTexts;

  /// What [_fieldTexts] are made of, plain values an isolate can be sent.
  _FieldSource get _fieldSource => (
    title: title,
    titleLatin: _names!.titleLatin,
    coverText: coverOf?.searchText,
    versionMarker: version?.marker,
    otherTitles: otherTitles,
    project: project,
    artistLabel: artistLabel,
    artistNames: _names.artistNames,
    synonyms: _names.synonyms,
    artistLatin: artistLatin,
    album: album,
    albumLatin: _names.albumLatin,
    genres: genres,
    origins: _names.origins,
  );

  /// [source]'s text per field; [language] and [year] are the song's already normalized
  /// ([languageText], [yearText]).
  static List<String> _fieldTextsOf(
    _FieldSource source,
    String language,
    String year,
  ) => [
    for (final field in SearchField.values)
      switch (field) {
        // Normalized once for all the songs sharing a value.
        SearchField.language => language,
        SearchField.year => year,
        _ => normalizeForSearch(switch (field) {
          SearchField.title => [
            source.title,
            ?source.titleLatin,
            ?source.coverText,
            ?source.versionMarker,
            ...source.otherTitles,
            // "Tiny Desk" finds the song's Tiny Desk recording (user's choice: part of the title).
            ?source.project,
          ].join(' '),
          SearchField.artist => [
            if (source.artistNames.isEmpty)
              source.artistLabel
            else
              ...source.artistNames,
            ...source.synonyms,
            ?source.artistLatin,
          ].join(' '),
          SearchField.album =>
            source.album == null
                ? null
                : [source.album, ?source.albumLatin].join(' '),
          SearchField.genre => source.genres.join(' '),
          SearchField.origin => source.origins.join(' '),
          // Moods change while the song doesn't: SongCatalog adds them when searching.
          SearchField.mood || SearchField.language || SearchField.year => null,
        }),
      },
  ];

  /// A `songs.language` value as search compares it. A few hundred values for all the songs,
  /// each naming its languages in every language of the app: worked out per song it was most
  /// of the first search's time.
  static String languageText(String? language) => _languageTexts[language] ??=
      normalizeForSearch(languageSearchText(language));

  static final _languageTexts = <String?, String>{};

  /// [year] and [albumYear] (when it differs) as search compares them, each with its decade
  /// as the app names it in every language ("lata 90", "90s") and as "1990s".
  static String yearText(int? year, int? albumYear) =>
      _yearTexts[(year, albumYear)] ??= normalizeForSearch(
        [
          for (final y in {?year, ?albumYear}) ...[
            '$y',
            '${y - y % 10}s',
            '${(y % 100 - y % 10).toString().padLeft(2, '0')}s',
            for (final texts in _allTexts)
              texts.searchScreenDecade(y % 100 - y % 10),
          ],
        ].join(' '),
      );

  static final _yearTexts = <(int?, int?), String>{};

  static final _allTexts = [
    for (final locale in AppLocalizations.supportedLocales)
      lookupAppLocalizations(locale),
  ];

  static String _joinFields(List<String> texts, Set<SearchField> fields) => [
    for (final field in SearchField.values)
      if (fields.contains(field) && texts[field.index].isNotEmpty)
        texts[field.index],
  ].join(' ');

  /// The text [SongCatalog.search] looks for a query's words in: [texts] of [fields], and
  /// the names of the song's moods when they're searched.
  static String _searchTextOf(
    List<String> texts,
    Set<SearchField> fields,
    String? moodNames,
  ) => moodNames == null
      ? _joinFields(texts, fields)
      : '${_joinFields(texts, fields)} ${normalizeForSearch(moodNames)}';
}

typedef _FieldSource = ({
  String title,
  String? titleLatin,
  String? coverText,
  String? versionMarker,
  List<String> otherTitles,
  String? project,
  String artistLabel,
  List<String> artistNames,
  List<String> synonyms,
  String? artistLatin,
  String? album,
  String? albumLatin,
  List<String> genres,
  List<String> origins,
});

enum CatalogStatus { notLoaded, loading, ready, noDatabase, error }

/// One row of music.db's `artists`, for the artist page.
class CatalogArtist {
  const CatalogArtist({
    required this.id,
    required this.name,
    this.nameLatin,
    this.origin,
    this.synonyms = const [],
  });

  final int id;
  final String name;

  /// `artists.name_latin`; `null` before MusicDatabase's Latin forms or when not set.
  final String? nameLatin;

  /// `artists.origin`: "Kraj - Region - Miasto".
  final String? origin;

  /// `artists.synonyms`, split at commas: other names, often channel names.
  final List<String> synonyms;

  /// [name], [nameLatin] and [synonyms], each once.
  List<String> get allNames => [
    ...{name, ?nameLatin, ...synonyms},
  ];
}

/// One row of music.db's `albums` (MusicDatabase's migration 0005).
class CatalogAlbum {
  const CatalogAlbum({
    required this.id,
    required this.title,
    this.titleLatin,
    this.artistId,
    this.year,
    this.type,
  });

  final int id;
  final String title;
  final String? titleLatin;

  /// `null`: various artists (a compilation or a soundtrack).
  final int? artistId;
  final int? year;

  /// `album`, `ep`, `single`, `compilation`, `soundtrack`; `null` when not known.
  final String? type;
}

/// What [SongCatalog] reads from music.db and files.db at once.
typedef _CatalogRead = ({
  List<CatalogSong> songs,
  BadVideos badVideos,
  Map<String, int> additionalVideos,
  Map<String, Duration> videoDurations,
  Map<RecordingKey, RecordingTrim> trims,
  List<Project> projects,
  SoundtrackWorks works,
  RejectedSongRequests rejected,
  SettledSongRequests settled,
  Map<int, int?> idChanges,
  Map<String, Map<String, String>> latinAlternatives,
  Map<int, CatalogArtist> artists,
  Map<int, CatalogAlbum> albums,
  String? filesError,
});

/// Read-only, in-memory copy of the songs in the downloaded `music.db`, for search.
///
/// The whole table is loaded once (a few thousand rows) and filtered in Dart, which keeps every
/// keystroke cheap on the old test phone and lets search use the same normalization as
/// MusicDatabase instead of SQLite's ASCII-only `LIKE`. The file is opened read-only and closed
/// right after reading, so [DatabaseSync] can swap it at any time; a finished download triggers
/// a reload.
/// YouTube videos MusicDatabase found bad (music.db's `bad_youtube_videos`, its handoff
/// `bad-videos-for-musicdatabaseapp.md`): [everySong] are removed or don't play (treated like a
/// video YouTube removed), [forSong] are wrong for that `songs.id` only.
class BadVideos {
  const BadVideos({this.everySong = const {}, this.forSong = const {}});

  static const none = BadVideos();

  final Set<String> everySong;
  final Map<int, Set<String>> forSong;

  bool isWrongFor(int songId, String videoId) =>
      forSong[songId]?.contains(videoId) ?? false;
}

class SongCatalog extends ChangeNotifier {
  /// [nameMatchesBuild] tells this build's [findByName] answers kept on disk from another
  /// build's (whose matching may differ); empty keeps them in memory only.
  SongCatalog(
    this._sync, {
    this.nameMatchesBuild = const String.fromEnvironment('BUILD_TIME'),
  }) {
    _sync.addListener(_onSyncChanged);
    _loadSearchFields();
  }

  /// Only answers [findByName] in [_matchInBackground]'s isolate: no listener, no settings
  /// (a background isolate has no plugins).
  SongCatalog._matching(this._sync) : nameMatchesBuild = '';

  final String nameMatchesBuild;

  static const _searchFieldsKey = 'search.fields';

  final DatabaseSync _sync;

  CatalogStatus _status = CatalogStatus.notLoaded;
  List<CatalogSong> _songs = const [];
  DateTime? _loadedSyncTime;
  String? _loadedFiles;
  Future<void>? _loading;

  Set<SearchField> _searchFields = SearchField.defaults;

  /// Each song's searchable text per set of fields searched ([_searchFields], a dynamic
  /// playlist's, albums'), rebuilt only when the songs or the moods change rather than on every
  /// keystroke; `null` drops them all.
  Map<String, _SearchTexts>? _searchTexts;

  String Function(int songId)? _moodNames;

  /// Where [SearchField.mood] gets the names of the moods a song is in.
  void setMoodNames(String Function(int songId) moodNames) {
    _moodNames = moodNames;
    _searchTexts = null;
    _moodsVersion++;
  }

  /// Counts mood changes, so texts prepared with older mood names aren't used.
  int _moodsVersion = 0;

  List<PlaylistTrack> Function(String query)? _moodTracks;

  /// Where [moodTracksFor] gets its songs.
  void setMoodTracks(List<PlaylistTrack> Function(String query) moodTracks) =>
      _moodTracks = moodTracks;

  /// Songs not in music.db that moods hold, for [query] (`SearchField.mood`).
  List<PlaylistTrack> moodTracksFor(String query) =>
      _moodTracks?.call(query) ?? const [];

  /// A mood was made, renamed or got other songs: search sees it from the next keystroke.
  /// With [songIds] (the songs whose mood names changed) only their texts are worked out
  /// again; without, all of them, on the next search (~0.2 s on the Huawei, 39k songs).
  void moodsChanged([Set<int>? songIds]) {
    _moodsVersion++;
    final cached = _searchTexts;
    if (songIds == null || cached == null || songIds.length > 5000) {
      _searchTexts = null;
      return;
    }
    if (songIds.isEmpty) return;
    final moodNames = _moodNames;
    final positions = _positionOfId ??= {
      for (var i = 0; i < _songs.length; i++) _songs[i].id: i,
    };
    for (final texts in cached.values) {
      texts.lastQuery = null;
      texts.lastHits = const [];
      if (!texts.fields.contains(SearchField.mood)) continue;
      for (final id in songIds) {
        final i = positions[id];
        if (i == null || i >= texts.texts.length) continue;
        texts.texts[i] = CatalogSong._searchTextOf(
          _songs[i]._fieldTexts,
          texts.fields,
          moodNames?.call(id),
        );
      }
    }
  }

  /// Each song's place in [_songs], by id, for [moodsChanged].
  Map<int, int>? _positionOfId;

  CatalogStatus get status => _status;

  BadVideos _badVideos = BadVideos.none;

  /// Videos MusicDatabase found bad (`bad_youtube_videos`).
  BadVideos get badVideos => _badVideos;

  Map<String, Duration> _videoDurations = const {};

  /// How long YouTube video [videoId] is, as MusicDatabase asked YouTube
  /// (`youtube_video_durations`, hand-off `video-durations-for-musicdatabaseapp.md`); `null`:
  /// unknown — a live stream, a gone video, one not asked about yet, or an older music.db.
  Duration? videoDuration(String? videoId) =>
      videoId == null ? null : _videoDurations[videoId];

  Map<RecordingKey, RecordingTrim> _trims = const {};

  /// Where MusicDatabase says [recording]'s music starts and ends: music.db's
  /// `youtube_video_trims` for a video, files.db's `file_trims` for a server file (hand-off
  /// `musicdatabase-recording-trims.md`); `null` when it has none.
  RecordingTrim? recordingTrim(RecordingKey recording) => _trims[recording];

  /// music.db's `projects` dictionary, for reading the project a name says it's from
  /// ([findByName]); empty before MusicDatabase's migration 0019.
  List<Project> _projects = const [];

  /// The films, games and anime a song may be credited to instead of who sings it
  /// (`soundtrack_works` and `"<work> OST"` albums), for [findByName]'s last step.
  SoundtrackWorks _soundtrackWorks = SoundtrackWorks.none;

  /// [_soundtrackWorks], for a song's radio (the same film, game or anime).
  SoundtrackWorks get soundtrackWorks => _soundtrackWorks;

  Map<String, int> _additionalVideos = const {};

  /// Other uploads of the same recording MusicDatabase knows (`additional_youtube_videos`,
  /// hand-off `additional-videos-for-musicdatabaseapp.md`), by video id: the song id. Only for
  /// recognising a video ([findByYouTubeId]), never a song's link.
  Map<String, int> get additionalVideos =>
      UnmodifiableMapView(_additionalVideos);

  RejectedSongRequests _rejectedSongRequests = RejectedSongRequests.none;

  /// Songs MusicDatabase's owner doesn't want added (`rejected_song_requests`): not asked for
  /// again ([SongRequest]).
  RejectedSongRequests get rejectedSongRequests => _rejectedSongRequests;

  SettledSongRequests _settledSongRequests = SettledSongRequests.none;

  /// The song MusicDatabase settled a request with these names, YouTube video or Spotify track
  /// as (`settled_song_requests`): the request's artist and title first, then the video (not
  /// one MusicDatabase marked wrong for that song), then the Spotify track; `null` for none, or
  /// a song gone since. [SongRequest.unknownArtist] counts as no artist, as in a request.
  CatalogSong? findSettledRequest({
    required String title,
    String? artist,
    String? videoId,
    String? spotifyTrackId,
  }) {
    final settled = _settledSongRequests;
    final byVideo = videoId == null ? null : settled.videos[videoId];
    final id =
        settled.keys[songRequestKey(
          artist == SongRequest.unknownArtist ? null : artist,
          title,
        )] ??
        (byVideo == null || _badVideos.isWrongFor(byVideo, videoId!)
            ? null
            : byVideo) ??
        (spotifyTrackId == null ? null : settled.spotifyTracks[spotifyTrackId]);
    return id == null ? null : current(id);
  }

  Map<String, Map<String, String>> _latinAlternatives = const {};

  /// Latin forms of names by a method other than music.db's usual one, by method
  /// ("uk-slavic") and the name itself — an artist's or a song's whole artist label
  /// ([CatalogSong.artistLabel]): what "Alternatywne metody transliteracji" shows instead
  /// (`latinNamesOf`).
  Map<String, Map<String, String>> get latinAlternatives => _latinAlternatives;

  /// Which copies of music.db and files.db the songs were read from
  /// ([DatabaseSync.fileVersion]); changes only when another file was read, not on every sync.
  String? get loadedDatabase => _loadedFiles;
  int get songCount => _songs.length;

  /// Every song of music.db, in no particular order (Odkrywaj picks from them).
  List<CatalogSong> get songs => UnmodifiableListView(_songs);

  /// [compute]'s result over [songs], worked out once per music.db read and kept under [key]:
  /// for what screens show from all the songs, which `build` would otherwise work out again on
  /// every rebuild (~0.3 s each on the Huawei, 23k songs — Wyszukaj's "Przeglądaj", Home's
  /// "Nowe w bazie").
  T derived<T>(Object key, T Function(List<CatalogSong> songs) compute) =>
      (_derived[key] ??= PerfLog.span('derived $key', () => compute(songs)))
          as T;

  Map<Object, Object?> _derived = {};

  /// [derived] for work done in the background (an isolate): the future is kept under [key]
  /// once per music.db read; one that failed is dropped, so the next call tries again.
  Future<T> derivedLater<T>(
    Object key,
    Future<T> Function(List<CatalogSong> songs) compute,
  ) {
    final derived = _derived;
    final kept = derived[key];
    if (kept is Future<T>) return kept;
    final future = compute(songs);
    derived[key] = future;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(derived[key], future)) derived.remove(key);
      },
    );
    return future;
  }

  /// Fields the search looks at; never empty.
  Set<SearchField> get searchFields => _searchFields;

  Future<void> _loadSearchFields() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getStringList(
        _searchFieldsKey,
      );
      final fields = {
        for (final name in stored ?? const <String>[])
          ...SearchField.values.where((f) => f.name == name),
      };
      // Saved before moods could be searched, unchanged from the defaults then.
      if (setEquals(fields, const {
        SearchField.title,
        SearchField.artist,
        SearchField.album,
      })) {
        fields.add(SearchField.mood);
      }
      if (fields.isNotEmpty) {
        _searchFields = fields;
        _searchTexts = null;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Loading search fields failed: $e');
    }
  }

  /// Changes which fields search looks at; an empty set is ignored (search needs at least one).
  Future<void> setSearchFields(Set<SearchField> fields) async {
    if (fields.isEmpty) return;
    _searchFields = Set.unmodifiable(fields);
    _searchTexts = null;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _searchFieldsKey,
      [for (final f in fields) f.name],
    );
  }

  /// Loads the catalog unless it's already loaded or loading.
  Future<void> ensureLoaded() {
    if (_status == CatalogStatus.ready || _status == CatalogStatus.noDatabase) {
      return Future.value();
    }
    return _loading ??= _load();
  }

  Future<void> _load() =>
      PerfLog.spanAsync('music.db: wczytanie katalogu', _loadNow);

  Future<void> _loadNow() async {
    _status = CatalogStatus.loading;
    notifyListeners();
    try {
      final syncTime = _sync.lastSync;
      // Before reading: a file swapped during the read is then read again.
      final files = await _filesVersion();
      final file = await _sync.localFile('music.db');
      if (!await file.exists()) {
        _songs = const [];
        _badVideos = BadVideos.none;
        _additionalVideos = const {};
        _videoDurations = const {};
        _trims = const {};
        _projects = const [];
        _soundtrackWorks = SoundtrackWorks.none;
        _rejectedSongRequests = RejectedSongRequests.none;
        _settledSongRequests = SettledSongRequests.none;
        _artists = const {};
        _albums = const {};
        _status = CatalogStatus.noDatabase;
      } else {
        final filesDb = (await _sync.localFile('files.db')).path;
        final read = await PerfLog.spanAsync(
          'music.db: odczyt w isolate',
          () => _readInBackground(file.path, filesDb),
        );
        // Logged here: a background isolate's debugPrint doesn't reach the error log.
        if (read.filesError case final error?) {
          debugPrint('Reading files.db failed: $error');
        }
        final stat = await file.stat();
        final databaseId =
            '${stat.modified.millisecondsSinceEpoch}:${stat.size}';
        final nameMatches = await _readNameMatches(databaseId);
        // All at once, with the indexes below: a search between two awaits would otherwise
        // read the new songs through the old search texts.
        _use(read);
        _nameMatches = nameMatches;
        _nameMatchesDatabase = databaseId;
        _musicDbPath = file.path;
        _searchTexts = null;
        _byTitle = null;
        _byMarkedTitle = null;
        _byEveryTitle = null;
        _byEveryMarkedTitle = null;
        _artistByName = null;
        _titleCoreIndex = null;
        _looseTitleCoreIndex = null;
        _spacelessTitleCoreIndex = null;
        _songsByArtist = null;
        _titleHalfIndex = null;
        _byYouTubeId = null;
        _byId = null;
        _positionOfId = null;
        _versionsByOriginal = null;
        _status = CatalogStatus.ready;
      }
      _loadedSyncTime = syncTime;
      _loadedFiles = files;
    } catch (e) {
      debugPrint('Loading music.db failed: $e');
      _songs = const [];
      _badVideos = BadVideos.none;
      _additionalVideos = const {};
      _videoDurations = const {};
      _trims = const {};
      _projects = const [];
      _soundtrackWorks = SoundtrackWorks.none;
      _rejectedSongRequests = RejectedSongRequests.none;
      _settledSongRequests = SettledSongRequests.none;
      _artists = const {};
      _albums = const {};
      _status = CatalogStatus.error;
    } finally {
      _searchTexts = null;
      _byTitle = null;
      _byMarkedTitle = null;
      _byEveryTitle = null;
      _byEveryMarkedTitle = null;
      _artistByName = null;
      _titleCoreIndex = null;
      _looseTitleCoreIndex = null;
      _spacelessTitleCoreIndex = null;
      _songsByArtist = null;
      _titleHalfIndex = null;
      _byYouTubeId = null;
      _byId = null;
      _positionOfId = null;
      _versionsByOriginal = null;
      _artistIdByName = null;
      _derived = {};
      if (_status != CatalogStatus.ready) {
        _nameMatches = {};
        _nameMatchesDatabase = null;
        _musicDbPath = null;
      }
      _loading = null;
      notifyListeners();
    }
    if (_prepareSearch && _status == CatalogStatus.ready) {
      unawaited(prepareSearch());
    }
  }

  void _use(_CatalogRead read) {
    _songs = read.songs;
    _badVideos = read.badVideos;
    _additionalVideos = read.additionalVideos;
    _videoDurations = read.videoDurations;
    _trims = read.trims;
    _projects = read.projects;
    _soundtrackWorks = read.works;
    _rejectedSongRequests = read.rejected;
    _settledSongRequests = read.settled;
    _idChanges = read.idChanges;
    _latinAlternatives = read.latinAlternatives;
    _artists = read.artists;
    _albums = read.albums;
  }

  Map<int, CatalogArtist> _artists = const {};
  Map<int, CatalogAlbum> _albums = const {};
  Map<String, int?>? _artistIdByName;

  /// music.db's artist [id]; `null` for an id it doesn't have.
  CatalogArtist? artist(int id) => _artists[id];

  /// music.db's album row [id] (`songs.album_id`).
  CatalogAlbum? album(int id) => _albums[id];

  /// The id of the artist going by [name] — its name, Latin form or one of its synonyms,
  /// normalized (else as [artistNamed] reads it); `null` when none does, or several do.
  int? artistIdNamed(String name) {
    final index = _artistIdByName ??= () {
      final index = <String, int?>{};
      void put(String name, int id) {
        final key = normalizeForSearch(name);
        if (key.isEmpty) return;
        index[key] = index.containsKey(key) && index[key] != id ? null : id;
      }

      // Own names first: another artist's synonym mustn't take one's own name away.
      for (final a in _artists.values) {
        put(a.name, a.id);
      }
      final own = Map.of(index);
      for (final a in _artists.values) {
        for (final other in [?a.nameLatin, ...a.synonyms]) {
          if (!own.containsKey(normalizeForSearch(other))) put(other, a.id);
        }
      }
      return index;
    }();
    final key = normalizeForSearch(name);
    if (index.containsKey(key)) return index[key];
    final named = artistNamed(name);
    return named == null ? null : index[normalizeForSearch(named)];
  }

  /// The music.db songs [artistId] is a main artist of ([CatalogSong.artistIds]) and those it
  /// is a guest on ([CatalogSong.guestArtistIds]), once per music.db read.
  ({List<CatalogSong> own, List<CatalogSong> guest}) songsOfArtist(
    int artistId,
  ) {
    final index = derived('songs by artist id', (songs) {
      final own = <int, List<CatalogSong>>{};
      final guest = <int, List<CatalogSong>>{};
      for (final song in songs) {
        for (final id in song.artistIds) {
          (own[id] ??= []).add(song);
        }
        for (final id in song.guestArtistIds) {
          (guest[id] ??= []).add(song);
        }
      }
      return (own: own, guest: guest);
    });
    return (
      own: index.own[artistId] ?? const [],
      guest: index.guest[artistId] ?? const [],
    );
  }

  /// The music.db file the songs were read from, for [_matchInBackground].
  String? _musicDbPath;

  Future<String> _filesVersion() async =>
      '${await _sync.fileVersion('music.db')} '
      '${await _sync.fileVersion('files.db')}';

  /// Reads music.db again only when another file is here than the one read: [DatabaseSync]
  /// notifies for much more (a sync starting or failing, a setting changed), and before
  /// `DatabaseSync.load` ran its [DatabaseSync.lastSync] was still `null` at start — each read
  /// the whole catalog again.
  void _onSyncChanged() {
    if (_sync.downloading || _loading != null) return;
    switch (_status) {
      case CatalogStatus.error:
        if (_sync.lastSync != _loadedSyncTime) _loading = _load();
      case CatalogStatus.ready || CatalogStatus.noDatabase:
        unawaited(_reloadIfChanged());
      case CatalogStatus.notLoaded || CatalogStatus.loading:
        break;
    }
  }

  Future<void> _reloadIfChanged() async {
    try {
      final files = await _filesVersion();
      if (files == _loadedFiles || _loading != null) return;
      PerfLog.note('music.db wczytywana ponownie: inny plik');
      _loading = _load();
    } catch (e) {
      debugPrint('Checking the downloaded music.db failed: $e');
    }
  }

  /// Read in a background isolate (a static closure: nothing of this catalog goes along), with
  /// SQLite called directly: through sqflite every row crossed the platform channel and was
  /// decoded on the main isolate, in one queue with everything else the app reads at start.
  /// The result comes back without being copied ([Isolate.run] ends with `Isolate.exit`).
  static Future<_CatalogRead> _readInBackground(
    String musicDb,
    String filesDb,
  ) => Isolate.run(() => _readCatalog(musicDb, filesDb));

  static Future<_CatalogRead> _readCatalog(
    String musicDb,
    String filesDb,
  ) async {
    // files.db in an isolate of its own, read while music.db is: its query alone took a slow
    // phone 150 ms.
    final serverFilesRead = Isolate.run(() => _readServerFiles(filesDb));
    final db = sqlite3.open(musicDb, mode: OpenMode.readOnly);
    try {
      final tables = {
        for (final row in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          row['name']! as String,
      };
      final songRows = _querySongs(
        db,
        tables,
        _readArtistTransliterations(db, tables),
      );
      final badVideos = _readBadVideos(db, tables);
      final additionalVideos = _readAdditionalVideos(db, tables);
      final videoDurations = _readVideoDurations(db, tables);
      final videoTrims = _readVideoTrims(db, tables);
      final projects = _readProjects(db);
      final works = SoundtrackWorks.read(db, tables);
      final rejected = RejectedSongRequests.read(db);
      final settled = SettledSongRequests.read(db);
      final idChanges = _readIdChanges(db, tables);
      final artists = _readArtists(db);
      final albums = _readAlbums(db, tables);
      final serverFiles = await serverFilesRead;
      final alternatives = <String, Map<String, String>>{};
      return (
        songs: _songsOf(songRows, serverFiles.files, alternatives),
        badVideos: badVideos,
        additionalVideos: additionalVideos,
        videoDurations: videoDurations,
        trims: {...videoTrims, ...serverFiles.trims},
        projects: projects,
        works: works,
        rejected: rejected,
        settled: settled,
        idChanges: idChanges,
        latinAlternatives: alternatives,
        artists: artists,
        albums: albums,
        filesError: serverFiles.error,
      );
    } finally {
      db.close();
    }
  }

  /// `files.db`'s files of each song, the largest one when a song has several; empty when there's
  /// no `files.db` or it can't be read (with [error]) — the songs still load, only without server
  /// files.
  static ({
    Map<int, ServerFile> files,
    Map<RecordingKey, RecordingTrim> trims,
    String? error,
  })
  _readServerFiles(String path) {
    if (!File(path).existsSync()) {
      return (files: const {}, trims: const {}, error: null);
    }
    try {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final duration = _hasColumn(db, 'files', 'duration_s')
            ? 'duration_s'
            : 'NULL';
        final found = <int, ServerFile>{};
        for (final row in db.select(
          'SELECT id, path, song_id, $duration AS duration_s FROM files '
          'WHERE song_id IS NOT NULL ORDER BY size DESC, id',
        )) {
          final seconds = row['duration_s'] as int?;
          found.putIfAbsent(
            row['song_id']! as int,
            () => ServerFile(
              id: row['id']! as int,
              path: row['path']! as String,
              duration: seconds == null || seconds <= 0
                  ? null
                  : Duration(seconds: seconds),
            ),
          );
        }
        return (files: found, trims: _readFileTrims(db), error: null);
      } finally {
        db.close();
      }
    } catch (e) {
      return (files: const {}, trims: const {}, error: '$e');
    }
  }

  /// `songs` with their artists, as rows, and each song's additional artists.
  static _SongRows _querySongs(
    Database db,
    Set<String> tables,
    Map<int, Map<String, String>> transliterations,
  ) {
    // Older databases have no youtube_video_id / spotify_url / music_video_youtube_id column.
    final columns = {
      for (final c in db.select('PRAGMA table_info(songs)')) c['name'],
    };
    String column(String name) => columns.contains(name) ? 's.$name' : 'NULL';
    final artistLatin = _hasColumn(db, 'artists', 'name_latin')
        ? 'a.name_latin'
        : 'NULL';
    // Before MusicDatabase's Latin forms (hand-off musicdatabase-latin-names.md) and its
    // albums table, the columns aren't there.
    final albumLatin =
        columns.contains('album_id') && _hasColumn(db, 'albums', 'title_latin')
        ? '(SELECT al.title_latin FROM albums al WHERE al.id = s.album_id)'
        : 'NULL';
    final albumYear =
        columns.contains('album_id') && _hasColumn(db, 'albums', 'year')
        ? '(SELECT al.year FROM albums al WHERE al.id = s.album_id)'
        : 'NULL';
    // Before MusicDatabase's migrations 0020 and 0021 the columns aren't there.
    final covers = columns.contains('covered_artist_id');
    // Before its migration 0019 neither songs.project_id nor projects is there.
    final project =
        columns.contains('project_id') && _hasColumn(db, 'projects', 'name')
        ? '(SELECT p.name FROM projects p WHERE p.id = s.project_id)'
        : 'NULL';
    final showcaseHidden = !_hasColumn(db, 'artists', 'showcase_hidden')
        ? '0'
        : tables.contains('additional_song_artists')
        ? '(a.showcase_hidden = 1 OR EXISTS (SELECT 1 FROM additional_song_artists x '
              'JOIN artists h ON h.id = x.artist_id '
              'WHERE x.song_id = s.id AND h.showcase_hidden = 1))'
        : '(a.showcase_hidden = 1)';
    final rows = db.select(
      '''
        SELECT s.id, s.title, s.album, s.year, s.language,
               ${column('youtube_video_id')} AS youtube_video_id,
               ${column('music_video_youtube_id')} AS music_video_youtube_id,
               ${column('spotify_url')} AS spotify_url,
               ${column('title_latin')} AS title_latin,
               ${column('other_titles')} AS other_titles,
               ${column('genre')} AS genre,
               ${column('kind')} AS kind,
               ${column('track_number')} AS track_number,
               ${column('disc_number')} AS disc_number,
               ${column('album_id')} AS album_id,
               $albumLatin AS album_latin,
               $albumYear AS album_year,
               ${column('covered_title')} AS covered_title,
               ${column('version_kind')} AS version_kind,
               ${column('version_label')} AS version_label,
               ${column('version_of')} AS version_of,
               $project AS project,
               $showcaseHidden AS showcase_hidden,
               ${covers ? 'c.name' : 'NULL'} AS covered_name,
               ${covers ? 'c.synonyms' : 'NULL'} AS covered_synonyms,
               ${covers && artistLatin != 'NULL' ? 'c.name_latin' : 'NULL'} AS covered_latin,
               ${covers ? 'c.id' : 'NULL'} AS covered_id,
               a.id AS artist_id, a.name AS artist, a.origin, a.synonyms,
               $artistLatin AS name_latin
        FROM songs s JOIN artists a ON a.id = s.artist_id
        ${covers ? 'LEFT JOIN artists c ON c.id = s.covered_artist_id' : ''}''',
    );
    return (
      rows: rows,
      extra: _readAdditionalArtists(db, tables, artistLatin, transliterations),
      transliterations: transliterations,
    );
  }

  /// `name_transliterations` (MusicDatabase's migration 0027): each artist's name in Latin
  /// letters by method ("uk-slavic"), worked out by MusicDatabase; empty before the table.
  static Map<int, Map<String, String>> _readArtistTransliterations(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('name_transliterations')) return const {};
    final result = <int, Map<String, String>>{};
    for (final row in db.select(
      "SELECT row_id, method, value FROM name_transliterations "
      "WHERE table_name = 'artists' AND column_name = 'name'",
    )) {
      final value = (row['value'] as String?)?.trim();
      if (value == null || value.isEmpty) continue;
      (result[row['row_id']! as int] ??= {})[row['method']! as String] = value;
    }
    return result;
  }

  /// The songs, filling [alternatives] with each name's and artist label's form of a method
  /// other than music.db's usual one ([SongCatalog.latinAlternatives]).
  static List<CatalogSong> _songsOf(
    _SongRows query,
    Map<int, ServerFile> serverFiles,
    Map<String, Map<String, String>> alternatives,
  ) => [
    for (final row in query.rows)
      _song(
        row,
        [
          _artistOf(row, 'main', query.transliterations),
          ...?query.extra[row['id']! as int],
        ],
        serverFiles[row['id']! as int],
        query.transliterations,
        alternatives,
      ),
  ];

  static CatalogSong _song(
    Map<String, Object?> row,
    List<_Artist> artists,
    ServerFile? serverFile,
    Map<int, Map<String, String>> transliterations,
    Map<String, Map<String, String>> alternatives,
  ) {
    String? present(String? s) => s == null || s.trim().isEmpty ? null : s;
    final otherNames = [
      for (final a in artists) ...[
        ?present(a.synonyms),
        ?present(a.nameLatin),
        ...a.transliterations.values,
      ],
    ];
    final coveredForms =
        transliterations[row['covered_id'] as int?] ?? const {};
    final covered = _coverOfRow(row, coveredForms);
    final artistLatin = _artistLatinLabel(artists);
    final label = _artistLabel(artists);
    for (final method in _alternativeMethods) {
      final forms = alternatives[method] ??= {};
      if (_artistLatinLabel(artists, method) case final latin?
          when latin != artistLatin) {
        forms[label] = latin;
      }
      for (final a in artists) {
        if (a.transliterations[method] case final latin?) forms[a.name] = latin;
      }
      if ((covered?.name, coveredForms[method]) case (
        final name?,
        final latin?,
      )) {
        forms[name] = latin;
      }
    }
    final version = _versionOfRow(row);
    return CatalogSong(
      id: row['id']! as int,
      title: row['title']! as String,
      album: row['album'] as String?,
      albumId: row['album_id'] as int?,
      year: row['year'] as int?,
      language: languageValue(row['language'] as String?),
      genre: row['genre'] as String?,
      kind: SongKind.of(row['kind']),
      youtubeVideoId: (row['youtube_video_id'] as String?)?.trim(),
      musicVideoId: (row['music_video_youtube_id'] as String?)?.trim(),
      spotifyTrackId: _spotifyTrackId(row['spotify_url'] as String?),
      youTubeTarget: MatchTarget(
        title: row['title']! as String,
        mainArtists: [
          for (final a in artists)
            if (a.role == 'main') MatchArtist(a.name, _otherNames(a)),
        ],
        featArtists: [
          for (final a in artists)
            if (a.role == 'feat') MatchArtist(a.name, _otherNames(a)),
        ],
        fullAlbum: SongKind.of(row['kind']) == SongKind.fullAlbum,
        coverOf: covered?.name,
        version: version?.marker,
        live: version?.kind == VersionKind.live,
        album: row['album'] as String?,
      ),
      artistLabel: label,
      artistNames: [for (final a in artists) a.name],
      origins: [for (final a in artists) ?present(a.origin)],
      synonyms: otherNames,
      titleLatin: row['title_latin'] as String?,
      albumLatin: row['album_latin'] as String?,
      albumYear: row['album_year'] as int?,
      artistLatin: artistLatin,
      otherTitles: _otherTitlesOf(row['other_titles'] as String?),
      coverOf: covered,
      version: version,
      project: row['project'] as String?,
      serverFile: serverFile,
      keptOffShowcase: row['showcase_hidden'] == 1,
      artistIds: [
        for (final a in artists)
          if (a.role == 'main') ?a.id,
      ],
      guestArtistIds: [
        for (final a in artists)
          if (a.role == 'feat') ?a.id,
      ],
      albumPosition: switch (row['track_number']) {
        final int track => ((row['disc_number'] as int?) ?? 1) * 1000 + track,
        _ => null,
      },
    );
  }

  /// `songs.other_titles` is ";"-separated (MusicDatabase's migration 0023).
  static List<String> _otherTitlesOf(String? value) =>
      value == null || value.trim().isEmpty
      ? const []
      : [
          for (final other in value.split(';'))
            if (other.trim() case final title when title.isNotEmpty) title,
        ];

  /// Before MusicDatabase's migration 0022 the columns aren't there: no versions.
  static SongVersion? _versionOfRow(Map<String, Object?> row) {
    final kind = (row['version_kind'] as String?)?.trim();
    if (kind == null || kind.isEmpty) return null;
    return SongVersion(
      VersionKind.of(kind),
      label: (row['version_label'] as String?)?.trim(),
      originalId: row['version_of'] as int?,
    );
  }

  static CoverOf? _coverOfRow(
    Map<String, Object?> row,
    Map<String, String> transliterations,
  ) {
    final name = row['covered_name'] as String?;
    if (name == null) {
      final title = (row['covered_title'] as String?)?.trim();
      return title == null || title.isEmpty ? null : CoverOf(title);
    }
    return CoverOf(
      name,
      latinFormOf(name, row['covered_latin'] as String?) ??
          (hasNonLatinLetters(name)
              ? latinSynonym(row['covered_synonyms'] as String?) ??
                    transliterations[ukrainianNationalMethod]
              : null),
    );
  }

  /// Methods some languages can be shown in instead of music.db's usual Latin forms
  /// (Transliteracja › "Alternatywne metody transliteracji").
  static const _alternativeMethods = [ukrainianSlavicMethod];

  /// `artists.synonyms` with `name_latin` and the name's transliterations added, as one
  /// comma-separated list.
  static String? _otherNames(_Artist a) => [
    for (final s in [a.synonyms, a.nameLatin, ...a.transliterations.values])
      if (s != null && s.trim().isNotEmpty) s,
  ].join(', ');

  /// [_artistLabel] in Latin letters: each artist's form of [method] when given and it has
  /// one, else its `name_latin`, else (for a name in another alphabet) its first Latin synonym
  /// or its Ukrainian national form; `null` when no artist needs one, or one has none.
  static String? _artistLatinLabel(List<_Artist> artists, [String? method]) {
    if (!artists.any((a) => hasNonLatinLetters(a.name))) return null;
    final latin = <_Artist>[];
    for (final a in artists) {
      final name =
          (hasNonLatinLetters(a.name) ? a.transliterations[method] : null) ??
          latinFormOf(a.name, a.nameLatin) ??
          (hasNonLatinLetters(a.name)
              ? latinSynonym(a.synonyms) ??
                    a.transliterations[ukrainianNationalMethod]
              : a.name);
      if (name == null) return null;
      latin.add((
        id: a.id,
        role: a.role,
        name: name,
        origin: a.origin,
        synonyms: a.synonyms,
        nameLatin: null,
        transliterations: const {},
      ));
    }
    return _artistLabel(latin);
  }

  static bool _hasColumn(Database db, String table, String column) =>
      db.select('PRAGMA table_info($table)').any((c) => c['name'] == column);

  static String? _spotifyTrackId(String? url) => url == null
      ? null
      : RegExp(r'open\.spotify\.com/(?:intl-[\w-]+/)?track/([A-Za-z0-9]{22})')
            .firstMatch(url)
            ?.group(1);

  static _Artist _artistOf(
    Map<String, Object?> row,
    String role,
    Map<int, Map<String, String>> transliterations,
  ) => (
    id: row['artist_id'] as int?,
    role: role,
    name: (row['artist'] ?? row['name'])! as String,
    origin: row['origin'] as String?,
    synonyms: row['synonyms'] as String?,
    nameLatin: row['name_latin'] as String?,
    transliterations: transliterations[row['artist_id'] as int?] ?? const {},
  );

  static Map<int, CatalogArtist> _readArtists(Database db) {
    final latin = _hasColumn(db, 'artists', 'name_latin')
        ? 'name_latin'
        : 'NULL';
    String? present(Object? s) =>
        s is String && s.trim().isNotEmpty ? s.trim() : null;
    return {
      for (final row in db.select(
        'SELECT id, name, origin, synonyms, $latin AS name_latin FROM artists',
      ))
        row['id']! as int: CatalogArtist(
          id: row['id']! as int,
          name: row['name']! as String,
          nameLatin: present(row['name_latin']),
          origin: present(row['origin']),
          synonyms: [
            for (final s in (row['synonyms'] as String? ?? '').split(','))
              ?present(s),
          ],
        ),
    };
  }

  /// `albums` (MusicDatabase's migration 0005); empty before it.
  static Map<int, CatalogAlbum> _readAlbums(Database db, Set<String> tables) {
    if (!tables.contains('albums')) return const {};
    String column(String name) =>
        _hasColumn(db, 'albums', name) ? name : 'NULL';
    return {
      for (final row in db.select(
        'SELECT id, title, ${column('title_latin')} AS title_latin, '
        '${column('artist_id')} AS artist_id, ${column('year')} AS year, '
        '${column('type')} AS type FROM albums',
      ))
        row['id']! as int: CatalogAlbum(
          id: row['id']! as int,
          title: row['title']! as String,
          titleLatin: row['title_latin'] as String?,
          artistId: row['artist_id'] as int?,
          year: row['year'] as int?,
          type: row['type'] as String?,
        ),
    };
  }

  /// `song_id_changes`: what each old id became when MusicDatabase merged or renumbered a song
  /// (`null`: deleted); empty for databases before that table.
  static Map<int, int?> _readIdChanges(Database db, Set<String> tables) {
    if (!tables.contains('song_id_changes')) return const {};
    return {
      for (final row in db.select(
        'SELECT old_song_id, new_song_id FROM song_id_changes '
        'ORDER BY changed_at',
      ))
        row['old_song_id']! as int: row['new_song_id'] as int?,
    };
  }

  /// `bad_youtube_videos`; none in a music.db from before MusicDatabase's migration 0010.
  static BadVideos _readBadVideos(Database db, Set<String> tables) {
    if (!tables.contains('bad_youtube_videos')) return BadVideos.none;
    final everySong = <String>{};
    final forSong = <int, Set<String>>{};
    for (final row in db.select(
      'SELECT video_id, song_id FROM bad_youtube_videos',
    )) {
      final video = (row['video_id'] as String?)?.trim();
      if (video == null || video.isEmpty) continue;
      final song = row['song_id'] as int?;
      if (song == null) {
        everySong.add(video);
      } else {
        (forSong[song] ??= {}).add(video);
      }
    }
    return BadVideos(everySong: everySong, forSong: forSong);
  }

  /// `additional_youtube_videos` (MusicDatabase's migration 0018); empty before it.
  static Map<String, int> _readAdditionalVideos(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('additional_youtube_videos')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, song_id FROM additional_youtube_videos',
      ))
        if ((row['video_id'] as String?)?.trim() case final video?
            when video.isNotEmpty)
          video: row['song_id']! as int,
    };
  }

  /// `youtube_video_durations` (MusicDatabase's migration 0017); empty before it.
  static Map<String, Duration> _readVideoDurations(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('youtube_video_durations')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, duration_s FROM youtube_video_durations '
        'WHERE duration_s > 0',
      ))
        row['video_id']! as String: Duration(
          seconds: row['duration_s']! as int,
        ),
    };
  }

  /// `youtube_video_trims` (hand-off `musicdatabase-recording-trims.md`); empty before it.
  static Map<RecordingKey, RecordingTrim> _readVideoTrims(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('youtube_video_trims')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, start_ms, end_ms FROM youtube_video_trims',
      ))
        (RecordingSource.youtube, row['video_id']! as String): ?_trimOf(row),
    };
  }

  /// files.db's `file_trims` (hand-off `musicdatabase-recording-trims.md`); empty before it.
  static Map<RecordingKey, RecordingTrim> _readFileTrims(Database db) {
    if (!_hasColumn(db, 'file_trims', 'file_id')) return const {};
    return {
      for (final row in db.select(
        'SELECT file_id, start_ms, end_ms FROM file_trims',
      ))
        (RecordingSource.server, '${row['file_id']}'): ?_trimOf(row),
    };
  }

  static RecordingTrim? _trimOf(Map<String, Object?> row) {
    Duration? at(String column) => switch (row[column]) {
      final int ms when ms > 0 => Duration(milliseconds: ms),
      _ => null,
    };
    final trim = RecordingTrim(start: at('start_ms'), end: at('end_ms'));
    return trim.isEmpty ? null : trim;
  }

  /// `projects` (MusicDatabase's migration 0019); empty before it.
  static List<Project> _readProjects(Database db) {
    if (!_hasColumn(db, 'projects', 'name')) return const [];
    return [
      for (final row in db.select(
        'SELECT name, aliases, channels FROM projects ORDER BY id',
      ))
        Project(
          row['name']! as String,
          aliases: row['aliases'] as String?,
          channels: row['channels'] as String?,
        ),
    ];
  }

  /// `additional_song_artists` (role `main` or `feat`) per song id; empty for databases created
  /// before that table existed.
  static Map<int, List<_Artist>> _readAdditionalArtists(
    Database db,
    Set<String> tables,
    String nameLatin,
    Map<int, Map<String, String>> transliterations,
  ) {
    if (!tables.contains('additional_song_artists')) return const {};
    final rows = db.select('''
      SELECT x.song_id, x.role, a.id AS artist_id, a.name, a.origin, a.synonyms,
             $nameLatin AS name_latin
      FROM additional_song_artists x JOIN artists a ON a.id = x.artist_id
      ORDER BY x.song_id, a.name''');
    final result = <int, List<_Artist>>{};
    for (final row in rows) {
      (result[row['song_id']! as int] ??= []).add(
        _artistOf(row, row['role']! as String, transliterations),
      );
    }
    return result;
  }

  /// "Main, Other main feat. Guest, Guest 2" — the first entry is the song's own artist.
  static String _artistLabel(List<_Artist> artists) {
    final mains = [
      for (final a in artists)
        if (a.role == 'main') a.name,
    ];
    final feats = [
      for (final a in artists)
        if (a.role == 'feat') a.name,
    ];
    final label = mains.join(', ');
    return feats.isEmpty ? label : '$label feat. ${feats.join(', ')}';
  }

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
  Map<String, CatalogSong>? _byYouTubeId;

  /// The song this YouTube video is: the one music.db links to it, else the one music.db lists
  /// it as another upload of (unless marked wrong for that song); `null` when neither.
  CatalogSong? findByYouTubeId(String videoId) {
    if (findByOwnYouTubeId(videoId) case final song?) return song;
    final id = _additionalVideos[videoId];
    if (id == null || _badVideos.isWrongFor(id, videoId)) return null;
    return byId(id);
  }

  /// The song whose own link (`songs.youtube_video_id`) is this video, or `null` — for what is
  /// about the link itself (a dead link, a bad mark), where another upload doesn't count.
  CatalogSong? findByOwnYouTubeId(String videoId) => (_byYouTubeId ??= {
    for (final song in _songs)
      if (song.youtubeVideoId != null) song.youtubeVideoId!: song,
  })[videoId];

  /// The song with this `songs.id`, or `null`.
  CatalogSong? byId(int id) =>
      (_byId ??= {for (final song in _songs) song.id: song})[id];
  Map<int, CatalogSong>? _byId;
  Map<int, int?> _idChanges = const {};

  /// The song that has, or once had, this `songs.id` (MusicDatabase merged or renumbered it
  /// since — kept by plays and other phone data); `null` when it's gone.
  CatalogSong? current(int id) {
    for (var hops = 0; hops < 10; hops++) {
      if (byId(id) case final song?) return song;
      if (_idChanges[id] case final next?) {
        id = next;
      } else {
        return null;
      }
    }
    return null;
  }

  /// The other versions of [song] (Informacje o utworze's "Inne wersje"): the original it's a
  /// version of and that original's other versions, or, for an original, its versions; empty
  /// for a version whose original music.db doesn't have, and for most songs.
  List<CatalogSong> otherVersionsOf(CatalogSong song) {
    final originalId = song.version == null
        ? song.id
        : song.version!.originalId;
    if (originalId == null) return const [];
    final versions = _versionsByOriginal ??= () {
      final index = <int, List<CatalogSong>>{};
      for (final version in _songs) {
        if (version.version?.originalId case final id?) {
          (index[id] ??= []).add(version);
        }
      }
      for (final list in index.values) {
        list.sort((a, b) => compareNames(a.version!.marker, b.version!.marker));
      }
      return index;
    }();
    return [
      if (originalId != song.id) ?byId(originalId),
      for (final version in versions[originalId] ?? const <CatalogSong>[])
        if (version.id != song.id) version,
    ];
  }

  Map<int, List<CatalogSong>>? _versionsByOriginal;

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
              (name) => spacelessNameKey(name) == spaceless,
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
    final marker = normalizeForSearch(wanted.label ?? wanted.kind.label);
    final language = wanted.kind == VersionKind.other
        ? _languageOfVersion(wanted.label)
        : null;
    final versions = [
      for (final song in titledSo(wanted.title))
        if (song.version?.kind == wanted.kind) song,
    ];
    return [
      ...versions.where((s) => s.version!.markerKey == marker),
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
    final words = normalizeForSearch(label).split(' ')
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
    final words = normalizeForSearch(label).split(' ')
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
  CatalogSong? findByName({
    required String title,
    required String artist,
    bool orLater = false,
  }) {
    final key = '$artist\u0000$title';
    if (_nameMatches[key] case final id?) {
      if (id < 0) return null;
      if (current(id) case final song?) return song;
    }
    if (orLater && _musicDbPath != null) {
      _matchLater(key);
      return null;
    }
    final song = _findByNameNow(title, artist);
    _nameMatches[key] = song?.id ?? -1;
    _saveNameMatchesSoon();
    return song;
  }

  CatalogSong? _findByNameNow(String title, String artist) =>
      _findByName(title, artist) ?? _byOtherReadings(title, artist);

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

  /// The keys ("artist\u0000title") waiting for [_matchInBackground].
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
        final database = _nameMatchesDatabase;
        final path = _musicDbPath!;
        Map<String, int> found;
        try {
          final measure = PerfLog.instance.enabled;
          final (matched, steps) = await PerfLog.spanAsync(
            'nazwy w isolate (${keys.length})',
            () => _matchInBackground(path, keys, measure: measure),
          );
          found = matched;
          PerfLog.steps('isolate', steps);
        } catch (e) {
          if (_disposed) return;
          debugPrint('Matching names in the background failed: $e');
          found = {
            for (final key in keys)
              key:
                  _findByNameNow(_titleOfKey(key), _artistOfKey(key))?.id ?? -1,
          };
        }
        if (_disposed) return;
        _namesLater.removeAll(keys);
        // music.db was read again meanwhile: whatever needs a name now asks the new one.
        if (database != _nameMatchesDatabase) continue;
        _nameMatches.addAll(found);
        _nameMatchesVersion++;
        _saveNameMatchesSoon();
        notifyListeners();
      }
    } finally {
      _matchingLater = null;
    }
  }

  static String _artistOfKey(String key) =>
      key.substring(0, key.indexOf('\u0000'));
  static String _titleOfKey(String key) =>
      key.substring(key.indexOf('\u0000') + 1);

  /// [findByName]'s answers for [keys], worked out from music.db read again in an isolate of
  /// its own (a static closure: nothing of this catalog goes along), its indexes built there.
  /// With [measure], also how long each of its steps took (the recorder's `S` lines: an isolate
  /// has no recorder of its own).
  static Future<(Map<String, int>, List<(String, int)>)> _matchInBackground(
    String musicDb,
    List<String> keys, {
    bool measure = false,
  }) => Isolate.run(() async {
    final steps = measure ? PerfLog.collectSteps() : null;
    final read = await PerfLog.spanAsync(
      'odczyt music.db',
      // No files.db: matching names doesn't need the server's files.
      () => _readCatalog(musicDb, ''),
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
    final found = {
      for (final key in keys)
        key:
            catalog._findByNameNow(_titleOfKey(key), _artistOfKey(key))?.id ??
            -1,
    };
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

  /// [findByName]'s answers for the music.db file [_nameMatchesDatabase] (its time and size —
  /// not [DatabaseSync.lastSync], often not read yet when the catalog loads on start) — a song's
  /// id, -1 for none — by artist and title. Kept in a file beside music.db, so a cold start
  /// doesn't build the name indexes for tracks music.db doesn't have (~9 s on the Huawei, 23k
  /// songs).
  Map<String, int> _nameMatches = {};
  String? _nameMatchesDatabase;
  Timer? _nameMatchesSave;

  static const _nameMatchesFile = 'name_matches.json';

  Future<Map<String, int>> _readNameMatches(String database) async {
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
          'found': _nameMatches,
        }),
      );
      await part.rename(file.path);
    } catch (e) {
      debugPrint('Saving the name matches failed: $e');
    }
  }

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
  /// fitting: none.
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
    final byTitle = _byTitle ??= _indexBy(
      'tytuły',
      (song) => song._ownTitleKeys,
    );
    final found = {
      for (final song
          in byTitle[normalizeForSearch(bare)] ?? const <CatalogSong>[])
        if (song.version == null &&
            credits.any((c) => c(song)) &&
            guests.every(song._normalizedArtists.contains))
          song,
    };
    return found.length == 1 ? found.single : null;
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
    final cores = {for (final title in titles) ?titleCoreKey(title)};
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
    final found = <CatalogSong>{};
    for (final (head, rest) in readings) {
      if (_versionWords.hasMatch(rest)) return null;
      final core = titleCoreKey(head);
      if (core == null || core.replaceAll(' ', '').length < 4) continue;
      for (final song in byCore[core] ?? const <CatalogSong>[]) {
        if (credits.any((c) => c(song))) found.add(song);
      }
    }
    return found.length == 1 ? found.single : null;
  }

  // Words after a title that make it another recording than the song itself.
  static final _versionWords = RegExp(
    r'\b(?:live|remix|mix|edit|acoustic|unplugged|instrumental|cover|karaoke|'
    r'remaster(?:ed)?|demo|version|session|rework|bootleg|mashup|sped|slowed|'
    r'nightcore|reverb|8d|extended|piano|orchestral|a\s?cappella|na\s+żywo)\b',
    caseSensitive: false,
  );

  /// [findByName]'s readings of names saying more than music.db's, each tried by its steps:
  /// - the artist with more after the name: a transliteration ("Тінь Сонця (Tin' Sontsya)" —
  ///   [withoutLatinGloss]), a channel's junk after a separator ("Kollektivet: Music Video"), the
  ///   title in quotes ("JENNIFER PAIGE 'CRUSH'", the title then an upload's "Original
  ///   Version") or a joined credit whose first name is the artist ("Fkj & Tom Misch" — Fkj; the
  ///   other way round from [_byLeadArtist]); each only when music.db knows that artist;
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
    final parts = {
      for (final part
          in artistCreditParts(withoutFeatCredits(artist) ?? artist) ??
              const <String>[])
        if (_withoutThe(normalizeForSearch(part)) case final key
            when key.replaceAll(' ', '').length >= 3)
          key,
    };
    if (parts.isEmpty) return null;
    final credits = [for (final part in parts) _creditsArtist(part)];
    bool namedEach(CatalogSong song) =>
        song.youTubeTarget.mainArtists.isNotEmpty &&
        song.youTubeTarget.mainArtists.every(
          (a) => a.names.any(
            (name) => parts.contains(_withoutThe(normalizeForSearch(name))),
          ),
        );
    for (final everyTitle in [false, true]) {
      final found = {
        for (final t in titlesToMatch(title))
          for (final song in _titled(t, null, everyTitle: everyTitle))
            if (credits.any((c) => c(song))) song,
      };
      if (found.isEmpty) continue;
      return found.length == 1 && namedEach(found.single) ? found.single : null;
    }
    return null;
  }

  /// Whether [artist] reads like a YouTube channel's handle rather than a performer's name: a
  /// digit, words glued in camel case ("KianLowes", "BlasphemousFilms"), "_" or "." inside, one
  /// word all in small letters ("thericeburner"), or a channel's word ("official", "vevo").
  /// "Rick Astley" (playlist "Ну пиздець!", 2026-12-18) names its performer: another artist's
  /// song of the title (The Black Keys' "Never Gonna Give You Up") is never it.
  static bool _looksLikeChannel(String artist) {
    final name = artist.trim();
    return _digitOrGlue.hasMatch(name) ||
        _camelCase.hasMatch(name) ||
        (!name.contains(_whitespace) && name == name.toLowerCase()) ||
        normalizeForSearch(name).split(' ').any(_channelJunkWords.contains);
  }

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
    for (final title in titles) {
      final core = titleCoreKey(title);
      if (core == null || core.length < 15 || core.split(' ').length < 3) {
        continue;
      }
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
  /// several songs: none.
  CatalogSong? _byCensoredTitle(String title, String artist) {
    if (!title.contains('*')) return null;
    final pattern = normalizeForSearch(
      title.replaceAll('_', ' ').replaceAll(_censored, '_'),
    );
    if (!pattern.contains('_') ||
        pattern.replaceAll(RegExp(r'[_\s]'), '').length < 3) {
      return null;
    }
    final censored = RegExp(
      '^${pattern.split('_').map(RegExp.escape).join(r'[^ ]+')}\$',
    );
    final credits = [
      for (final name in {artist, ?withoutFeatCredits(artist)})
        _creditsArtist(name),
    ];
    final found = {
      for (final song in _songs)
        if (song.version == null &&
            song.project == null &&
            credits.any((c) => c(song)) &&
            song._normalizedTitles.any(censored.hasMatch))
          song,
    };
    return found.length == 1 ? found.single : null;
  }

  static final _censored = RegExp(r'\*+');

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
    final cores = {for (final title in titles) ?titleCoreKey(title)};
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
    bool byLooseArtist(CatalogSong song) => song._normalizedArtists.any(
      (name) => looseArtists.contains(looseArtist(name)),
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
    final cores = {for (final title in titles) ?titleCoreKey(title)};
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
              if (titleCoreKey(part) case final core?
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
    final key = looseLatinKey(core).replaceAll(' ', '');
    // "4:00 A.M." / "4:00A.M." (playlist "ффф (2020-02)", 2026-12-11): a time or a number
    // tells a short title apart well enough.
    final shortest = key.contains(_digit) ? 5 : 8;
    return key.length < shortest ? null : key;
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
          }) ...[?titleCoreKey(title), ?_waveDashSubtitleCore(title)],
        ];

  /// The core of the part of [title] after a wave dash, a Japanese title's English subtitle
  /// ("悲しみがとまらない 〜I CAN'T STOP THE LONELINESS" — 杏里's song is uploaded as "ANRI - I
  /// Can't Stop The Loneliness"; playlist of 2026-12-18); `null` without one or for a part
  /// under six letters.
  static String? _waveDashSubtitleCore(String title) {
    final at = _waveDash.firstMatch(title);
    if (at == null || at.start == 0) return null;
    final part = title.substring(at.end).replaceFirst(_trailingWaveDash, '');
    final core = titleCoreKey(part);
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
          );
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
  CatalogSong? findByVideoTitle(String videoTitle, String channel) {
    final parsed = parseYouTubeTrack(
      videoTitle,
      channel,
      artistNamed: artistNamed,
    );
    final readings = [
      parsed,
      ...channelVideoReadings(videoTitle, channel, artistNamed),
      ?_quotedTitleOfArtist(videoTitle, parsed.artist),
    ];
    if (_byFullRelease(parsed.title, parsed.artist) ??
            _byFullAlbumWords(videoTitle, parsed.artist) ??
            _byNamedVersionLabel(readings, videoTitle, channel)
        case final song?) {
      return song;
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
    if (_byTopicArtistWord(parsed, channel) case final song?) return song;
    if (_byTitlePart(parsed.title, parsed.artist) case final song?) {
      return song;
    }
    return _pastExactNames(titlesToMatch(parsed.title), parsed.artist) ??
        _byOtherReadings(parsed.title, parsed.artist, byTitleAlone: false);
  }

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
  CatalogSong? _byTopicArtistWord(
    ({String artist, String title}) parsed,
    String channel,
  ) {
    if (!_topicChannel.hasMatch(channel) ||
        artistNamed(parsed.artist) != null) {
      return null;
    }
    final key = normalizeForSearch(parsed.artist);
    if (key.replaceAll(' ', '').length < 4) return null;
    bool namesPart(CatalogSong s) => s._normalizedArtists.any(
      (name) => name.startsWith('$key ') || name.endsWith(' $key'),
    );
    for (final everyTitle in [false, true]) {
      for (final title in titlesToMatch(parsed.title)) {
        final found = _titled(
          title,
          null,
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

  static final _topicChannel = RegExp(r'\s-\s*topic$', caseSensitive: false);

  /// The one version ([CatalogSong.version]) of a reading's title and artist whose own label
  /// (`songs.version_label`) the video names — in its title, past the song's own name, or as
  /// the channel: "Signals - Paraesthesia - Secret Sessions" by Secret Sessions is Signals'
  /// "Paraesthesia (Secret Sessions)" (playlist "SSメテリク (2020-11)", 2026-12-17). A label of
  /// four letters or more, as whole words, never one the title or artist itself holds; a title
  /// that reads a version itself ([readVersion]) is left to [_titled]; several fitting: none.
  /// Without the label named, a plain title keeps naming the original ([_titled]).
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
    for (final r in readings) {
      if (readVersion(r.title) != null) continue;
      final titleKey = normalizeForSearch(r.title);
      final named = ' $titleKey ${normalizeForSearch(r.artist)} ';
      final credits = [
        for (final name in {r.artist, ?withoutFeatCredits(r.artist)})
          _creditsArtist(name),
      ];
      for (final song in byTitle[titleKey] ?? const <CatalogSong>[]) {
        final label = song.version?.label;
        if (label == null || song.project != null) continue;
        final key = normalizeForSearch(label);
        if (key.replaceAll(' ', '').length < 4 || named.contains(' $key ')) {
          continue;
        }
        if ((video.contains(' $key ') || channelKey == key) &&
            credits.any((c) => c(song))) {
          found.add(song);
        }
      }
    }
    return found.length == 1 ? found.single : null;
  }

  /// For names crediting a film, game or anime instead of who sings it — a listed work, one of
  /// an `"<work> OST"` album, a name ending in "OST" ([SoundtrackWorks.creditedWork]): the one
  /// song of that title (or Latin or other title), by any artist, whose album or artists name
  /// the work as whole words — "Anna Tsuchiya Inspi' Nana (Black Stones)". `null` when no song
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
    bool namesTheWork(CatalogSong song) =>
        namesWork(song.album, spellings) ||
        namesWork(song.albumLatin, spellings) ||
        song._normalizedArtists.any((name) => namesWork(name, spellings));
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
    final parts = artistCreditParts(artist)?.map(normalizeForSearch).toList();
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
    return spaceless == null ? null : byName['~$spaceless'];
  }

  /// Set once [prepareSearch] was asked for: each music.db loaded after it is prepared too.
  bool _prepareSearch = false;

  /// Works out every song's search texts in a background isolate, so the first search
  /// doesn't: normalizing ~23k songs' names took ~0.9 s on the Huawei, the screen frozen.
  /// Called once the restored queue is shown (it would delay it at load); a search before it
  /// finishes works them out itself, as before.
  Future<void> prepareSearch() =>
      PerfLog.spanAsync('prepareSearch', _prepareSearchNow);

  Future<void> _prepareSearchNow() async {
    _prepareSearch = true;
    final songs = _songs;
    final fields = _searchFields;
    final moodsVersion = _moodsVersion;
    final key = _fieldsKey(fields);
    if (songs.isEmpty || _searchTexts?[key] != null) return;
    try {
      final moodNames = fields.contains(SearchField.mood) ? _moodNames : null;
      final sources = <_FieldSource>[];
      final languages = <String>[];
      final years = <String>[];
      final moods = <String?>[];
      // In parts, a frame drawn between them: all at once it held the main isolate up ~80 ms
      // on a desktop, so several times that on a slow phone.
      for (var start = 0; start < songs.length; start += 1000) {
        for (final song in songs.skip(start).take(1000)) {
          sources.add(song._fieldSource);
          languages.add(CatalogSong.languageText(song.language));
          years.add(CatalogSong.yearText(song.year, song._names!.albumYear));
          moods.add(moodNames?.call(song.id));
        }
        await Future<void>(() {});
        if (!identical(_songs, songs)) return;
      }
      final prepared = await Isolate.run(
        () => _prepareTexts(sources, languages, years, moods, fields),
      );
      if (!identical(_songs, songs)) return;
      for (var i = 0; i < songs.length; i++) {
        songs[i]._preparedTitle ??= prepared.titles[i];
        songs[i]._preparedFieldTexts ??= prepared.fieldTexts[i];
      }
      if (identical(_searchFields, fields) && _moodsVersion == moodsVersion) {
        (_searchTexts ??= {})[key] ??= _SearchTexts(
          prepared.searchTexts,
          fields,
        );
      }
    } catch (e) {
      debugPrint('Preparing search texts failed: $e');
    }
  }

  static ({
    List<String> titles,
    List<List<String>> fieldTexts,
    List<String> searchTexts,
  })
  _prepareTexts(
    List<_FieldSource> sources,
    List<String> languages,
    List<String> years,
    List<String?> moodNames,
    Set<SearchField> fields,
  ) {
    final fieldTexts = [
      for (var i = 0; i < sources.length; i++)
        CatalogSong._fieldTextsOf(sources[i], languages[i], years[i]),
    ];
    return (
      titles: [for (final source in sources) normalizeForSearch(source.title)],
      fieldTexts: fieldTexts,
      searchTexts: [
        for (var i = 0; i < sources.length; i++)
          CatalogSong._searchTextOf(fieldTexts[i], fields, moodNames[i]),
      ],
    );
  }

  static String _fieldsKey(Set<SearchField> fields) =>
      (fields.map((f) => f.index).toList()..sort()).join(',');

  /// Songs whose selected [searchFields] together contain every word of [query] (after
  /// normalization), best matches first: exact title, then title starting with the query, then
  /// title containing it, then the rest; alphabetical within each group. [fields] instead of
  /// [searchFields] (a dynamic playlist's own, albums').
  List<CatalogSong> search(String query, {Set<SearchField>? fields}) {
    final normalizedQuery = normalizeForSearch(query);
    if (normalizedQuery.isEmpty) return const [];
    final words = normalizedQuery.split(' ');
    final searched = fields ?? _searchFields;
    final key = _fieldsKey(searched);
    final cache = _searchTexts ??= {};
    final index = cache[key] ??= PerfLog.span('teksty wyszukiwania', () {
      final moodNames = searched.contains(SearchField.mood) ? _moodNames : null;
      return _SearchTexts([
        for (final song in _songs)
          CatalogSong._searchTextOf(
            song._fieldTexts,
            searched,
            moodNames?.call(song.id),
          ),
      ], searched);
    });
    final texts = index.texts;
    // Typing on: a text with every word of the longer query also has every word of the
    // shorter one, so only the last query's songs need looking at.
    final previous = index.lastQuery;
    final candidates = previous != null && normalizedQuery.startsWith(previous)
        ? index.lastHits
        : null;
    final found = <int>[
      for (final i in candidates ?? Iterable<int>.generate(texts.length))
        if (words.every(texts[i].contains)) i,
    ];
    index
      ..lastQuery = normalizedQuery
      ..lastHits = found;
    final ranked = [
      for (final i in found)
        (
          titleMatchRank(_songs[i]._normalizedTitle, normalizedQuery),
          _songs[i],
        ),
    ];
    ranked.sort((a, b) {
      final byRank = a.$1.compareTo(b.$1);
      return byRank != 0
          ? byRank
          : a.$2._normalizedTitle.compareTo(b.$2._normalizedTitle);
    });
    return [for (final (_, song) in ranked) song];
  }

  bool _disposed = false;

  @override
  void dispose() {
    _sync.removeListener(_onSyncChanged);
    _nameMatchesSave?.cancel();
    _disposed = true;
    super.dispose();
  }
}

/// [SongCatalog.search]'s texts for one set of fields, and the last query searched in them.
class _SearchTexts {
  _SearchTexts(this.texts, this.fields);

  final List<String> texts;
  final Set<SearchField> fields;
  String? lastQuery;

  /// Indexes in [texts] of the songs [lastQuery] found.
  List<int> lastHits = const [];
}

typedef _Artist = ({
  int? id,
  String role,
  String name,
  String? origin,
  String? synonyms,
  String? nameLatin,

  /// The name's Latin forms by method (`name_transliterations`).
  Map<String, String> transliterations,
});

typedef _SongRows = ({
  ResultSet rows,
  Map<int, List<_Artist>> extra,
  Map<int, Map<String, String>> transliterations,
});

/// Makes the [SongCatalog] reachable from any screen.
class SongCatalogScope extends InheritedNotifier<SongCatalog> {
  const SongCatalogScope({
    super.key,
    required SongCatalog super.notifier,
    required super.child,
  });

  static SongCatalog of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SongCatalogScope>()!.notifier!;

  /// `null` in widget tests that don't set it up.
  static SongCatalog? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SongCatalogScope>()?.notifier;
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
