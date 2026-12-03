import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/song_recognition.dart';

/// Shazam's answer for Kaizers Orchestra's "Evig Pint", cut down to what the app reads.
const _answer = {
  'matches': [
    {'id': '249550219', 'offset': 109.687},
  ],
  'tagid': 'B4E8C7C4-0000-0000-0000-000000000000',
  'track': {
    'key': '40245014',
    'title': 'Evig Pint',
    'subtitle': 'Kaizers Orchestra',
    'isrc': 'NOPVA0301030',
    'sections': [
      {
        'type': 'SONG',
        'metadata': [
          {'title': 'Album', 'text': 'Evig Pint'},
          {'title': 'Label', 'text': 'Indie Music Rights'},
          {'title': 'Released', 'text': '2002'},
        ],
      },
      {'type': 'LYRICS'},
    ],
  },
};

void main() {
  test('reads the song from a match', () {
    final song = parseShazamAnswer(_answer)!;
    expect(song.title, 'Evig Pint');
    expect(song.artist, 'Kaizers Orchestra');
    expect(song.album, 'Evig Pint');
    expect(song.year, 2002);
    expect(song.isrc, 'NOPVA0301030');
    expect(song.shazamKey, '40245014');
  });

  test('no match is no song', () {
    expect(parseShazamAnswer({'matches': [], 'tagid': 'x'}), isNull);
    expect(parseShazamAnswer(null), isNull);
    expect(
      parseShazamAnswer({
        'matches': [
          {'id': '1'},
        ],
        'track': {'title': 'Only a title'},
      }),
      isNull,
    );
  });

  test(
    'asks the way SongRec does: the signature as a data URI, its length',
    () async {
      late Uri asked;
      late Map<String, Object?> body;
      late String agent;
      final recognizer = ShazamRecognizer(
        post: (uri, text, userAgent) async {
          asked = uri;
          body = (jsonDecode(text) as Map).cast<String, Object?>();
          agent = userAgent;
          return _answer;
        },
      );
      final song = await recognizer.recognize(
        NearbySample(
          signature: Uint8List.fromList([1, 2, 3, 250]),
          sampleCount: 12 * 16000,
          at: DateTime(2026, 12, 2, 22, 40),
        ),
      );
      expect(song?.title, 'Evig Pint');
      expect(asked.host, 'amp.shazam.com');
      expect(
        asked.path,
        matches(
          RegExp(
            r'^/discovery/v5/en/US/android/-/tag/[0-9A-F-]{36}/[0-9a-f-]{36}$',
          ),
        ),
      );
      expect(asked.queryParameters['shazamapiversion'], 'v3');
      final signature = (body['signature']! as Map).cast<String, Object?>();
      expect(signature['samplems'], 12000);
      expect(
        signature['uri'],
        'data:audio/vnd.shazam.sig;base64,${base64Encode([1, 2, 3, 250])}',
      );
      expect(body['timestamp'], signature['timestamp']);
      expect(agent, startsWith('Dalvik/'));
    },
  );

  test('a sample from Android', () {
    final sample = NearbySample.fromChannel({
      'signature': Uint8List.fromList([9]),
      'samples': 16000 * 12,
      'at': DateTime(2026, 12, 2).millisecondsSinceEpoch,
    });
    expect(sample.length, const Duration(seconds: 12));
    expect(sample.at, DateTime(2026, 12, 2));
  });
}
