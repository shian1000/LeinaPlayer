import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/usb_storage.dart';
import 'package:music_database_app/src/playback/downloads.dart';
import 'package:music_database_app/src/playback/usb_copy.dart';
import 'package:music_database_app/src/widgets/song_selection.dart';
import 'package:music_database_app/src/widgets/usb_copy_sheet.dart';

import '../support/theme.dart';

class _NoDownloads extends Fake implements Downloads {}

final _hit = SearchHit.main(
  CatalogSong(id: 1, title: 'Song', artistLabel: 'Artist'),
  const [],
);

void main() {
  const channel = MethodChannel('music_database_app/usb');

  /// Answers as `UsbStorage.kt` does.
  void answer(WidgetTester tester, List<Map<String, Object?>> drives) => tester
      .binding
      .defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'drives') return drives;
        if (call.method == 'pickFolder') {
          throw PlatformException(code: 'other_storage');
        }
        return null;
      });

  testWidgets('offered only while a drive is plugged in; its folder is set', (
    tester,
  ) async {
    Map<String, Object?> drive({required bool plugged, String? folder}) => {
      'id': '1234-ABCD',
      'name': 'Kingston USB',
      'plugged': plugged,
      'folder': folder,
    };
    answer(tester, []);
    final usb = UsbCopy(_NoDownloads(), storage: UsbStorage());
    addTearDown(usb.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [testPalette()]),
        home: UsbCopyScope(
          notifier: usb,
          child: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  Text('menu: ${usbCopyEntry(context, _hit)?.label}'),
                  Text('bar: ${SongSelectionAction.toUsb(context)?.label}'),
                  const UsbFolderTiles(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('menu: null'), findsOneWidget);
    expect(find.text('bar: null'), findsOneWidget);
    expect(find.textContaining('Podłącz pamięć USB'), findsOneWidget);

    // Android says a drive appeared.
    answer(tester, [drive(plugged: true)]);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('changed')),
      (_) {},
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('menu: Kopiuj na USB'), findsOneWidget);
    expect(find.text('bar: Na USB'), findsOneWidget);
    expect(find.textContaining('Kingston USB — wybierz'), findsOneWidget);

    // A folder picked elsewhere is refused.
    await tester.tap(find.text('Folder na pamięci USB'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('nie jest na podłączonej'), findsOneWidget);

    answer(tester, [drive(plugged: false, folder: 'Music')]);
    await usb.refresh();
    await tester.pump();
    expect(find.text('menu: null'), findsOneWidget);
    expect(find.text('Kingston USB › Music (niepodłączona)'), findsOneWidget);
  });
}
