import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/cover_credit.dart';
import 'package:music_database_app/src/data/version_names.dart';

void main() {
  test('reads a version from its bracket or a spaced-dash suffix', () {
    expect(readVersion('Boję się (Live)'), (
      title: 'Boję się',
      kind: VersionKind.live,
      label: null,
    ));
    expect(readVersion('Recover (Cid Rim Remix)'), (
      title: 'Recover',
      kind: VersionKind.remix,
      label: 'Cid Rim Remix',
    ));
    expect(
      readVersion('Matylda (na żywo, akustycznie)')?.kind,
      VersionKind.live,
    );
    expect(
      readVersion('Inertia Creeps (Floating On Dubwise)')?.kind,
      VersionKind.remix,
    );
    expect(readVersion('Engel (extended version)')?.kind, VersionKind.extended);
    expect(readVersion('Song [Demo]')?.kind, VersionKind.demo);
    expect(readVersion('Song（Acoustic）')?.kind, VersionKind.acoustic);
    expect(readVersion('Song - Acoustic Version'), (
      title: 'Song',
      kind: VersionKind.acoustic,
      label: 'Acoustic Version',
    ));
    expect(readVersion('Song (Live) (Remastered)')?.kind, VersionKind.live);
    expect(readVersion('Shesmovedon (Deadwing ver.)'), (
      title: 'Shesmovedon',
      kind: VersionKind.other,
      label: 'Deadwing ver.',
    ));
    expect(versionMarkerKey('Deadwing ver.'), 'deadwing version');
    expect(readVersion('Song (UK Mix)')?.kind, VersionKind.remix);
    expect(
      readVersion('Song (German Single Version)')?.kind,
      VersionKind.other,
    );
    expect(readVersion('Creep (Live) (Radiohead cover)'), (
      title: 'Creep (Radiohead cover)',
      kind: VersionKind.live,
      label: null,
    ));
  });

  test(
    'a release of the same recording, a credit or no marker: no version',
    () {
      for (final title in [
        'Song (Radio Edit)',
        'Song (Radio Mix)',
        'Last Rhythm (Original Club Mix)',
        'Song (Album Version)',
        'Song (Album ver.)',
        'Dance with Somebody (UK Radio Edit)',
        'Song (US Album Version)',
        'Song - Volver a ver',
        'Song (2011 Remastered)',
        'Dziwny jest ten świat (Bonus track)',
        'Creep (Radiohead cover)',
        'Song (feat. Mix Master)',
        'Live Forever',
        'Best Version Ever',
        '(Live)',
        '',
        null,
      ]) {
        expect(readVersion(title), isNull, reason: title);
      }
    },
  );

  test('radio sessions, other languages, uploads that are never the song', () {
    for (final (title, kind) in [
      ('Miracle (Hansa Session)', VersionKind.live),
      ('Song (BBC 6Music Session - June 2009)', VersionKind.live),
      ('Зірочка (наживо на полі)', VersionKind.live),
      ('Song (akustinė versija)', VersionKind.acoustic),
      ("Get Back (Deepshader's Reconstruction)", VersionKind.remix),
      ('Gideon (8D audio & rain sounds)', VersionKind.remix),
      ('Song (slowed + reverb)', VersionKind.remix),
      ('Plastic Love (Night Tempo 100% Pure Remastered)', VersionKind.remix),
      ('Zaklęcie (Teaser)', VersionKind.other),
      ('Ari Ari (REACTION)', VersionKind.other),
      ('Besaid (Harp Arrangement)', VersionKind.other),
    ]) {
      expect(readVersion(title)?.kind, kind, reason: title);
    }
    expect(readVersion('Song - Live in Paris - 1999'), (
      title: 'Song',
      kind: VersionKind.live,
      label: 'Live in Paris - 1999',
    ));
    expect(readVersion('Song - Live - Radio Edit'), isNull);
    expect(
      readCoverCredit('Raudoni vakarai ( Justino coveris)')?.title,
      'Raudoni vakarai',
    );
  });

  test('kinds by value and their labels', () {
    expect(VersionKind.of('live'), VersionKind.live);
    expect(VersionKind.of('something new'), VersionKind.other);
    expect(const SongVersion(VersionKind.live).marker, 'Live');
    expect(
      titleWithVersion(
        'Recover',
        const SongVersion(VersionKind.remix, label: 'Cid Rim Remix'),
      ),
      'Recover (Cid Rim Remix)',
    );
    expect(titleWithVersion('Recover', null), 'Recover');
    // As song_names.dart shows a cover's version, and readVersion reads it back.
    final shown = titleWithCover(
      titleWithVersion('Creep', const SongVersion(VersionKind.live)),
      const CoverOf('Radiohead'),
    );
    expect(shown, 'Creep (Live) (Radiohead cover)');
    expect(readVersion(shown)?.kind, VersionKind.live);
  });
}
