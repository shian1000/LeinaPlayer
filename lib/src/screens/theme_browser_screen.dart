import 'package:flutter/material.dart';

import '../data/progress_value.dart';
import '../widgets/progress.dart';
import '../data/network_errors.dart';
import '../l10n.dart';
import '../data/theme_repository.dart';
import '../theme.dart';
import '../theme_controller.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/theme_suggestions_dialog.dart';
import '../widgets/theme_swatch.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Wygląd › Pobierz motyw": the themes on GitHub, to download, update or remove.
class ThemeBrowserScreen extends StatefulWidget {
  const ThemeBrowserScreen({super.key});

  @override
  State<ThemeBrowserScreen> createState() => _ThemeBrowserScreenState();
}

class _ThemeBrowserScreenState extends State<ThemeBrowserScreen> {
  List<ThemeListing>? _listings;
  String? _error;

  /// The themes being downloaded, and how far each is.
  final _busy = <String, ProgressValue>{};
  StagedProgress? _listProgress;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final progress = StagedProgress.single(
      'themeList',
      const Duration(seconds: 1),
    );
    setState(() {
      _error = null;
      _listProgress = progress;
    });
    try {
      final listings = await ThemeScope.of(context).repository.fetchIndex();
      progress.finish();
      if (mounted) setState(() => _listings = listings);
    } catch (e) {
      debugPrint('Loading the list of themes failed: $e');
      if (mounted) setState(() => _error = _message(e));
    }
  }

  static String _message(Object error) => isNetworkError(error)
      ? l10n.themeBrowserScreenNoConnection
      : l10n.themeBrowserScreenListFailed;

  Future<void> _install(ThemeListing listing) async {
    final controller = ThemeScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final progress = ProgressValue();
    setState(() => _busy[listing.id] = progress);
    try {
      final theme = await controller.install(listing.id, progress: progress);
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          content: Text(l10n.themeBrowserScreenDownloaded(listing.name)),
          action: SnackBarAction(
            label: l10n.themeBrowserScreenUse,
            onPressed: () {
              if (mounted) pickTheme(context, theme, askIfPicked: true);
            },
          ),
        ),
      );
    } catch (e) {
      debugPrint('Downloading theme ${listing.id} failed: $e');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            isNetworkError(e)
                ? l10n.themeBrowserScreenNoConnection
                : l10n.themeBrowserScreenDownloadFailed,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(listing.id));
    }
  }

  Widget _action(ThemeController controller, ThemeListing listing) {
    if (_busy[listing.id] case final progress?) {
      return ProgressRing(progress: progress, size: 24);
    }
    final installed = controller.downloadedVersion(listing.id);
    if (installed == null) {
      return IconButton(
        tooltip: l10n.themeBrowserScreenDownload,
        icon: const ThemedIcon(Icons.download_outlined),
        onPressed: () => _install(listing),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (installed < listing.version)
          IconButton(
            tooltip: l10n.themeBrowserScreenUpdate,
            icon: const ThemedIcon(Icons.update),
            onPressed: () => _install(listing),
          ),
        IconButton(
          tooltip: l10n.commonDelete,
          icon: const ThemedIcon(Icons.delete_outline),
          onPressed: () => controller.remove(listing.id),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final controller = ThemeScope.of(context);
    final listings = _listings;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.appearanceDownloadTheme),
      ),
      body: switch ((listings, _error)) {
        (_, final String error) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error, style: TextStyle(color: palette.textSecondary)),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: Text(l10n.commonRetry)),
            ],
          ),
        ),
        (null, _) => Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ProgressBar(progress: _listProgress),
          ),
        ),
        (final List<ThemeListing> items, _) when items.isEmpty => Center(
          child: Text(
            l10n.themeBrowserScreenNoThemes,
            style: TextStyle(color: palette.textSecondary),
          ),
        ),
        (final List<ThemeListing> items, _) => ListView(
          padding: const EdgeInsets.only(top: 12),
          children: [
            for (final listing in items)
              ListTile(
                leading: ThemeSwatch(listing.preview),
                title: ScrollingText(listing.name),
                subtitle: ScrollingText(
                  [
                    listing.brightness == Brightness.dark
                        ? l10n.themeBrowserScreenDark
                        : l10n.themeBrowserScreenLight,
                    if (listing.author.isNotEmpty) listing.author,
                  ].join(' · '),
                ),
                trailing: _action(controller, listing),
              ),
          ],
        ),
      },
    );
  }
}
