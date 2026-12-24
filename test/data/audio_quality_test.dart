import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/audio_quality.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/playback/player_controller.dart';

void main() {
  test('a YouTube stream shows its format, bitrate and itag', () {
    expect(
      youTubeStreamQuality(
        const YouTubeAudioStream(url: 'u', itag: 251, bitrate: 135),
      ),
      (text: 'Opus, 135 kb/s (YouTube, itag 251)', short: 'Opus · 135 kb/s'),
    );
    expect(
      youTubeStreamQuality(
        const YouTubeAudioStream(url: 'u', itag: 140, bitrate: -1),
      ),
      (text: 'AAC (YouTube, itag 140)', short: 'AAC'),
    );
  });

  test('a song shown before it is loaded has no file to read', () {
    final printed = <String>[];
    final before = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
    addTearDown(() => debugPrint = before);
    playingQuality(
      const NowPlaying(title: 'T', artist: 'A', source: '', coverSeed: 's'),
    );
    expect(printed, isEmpty);
  });

  test('a file shows its format and average bitrate', () {
    expect(
      fileQuality(
        '/music/a.flac',
        sizeBytes: 30000000,
        duration: const Duration(minutes: 4),
      ),
      'FLAC, bezstratny, średnio 1000 kb/s',
    );
    expect(fileQuality('/music/a.m4a'), 'M4A (AAC lub ALAC)');
    expect(fileQuality('/cache/v.m4a', fromYouTube: true), 'AAC');
    expect(fileQuality('/music/a.MP3'), 'MP3');
  });

  test('the panel\'s short form names the format and average bitrate', () {
    final file = File(
      '${Directory.systemTemp.createTempSync('quality').path}/a.flac',
    )..writeAsBytesSync(List.filled(30000, 0));
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final quality = playingQuality(
      NowPlaying(title: 'T', artist: 'A', source: file.path, coverSeed: 's'),
      duration: const Duration(seconds: 2),
    );
    expect(quality.short, 'FLAC · 120 kb/s');
    expect(
      playingQuality(
        const NowPlaying(
          title: 'T',
          artist: 'A',
          source: 'https://server/library/7',
          coverSeed: 's',
        ),
        serverPath: '/music/a.mp3',
      ).short,
      'MP3',
    );
  });
}
