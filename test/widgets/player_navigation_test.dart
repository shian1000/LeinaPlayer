import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/widgets/player_navigation.dart';

void main() {
  Route<void> page(String text) =>
      MaterialPageRoute<void>(builder: (_) => Text(text));

  testWidgets('outside the full player a screen opens on the own navigator', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => PlayerNavigation.push(context, page('Artist')),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Artist'), findsOneWidget);
  });

  testWidgets('inside the full player it is handed to the player\'s opener', (
    tester,
  ) async {
    final opened = <Route<void>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerNavigation(
          open: (route) async => opened.add(route),
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => PlayerNavigation.push(context, page('Artist')),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect(find.text('Artist'), findsNothing);
  });
}
