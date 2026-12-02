/// Reading a song list someone wrote or copied from a web page ("Dodaj z pliku"): which part
/// of each line is the artist and which the title. Every way the list could be laid out is
/// tried on the whole list ([readSongList]); the one that reads the most lines wins, with
/// music.db ([SongListHints]) telling which side is the artist.
library;

/// What music.db knows, to tell an artist from a title: `SongCatalog` behind it on the phone.
abstract interface class SongListHints {
  bool knowsArtist(String name);
  bool knowsSong(String artist, String title);
}

/// One song (or album) of a list.
class SongListEntry {
  const SongListEntry({
    required this.text,
    this.artist,
    this.title = '',
    this.isAlbum = false,
  });

  /// The line (or lines) as the file has them, shown for one not read.
  final String text;

  /// `null`: the list names none.
  final String? artist;

  /// Empty: the line wasn't read.
  final String title;

  /// Marked as a whole album ("Rumours [album]"); [title] is the album's name.
  final bool isAlbum;

  bool get readable => title.isNotEmpty;

  SongListEntry edited({
    String? artist,
    required String title,
    bool? isAlbum,
  }) => SongListEntry(
    text: text,
    artist: artist == null || artist.trim().isEmpty ? null : artist.trim(),
    title: title.trim(),
    isAlbum: isAlbum ?? this.isAlbum,
  );
}

enum SongListLayout {
  /// "Artist - Title" on a line.
  dash,

  /// `"Title" (Artist)` or `"Title" by Artist`.
  quoted,

  /// A table: the artist in one column, the title in another.
  columns,

  /// Numbered records over several lines: title, (writers,) artist, length.
  blocks,
}

/// One way of reading the whole list.
class SongListReading {
  SongListReading._(this.layout, this.entries, {required this.swapped});

  final SongListLayout layout;

  /// Artist and title the other way round from the layout's usual order.
  final bool swapped;
  final List<SongListEntry> entries;

  int get readCount => entries.where((e) => e.readable).length;

  double _score = 0;
}

/// Every reading of [rows] ([readSongListFile]'s cells) that reads at least one line, the most
/// likely first: most lines read, then music.db's word on the first lines (a song it has by that
/// artist and title, an artist it knows on one side), then a quoted side being the title, then
/// the usual order (artist first for a dash, the header's columns).
List<SongListReading> readSongList(
  List<List<String>> rows, {
  SongListHints? hints,
}) {
  final cells = [
    for (final row in rows)
      if (row.any((c) => c.trim().isNotEmpty)) [for (final c in row) c.trim()],
  ];
  if (cells.isEmpty) return const [];
  final header = _headerColumns(cells.first);
  final body = header == null ? cells : cells.sublist(1);
  final built = <(SongListReading, double)>[];
  void add(SongListLayout layout, bool swapped, List<_Read> reads) {
    final reading = SongListReading._(layout, [
      for (final r in reads) r.entry,
    ], swapped: swapped);
    if (reading.readCount == 0) return;
    built.add((reading, reads.fold(0.0, (sum, r) => sum + r.quoteBonus)));
  }

  final blocks = _blocks(body);
  if (blocks != null) {
    for (final swapped in [false, true]) {
      add(
        SongListLayout.blocks,
        swapped,
        _withoutGluedYears([
          for (final block in blocks) _readBlock(block, swapped: swapped),
        ]),
      );
    }
  }
  if (header != null) {
    add(SongListLayout.columns, false, [
      for (final row in body) _readColumns(row, header.$1, header.$2),
    ]);
  }
  final lines = [for (final row in body) _lineOf(row)];
  for (final swapped in [false, true]) {
    add(SongListLayout.dash, swapped, [
      for (final (i, line) in lines.indexed)
        _readDash(line, body[i], swapped: swapped),
    ]);
  }
  add(SongListLayout.quoted, false, [
    for (final (i, line) in lines.indexed) _readQuoted(line, body[i]),
  ]);
  if (header == null) {
    final columns = _contentColumns(body);
    for (final a in columns) {
      for (final t in columns) {
        if (a != t) {
          add(SongListLayout.columns, t < a, [
            for (final row in body) _readColumns(row, a, t),
          ]);
        }
      }
    }
  }

  final readings = <SongListReading>[];
  final seen = <String>{};
  for (final (i, (reading, quoteBonus)) in built.indexed) {
    final signature = [
      for (final e in reading.entries) '${e.artist}\u0000${e.title}',
    ].join('\u0001');
    if (!seen.add(signature)) continue;
    reading._score =
        reading.readCount * 10 +
        quoteBonus +
        _hintScore(reading, hints) -
        i * 0.01;
    readings.add(reading);
  }
  readings.sort((a, b) => b._score.compareTo(a._score));
  return readings;
}

/// How many of the first lines music.db agrees with: enough to tell the sides apart without
/// matching a whole long list once per reading.
const _hintedEntries = 25;

double _hintScore(SongListReading reading, SongListHints? hints) {
  if (hints == null) return 0;
  var score = 0.0;
  for (final e
      in reading.entries.where((e) => e.readable).take(_hintedEntries)) {
    final artist = e.artist;
    if (artist != null && !e.isAlbum && hints.knowsSong(artist, e.title)) {
      score += 8;
    } else if (artist != null && hints.knowsArtist(artist)) {
      score += 3;
    }
    if (hints.knowsArtist(e.title)) score -= 3;
  }
  return score;
}

class _Read {
  const _Read(this.entry, [this.quoteBonus = 0]);

  final SongListEntry entry;

  /// +1 when the title was in quotes, -1 when the artist was.
  final double quoteBonus;
}

String _textOf(List<String> cells) =>
    cells.where((c) => c.isNotEmpty).join('  ');

_Read _unread(List<String> cells) => _Read(SongListEntry(text: _textOf(cells)));

final _number = RegExp(r'^\d{1,4}[.)]?$');
final _duration = RegExp(r'^\(?\d{1,2}:\d{2}(?::\d{2})?\)?$');

/// The cells that say something: no empty ones, no lengths, no leading number.
List<(int, String)> _contentCells(List<String> row) {
  final content = <(int, String)>[];
  for (final (i, cell) in row.indexed) {
    if (cell.isEmpty || _duration.hasMatch(cell)) continue;
    if (content.isEmpty && _number.hasMatch(cell)) continue;
    content.add((i, cell));
  }
  return content;
}

/// The row as one line for [SongListLayout.dash] / [SongListLayout.quoted]: only a row with
/// one cell that says something is a line; a row of several is a table's.
String? _lineOf(List<String> row) {
  final content = _contentCells(row);
  return content.length == 1 ? content.single.$2 : null;
}

const _artistHeaders = {
  'artist',
  'artists',
  'performer',
  'performers',
  'band',
  'wykonawca',
  'wykonawcy',
  'artysta',
  'artyści',
  'zespół',
  'zespol',
  'interpret',
  'künstler',
  'исполнитель',
  'виконавець',
};
const _titleHeaders = {
  'song',
  'songs',
  'title',
  'track',
  'tytuł',
  'tytul',
  'utwór',
  'utwor',
  'piosenka',
  'song title',
  'track title',
  'titel',
  'песня',
  'название',
  'пісня',
  'назва',
};

/// The artist's and title's columns named by a header row, if [row] is one.
(int, int)? _headerColumns(List<String> row) {
  int? artist;
  int? title;
  for (final (i, cell) in row.indexed) {
    final name = cell.toLowerCase().replaceAll(RegExp(r'[:()]'), '').trim();
    if (artist == null && _artistHeaders.contains(name)) artist = i;
    if (title == null && _titleHeaders.contains(name)) title = i;
  }
  return artist != null && title != null ? (artist, title) : null;
}

/// The columns most rows of a table fill (up to three), when most rows are a table's.
List<int> _contentColumns(List<List<String>> rows) {
  final tableRows = [
    for (final row in rows)
      if (_contentCells(row).length >= 2) row,
  ];
  if (tableRows.length * 2 < rows.length) return const [];
  final filled = <int, int>{};
  for (final row in tableRows) {
    for (final (i, _) in _contentCells(row)) {
      filled[i] = (filled[i] ?? 0) + 1;
    }
  }
  return ([
    for (final MapEntry(:key, :value) in filled.entries)
      if (value * 2 >= tableRows.length) key,
  ]..sort()).take(3).toList();
}

_Read _readColumns(List<String> row, int artistColumn, int titleColumn) {
  final artist = _part(row.elementAtOrNull(artistColumn) ?? '');
  final title = _part(row.elementAtOrNull(titleColumn) ?? '');
  if (artist.text.isEmpty || title.text.isEmpty) return _unread(row);
  return _Read(
    SongListEntry(
      text: _textOf(row),
      artist: _artistName(artist.text),
      title: title.text,
      isAlbum: title.album || artist.album,
    ),
  );
}

final _dash = RegExp(r'\s+[-–—]\s+');

_Read _readDash(String? line, List<String> row, {required bool swapped}) {
  if (line == null) return _unread(row);
  final whole = _part(_withoutLeadingNumber(line));
  final match = _dash.firstMatch(whole.text);
  if (match == null) return _unread(row);
  final left = _part(whole.text.substring(0, match.start));
  final right = _part(whole.text.substring(match.end));
  final (artist, title) = swapped ? (right, left) : (left, right);
  if (artist.text.isEmpty || title.text.isEmpty) return _unread(row);
  return _Read(
    SongListEntry(
      text: line,
      artist: _artistName(artist.text),
      title: title.text,
      isAlbum: whole.album || title.album || artist.album,
    ),
    (title.quoted ? 1 : 0) - (artist.quoted ? 1 : 0),
  );
}

final _quotedThenArtist = RegExp(
  r'^["“„”](.+?)["”“]\s*(?:\((.+)\)|(?:by|-|–|—)\s+(.+))$',
  caseSensitive: false,
);

_Read _readQuoted(String? line, List<String> row) {
  if (line == null) return _unread(row);
  final whole = _part(_withoutLeadingNumber(line));
  final match = _quotedThenArtist.firstMatch(whole.text);
  if (match == null) return _unread(row);
  final title = _part(match[1]!);
  final artist = _part(match[2] ?? match[3]!);
  if (artist.text.isEmpty || title.text.isEmpty) return _unread(row);
  return _Read(
    SongListEntry(
      text: line,
      artist: _artistName(artist.text),
      title: title.text,
      isAlbum: whole.album || title.album,
    ),
  );
}

String _withoutLeadingNumber(String line) =>
    line.replaceFirst(RegExp(r'^\s*(?:\d{1,4}[.)]|[-•*·])\s*'), '');

/// Records starting at a row whose first cell is the next number (1, 2, 3…), when most of
/// them take more than one row; `null` for a list that isn't laid out so. Rows before the first
/// number (a heading) are left out.
List<List<List<String>>>? _blocks(List<List<String>> rows) {
  final blocks = <List<List<String>>>[];
  int? expected;
  for (final row in rows) {
    final first = row.firstWhere((c) => c.isNotEmpty, orElse: () => '');
    final number = _number.hasMatch(first)
        ? int.parse(first.replaceAll(RegExp(r'[.)]'), ''))
        : null;
    if (number != null && (expected == null || number == expected)) {
      blocks.add([row]);
      expected = number + 1;
    } else if (blocks.isNotEmpty) {
      blocks.last.add(row);
    }
  }
  if (blocks.length < 2) return null;
  final long = blocks.where((b) => b.length > 1).length;
  return long * 2 >= blocks.length ? blocks : null;
}

/// The title is the record's first text; the artist the text right before its length (an empty
/// cell there: no artist), else its last text. Writers between them are left out.
_Read _readBlock(List<List<String>> block, {required bool swapped}) {
  final tokens = <String>[];
  for (final (i, row) in block.indexed) {
    var cells = row;
    if (i == 0) {
      final numberAt = row.indexWhere((c) => c.isNotEmpty);
      cells = row.sublist(numberAt + 1);
    }
    tokens.addAll(cells);
  }
  final text = [for (final row in block) _textOf(row)].join('  ');
  final first = tokens.indexWhere((t) => t.isNotEmpty);
  if (first < 0) return _Read(SongListEntry(text: text));
  final length = tokens.lastIndexWhere(_duration.hasMatch);
  int? second;
  if (length > first + 1) {
    second = length - 1;
  } else if (length < 0) {
    final last = tokens.lastIndexWhere((t) => t.isNotEmpty);
    if (last > first) second = last;
  }
  final firstPart = _part(tokens[first]);
  final secondPart = second == null ? null : _part(tokens[second]);
  final title = swapped ? secondPart : firstPart;
  final artist = swapped ? firstPart : secondPart;
  if (title == null || title.text.isEmpty) {
    return _Read(SongListEntry(text: text));
  }
  return _Read(
    SongListEntry(
      text: text,
      artist: artist == null || artist.text.isEmpty
          ? null
          : _artistName(artist.text),
      title: title.text,
      isAlbum: title.album,
    ),
    (title.quoted ? 1 : 0) - ((artist?.quoted ?? false) ? 1 : 0),
  );
}

final _gluedYear = RegExp(r'^(.*\S)((?:19|20)\d{2})$');

/// Titles copied with the release year run on ("Give Up2020" — Spotify's album page): the
/// year goes when most titles end so.
List<_Read> _withoutGluedYears(List<_Read> reads) {
  final read = reads.where((r) => r.entry.readable).toList();
  final glued = read.where((r) => _gluedYear.hasMatch(r.entry.title)).length;
  if (read.isEmpty || glued * 5 < read.length * 3) return reads;
  return [
    for (final r in reads)
      if (_gluedYear.firstMatch(r.entry.title) case final m?)
        _Read(
          SongListEntry(
            text: r.entry.text,
            artist: r.entry.artist,
            title: m[1]!,
            isAlbum: r.entry.isAlbum,
          ),
          r.quoteBonus,
        )
      else
        r,
  ];
}

/// "Low Roar / Jófriður" as the phone writes several artists: "Low Roar, Jófriður".
String _artistName(String artist) =>
    artist.replaceAll(RegExp(r'\s+/\s+'), ', ');

final _albumMark = RegExp(
  r'\s*[(\[]\s*(?:full album|album|lp|cały album|caly album|płyta|plyta)\s*[)\]]$',
  caseSensitive: false,
);
final _trailingYear = RegExp(r'\s*[(\[](?:19|20)\d{2}[)\]]$');
final _trailingLength = RegExp(r'(?:^|\s+)\(?\d{1,2}:\d{2}(?::\d{2})?\)?$');
final _quotes = RegExp(r'^["“„”«](.*)["”“»]$');

/// [text] without what's said about the song rather than its name: a length, a year in
/// brackets, a trailing star, the album mark (remembered), quotes around it (remembered).
({String text, bool album, bool quoted}) _part(String text) {
  var album = false;
  var quoted = false;
  var current = text.trim();
  while (true) {
    var next = current
        .replaceFirst(RegExp(r'\s*\*+$'), '')
        .replaceFirst(_trailingLength, '')
        .replaceFirst(_trailingYear, '')
        .trim();
    if (_albumMark.hasMatch(next)) {
      album = true;
      next = next.replaceFirst(_albumMark, '').trim();
    }
    if (_quotes.firstMatch(next) case final m? when !m[1]!.contains('"')) {
      quoted = true;
      next = m[1]!.trim();
    }
    if (next == current) break;
    current = next;
  }
  return (text: current, album: album, quoted: quoted);
}
