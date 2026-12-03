import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'song_catalog.dart';
import 'song_list_import.dart';

/// A few seconds heard by the microphone, as the Shazam signature Android made of them
/// (`ShazamSignature.kt`, `NearbyMusic.kt`) — the recording itself never leaves the phone.
class NearbySample {
  const NearbySample({
    required this.signature,
    required this.sampleCount,
    required this.at,
  });

  static const sampleRate = 16000;

  final Uint8List signature;
  final int sampleCount;
  final DateTime at;

  Duration get length =>
      Duration(milliseconds: sampleCount * 1000 ~/ sampleRate);

  static NearbySample fromChannel(Map<Object?, Object?> map) => NearbySample(
    signature: map['signature']! as Uint8List,
    sampleCount: map['samples']! as int,
    at: DateTime.fromMillisecondsSinceEpoch(map['at']! as int),
  );
}

/// What Shazam said a sample is.
class RecognizedSong {
  const RecognizedSong({
    required this.title,
    required this.artist,
    this.album,
    this.year,
    this.isrc,
    this.shazamKey,
  });

  final String title;
  final String artist;
  final String? album;
  final int? year;
  final String? isrc;

  /// Shazam's own id of the track (`track.key`).
  final String? shazamKey;
}

/// Shazam's answer read: the song, or `null` when nothing matched.
RecognizedSong? parseShazamAnswer(Object? json) {
  if (json is! Map) return null;
  final matches = json['matches'];
  final track = json['track'];
  if (matches is! List || matches.isEmpty || track is! Map) return null;
  final title = (track['title'] as String?)?.trim() ?? '';
  final artist = (track['subtitle'] as String?)?.trim() ?? '';
  if (title.isEmpty || artist.isEmpty) return null;
  String? metadata(String name) {
    for (final section in track['sections'] as List? ?? const []) {
      if (section is! Map || section['type'] != 'SONG') continue;
      for (final entry in section['metadata'] as List? ?? const []) {
        if (entry is Map && entry['title'] == name) {
          return (entry['text'] as String?)?.trim();
        }
      }
    }
    return null;
  }

  return RecognizedSong(
    title: title,
    artist: artist,
    album: metadata('Album'),
    year: int.tryParse(metadata('Released') ?? ''),
    isrc: track['isrc'] as String?,
    shazamKey: track['key'] as String?,
  );
}

/// Shazam's limit on how often one address may ask was hit.
class ShazamRateLimited implements Exception {
  const ShazamRateLimited();

  @override
  String toString() => 'Shazam: HTTP 429 (rate limited)';
}

/// Asks Shazam what a [NearbySample] is, the way its Android app does — no key, an unofficial
/// way in (SongRec's `communication.rs`), so it may stop working whenever Shazam changes it.
class ShazamRecognizer {
  ShazamRecognizer({
    Future<Object?> Function(Uri uri, String body, String userAgent)? post,
    Random? random,
  }) : _post = post ?? _httpPost,
       _random = random ?? Random();

  final Future<Object?> Function(Uri uri, String body, String userAgent) _post;
  final Random _random;

  // A few of SongRec's: the phone models Shazam's Android app is seen from.
  static const _userAgents = [
    'Dalvik/2.1.0 (Linux; U; Android 5.0.2; VS980 4G Build/LRX22G)',
    'Dalvik/2.1.0 (Linux; U; Android 5.1.1; SM-P905V Build/LMY47X)',
    'Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G920F Build/MMB29K)',
    'Dalvik/2.1.0 (Linux; U; Android 5.0; SM-G900F Build/LRX21T)',
    'Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G928F Build/MMB29K)',
    'Dalvik/2.1.0 (Linux; U; Android 6.0.1; D6603 Build/23.5.A.0.570)',
  ];

  Future<RecognizedSong?> recognize(NearbySample sample) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final body = jsonEncode({
      'geolocation': {'altitude': 300, 'latitude': 45, 'longitude': 2},
      'signature': {
        'samplems': sample.length.inMilliseconds,
        'timestamp': now,
        'uri':
            'data:audio/vnd.shazam.sig;base64,${base64Encode(sample.signature)}',
      },
      'timestamp': now,
      'timezone': 'Europe/Paris',
    });
    final uri = Uri.parse(
      'https://amp.shazam.com/discovery/v5/en/US/android/-/tag/'
      '${_uuid().toUpperCase()}/${_uuid()}'
      '?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3'
      '&sharehub=true&video=v3',
    );
    return parseShazamAnswer(
      await _post(uri, body, _userAgents[_random.nextInt(_userAgents.length)]),
    );
  }

  String _uuid() {
    final bytes = [for (var i = 0; i < 16; i++) _random.nextInt(256)];
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

Future<Object?> _httpPost(Uri uri, String body, String userAgent) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = userAgent;
  try {
    final request = await client.postUrl(uri);
    request.headers
      ..contentType = ContentType.json
      ..set('Content-Language', 'en_US');
    request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode == 429) {
      await response.drain<void>();
      throw const ShazamRateLimited();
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

/// The music.db song Shazam heard, found by its names as a song list's line is
/// ([songOfListedNames]: a settled request, else [SongCatalog.findByName], which also reads
/// Shazam's "A feat. B" and "A & B").
CatalogSong? songOfRecognized(SongCatalog catalog, RecognizedSong song) =>
    songOfListedNames(catalog, artist: song.artist, title: song.title);
