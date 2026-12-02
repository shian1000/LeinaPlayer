import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../l10n.dart';

/// A song list file the phone can't read; [message] is shown as it is.
class SongListFileException implements Exception {
  const SongListFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The extensions "Dodaj z pliku" reads.
const songListFileExtensions = ['txt', 'csv', 'tsv', 'xlsx', 'docx'];

/// The rows of a song list file ([songListFileExtensions]), each as its cells: a text file's
/// lines split at tabs, a CSV's fields, an Excel file's first sheet with a gap's cell left
/// empty, a Word document's paragraphs (a tab splits cells, a line break starts a row) and table
/// rows. Throws [SongListFileException] for anything else, and for the old `.doc` / `.xls`.
List<List<String>> readSongListFile(String fileName, List<int> bytes) {
  final extension = fileName.contains('.')
      ? fileName.split('.').last.toLowerCase()
      : '';
  switch (extension) {
    case 'txt' || 'tsv' || '':
      return songListRowsOfText(_decodeText(bytes));
    case 'csv':
      return _csvRows(_decodeText(bytes));
    case 'xlsx':
      return _xlsxRows(_unzip(bytes));
    case 'docx':
      return _docxRows(_unzip(bytes));
    case 'doc' || 'xls' || 'odt' || 'ods':
      throw SongListFileException(l10n.songListFileOldFormat);
    default:
      throw SongListFileException(l10n.songListFileUnsupported(extension));
  }
}

/// [text]'s non-empty lines, split at tabs.
List<List<String>> songListRowsOfText(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (line.trim().isNotEmpty) line.split('\t'),
];

String _decodeText(List<int> bytes) {
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
          (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final little = bytes[0] == 0xFF;
    final units = [
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ];
    return String.fromCharCodes(units);
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  return text.startsWith('﻿') ? text.substring(1) : text;
}

/// Comma-separated, or semicolon-separated when the first line has more semicolons (Excel's
/// CSV in Polish); quotes as Excel writes them.
List<List<String>> _csvRows(String text) {
  final firstLine = text.split('\n').first;
  final separator =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endRow() {
    row.add(cell.toString());
    cell.clear();
    if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(char);
      }
    } else if (char == '"') {
      quoted = true;
    } else if (char == separator) {
      row.add(cell.toString());
      cell.clear();
    } else if (char == '\n') {
      endRow();
    } else if (char != '\r') {
      cell.write(char);
    }
  }
  endRow();
  return rows;
}

Archive _unzip(List<int> bytes) {
  try {
    return ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw SongListFileException(l10n.songListFileDamaged);
  }
}

XmlDocument _xmlOf(Archive archive, String name) {
  final file = archive.findFile(name);
  if (file == null) throw SongListFileException(l10n.songListFileDamaged);
  try {
    return XmlDocument.parse(utf8.decode(file.content, allowMalformed: true));
  } on XmlException {
    throw SongListFileException(l10n.songListFileDamaged);
  }
}

/// A text run's text (`t`), with every run of a rich text cell joined.
String _texts(XmlElement element) => [
  for (final t in element.descendantElements)
    if (t.localName == 't') t.innerText,
].join();

List<List<String>> _xlsxRows(Archive archive) {
  final shared = archive.findFile('xl/sharedStrings.xml') == null
      ? const <String>[]
      : [
          for (final si in _xmlOf(
            archive,
            'xl/sharedStrings.xml',
          ).rootElement.childElements)
            if (si.localName == 'si') _texts(si),
        ];
  final sheets =
      [
        for (final f in archive.files)
          if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name)) f.name,
      ]..sort(
        (a, b) => int.parse(RegExp(r'\d+').firstMatch(a.split('/').last)![0]!)
            .compareTo(
              int.parse(RegExp(r'\d+').firstMatch(b.split('/').last)![0]!),
            ),
      );
  if (sheets.isEmpty) throw SongListFileException(l10n.songListFileDamaged);
  final rows = <List<String>>[];
  for (final rowElement in _xmlOf(
    archive,
    sheets.first,
  ).descendantElements.where((e) => e.localName == 'row')) {
    final row = <String>[];
    for (final c in rowElement.childElements.where((e) => e.localName == 'c')) {
      final column = _columnIndex(c.getAttribute('r'));
      while (column != null && row.length < column) {
        row.add('');
      }
      final value = c.childElements
          .where((e) => e.localName == 'v')
          .firstOrNull
          ?.innerText;
      row.add(switch (c.getAttribute('t')) {
        's' => shared.elementAtOrNull(int.tryParse(value ?? '') ?? -1) ?? '',
        'inlineStr' => _texts(c),
        _ => value ?? '',
      });
    }
    if (row.any((cell) => cell.trim().isNotEmpty)) rows.add(row);
  }
  return rows;
}

/// 0-based column of a cell reference ("C2" → 2).
int? _columnIndex(String? reference) {
  final letters = RegExp(r'^[A-Z]+').firstMatch(reference ?? '')?[0];
  if (letters == null) return null;
  var index = 0;
  for (final unit in letters.codeUnits) {
    index = index * 26 + unit - 64;
  }
  return index - 1;
}

List<List<String>> _docxRows(Archive archive) {
  final body = _xmlOf(
    archive,
    'word/document.xml',
  ).descendantElements.firstWhere((e) => e.localName == 'body');
  final rows = <List<String>>[];
  void addRow(List<String> row) {
    if (row.any((cell) => cell.trim().isNotEmpty)) rows.add(row);
  }

  for (final block in body.childElements) {
    if (block.localName == 'p') {
      for (final line in _paragraphLines(block)) {
        addRow(line.split('\t'));
      }
    } else if (block.localName == 'tbl') {
      for (final tr in block.descendantElements.where(
        (e) => e.localName == 'tr',
      )) {
        addRow([
          for (final tc in tr.childElements.where((e) => e.localName == 'tc'))
            [
              for (final p in tc.descendantElements.where(
                (e) => e.localName == 'p',
              ))
                ..._paragraphLines(p),
            ].join(' ').trim(),
        ]);
      }
    }
  }
  return rows;
}

/// A paragraph's text with tabs kept, split at its line breaks.
List<String> _paragraphLines(XmlElement paragraph) {
  final text = StringBuffer();
  // Only runs' children: the paragraph's properties have `w:tab` stops of their own.
  for (final e in paragraph.descendantElements.where(
    (e) => e.parentElement?.localName == 'r',
  )) {
    switch (e.localName) {
      case 't':
        text.write(e.innerText);
      case 'tab':
        text.write('\t');
      case 'br' || 'cr':
        text.write('\n');
    }
  }
  return text.toString().split('\n');
}
