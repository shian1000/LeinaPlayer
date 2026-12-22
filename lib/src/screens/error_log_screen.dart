import 'package:flutter/material.dart';

import '../data/error_log.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/themed_icon.dart';
import '../widgets/common.dart';

/// "Problemy › Dziennik błędów" (Synchronizacja › Raportowanie błędów › Telefon): what went wrong lately (newest first), kept only on
/// the phone ([ErrorLog]), with "Wyczyść".
class ErrorLogScreen extends StatelessWidget {
  const ErrorLogScreen({super.key, this.log});

  /// Tests pass their own; [ErrorLog.instance] otherwise.
  final ErrorLog? log;

  Future<void> _clear(BuildContext context, ErrorLog log) async {
    final confirmed = await confirmDialog(
      context,
      title: l10n.errorLogScreenClearTitle,
      text: l10n.errorLogScreenClearBody,
      yes: l10n.commonClear,
    );
    if (confirmed) await log.clear();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final log = this.log ?? ErrorLog.instance;
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final entries = log.entries.reversed.toList();
        return Scaffold(
          appBar: AppBar(
            backgroundColor: palette.surface,
            title: Text(l10n.errorLogScreenTitle),
            actions: [
              if (entries.isNotEmpty)
                IconButton(
                  tooltip: l10n.commonClear,
                  icon: const ThemedIcon(Icons.delete_outline),
                  onPressed: () => _clear(context, log),
                ),
            ],
          ),
          body: entries.isEmpty
              ? Center(
                  child: Text(
                    l10n.errorLogScreenEmpty(ErrorLog.keepFor.inDays),
                    style: TextStyle(color: palette.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    final line = entry.line;
                    final time = line.substring(0, 19);
                    return ListTile(
                      dense: true,
                      title: SelectableText(
                        entry.message,
                        style: TextStyle(
                          fontSize: AppFontSize.small,
                          fontFamily: 'monospace',
                          color: palette.textPrimary,
                        ),
                      ),
                      subtitle: Text(time),
                    );
                  },
                ),
        );
      },
    );
  }
}
