import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/song_list_file.dart';
import 'package:music_database_app/src/data/song_list_parser.dart';

/// The user's example lists (2026-12-02), as pasted from web pages and documents.
List<List<String>> _rows(String name) =>
    songListRowsOfText(File('test/data/song_lists/$name').readAsStringSync());

SongListReading _best(String name, {SongListHints? hints}) =>
    readSongList(_rows(name), hints: hints).first;

List<(String?, String)> _pairs(SongListReading reading) => [
  for (final e in reading.entries) (e.artist, e.title),
];

class _Hints implements SongListHints {
  _Hints({this.artists = const {}, this.songs = const {}});

  final Set<String> artists;
  final Set<(String, String)> songs;

  @override
  bool knowsArtist(String name) => artists.contains(name);

  @override
  bool knowsSong(String artist, String title) =>
      songs.contains((artist, title));
}

void main() {
  test('numbered "Artist - Title" lines', () {
    final reading = _best('list1.txt');
    expect(_pairs(reading), [
      ('Konkret', 'Czarna Dama'),
      ('Konkret', 'Oda samotności'),
      ('Ocean', 'Czas by krzyczeć'),
      ('Nirvana', 'Smells like teen spirit'),
      ('Konkret', 'Drań'),
    ]);
    expect(reading.entries.any((e) => e.isAlbum), isFalse);
  });

  test('a line marked [album] is an album', () {
    final reading = _best('list2.txt');
    expect(_pairs(reading), [
      ('Konkret', 'Czarna Dama'),
      ('Fleetwood Mac', 'Rumors'),
      ('Blur', 'Song 2'),
    ]);
    expect([for (final e in reading.entries) e.isAlbum], [false, true, false]);
  });

  test('"Title" (Artist) with numbers and lengths', () {
    final pairs = _pairs(_best('list3.txt'));
    expect(pairs, hasLength(12));
    expect(pairs.first, ('Michael Hunter', 'San Andreas Theme Song'));
    expect(pairs[4], (
      'Ronnie Hudson & the Street People',
      'West Coast Poplock',
    ));
    expect(pairs.last, ('Raze', 'Break 4 Love'));
  });

  test('records over several lines: title, writers, artist, length', () {
    final reading = _best('list4.txt');
    final pairs = _pairs(reading);
    expect(pairs, hasLength(15));
    expect(pairs[0], (null, 'Bounce FM Intro'));
    expect(pairs[1], ('Kool & the Gang', 'Hollywood Swinging'));
    expect(pairs[2], ('Rick James', 'Cold Blooded'));
    expect(pairs[10], ('Ohio Players', 'Funky Worm'));
    expect(pairs[13], (
      'Mike Blakeney',
      'Glory Hole Theme Park: Fun With Strangers',
    ));
    expect(pairs[14], ('Various artists', 'Eris Pump Up Shoes'));
  });

  test('Artist - "Title" (year) with a star', () {
    final pairs = _pairs(_best('list5.txt'));
    expect(pairs, hasLength(15));
    expect(pairs.first, ('Helmet', 'Unsung'));
    expect(pairs[6], ("Guns N' Roses", 'Welcome to the Jungle'));
    expect(pairs[8], ('Ozzy Osbourne', 'Hellraiser'));
    expect(pairs[10], ('Rage Against the Machine', 'Killing in the Name'));
  });

  test('a table with a header row; other columns are left out', () {
    final pairs = _pairs(_best('list6.txt'));
    expect(pairs, hasLength(39));
    expect(pairs.first, ('Adiam Dymott', 'Miss You'));
    expect(pairs[6], ('Bomba Estéreo', 'Fuego'));
    expect(pairs[8], (
      'Buraka Som Sistema feat. Pongolove',
      'Kalemba (Wegue - Wegue)',
    ));
    expect(pairs[36], ('The Whitest Boy Alive', '1517'));
  });

  test('records of number, title with the year glued on, artist, length', () {
    final pairs = _pairs(_best('list7.txt'));
    expect(pairs, hasLength(28));
    expect(pairs[0], ('Low Roar', "Don't Be So Serious"));
    expect(pairs[4], ('Low Roar', "Please Don't Stop Chapter 1"));
    expect(pairs[6], ('Low Roar, Jófriður', 'Bones (feat. Jófriður)'));
    expect(pairs[10], (
      'Ludvig Forssell, Jenny Plant',
      'BB\'s Theme (From "Death Stranding" Score)',
    ));
    expect(pairs[17], ('Low Roar', 'Waiting (10 Years)'));
  });

  test('the database tells which side is the artist', () {
    final rows = songListRowsOfText('Czarna Dama - Konkret\nDrań - Konkret\n');
    expect(_pairs(readSongList(rows).first).first, ('Czarna Dama', 'Konkret'));
    final known = readSongList(rows, hints: _Hints(artists: {'Konkret'})).first;
    expect(_pairs(known), [('Konkret', 'Czarna Dama'), ('Konkret', 'Drań')]);
    final bySong = readSongList(
      rows,
      hints: _Hints(songs: {('Konkret', 'Drań')}),
    ).first;
    expect(_pairs(bySong).last, ('Konkret', 'Drań'));
  });

  test('the other readings are offered too, the swapped one among them', () {
    final readings = readSongList(_rows('list1.txt'));
    final swapped = readings.firstWhere(
      (r) => r.layout == readings.first.layout && r.swapped,
    );
    expect(_pairs(swapped).first, ('Czarna Dama', 'Konkret'));
  });

  test("a line that doesn't fit stays, unread, with its text", () {
    final reading = readSongList(
      songListRowsOfText(
        'Konkret - Czarna Dama\nCoś zupełnie innego\nBlur - Song 2\n',
      ),
    ).first;
    expect(reading.entries, hasLength(3));
    expect(reading.entries[1].readable, isFalse);
    expect(reading.entries[1].text, 'Coś zupełnie innego');
    expect(reading.readCount, 2);
  });

  test('nothing to read gives no reading', () {
    expect(readSongList(songListRowsOfText('\n\n  \n')), isEmpty);
  });
}
