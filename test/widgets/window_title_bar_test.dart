import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/common.dart';

import '../support/theme.dart';

// The theme animates from the last pump's palette, which switches halfway (AppPalette.lerp).
Future<void> _pump(WidgetTester tester, AppPalette palette) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: [palette]),
      home: Scaffold(
        body: WindowTitleBar(
          title: 'Lain',
          width: 360,
          leading: WindowTitleButton(
            icon: Icons.keyboard_arrow_down,
            tooltip: 'Zwiń',
            onTap: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _hasStripes(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .any((paint) => paint.painter.runtimeType.toString() == '_GripPainter');

void main() {
  testWidgets('the window title bar is drawn like the theme\'s headings', (
    tester,
  ) async {
    await _pump(tester, testPalette(gripHeaders: true));
    expect(find.text('LAIN'), findsOneWidget);
    expect(_hasStripes(tester), isTrue);

    await _pump(tester, testPalette());
    expect(find.text('LAIN'), findsOneWidget);
    expect(_hasStripes(tester), isFalse);
    expect(find.byType(Divider), findsNothing);

    await _pump(tester, testPalette(chamfered: true));
    expect(_hasStripes(tester), isFalse);
    expect(find.byType(Divider), findsOneWidget);
  });
}
