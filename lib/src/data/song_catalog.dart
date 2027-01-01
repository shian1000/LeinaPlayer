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
import 'album_requests.dart';
import 'artist_online.dart' show channelNamesArtist;
import 'kept_hits.dart';
import 'cover_credit.dart';
import 'database_sync.dart';
import 'feat_credit.dart';
import 'language_codes.dart';
import 'latin_names.dart';
import 'lyrics_transliteration.dart';
import 'playlist_library.dart';
import 'project_names.dart';
import 'recording_tracklists.dart';
import 'recording_trims.dart';
import 'recordings.dart';
import 'song_requests.dart';
import 'soundtrack_works.dart';
import 'text_normalizer.dart';
import 'version_names.dart';
import 'youtube_matcher.dart';
import 'youtube_playlist.dart';
import 'perf_log.dart';

part 'song_catalog_matching.dart';
part 'song_catalog_reading.dart';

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
/// A query's "and" may stand for a title's "&", which normalizing dropped: "you and me" is
/// "You & Me" exactly.
int titleMatchRank(String normalizedTitle, String normalizedQuery) {
  final rank = _titleMatchRank(normalizedTitle, normalizedQuery);
  if (rank == 0 || !normalizedQuery.contains(' and ')) return rank;
  return math.min(
    rank,
    _titleMatchRank(normalizedTitle, normalizedQuery.replaceAll(' and ', ' ')),
  );
}

int _titleMatchRank(String normalizedTitle, String normalizedQuery) {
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

  /// The title's and the album's Latin forms by other methods, for search only.
  List<String> titleForms,
  List<String> albumForms,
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
    List<String> titleForms = const [],
    List<String> albumForms = const [],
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
         titleForms: titleForms,
         albumForms: albumForms,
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

  /// [_SongMatching._titleCoresOf], worked out once: three of the catalog's name indexes are
  /// built from it, and each working it out again cost ~1.5 s on the Huawei (39k songs).
  late final List<String> _titleCores =
      _fromMusicDb?._titleCores ?? _SongMatching._workOutTitleCores(this);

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
            if (_SongMatching._withoutThe(normalizeForSearch(m.group(1)))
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

  /// [album]'s names (its Latin forms too) as search compares them.
  String get searchAlbum => _fieldTexts[SearchField.album.index];

  /// [_fieldTexts] once worked out, here or by [SongCatalog.prepareSearch].
  List<String>? _preparedFieldTexts;

  /// What [_fieldTexts] are made of, plain values an isolate can be sent.
  _FieldSource get _fieldSource => (
    title: title,
    titleLatin: _names!.titleLatin,
    titleForms: _names.titleForms,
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
    albumForms: _names.albumForms,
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
        _ => searchableText(switch (field) {
          SearchField.title => [
            source.title,
            ?source.titleLatin,
            ...source.titleForms,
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
                : [
                    source.album,
                    ?source.albumLatin,
                    ...source.albumForms,
                  ].join(' '),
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
  List<String> titleForms,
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
  List<String> albumForms,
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
  Map<int, List<_LibraryFile>> libraryFiles,
  BadVideos badVideos,
  Map<String, int> additionalVideos,
  Map<String, Duration> videoDurations,
  Map<RecordingKey, RecordingTrim> trims,
  Map<RecordingKey, RecordingTracklist> tracklists,
  List<Project> projects,
  SoundtrackWorks works,
  RejectedSongRequests rejected,
  RejectedAlbumRequests rejectedAlbums,
  SettledSongRequests settled,
  Map<int, int?> idChanges,
  Map<String, Map<String, String>> latinAlternatives,
  Map<String, LatinTitles> latinTitleAlternatives,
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

class SongCatalog extends ChangeNotifier with ChangeCount, _SongMatching {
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

  @override
  final String nameMatchesBuild;

  static const _searchFieldsKey = 'search.fields';

  @override
  final DatabaseSync _sync;

  CatalogStatus _status = CatalogStatus.notLoaded;
  @override
  List<CatalogSong> _songs = const [];
  @override
  Map<int, List<_LibraryFile>> _libraryFiles = const {};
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
    moodsVersion++;
  }

  /// Counts mood changes, so texts prepared with older mood names aren't used.
  int moodsVersion = 0;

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
    moodsVersion++;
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
  @override
  BadVideos get badVideos => _badVideos;

  Map<String, Duration> _videoDurations = const {};

  /// How long YouTube video [videoId] is, as MusicDatabase asked YouTube
  /// (`youtube_video_durations`, hand-off `video-durations-for-musicdatabaseapp.md`); `null`:
  /// unknown — a live stream, a gone video, one not asked about yet, or an older music.db.
  @override
  Duration? videoDuration(String? videoId) =>
      videoId == null ? null : _videoDurations[videoId];

  Map<RecordingKey, RecordingTrim> _trims = const {};

  /// Where MusicDatabase says [recording]'s music starts and ends: music.db's
  /// `youtube_video_trims` for a video, files.db's `file_trims` for a server file (hand-off
  /// `musicdatabase-recording-trims.md`); `null` when it has none.
  RecordingTrim? recordingTrim(RecordingKey recording) => _trims[recording];

  Map<RecordingKey, RecordingTracklist> _tracklists = const {};

  /// The songs MusicDatabase says [recording] holds: music.db's `youtube_video_tracks` for a
  /// video, files.db's `file_tracks` for a server file (hand-off
  /// `musicdatabase-recording-tracklists.md`); `null` when it has none.
  RecordingTracklist? recordingTracklist(RecordingKey recording) =>
      _tracklists[recording];

  /// music.db's `projects` dictionary, for reading the project a name says it's from
  /// ([findByName]); empty before MusicDatabase's migration 0019.
  @override
  List<Project> _projects = const [];

  /// The films, games and anime a song may be credited to instead of who sings it
  /// (`soundtrack_works` and `"<work> OST"` albums), for [findByName]'s last step.
  @override
  SoundtrackWorks _soundtrackWorks = SoundtrackWorks.none;

  /// [_soundtrackWorks], for a song's radio (the same film, game or anime).
  SoundtrackWorks get soundtrackWorks => _soundtrackWorks;

  @override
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

  RejectedAlbumRequests _rejectedAlbumRequests = RejectedAlbumRequests.none;

  /// Albums MusicDatabase's owner doesn't want added (`rejected_album_requests`): not asked for
  /// again ([AlbumRequest]).
  RejectedAlbumRequests get rejectedAlbumRequests => _rejectedAlbumRequests;

  SettledSongRequests _settledSongRequests = SettledSongRequests.none;

  /// The song MusicDatabase settled a request with these names, YouTube video or Spotify track
  /// as (`settled_song_requests`): the very video first (not one MusicDatabase marked wrong for
  /// that song), then the artist and title — the same song asked for from another video —, then
  /// the Spotify track; `null` for none, or a song gone since. [SongRequest.unknownArtist]
  /// counts as no artist, as in a request.
  CatalogSong? findSettledRequest({
    required String title,
    String? artist,
    String? videoId,
    String? spotifyTrackId,
  }) {
    final settled = _settledSongRequests;
    final byVideo = videoId == null ? null : settled.videos[videoId];
    final id =
        (byVideo == null || _badVideos.isWrongFor(byVideo, videoId!)
            ? null
            : byVideo) ??
        settled.keys[requestNameKey(
          artist == SongRequest.unknownArtist ? null : artist,
          title,
          videoId,
        )] ??
        (spotifyTrackId == null ? null : settled.spotifyTracks[spotifyTrackId]);
    return id == null ? null : current(id);
  }

  Map<String, Map<String, String>> _latinAlternatives = const {};

  /// Latin forms of names by a method other than music.db's usual one, by method
  /// ("uk-slavic") and the name itself — an artist's or a song's whole artist label
  /// ([CatalogSong.artistLabel]): what "Alternatywne metody transliteracji" shows instead
  /// (`latinNamesOf`).
  Map<String, Map<String, String>> get latinAlternatives => _latinAlternatives;

  Map<String, LatinTitles> _latinTitleAlternatives = const {};

  /// [latinAlternatives] of songs' and albums' titles, by method.
  Map<String, LatinTitles> get latinTitleAlternatives =>
      _latinTitleAlternatives;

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
      final filesDbVersion = await _sync.fileVersion('files.db');
      final file = await _sync.localFile('music.db');
      if (!await file.exists()) {
        _songs = const [];
        _libraryFiles = const {};
        _badVideos = BadVideos.none;
        _additionalVideos = const {};
        _videoDurations = const {};
        _trims = const {};
        _tracklists = const {};
        _projects = const [];
        _soundtrackWorks = SoundtrackWorks.none;
        _rejectedSongRequests = RejectedSongRequests.none;
        _rejectedAlbumRequests = RejectedAlbumRequests.none;
        _settledSongRequests = SettledSongRequests.none;
        _artists = const {};
        _albums = const {};
        _status = CatalogStatus.noDatabase;
      } else {
        final filesDb = (await _sync.localFile('files.db')).path;
        final read = await PerfLog.spanAsync(
          'music.db: odczyt w isolate',
          () => _CatalogReader._readInBackground(file.path, filesDb),
        );
        // Logged here: a background isolate's debugPrint doesn't reach the error log.
        if (read.filesError case final error?) {
          debugPrint('Reading files.db failed: $error');
        }
        final stat = await file.stat();
        final databaseId =
            '${stat.modified.millisecondsSinceEpoch}:${stat.size}';
        final nameMatches = await _readNameMatches(databaseId, filesDbVersion);
        // All at once, with the indexes below: a search between two awaits would otherwise
        // read the new songs through the old search texts.
        _use(read);
        _nameMatches = nameMatches;
        _nameMatchesDatabase = databaseId;
        _nameMatchesFilesDb = filesDbVersion;
        _musicDbPath = file.path;
        _filesDbPath = filesDb;
        _searchTexts = null;
        _dropIndexes();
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
      _libraryFiles = const {};
      _badVideos = BadVideos.none;
      _additionalVideos = const {};
      _videoDurations = const {};
      _trims = const {};
      _tracklists = const {};
      _projects = const [];
      _soundtrackWorks = SoundtrackWorks.none;
      _rejectedSongRequests = RejectedSongRequests.none;
      _rejectedAlbumRequests = RejectedAlbumRequests.none;
      _settledSongRequests = SettledSongRequests.none;
      _artists = const {};
      _albums = const {};
      _status = CatalogStatus.error;
    } finally {
      _searchTexts = null;
      _dropIndexes();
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
    _libraryFiles = read.libraryFiles;
    _badVideos = read.badVideos;
    _additionalVideos = read.additionalVideos;
    _videoDurations = read.videoDurations;
    _trims = read.trims;
    _tracklists = read.tracklists;
    _projects = read.projects;
    _soundtrackWorks = read.works;
    _rejectedSongRequests = read.rejected;
    _rejectedAlbumRequests = read.rejectedAlbums;
    _settledSongRequests = read.settled;
    _idChanges = read.idChanges;
    _latinAlternatives = read.latinAlternatives;
    _latinTitleAlternatives = read.latinTitleAlternatives;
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

  /// The songs of the `albums` row [albumId].
  List<CatalogSong> songsOfAlbum(int albumId) =>
      derived('songs by album id', (songs) {
        final byAlbum = <int, List<CatalogSong>>{};
        for (final song in songs) {
          if (song.albumId case final id?) (byAlbum[id] ??= []).add(song);
        }
        return byAlbum;
      })[albumId] ??
      const [];

  /// The names of [song]'s main artists (not its guests) as search compares them.
  String searchMainArtists(CatalogSong song) {
    if (song.artistIds.isEmpty) return searchableText(song.artistLabel);
    final names = derived('artist names for search', (_) => <int, String>{});
    return [
      for (final id in song.artistIds)
        names[id] ??= searchableText(artist(id)?.allNames.join(' ')),
    ].join(' ');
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
  @override
  String? _musicDbPath;

  /// The files.db read with it (there may be no such file).
  @override
  String _filesDbPath = '';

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
  @override
  CatalogSong? byId(int id) =>
      (_byId ??= {for (final song in _songs) song.id: song})[id];
  Map<int, CatalogSong>? _byId;
  Map<int, int?> _idChanges = const {};

  /// The song that has, or once had, this `songs.id` (MusicDatabase merged or renumbered it
  /// since — kept by plays and other phone data); `null` when it's gone.
  @override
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
    final moodsBefore = moodsVersion;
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
      if (identical(_searchFields, fields) && moodsVersion == moodsBefore) {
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

  @override
  bool _disposed = false;

  @override
  void dispose() {
    _sync.removeListener(_onSyncChanged);
    _nameMatchesSave?.cancel();
    _videoReader?.close();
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
  _Transliterations transliterations,
});

/// Latin forms by row id and method (`name_transliterations`).
typedef _Transliterations = ({
  Map<int, Map<String, String>> artists,
  Map<int, Map<String, String>> songs,
  Map<int, Map<String, String>> albums,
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
