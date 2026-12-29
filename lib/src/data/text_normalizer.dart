/// Search normalization matching MusicDatabase's `normalize()` (`src/utils/common/normalizer.py`,
/// default flags), so the phone finds the same songs for a query as the backend does: accents
/// stripped, a few special letters spelled out, apostrophes dropped, other punctuation turned into
/// spaces, whitespace collapsed, lower case.
library;

// Dart has no Unicode decomposition, so letters whose NFKD form is "ASCII letter + combining
// marks" (or, like "ſ" and "ϐ", one other letter) are listed here, generated from Python's
// `unicodedata` (Latin-1 Supplement, Latin Extended-A/B, Latin Extended Additional, Greek,
// Cyrillic and kana: "Вахтёрам" is "вахтерам", "Летний" "летнии", "ブルース" "フルース" — so a
// title with the voiced mark as a combining U+3099, "フ\u3099ルース" as YouTube sent LUCKY TAPES'
// "レイディ・ブルース", is the same title). Index i of [_accented] maps to index i of [_plain].
const _accented =
    'ÀÁÂÃÄÅÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝàáâãäåçèéêëìíîïñòóôõöùúûüýÿĀāĂăĄąĆ'
    'ćĈĉĊċČčĎďĒēĔĕĖėĘęĚěĜĝĞğĠġĢģĤĥĨĩĪīĬĭĮįİĴĵĶķĹĺĻļĽľŃńŅņŇňŌōŎŏŐő'
    'ŔŕŖŗŘřŚśŜŝŞşŠšŢţŤťŨũŪūŬŭŮůŰűŲųŴŵŶŷŸŹźŻżŽžſƠơƯưǍǎǏǐǑǒǓǔǕǖǗǘǙǚ'
    'ǛǜǞǟǠǡǦǧǨǩǪǫǬǭǰǴǵǸǹǺǻȀȁȂȃȄȅȆȇȈȉȊȋȌȍȎȏȐȑȒȓȔȕȖȗȘșȚțȞȟȦȧȨȩȪȫȬȭȮ'
    'ȯȰȱȲȳḀḁḂḃḄḅḆḇḈḉḊḋḌḍḎḏḐḑḒḓḔḕḖḗḘḙḚḛḜḝḞḟḠḡḢḣḤḥḦḧḨḩḪḫḬḭḮḯḰḱḲḳḴḵḶ'
    'ḷḸḹḺḻḼḽḾḿṀṁṂṃṄṅṆṇṈṉṊṋṌṍṎṏṐṑṒṓṔṕṖṗṘṙṚṛṜṝṞṟṠṡṢṣṤṥṦṧṨṩṪṫṬṭṮṯṰṱṲ'
    'ṳṴṵṶṷṸṹṺṻṼṽṾṿẀẁẂẃẄẅẆẇẈẉẊẋẌẍẎẏẐẑẒẓẔẕẖẗẘẙẛẠạẢảẤấẦầẨẩẪẫẬậẮắẰằẲẳ'
    'ẴẵẶặẸẹẺẻẼẽẾếỀềỂểỄễỆệỈỉỊịỌọỎỏỐốỒồỔổỖỗỘộỚớỜờỞởỠỡỢợỤụỦủỨứỪừỬửỮữ'
    'ỰựỲỳỴỵỶỷỸỹ'
    'ΆΈΉΊΌΎΏΐΪΫάέήίΰϊϋόύώϐϑϒϓϔϕϖϰϱϲϴϵϹЀЁЃЇЌЍЎЙй'
    'ѐёѓїќѝўѶѷӁӂӐӑӒӓӖӗӚӛӜӝӞӟӢӣӤӥӦӧӪӫӬӭӮӯӰӱӲӳӴӵӸӹ'
    'がぎぐげござじずぜぞだぢづでどばぱびぴぶぷべぺぼぽゔゞ'
    'ガギグゲゴザジズゼゾダヂヅデドバパビピブプベペボポヴヷヸヹヺヾ';
const _plain =
    'AAAAAACEEEEIIIINOOOOOUUUUYaaaaaaceeeeiiiinooooouuuuyyAaAaAaC'
    'cCcCcCcDdEeEeEeEeEeGgGgGgGgHhIiIiIiIiIJjKkLlLlLlNnNnNnOoOoOo'
    'RrRrRrSsSsSsSsTtTtUuUuUuUuUuUuWwYyYZzZzZzsOoUuAaIiOoUuUuUuUu'
    'UuAaAaGgKkOoOojGgNnAaAaAaEeEeIiIiOoOoRrRrUuUuSsTtHhAaEeOoOoO'
    'oOoYyAaBbBbBbCcDdDdDdDdDdEeEeEeEeEeFfGgHhHhHhHhHhIiIiKkKkKkL'
    'lLlLlLlMmMmMmNnNnNnNnOoOoOoOoPpPpRrRrRrRrSsSsSsSsSsTtTtTtTtU'
    'uUuUuUuUuVvVvWwWwWwWwWwXxXxYyZzZzZzhtwysAaAaAaAaAaAaAaAaAaAa'
    'AaAaEeEeEeEeEeEeEeEeIiIiOoOoOoOoOoOoOoOoOoOoOoOoUuUuUuUuUuUu'
    'UuYyYyYyYy'
    'ΑΕΗΙΟΥΩιΙΥαεηιυιυουωβθΥΥΥφπκρςΘεΣЕЕГІКИУИи'
    'еегікиуѴѵЖжАаАаЕеӘәЖжЗзИиИиОоӨөЭэУуУуУуЧчЫы'
    'かきくけこさしすせそたちつてとははひひふふへへほほうゝ'
    'カキクケコサシスセソタチツテトハハヒヒフフヘヘホホウワヰヱヲヽ';

/// Letters that don't decompose; same table as `_SPECIAL_REPLACEMENTS` in normalizer.py, plus
/// the capital "ẞ" ("WEIẞT" is "weisst" — normalize.py lower-cases it to "ß" after the table).
const _special = {
  'ß': 'ss',
  'ẞ': 'SS',
  'Æ': 'AE',
  'æ': 'ae',
  'Œ': 'OE',
  'œ': 'oe',
  'Ø': 'O',
  'ø': 'o',
  'Ł': 'L',
  'ł': 'l',
  'Đ': 'D',
  'đ': 'd',
};

// Halfwidth katakana and their punctuation (U+FF61–U+FF9D), as NFKD writes them: "ﾃﾚｷｬｽﾀｰ"
// is "テレキャスター", "･" (U+FF65) "・". The halfwidth voiced marks after them (U+FF9E, U+FF9F)
// are dropped, as the combining ones are.
const _halfwidth =
    '｡｢｣､･ｦｧｨｩｪｫｬｭｮｯｰｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ';
const _fullwidthKana =
    '。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン';

final _letterMap = <int, String>{
  for (var i = 0; i < _accented.length; i++) _accented.codeUnitAt(i): _plain[i],
  for (final e in _special.entries) e.key.codeUnitAt(0): e.value,
  // Fullwidth ASCII ("ＡＢＣ！", U+FF01–U+FF5E) as ASCII and the ideographic space as a space,
  // as NFKD writes them.
  for (var unit = 0xff01; unit <= 0xff5e; unit++)
    unit: String.fromCharCode(unit - 0xfee0),
  0x3000: ' ',
  for (var i = 0; i < _halfwidth.length; i++)
    _halfwidth.codeUnitAt(i): _fullwidthKana[i],
  0xff9e: '',
  0xff9f: '',
};

final _apostrophes = RegExp(
  '[\'`\u00b4\u02b9\u02bc\u02bb\u02bd\u0374\uff07\u2018\u2019\u201a\u201b\u2032\u2035]',
);
// Dropped, not turned into spaces, as normalize.py drops what NFKD leaves combining and the
// invisible format characters: "ブ" may come as "フ" + U+3099, "é" as "e" + U+0301.
final _marks = RegExp(r'[\p{Mn}\p{Me}\p{Cf}]', unicode: true);
final _punctuation = RegExp(r'[^\p{L}\p{N}_\s]', unicode: true);
final _spaces = RegExp(r'\s+');

// Letterlike Symbols standing in the holes of the Mathematical Alphanumeric Symbols block
// ("ℎ" is italic h, "ℬ" script B), as NFKC writes them.
const _letterlike = {
  0x2102: 'C', 0x210A: 'g', 0x210B: 'H', 0x210C: 'H', 0x210D: 'H', //
  0x210E: 'h', 0x2110: 'I', 0x2111: 'I', 0x2112: 'L', 0x2115: 'N',
  0x2119: 'P', 0x211A: 'Q', 0x211B: 'R', 0x211C: 'R', 0x211D: 'R',
  0x2124: 'Z', 0x2128: 'Z', 0x212C: 'B', 0x212D: 'C', 0x212F: 'e',
  0x2130: 'E', 0x2131: 'F', 0x2133: 'M', 0x2134: 'o',
};

/// [text] with the styled letters and digits of Unicode's Mathematical Alphanumeric Symbols
/// (U+1D400–U+1D7FF: bold "𝐂𝐥𝐚𝐬𝐬𝐢𝐱", italic, script, fraktur, double-struck, sans-serif,
/// monospace — the "fancy fonts" uploaders write titles in) as plain ASCII, as NFKC writes them:
/// "𝐍𝐞𝐯𝐞𝐫 𝐍𝐞𝐯𝐞𝐫 𝐂𝐨𝐦𝐞𝐬" is "Never Never Comes" (playlist "Ну пиздець!", 2026-12-18). The
/// styled Greek letters stay. [text] itself when it has none.
String foldStyledLetters(String text) {
  if (!text.codeUnits.any((u) => u == 0xD835 || (u >= 0x2102 && u <= 0x2134))) {
    return text;
  }
  final out = StringBuffer();
  for (final rune in text.runes) {
    if (rune >= 0x1D400 && rune <= 0x1D6A3) {
      // Thirteen styles of 52 letters, A–Z then a–z.
      final i = (rune - 0x1D400) % 52;
      out.writeCharCode(i < 26 ? 0x41 + i : 0x61 + i - 26);
    } else if (rune >= 0x1D7CE && rune <= 0x1D7FF) {
      out.writeCharCode(0x30 + (rune - 0x1D7CE) % 10);
    } else if (_letterlike[rune] case final letter?) {
      out.write(letter);
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

String normalizeForSearch(String? text) {
  if (text == null || text.isEmpty) return '';
  text = _fixMixedScriptWords(foldStyledLetters(text));
  final buffer = StringBuffer();
  for (final unit in text.codeUnits) {
    final replacement = _letterMap[unit];
    if (replacement != null) {
      buffer.write(replacement);
    } else {
      buffer.writeCharCode(unit);
    }
  }
  // One pass with each character's class remembered, not four Unicode regexes over the whole
  // text: those were most of the first search's time over the whole catalog.
  final out = StringBuffer();
  var ascii = true;
  var space = false;
  for (final rune in buffer.toString().runes) {
    switch (_classOf(rune)) {
      case _CharClass.dropped:
        break;
      case _CharClass.space:
        space = true;
      case _CharClass.kept:
        if (space && out.isNotEmpty) out.writeCharCode(0x20);
        space = false;
        out.writeCharCode(rune);
        if (rune > 0x7f) ascii = false;
    }
  }
  final result = out.toString();
  return ascii ? _asciiLower(result) : result.toLowerCase();
}

// Latin and Cyrillic letters drawn the same (MusicDatabase's `_LATIN_TO_CYRILLIC_LOOKALIKE`,
// `script_utils.py`).
const _latinToCyrillic = {
  'A': 'А',
  'B': 'В',
  'C': 'С',
  'E': 'Е',
  'H': 'Н',
  'I': 'І',
  'K': 'К',
  'M': 'М',
  'O': 'О', //
  'P': 'Р',
  'T': 'Т',
  'X': 'Х',
  'Ï': 'Ї',
  'a': 'а',
  'c': 'с',
  'e': 'е',
  'i': 'і',
  'o': 'о', //
  'p': 'р', 'x': 'х', 'y': 'у', 'ï': 'ї',
};
final _cyrillicToLatin = {
  for (final e in _latinToCyrillic.entries) e.value: e.key,
};
final _word = RegExp(r'[\p{L}\p{M}\p{N}_]+', unicode: true);
final _latin = RegExp(r'\p{Script=Latin}', unicode: true);
final _greek = RegExp(r'\p{Script=Greek}', unicode: true);
const _greekToLatin = {
  'Α': 'A', 'Β': 'B', 'Ε': 'E', 'Ζ': 'Z', 'Η': 'H', 'Ι': 'I', 'Κ': 'K', //
  'Μ': 'M', 'Ν': 'N', 'Ο': 'O', 'Ρ': 'P', 'Τ': 'T', 'Υ': 'Y', 'Χ': 'X',
  'ο': 'o',
};
final _cyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);

/// [text] with every word mixing Latin and Cyrillic look-alike letters written wholly in the
/// alphabet most of its letters use: "Наc" with a Latin "c" (Тартак's "Ніхто Крім Наc" as
/// YouTube sent it, 2026-12-16) is "Нас", "Вjörk" "Björk" — MusicDatabase's
/// `fix_mixed_script_words()`, which its `normalize()` runs. A tie ("COVERКАВЕР"), a letter with
/// no look-alike or a third script ("ИΔΤVИ") leaves the word as it is. A Latin word with Greek
/// look-alikes ("eΧ dream" with a Chi, 2026-12-26) is Latin whatever the count, as Greek has
/// other letters too — the phone's own, MusicDatabase's function knows only Cyrillic.
String _fixMixedScriptWords(String text) {
  var latin = false, cyrillic = false, greek = false;
  for (final unit in text.codeUnits) {
    if (unit >= 0x400 && unit <= 0x4ff) {
      cyrillic = true;
    } else if (unit >= 0x370 && unit <= 0x3ff) {
      greek = true;
    } else if ((unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7a ||
        unit >= 0xc0 && unit <= 0x24f) {
      latin = true;
    }
  }
  if (latin && greek) {
    text = text.replaceAllMapped(_word, (m) {
      final word = m[0]!;
      if (!_latin.hasMatch(word) || _cyrillic.hasMatch(word)) return word;
      final fixed = word.replaceAllMapped(
        _greek,
        (g) => _greekToLatin[g[0]] ?? g[0]!,
      );
      return _greek.hasMatch(fixed) ? word : fixed;
    });
  }
  if (!latin || !cyrillic) return text;
  return text.replaceAllMapped(_word, (m) {
    final word = m[0]!;
    final chars = [for (final rune in word.runes) String.fromCharCode(rune)];
    var latins = 0, cyrillics = 0;
    for (final char in chars) {
      if (_latin.hasMatch(char)) {
        latins++;
      } else if (_cyrillic.hasMatch(char)) {
        cyrillics++;
      } else if (_letter.hasMatch(char)) {
        return word;
      }
    }
    if (latins == 0 || cyrillics == 0 || latins == cyrillics) return word;
    final (minority, mapping) = latins > cyrillics
        ? (_cyrillic, _cyrillicToLatin)
        : (_latin, _latinToCyrillic);
    final fixed = StringBuffer();
    for (final char in chars) {
      if (minority.hasMatch(char)) {
        final lookAlike = mapping[char];
        if (lookAlike == null) return word;
        fixed.write(lookAlike);
      } else {
        fixed.write(char);
      }
    }
    return fixed.toString();
  });
}

enum _CharClass { kept, dropped, space }

final _classes = <int, _CharClass>{};

/// What [normalizeForSearch] does with [rune]: marks and apostrophes are dropped, whitespace
/// and punctuation become a space, letters, digits and "_" stay.
_CharClass _classOf(int rune) => _classes[rune] ??= () {
  final char = String.fromCharCode(rune);
  if (_marks.hasMatch(char) || _apostrophes.hasMatch(char)) {
    return _CharClass.dropped;
  }
  if (_punctuation.hasMatch(char) || _spaces.hasMatch(char)) {
    return _CharClass.space;
  }
  return _CharClass.kept;
}();

String _asciiLower(String text) {
  final units = text.codeUnits;
  if (!units.any((u) => u >= 0x41 && u <= 0x5a)) return text;
  return String.fromCharCodes([
    for (final u in units) u >= 0x41 && u <= 0x5a ? u + 0x20 : u,
  ]);
}

final _andSign = RegExp(r'\s*[&+]\s*');

/// [name] normalised with "&" and "+" read as "and": another key for an artist's name, so
/// "Florence and the Machine" is music.db's "Florence + the Machine" and "The Ball And Chain"
/// "The Ball & Chain" ([normalizeForSearch] alone turns the signs into spaces and keeps "and").
String normalizeWithAnd(String? name) =>
    normalizeForSearch(name?.replaceAll(_andSign, ' and '));

/// [text] as a search looks for words in it: [normalizeForSearch], with the word "and" added
/// when it holds "&" or "+" ("Alice & the Mountain" is found by "alice and the mountain").
/// For looking words up only, never a key or a name to compare.
String searchableText(String? text) {
  final normalized = normalizeForSearch(text);
  return text != null && (text.contains('&') || text.contains('+'))
      ? '$normalized and'.trimLeft()
      : normalized;
}

// "Golden Sun OST", "Golden Sun Soundtrack", "Disgaea Original Soundtrack", "… Music", once
// normalized: how music.db and uploads end the name of a game's or film's soundtrack.
// A volume in Roman numerals after it counts as the same soundtrack: "Noir OST I" is "Noir
// OST" (playlist of 2026-12-18) — never a number, which may be the work's sequel.
final _soundtrackSuffix = RegExp(
  r' (?:(?:un)?official |original |remastered |complete )*'
  r'(?:(?:soundtracks?|ost|o s t)(?: (?:i|ii|iii|iv|v))?|music)$',
);

/// A key under which the spellings of one soundtrack "artist" are the same — "Golden Sun
/// Soundtrack", "Golden Sun Original Soundtrack" and "Golden Sun Music" are music.db's "Golden
/// Sun OST" —, or `null` for a name not ending in such a suffix after the work's name. Only the
/// suffix is made equal: "Golden Sun" or "Golden Sun 2 OST" stay other names.
String? soundtrackArtistKey(String? name) {
  final key = normalizeForSearch(name);
  final suffix = _soundtrackSuffix.firstMatch(key);
  if (suffix == null || suffix.start == 0) return null;
  return '${key.substring(0, suffix.start)} ost';
}

final _digitRuns = RegExp(r'\d+|\D+');

/// Orders names as people read them: normalised, with runs of digits compared by value,
/// so "2. Telefon" comes before "10. Pidvalia".
int compareNames(String? a, String? b) {
  final partsA = _digitRuns.allMatches(normalizeForSearch(a)).toList();
  final partsB = _digitRuns.allMatches(normalizeForSearch(b)).toList();
  for (var i = 0; i < partsA.length && i < partsB.length; i++) {
    final (x, y) = (partsA[i][0]!, partsB[i][0]!);
    final (nx, ny) = (BigInt.tryParse(x), BigInt.tryParse(y));
    final c = nx != null && ny != null
        ? (nx.compareTo(ny) != 0 ? nx.compareTo(ny) : x.length - y.length)
        : x.compareTo(y);
    if (c != 0) return c;
  }
  return partsA.length - partsB.length;
}

/// Could [corrected] be [name] spelt better, rather than another name? A lite
/// `title_resembles()` (MusicDatabase's `text_utils.py`): equal once normalised, or alike
/// enough — a longest-common-subsequence ratio standing in for `SequenceMatcher`, with the same
/// stricter thresholds for short names (no bracketed subtitles, no comparing across alphabets).
/// MusicDatabase flags an `artists.name` correction that doesn't resemble the old name in review.
bool nameResembles(String name, String corrected) {
  final a = normalizeForSearch(name);
  final b = normalizeForSearch(corrected);
  if (a.isNotEmpty && a == b) return true;
  final x = name.toLowerCase();
  final y = corrected.toLowerCase();
  if (x.isEmpty || y.isEmpty) return false;
  final shortest = x.length < y.length ? x.length : y.length;
  final threshold = shortest <= 5
      ? 0.92
      : shortest <= 8
      ? 0.85
      : 0.7;
  return 2 * _commonSubsequence(x, y) / (x.length + y.length) >= threshold;
}

int _commonSubsequence(String a, String b) {
  var previous = List.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    final row = List.filled(b.length + 1, 0);
    for (var j = 1; j <= b.length; j++) {
      row[j] = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)
          ? previous[j - 1] + 1
          : (previous[j] > row[j - 1] ? previous[j] : row[j - 1]);
    }
    previous = row;
  }
  return previous[b.length];
}

/// 1 − the Levenshtein distance of [a] and [b] over the longer one's length (by UTF-16 code
/// units): 1 for equal texts, 0 for nothing in common. Compare normalised texts.
double levenshteinSimilarity(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var previous = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final row = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      final replaced = previous[j - 1] + cost;
      final deleted = previous[j] + 1;
      final inserted = row[j - 1] + 1;
      row[j] = replaced < deleted
          ? (replaced < inserted ? replaced : inserted)
          : (deleted < inserted ? deleted : inserted);
    }
    previous = row;
  }
  final longer = a.length > b.length ? a.length : b.length;
  return 1 - previous[b.length] / longer;
}
