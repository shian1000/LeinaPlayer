import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/incoming_links.dart';
import 'package:music_database_app/src/data/later_links.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/screens/friends_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late MemoryLaterStore store;
  late LaterLinks later;
  late SourceSettings settings;
  late String ola;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SourceSettings();
    await settings.load();
    store = MemoryLaterStore();
    later = LaterLinks(store);
    ola = await store.addPerson('Ola');
    final adam = await store.addPerson('Adam');
    store
      ..recommend(
        url: 'https://youtu.be/aaaaaaaaaaa?is=x',
        service: LinkService.youtube,
        kind: 'Film z YouTube',
        personId: ola,
        at: DateTime(2026, 12, 1),
      )
      ..recommend(
        url: 'https://open.spotify.com/track/bbbbbbbbbbbbbbbbbbbbbb',
        service: LinkService.spotify,
        kind: 'Utwór ze Spotify',
        personId: ola,
        at: DateTime(2026, 12, 2),
      )
      ..save(
        url: 'https://youtu.be/ccccccccccc',
        service: LinkService.youtube,
        kind: 'Film z YouTube',
        personId: adam,
      );
    await later.load();
    // Described already, so the screen looks nothing up.
    for (final item in later.recommendations) {
      await later.describeRecommendation(item, (
        title: switch (item.mediaId) {
          'aaaaaaaaaaa' => 'Wideo Oli',
          'bbbbbbbbbbbbbbbbbbbbbb' => 'Utwór Oli',
          _ => 'Wideo Adama',
        },
        artist: 'Wykonawca',
        songId: null,
      ));
    }
  });

  tearDown(() => later.dispose());

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      SourceSettingsScope(
        notifier: settings,
        child: LaterLinksScope(
          notifier: later,
          child: MaterialApp(theme: buildAppTheme(dummifyTheme), home: home),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'lists friends with how many they sent, a link saved for later too',
    (tester) async {
      await pump(tester, const FriendsScreen());
      expect(find.text('Adam'), findsOneWidget);
      expect(find.text('Ola'), findsOneWidget);
      expect(find.textContaining('2 polecenia'), findsOneWidget);
      expect(find.textContaining('1 polecenie'), findsOneWidget);

      await tester.tap(find.text('Ola'));
      await tester.pumpAndSettle();
      expect(find.text('Utwór Oli'), findsOneWidget);
      expect(find.text('Wideo Oli'), findsOneWidget);
      expect(find.text('Wideo Adama'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Utwór Oli')).dy,
        lessThan(tester.getTopLeft(find.text('Wideo Oli')).dy),
      );
    },
  );

  testWidgets('a tap opens the link, dragging left removes it', (tester) async {
    final opened = <String>[];
    await pump(tester, FriendScreen(personId: ola, onOpen: opened.add));

    await tester.tap(find.text('Wideo Oli'));
    expect(opened, ['https://youtu.be/aaaaaaaaaaa?is=x']);

    await tester.drag(find.text('Wideo Oli'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Wideo Oli'), findsNothing);
    expect(
      later.recommendations.map((r) => r.title),
      isNot(contains('Wideo Oli')),
    );
    expect(later.links, hasLength(1), reason: 'Na później keeps its links');
  });

  testWidgets('nobody yet: explains how', (tester) async {
    store = MemoryLaterStore();
    later = LaterLinks(store);
    await later.load();
    await pump(tester, const FriendsScreen());
    expect(find.textContaining('Od kogo'), findsOneWidget);
  });
}
