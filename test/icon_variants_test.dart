import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:music_database_app/src/app_icons.dart';
import 'package:music_database_app/src/icon_variants.dart';
import 'package:music_database_app/src/widgets/themed_icon.dart';

import 'support/theme.dart';

Iterable<File> _sources() =>
    Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

void main() {
  test('every icon lib/ uses has its variants (rerun tool/generate_icon_variants.py)', () {
    final used = {
      for (final file in _sources())
        if (!file.path.endsWith('icon_variants.dart'))
          for (final match in RegExp(
            r'\bIcons\.(\w+)',
          ).allMatches(file.readAsStringSync()))
            match.group(1)!,
    };
    expect(used.difference(iconVariantNames), isEmpty);
  });

  test('screens draw icons with ThemedIcon, not Icon', () {
    final plain = RegExp(r'(?<![\w.])Icon\(');
    final offenders = [
      for (final file in _sources())
        if (!file.path.endsWith('themed_icon.dart') &&
            plain.hasMatch(file.readAsStringSync()))
          file.path,
    ];
    expect(offenders, isEmpty);
  });

  test('a state pair stays full and empty in every style, fill or not', () {
    for (final style in AppIconStyle.values.skip(1)) {
      for (final fillAll in [false, true]) {
        for (final (full, empty) in [
          (Icons.favorite, Icons.favorite_border),
          (Icons.home, Icons.home_outlined),
          (Icons.nightlight, Icons.nightlight_outlined),
          (Icons.bookmark, Icons.bookmark_border),
          (Icons.add_circle, Icons.add_circle_outline),
        ]) {
          final f = style.of(full, fillAll: fillAll);
          final e = style.of(empty, fillAll: fillAll);
          expect(
            f.icon,
            e.icon,
            reason: '$style: one symbol, told apart by fill',
          );
          expect(f.fill, 1, reason: '$style $full');
          expect(e.fill, 0, reason: '$style $empty');
        }
      }
    }
  });

  test(
    'icons of one name used apart aren\'t a state pair: the theme fills them',
    () {
      expect(
        AppIconStyle.sharp.of(Icons.share_outlined).icon,
        Symbols.share_sharp,
      );
      expect(
        AppIconStyle.sharp.of(Icons.share_outlined, fillAll: true).fill,
        1,
      );
      expect(AppIconStyle.outlined.of(Icons.share).fill, 0);
      expect(
        AppIconStyle.rounded.of(Icons.add_circle_outline).icon,
        Symbols.add_circle_rounded,
      );
      expect(
        AppIconStyle.outlined.of(Icons.play_arrow, fillAll: false).fill,
        1,
      );
      final filled = AppIconStyle.filled.of(Icons.share);
      expect(filled.icon, Icons.share);
      expect(filled.fill, isNull);
    },
  );

  testWidgets('ThemedIcon takes the theme\'s style', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [testPalette(iconStyle: AppIconStyle.sharp)],
        ),
        home: const ThemedIcon(Icons.share),
      ),
    );
    final icon = tester.widget<Icon>(find.byType(Icon));
    expect(icon.icon, Symbols.share_sharp);
    expect(icon.fill, 0);
    expect(icon.weight, 400);
  });
}
