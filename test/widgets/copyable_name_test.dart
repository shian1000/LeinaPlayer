import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/widgets/common.dart';
import 'package:music_database_app/src/widgets/menu_sheet.dart';

import '../support/theme.dart';

String? _copied;

void _mockClipboard(WidgetTester tester) {
  _copied = null;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        _copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

Widget _app(Widget body) => MaterialApp(
  theme: ThemeData(extensions: [testPalette()]),
  home: Scaffold(body: body),
);

void main() {
  testWidgets('a long press on a name copies its raw form', (tester) async {
    _mockClipboard(tester);
    await tester.pumpWidget(
      _app(
        const Center(
          child: CopyableName(text: 'Кино', child: Text('Кино (Kino)')),
        ),
      ),
    );

    await tester.longPress(find.text('Кино (Kino)'));
    await tester.pumpAndSettle();

    expect(_copied, 'Кино');
    expect(find.text('Skopiowano: Кино'), findsOneWidget);
  });

  testWidgets('a long press on a menu\'s header copies and closes the menu', (
    tester,
  ) async {
    _mockClipboard(tester);
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMenuSheet(
              context,
              idPrefix: 'Test',
              header: const MenuSheetHeader(
                cover: SizedBox(width: 48),
                title: 'Moja playlista',
                subtitle: 'Playlista',
                copyText: 'Moja playlista',
              ),
              entries: [
                MenuSheetEntry(Icons.share, 'Udostępnij', onTap: () {}),
              ],
            ),
            child: const Text('Menu'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Moja playlista'));
    await tester.pumpAndSettle();

    expect(_copied, 'Moja playlista');
    expect(find.text('Udostępnij'), findsNothing);
    expect(find.text('Skopiowano: Moja playlista'), findsOneWidget);
  });

  testWidgets(
    'a menu header without a copy text does nothing on a long press',
    (tester) async {
      _mockClipboard(tester);
      await tester.pumpWidget(
        _app(
          const MenuSheetHeader(
            cover: SizedBox(width: 48),
            title: 'Dodaj do playlisty',
            subtitle: 'Utwór',
          ),
        ),
      );

      await tester.longPress(find.text('Dodaj do playlisty'));
      await tester.pumpAndSettle();

      expect(_copied, isNull);
    },
  );
}
