import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/text_normalizer.dart';

void main() {
  test(
    'normalizeForSearch folds Greek and Cyrillic letters as normalize() does',
    () {
      // Values from MusicDatabase's normalize().
      expect(normalizeForSearch('Вахтёрам'), 'вахтерам');
      expect(normalizeForSearch('Летний'), 'летнии');
      expect(normalizeForSearch('Їжак Ўладзімір'), 'іжак уладзімір');
      expect(normalizeForSearch('Άλφα Ϊσος ϐήτα'), 'αλφα ισος βητα');
      expect(normalizeForSearch('Апостроф\u02b9 \u0374 ok'), 'апостроф ok');
    },
  );

  test('normalizeForSearch drops combining marks and voiced kana marks as '
      'normalize() does', () {
    // Values from MusicDatabase's normalize().
    expect(normalizeForSearch('レイディ・ブルース.'), 'レイティ フルース');
    expect(normalizeForSearch('レイテ\u3099ィ・フ\u3099ルース'), 'レイティ フルース');
    expect(normalizeForSearch('Cafe\u0301 Cz\u200bôrny'), 'cafe czorny');
    expect(normalizeForSearch('ゆらゆら'), 'ゆらゆら');
    expect(normalizeForSearch('ポップ'), 'ホッフ');
  });

  test(
    'normalizeForSearch reads halfwidth and fullwidth forms as NFKD does',
    () {
      // "･" (U+FF65) and "・" (U+30FB): ポルカドットスティングレイ's "テレキャスター･ストライプ"
      // (playlist "SSメテリク (2020-11)", 2026-12-17).
      expect(
        normalizeForSearch('テレキャスター･ストライプ'),
        normalizeForSearch('テレキャスター・ストライプ'),
      );
      expect(normalizeForSearch('ﾃﾚｷｬｽﾀｰ'), normalizeForSearch('テレキャスター'));
      expect(normalizeForSearch('ｶﾞｷﾞ'), normalizeForSearch('ガギ'));
      expect(normalizeForSearch('ＳＨＩＳＨＡＭＯ！ １２'), 'shishamo 12');
    },
  );

  test('styled letters of the Mathematical Alphanumeric Symbols read as '
      'plain ones, as NFKC writes them', () {
    // Classix Nouveaux's upload (playlist "Ну пиздець!", 2026-12-18).
    expect(
      foldStyledLetters('𝐂𝐥𝐚𝐬𝐬𝐢𝐱 𝐍𝐨𝐮𝐯𝐞𝐚𝐮𝐱'),
      'Classix Nouveaux',
    );
    expect(
      foldStyledLetters('𝒫𝑒𝓇𝒻𝓊𝓂𝑒 𝑀𝒶𝒹𝑜𝓃𝓃𝒶'),
      'Perfume Madonna',
    );
    expect(foldStyledLetters('ℎ𝑒𝓁𝓁ℴ 𝟏𝟗𝟖𝟓 𝚖𝚘𝚗𝚘'), 'hello 1985 mono');
    expect(foldStyledLetters('Zwykły tytuł ﾃﾚ'), 'Zwykły tytuł ﾃﾚ');
    expect(
      normalizeForSearch('𝐍𝐞𝐯𝐞𝐫 𝐍𝐞𝐯𝐞𝐫 𝐂𝐨𝐦𝐞𝐬'),
      'never never comes',
    );
  });

  test('normalizeForSearch: punctuation, spaces, apostrophes, case', () {
    expect(normalizeForSearch("  Don't\tStop_Me--NOW!  "), 'dont stop_me now');
    expect(normalizeForSearch('a\u00a0b\u3000c\u2028d'), 'a b c d');
    expect(normalizeForSearch('İstanbul ΣΊΣΥΦΟΣ'), 'istanbul σισυφοσ');
    expect(normalizeForSearch('½ Ⅻ x²'), '½ ⅻ x²');
    expect(normalizeForSearch('\u{1F600}x`y\u{1F600}'), 'xy');
    expect(normalizeForSearch('?!'), '');
  });

  test('normalizeWithAnd reads "&" and "+" as "and"', () {
    expect(
      normalizeWithAnd('Florence + the Machine'),
      'florence and the machine',
    );
    expect(normalizeWithAnd('The Ball&Chain'), 'the ball and chain');
    expect(normalizeWithAnd('The Ball And Chain'), 'the ball and chain');
    expect(
      normalizeForSearch('Florence + the Machine'),
      'florence the machine',
    );
  });

  test('compareNames orders numbers by value', () {
    final names = [
      '10. Pidvalia',
      '2. Telefon - nowsza',
      '0. Fixed',
      '1. Z telefonu',
      'Żurawie',
      'Abba',
      '02. Zero przed',
    ]..sort(compareNames);
    expect(names, [
      '0. Fixed',
      '1. Z telefonu',
      '2. Telefon - nowsza',
      '02. Zero przed',
      '10. Pidvalia',
      'Abba',
      'Żurawie',
    ]);
  });

  test('nameResembles tells a spelling fix from another name', () {
    expect(nameResembles('Afina', 'AFINA'), isTrue);
    expect(nameResembles('Kazik Staszewski', 'Kazik Staszewsky'), isTrue);
    expect(nameResembles('Bjork', 'Björk'), isTrue);
    expect(nameResembles('Paramore', 'David Byrne'), isFalse);
    expect(nameResembles('Armia', 'Armja'), isFalse);
  });

  test('soundtrackArtistKey makes only the soundtrack suffix equal', () {
    const key = 'golden sun ost';
    expect(soundtrackArtistKey('Golden Sun OST'), key);
    expect(soundtrackArtistKey('Golden Sun Soundtrack'), key);
    expect(soundtrackArtistKey('Golden Sun Original Soundtrack'), key);
    expect(soundtrackArtistKey('Golden Sun O.S.T.'), key);
    expect(soundtrackArtistKey('Golden Sun Music'), key);
    expect(soundtrackArtistKey('Golden Sun'), isNull);
    expect(soundtrackArtistKey('Soundtrack'), isNull);
    expect(soundtrackArtistKey('Ostatni'), isNull);
    expect(soundtrackArtistKey('Golden Sun 2 OST'), isNot(key));
    // A volume in Roman numerals is the same soundtrack ("Noir OST I", 2026-12-18); a number
    // may be the sequel.
    expect(soundtrackArtistKey('Golden Sun OST II'), key);
    expect(soundtrackArtistKey('Golden Sun OST 2'), isNot(key));
    expect(soundtrackArtistKey('Golden Sun Music II'), isNull);
  });

  test(
    'a word mixing Latin and Cyrillic look-alikes is read in its alphabet',
    () {
      // Тартак's "Ніхто Крім Наc" as YouTube sent it: a Latin "c" (2026-12-16).
      expect(
        normalizeForSearch('Ніхто Крім Наc'),
        normalizeForSearch('Ніхто Крім Нас'),
      );
      expect(normalizeForSearch('Рiдна'), normalizeForSearch('Рідна'));
      expect(normalizeForSearch('Вjörk'), 'bjork');
      // A tie, a letter with no look-alike, a third script: left as they are.
      expect(normalizeForSearch('COVERКАВЕР'), 'coverкавер');
      expect(normalizeForSearch('Наq'), 'наq');
      expect(normalizeForSearch('ИΔΤVИ'), 'иδτvи');
      // Myuji's "eΧ dream" with a Greek Chi (2026-12-26); Greek words and "Σ" stay.
      expect(normalizeForSearch('eΧ dream'), 'ex dream');
      expect(normalizeForSearch('CVLTVRΣ'), 'cvltvrσ');
      expect(normalizeForSearch('ΤΟ x'), 'το x');
      // Words in one alphabet each stay: "Кино (Kino)".
      expect(normalizeForSearch('Кино (Kino)'), 'кино kino');
    },
  );

  test('levenshteinSimilarity', () {
    expect(
      levenshteinSimilarity('sventinaobankuchenao', 'sventinisbankuchenas'),
      closeTo(0.85, 1e-9),
    );
    expect(levenshteinSimilarity('kina', 'kino'), 0.75);
    expect(levenshteinSimilarity('abc', 'abc'), 1);
    expect(levenshteinSimilarity('', 'abc'), 0);
    expect(
      levenshteinSimilarity('kitten', 'sitting'),
      closeTo(1 - 3 / 7, 1e-9),
    );
  });
}
