import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/song_list_file.dart';

List<int> _zip(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.add(ArchiveFile.bytes(key, utf8.encode(value)));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  test('a text file: lines, cells split at tabs, a BOM and CRLF dropped', () {
    final bytes = [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('Konkret\tDrań\r\nBlur - Song 2\r\n'),
    ];
    expect(readSongListFile('lista.txt', bytes), [
      ['Konkret', 'Drań'],
      ['Blur - Song 2'],
    ]);
  });

  test('a UTF-16 text file', () {
    final units = '﻿Konkret - Drań\n'.codeUnits;
    final bytes = [
      for (final u in units) ...[u & 0xFF, u >> 8],
    ];
    expect(readSongListFile('lista.txt', bytes), [
      ['Konkret - Drań'],
    ]);
  });

  test('a CSV file, quoted cells and semicolons', () {
    expect(
      readSongListFile(
        'a.csv',
        utf8.encode(
          'Artist,Song\n"Crosby, Stills & Nash","Helplessly ""Hoping"""\n',
        ),
      ),
      [
        ['Artist', 'Song'],
        ['Crosby, Stills & Nash', 'Helplessly "Hoping"'],
      ],
    );
    expect(
      readSongListFile('b.csv', utf8.encode('Konkret;Drań\nBlur;Song 2\n')),
      [
        ['Konkret', 'Drań'],
        ['Blur', 'Song 2'],
      ],
    );
  });

  test('an Excel sheet: shared and inline strings, numbers, gaps kept', () {
    final bytes = _zip({
      'xl/sharedStrings.xml':
          '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<si><t>Artist</t></si><si><t>Song</t></si>'
          '<si><r><t>Kon</t></r><r><t>kret</t></r></si></sst>',
      'xl/worksheets/sheet1.xml':
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<sheetData>'
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="C2" t="inlineStr"><is><t>Drań</t></is></c></row>'
          '<row r="3"><c r="B3"><v>1517</v></c></row>'
          '</sheetData></worksheet>',
    });
    expect(readSongListFile('lista.xlsx', bytes), [
      ['Artist', 'Song'],
      ['Konkret', '', 'Drań'],
      ['', '1517'],
    ]);
  });

  test('a Word document: paragraphs, tabs, line breaks and tables', () {
    const w =
        'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
    final bytes = _zip({
      'word/document.xml':
          '<w:document $w><w:body>'
          '<w:p><w:r><w:t>1.</w:t></w:r><w:r><w:tab/><w:t xml:space="preserve">Konkret - </w:t></w:r>'
          '<w:r><w:t>Czarna Dama</w:t></w:r></w:p>'
          '<w:p><w:r><w:t>Blur</w:t><w:br/><w:t>Song 2</w:t></w:r></w:p>'
          '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Ocean</w:t></w:r></w:p></w:tc>'
          '<w:tc><w:p><w:r><w:t>Czas by krzyczeć</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
          '</w:body></w:document>',
    });
    expect(readSongListFile('lista.docx', bytes), [
      ['1.', 'Konkret - Czarna Dama'],
      ['Blur'],
      ['Song 2'],
      ['Ocean', 'Czas by krzyczeć'],
    ]);
  });

  test('old Office files and anything else are refused with a reason', () {
    expect(
      () => readSongListFile('lista.doc', [0xD0, 0xCF, 0x11, 0xE0]),
      throwsA(isA<SongListFileException>()),
    );
    expect(
      () => readSongListFile('lista.xlsx', [1, 2, 3]),
      throwsA(isA<SongListFileException>()),
    );
    expect(
      () => readSongListFile('obraz.png', [0x89, 0x50, 0x4E, 0x47]),
      throwsA(isA<SongListFileException>()),
    );
  });
}
