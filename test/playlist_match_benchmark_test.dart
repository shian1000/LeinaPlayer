// Scores playlist matching against a real music.db (not part of the suite: skipped without
// PLAYLIST_MATCH_DIR, a folder holding music.db, tag.db, files.db (optional) and cases.json — a
// list of {video, video_title, channel, req_artist, req_title, duration_s, expected_song,
// was_in_db_before}). A track no name step finds is looked for by its library file, as the app
// does; "by the file alone" asks that step about every case, also those a name found. The
// video ids are never used: the answer would be music.db's own link.
//
//   PLAYLIST_MATCH_DIR=<folder> flutter test test/playlist_match_benchmark_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final source = Platform.environment['PLAYLIST_MATCH_DIR'];

  test('playlist matching', skip: source == null, () async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('playlist_match');
    addTearDown(() => root.delete(recursive: true));
    final sync = DatabaseSync(storageRoot: () async => root);
    for (final name in ['music.db', 'tag.db']) {
      await File('$source/$name').copy((await sync.localFile(name)).path);
    }
    if (File('$source/files.db').existsSync()) {
      await File('$source/files.db')
          .copy((await sync.localFile('files.db')).path);
    }
    final catalog = SongCatalog(sync);
    await catalog.ensureLoaded();
    expect(catalog.status, CatalogStatus.ready);
    final cases = (jsonDecode(
      await File('$source/cases.json').readAsString(),
    ) as List).cast<Map<String, dynamic>>();
    var matched = 0, total = 0, wrong = 0, falseHits = 0, storedMatched = 0;
    var storedWrong = 0, fileRight = 0, fileWrong = 0;
    final lines = <String>[];
    for (final c in cases) {
      final inDb = c['was_in_db_before'] == true;
      // A request with no video (a song list's line) has only the names sent.
      final title = c['video_title'] as String? ?? '';
      final channel = c['channel'] as String? ?? '';
      final parsed = title.isEmpty
          ? (artist: c['req_artist'] as String, title: c['req_title'] as String)
          : parseYouTubeTrack(title, channel, artistNamed: catalog.artistNamed);
      // A fresh import: by the video's title and channel, then (shown) by the stored names.
      final seconds = c['duration_s'] as int?;
      final duration = seconds == null ? null : Duration(seconds: seconds);
      final byFile = catalog.findByLibraryFile(
        title: parsed.title,
        artist: parsed.artist,
        duration: duration,
        videoTitle: title.isEmpty ? null : title,
        channel: channel.isEmpty ? null : channel,
      );
      final song =
          (title.isEmpty
              ? null
              : catalog.findByVideoTitle(title, channel, duration: duration)) ??
          catalog.findByName(
            title: parsed.title,
            artist: parsed.artist,
            duration: duration,
          ) ??
          byFile;
      final storedByFile = catalog.findByLibraryFile(
        title: c['req_title'] as String,
        artist: c['req_artist'] as String,
        duration: duration,
      );
      final expected = c['expected_song'] as int?;
      for (final (how, hit) in [
        ('import', byFile),
        if (title.isNotEmpty) ('stored', storedByFile),
      ]) {
        if (hit == null) continue;
        final right = inDb && hit.id == expected;
        right ? fileRight++ : fileWrong++;
        lines.add(
          'FILE $how ${right ? 'ok  ' : 'WRNG'} ${hit.id} ${hit.artistLabel} - ${hit.title}'
          '${hit.version == null ? '' : ' (${hit.version!.marker})'} for #$expected | '
          '${c['req_artist']} / ${c['req_title']} | $title | $seconds s',
        );
      }
      if (!inDb) {
        if (song != null) falseHits++;
        lines.add(
          'NEW  ${song == null ? 'ok  ' : 'HIT ${song.id} ${song.artistLabel} - ${song.title}'}'
          ' | $title | $channel',
        );
        continue;
      }
      total++;
      final stored =
          catalog.findByName(
            title: c['req_title'] as String,
            artist: c['req_artist'] as String,
            duration: duration,
          ) ??
          storedByFile;
      if (stored?.id == expected) {
        storedMatched++;
      } else if (stored != null) {
        storedWrong++;
      }
      final String mark;
      if (song?.id == expected) {
        matched++;
        mark = 'ok  ';
      } else if (song != null) {
        wrong++;
        mark = 'WRNG';
      } else {
        mark = 'MISS';
      }
      lines.add(
        '$mark #$expected | ${title.isEmpty ? '(no video)' : title} | $channel => '
        '${parsed.artist} / ${parsed.title}'
        '${song != null && song.id != expected ? ' GOT ${song.id} ${song.artistLabel} - ${song.title}' : ''}',
      );
    }
    lines.add(
      'matched $matched / $total, wrong $wrong, new-but-hit $falseHits; by the names sent (stored): '
      '$storedMatched, wrong $storedWrong; by the file alone: $fileRight, wrong $fileWrong',
    );
    await File('$source/result.txt').writeAsString('${lines.join('\n')}\n');
    // ignore: avoid_print
    print(lines.last);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
