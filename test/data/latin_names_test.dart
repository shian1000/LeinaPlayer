import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/latin_names.dart';

void main() {
  test(
    'another alphabet: Cyrillic, kana, Hangul, Greek — not Polish or fullwidth',
    () {
      for (final text in ['Кино', 'ゆらゆら', '벚꽃 엔딩', 'Ματαδώ', 'Family бізнес']) {
        expect(hasNonLatinLetters(text), isTrue, reason: text);
      }
      for (final text in ['Zażółć gęślą jaźń', 'ＨＥＡＲＴＢＲＯＫＥＮ', '', '2 + 2']) {
        expect(hasNonLatinLetters(text), isFalse, reason: text);
      }
    },
  );

  test('a Latin form only next to a name that needs one, and saying something else', () {
    expect(latinFormOf('Кино', ' Kino '), 'Kino');
    expect(latinFormOf('Kino', 'Kino 2'), isNull);
    expect(latinFormOf('Кино', ''), isNull);
    expect(latinFormOf('Кино', 'Кино'), isNull);
    expect(latinFormOf(null, 'Kino'), isNull);
  });

  test('the first synonym written only in Latin letters', () {
    expect(latinSynonym('Бумбокс, familyboombox, Bumboks'), 'familyboombox');
    expect(latinSynonym('ポルカドット, POLKADOT STINGRAY'), 'POLKADOT STINGRAY');
    expect(latinSynonym('Кино, 123'), isNull);
    expect(latinSynonym(null), isNull);
  });

  test('shown with the Latin form in brackets', () {
    expect(withLatin('Кино', 'Kino'), 'Кино (Kino)');
    expect(withLatin('Кино', null), 'Кино');
  });

  test('each of the three ways', () {
    expect(LatinNames.original.show('Кино', 'Kino'), 'Кино');
    expect(LatinNames.inBrackets.show('Кино', 'Kino'), 'Кино (Kino)');
    expect(LatinNames.instead.show('Кино', 'Kino'), 'Kino');
    expect(LatinNames.instead.show('Кино', null), 'Кино');
  });

  test('a picked method\'s form in place of music.db\'s, by the name', () {
    const slavic = LatinNamesShown(LatinNames.inBrackets, {
      'Океан Ельзи': 'Okean Eľzy',
    });
    expect(
      slavic.show('Океан Ельзи', 'Okean Elzy'),
      'Океан Ельзи (Okean Eľzy)',
    );
    expect(slavic.show('Кино', 'Kino'), 'Кино (Kino)');
    expect(
      const LatinNamesShown(LatinNames.original, {
        'Океан Ельзи': 'Okean Eľzy',
      }).show('Океан Ельзи', 'Okean Elzy'),
      'Океан Ельзи',
    );
  });

  test('a title\'s form of a picked method, only for its language', () {
    const titles = {('Мамо', 'ukr'): 'Mamo (slavic)'};
    const ukrainian = LatinNamesShown(LatinNames.instead, {}, titles, 'ukr');
    const russian = LatinNamesShown(LatinNames.instead, {}, titles, 'rus');
    expect(ukrainian.showTitle('Мамо', 'Mamo'), 'Mamo (slavic)');
    expect(russian.showTitle('Мамо', 'Mamo'), 'Mamo');
    expect(ukrainian.show('Мамо', 'Mamo'), 'Mamo');
  });
}
