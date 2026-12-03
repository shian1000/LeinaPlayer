import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../l10n.dart';
import 'combined_search.dart';
import 'language_codes.dart';
import 'server_trust.dart';
import 'track_ref.dart';

/// One line of time-synced lyrics.
typedef LyricLine = ({Duration at, String text});

/// A song's lyrics: [synced] lines when known, else [plain] text.
class Lyrics {
  const Lyrics({
    this.plain,
    this.synced = const [],
    this.instrumental = false,
    this.source = 'LRCLIB',
    this.latin,
    this.latinAlternatives = const {},
    this.syncedHash,
    this.lrclibId,
    this.offsets = const {},
  });

  final String? plain;
  final List<LyricLine> synced;
  final bool instrumental;

  /// Where the text came from, as the card credits it ("MusicDatabase (Genius)").
  final String source;

  /// The same words in Latin letters, line for line, from MusicDatabase (`plain_latin` /
  /// `synced_latin`); `null` when it sent none (`lyrics_transliteration.dart`).
  final Lyrics? latin;

  /// Other Latin texts MusicDatabase sent, by its method name (`"uk-slavic"`).
  final Map<String, Lyrics> latinAlternatives;

  /// [syncedLyricsHash] of the LRC text the [synced] lines came from: what a timing offset
  /// is set against.
  final String? syncedHash;

  /// The LRCLIB record the phone found the lyrics in; `null` for the server's.
  final int? lrclibId;

  /// MusicDatabase's timing offsets for these synced lines, by [recordingOffsetKey].
  final Map<String, Duration> offsets;

  /// Found by the phone on LRCLIB, not sent by MusicDatabase.
  bool get fromLrclib => source == 'LRCLIB';

  bool get isEmpty => !instrumental && synced.isEmpty && (plain ?? '').isEmpty;

  /// The words, as the card shows them: the synced lines when there are any.
  String? get text =>
      synced.isEmpty ? plain : synced.map((line) => line.text).join('\n');
}

/// The hash a timing offset is set against, as MusicDatabase computes it (`synced_hash()` in
/// its `lyrics_timing.py`): sha256 of the LRC text with `\n` line ends and no trailing white
/// space. `null` for no text.
String? syncedLyricsHash(String? lrc) {
  if (lrc == null) return null;
  final text = lrc.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trimRight();
  return text.isEmpty ? null : sha256.convert(utf8.encode(text)).toString();
}

/// A recording as the keys of the server's `offsets`: `"youtube:<video id>"`,
/// `"server:<files.id>"`.
String recordingOffsetKey(String kind, String id) => '$kind:$id';

/// Parses LRC ("[01:23.45] text") into lines in time order; lines without a time are left out.
List<LyricLine> parseLrc(String lrc) {
  final stamp = RegExp(r'\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  final lines = <LyricLine>[];
  for (final raw in const LineSplitter().convert(lrc)) {
    final stamps = stamp.allMatches(raw).toList();
    if (stamps.isEmpty) continue;
    final text = raw.substring(stamps.last.end).trim();
    for (final m in stamps) {
      final fraction = m.group(3) ?? '0';
      lines.add((
        at: Duration(
          minutes: int.parse(m.group(1)!),
          seconds: int.parse(m.group(2)!),
          milliseconds: int.parse(fraction.padRight(3, '0').substring(0, 3)),
        ),
        text: text,
      ));
    }
  }
  return lines..sort((a, b) => a.at.compareTo(b.at));
}

/// Lyrics from MusicDatabase's server (`GET /lyrics/<songs.id>`, its hand-off
/// `lyrics-for-musicdatabaseapp.md`) for a music.db song, else from LRCLIB (lrclib.net — free,
/// no key), which the phone looks up itself where MusicDatabase has none (a gap filled on the
/// phone, ADR 0003; MusicDatabase's counterpart is its "Lyrics" enrichment). Kept only in
/// memory for this run, so nothing new is stored on the phone.
class LyricsFinder {
  LyricsFinder({
    Future<Object?> Function(Uri uri)? getJson,
    Future<Object?> Function(Uri uri)? getServerJson,
  }) : _getJson = getJson ?? _httpGetJson,
       _getServerJson = getServerJson ?? _serverGetJson;

  static final instance = LyricsFinder();

  final Future<Object?> Function(Uri uri) _getJson;
  final Future<Object?> Function(Uri uri) _getServerJson;
  final _found = <String, Future<Lyrics?>>{};

  /// MusicDatabase's server first, on the addresses [servers] gives (none: LRCLIB only).
  /// `null`: neither knows the song. Throws when LRCLIB can't be reached.
  Future<Lyrics?> find(SearchHit hit, {Future<List<Uri>> Function()? servers}) {
    final key = TrackRef.of(hit).key;
    final pending = _found[key] ??= _look(hit, servers);
    // A failure (no connection) is tried again next time.
    pending.catchError((Object _) {
      _found.remove(key);
      return null;
    });
    return pending;
  }

  Future<Lyrics?> _look(
    SearchHit hit,
    Future<List<Uri>> Function()? servers,
  ) async {
    final song = hit.mainSong;
    // MusicDatabase never looks these up: there are no words to find.
    if (languagesOf(song?.language).contains(noWordsLanguage)) {
      return const Lyrics(instrumental: true, source: 'MusicDatabase');
    }
    if (song != null && servers != null) {
      if (await _fromServer(song.id, servers) case final lyrics?) {
        return lyrics;
      }
    }
    return _fromLrclib(hit);
  }

  /// `null` sends the song to LRCLIB: the server has no lyrics for it (404) or can't answer.
  Future<Lyrics?> _fromServer(
    int songId,
    Future<List<Uri>> Function() servers,
  ) async {
    final List<Uri> addresses;
    try {
      addresses = await servers();
    } catch (e) {
      debugPrint('Server addresses for lyrics failed: $e');
      return null;
    }
    for (final base in addresses) {
      final Object? json;
      try {
        json = await _getServerJson(base.resolve('lyrics/$songId'));
      } catch (e) {
        debugPrint('Lyrics from the server failed: $e');
        continue;
      }
      if (json is! Map) return null;
      final source = _serverCredit(json['source']);
      final alternatives = json['latin_alternatives'];
      final synced = json['synced'] as String? ?? '';
      final offsets = json['offsets'];
      final lyrics = Lyrics(
        plain: json['plain'] as String?,
        synced: parseLrc(synced),
        syncedHash: syncedLyricsHash(synced),
        offsets: {
          if (offsets is Map)
            for (final MapEntry(:key, :value) in offsets.entries)
              if (key is String && value is int)
                key: Duration(milliseconds: value),
        },
        instrumental: json['instrumental'] == true,
        source: source,
        latin: _latinOf(json['plain_latin'], json['synced_latin'], source),
        latinAlternatives: {
          if (alternatives is Map)
            for (final MapEntry(:key, :value) in alternatives.entries)
              if (key is String && value is Map)
                key: ?_latinOf(value['plain'], value['synced'], source),
        },
      );
      // Plain text alone is often on purpose (the synced lines didn't fit the song's
      // video): LRCLIB's synced lines aren't asked for instead.
      return lyrics.isEmpty ? null : lyrics;
    }
    return null;
  }

  /// A Latin text the server sent, `null` when it's missing (an older server) or empty.
  static Lyrics? _latinOf(Object? plain, Object? synced, String source) {
    final latin = Lyrics(
      plain: plain is String ? plain : null,
      synced: parseLrc(synced is String ? synced : ''),
      source: source,
    );
    return latin.isEmpty ? null : latin;
  }

  static String _serverCredit(Object? source) => switch (source) {
    'lrclib_fetcher' => 'MusicDatabase (LRCLIB)',
    'library_tags_fetcher' => l10n.lyricsSourceFileTags,
    'genius_lyrics_fetcher' => 'MusicDatabase (Genius)',
    'musixmatch_fetcher' => 'MusicDatabase (Musixmatch)',
    'lyricstranslate_fetcher' => 'MusicDatabase (LyricsTranslate)',
    'tekstowo_fetcher' => 'MusicDatabase (Tekstowo)',
    'fajnanuta_fetcher' => 'MusicDatabase (FajnaNuta)',
    _ => 'MusicDatabase',
  };

  Future<Lyrics?> _fromLrclib(SearchHit hit) async {
    final query = {
      'track_name': hit.title,
      'artist_name': hit.artistLabel,
      if (hit.album case final album? when album.isNotEmpty)
        'album_name': album,
    };
    final exact = await _getJson(Uri.https('lrclib.net', '/api/get', query));
    if (exact is Map) return _lyricsOf(exact);
    final found = await _getJson(
      Uri.https('lrclib.net', '/api/search', {
        'track_name': hit.title,
        'artist_name': hit.artistLabel,
      }),
    );
    if (found is List && found.isNotEmpty && found.first is Map) {
      return _lyricsOf(found.first as Map);
    }
    return null;
  }

  static Lyrics? _lyricsOf(Map<Object?, Object?> json) {
    final synced = json['syncedLyrics'] as String? ?? '';
    final lyrics = Lyrics(
      plain: json['plainLyrics'] as String?,
      synced: parseLrc(synced),
      syncedHash: syncedLyricsHash(synced),
      lrclibId: json['id'] as int?,
      instrumental: json['instrumental'] == true,
    );
    return lyrics.isEmpty ? null : lyrics;
  }
}

/// `null` for 404 (LRCLIB's "not found").
Future<Object?> _httpGetJson(Uri uri) => _getJsonWith(
  HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'LeinaPlayer (private music app)',
  uri,
  const Duration(seconds: 15),
);

/// `null` for 404 (no lyrics in MusicDatabase); short timeouts, as LRCLIB is still to be asked.
Future<Object?> _serverGetJson(Uri uri) => _getJsonWith(
  ServerTrust.instance.client()..connectionTimeout = const Duration(seconds: 3),
  uri,
  const Duration(seconds: 8),
);

Future<Object?> _getJsonWith(
  HttpClient client,
  Uri uri,
  Duration timeout,
) async {
  try {
    final response = await (await client.getUrl(uri)).close().timeout(timeout);
    if (response.statusCode == HttpStatus.notFound) {
      await response.drain<void>();
      return null;
    }
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    return jsonDecode(await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}
