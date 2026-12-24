import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_name.dart';
import '../data/listening_summary.dart';
import '../l10n.dart';
import '../widgets/summary_boards.dart';
import '../widgets/summary_style.dart';
import '../widgets/themed_icon.dart';

/// A year's or a season's summary as full-screen boards, turned like a story: a tap on the
/// right goes on, on the left back (swiping too); each can be shared as a picture.
class ListeningSummaryScreen extends StatefulWidget {
  const ListeningSummaryScreen({super.key, required this.summary});

  final ListeningSummary summary;

  /// Over the whole app, bottom bar included, like a story.
  static Future<void> open(BuildContext context, ListeningSummary summary) =>
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => ListeningSummaryScreen(summary: summary),
        ),
      );

  @override
  State<ListeningSummaryScreen> createState() => _ListeningSummaryScreenState();
}

class _ListeningSummaryScreenState extends State<ListeningSummaryScreen> {
  final _pages = PageController();

  /// Each board's, to save it as a picture.
  final _boardKeys = <int, GlobalKey>{};
  int _page = 0;
  bool _sharing = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int by, int count) {
    final page = _page + by;
    if (page < 0) return;
    if (page >= count) {
      Navigator.of(context).pop();
      return;
    }
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// The board on screen as a PNG, handed to Android's share sheet.
  Future<void> _share() async {
    final boundary =
        _boardKeys[_page]?.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _sharing = true);
    try {
      final image = await boundary.toImage(pixelRatio: summaryPixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/podsumowanie.png');
      await file.writeAsBytes(bytes.buffer.asUint8List());
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: '${widget.summary.period.yourTitle} — $appName',
        ),
      );
    } catch (e) {
      debugPrint('Sharing the summary failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.listeningSummaryScreenShareFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final boards = summaryBoards(widget.summary);
    return Scaffold(
      backgroundColor: SummaryColors.ink,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(
                children: [
                  for (var i = 0; i < boards.length; i++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: SummaryColors.paper.withValues(
                            alpha: i <= _page ? 0.9 : 0.25,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: l10n.commonClose,
                    color: SummaryColors.paper,
                    icon: const ThemedIcon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final width = context.size?.width ?? 1;
                  _go(
                    details.localPosition.dx < width / 3 ? -1 : 1,
                    boards.length,
                  );
                },
                child: PageView(
                  controller: _pages,
                  onPageChanged: (page) => setState(() => _page = page),
                  children: [
                    for (final (i, board) in boards.indexed)
                      Center(
                        child: FittedBox(
                          child: RepaintBoundary(
                            key: _boardKeys[i] ??= GlobalKey(),
                            // The same picture whatever the phone's text size.
                            child: MediaQuery.withNoTextScaling(child: board),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: SummaryColors.paper,
                  foregroundColor: SummaryColors.ink,
                ),
                onPressed: _sharing ? null : _share,
                icon: const ThemedIcon(Icons.share),
                label: Text(l10n.commonShare),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
