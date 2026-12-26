import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/soundtrack_works.dart';

void main() {
  test('reads the work a name ending in a soundtrack word is about, '
      'as MusicDatabase does', () {
    // MusicDatabase's tests/test_soundtrack_albums.py, test_soundtrack_work.
    const cases = <String?, String?>{
      'Tekken 5 OST': 'Tekken 5',
      'Tekken 5 Soundtrack': 'Tekken 5',
      'Cyberpunk: Edgerunners [OST]': 'Cyberpunk: Edgerunners',
      'Final Fantasy VII O.S.T.': 'Final Fantasy VII',
      'Fallout 4 (Original Game Soundtrack)': 'Fallout 4',
      'SILENT HILL 3 ORIGINAL SOUNDTRACKS': 'SILENT HILL 3',
      'Hotline Miami - Official Soundtrack': 'Hotline Miami',
      'Charmed: The Soundtrack': 'Charmed',
      'Call Me By Your Name (Original Motion Picture Soundtrack)':
          'Call Me By Your Name',
      // Not at the end: what follows tells apart several albums of one work.
      'Noir OST I': null,
      'Cyberpunk Edgerunners Soundtrack Vol.1 (Ep1+2)': null,
      // Nothing left to name a work.
      'Soundtrack': null,
      'Original Soundtrack': null,
      // Not soundtrack words.
      'Ghost': null,
      'O.S.T.R.': null,
      null: null,
    };
    for (final MapEntry(key: name, value: work) in cases.entries) {
      expect(soundtrackWork(name), work, reason: '$name');
    }
  });

  test('a work is named by whole words only', () {
    expect(
      namesWork("Anna Tsuchiya Inspi' NANA (Black Stones)", {'nana'}),
      isTrue,
    );
    expect(namesWork('Nana OST', {'nana'}), isTrue);
    expect(namesWork('Nanami', {'nana'}), isFalse);
    expect(namesWork(null, {'nana'}), isFalse);
  });

  test('a listed work is one as a whole name, with its other spellings', () {
    const works = SoundtrackWorks({'nana': 'Nana', 'nana anime': 'Nana'});
    expect(works.creditedWork('NANA'), 'Nana');
    expect(works.creditedWork('Nana Anime'), 'Nana');
    expect(works.creditedWork('Nana Mouskouri'), isNull);
    expect(works.creditedWork('Tekken 5 OST'), 'Tekken 5');
    expect(works.spellingsOf('Nana'), {'nana', 'nana anime'});
    expect(works.spellingsOf('Tekken 5'), {'tekken 5'});
  });

  test("a longer work's name doesn't name the shorter one", () {
    const listed = {
      'persona 5': 'Persona 5',
      'persona 5 strikers': 'Persona 5 Strikers',
      'ghost in the shell': 'Ghost in the Shell',
      'ghost in the shell stand alone complex':
          'Ghost in the Shell: Stand Alone Complex',
      'cave story': 'Cave Story',
      'cave story remastered': 'Cave Story Remastered',
    };
    // "Persona 5 Full" is read from an album's title only.
    final works = SoundtrackWorks({
      ...listed,
      'persona 5 full': 'Persona 5 Full',
    }, listed.values.toSet());
    final longer = works.longerThan({'persona 5'});
    expect(longer, {'persona 5 strikers'});
    expect(namesWork('Persona 5 Strikers OST', {'persona 5'}, longer), isFalse);
    expect(namesWork('Persona 5 OST', {'persona 5'}, longer), isTrue);
    expect(
      namesWork('Persona 5 / Persona 5 Strikers', {'persona 5'}, longer),
      isTrue,
    );
    // Uploads call these by the work alone.
    expect(works.longerThan({'ghost in the shell'}), isEmpty);
    expect(works.longerThan({'cave story'}), isEmpty);
  });
}
