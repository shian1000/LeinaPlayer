import 'package:flutter/material.dart';

import '../data/error_log.dart';
import '../data/perf_log.dart';
import '../theme.dart';
import 'error_log_screen.dart';
import 'problem_report_screen.dart';
import '../l10n.dart';
import '../widgets/themed_icon.dart';

/// "Synchronizacja › Raportowanie błędów › Telefon › Problemy": the error log kept on the phone
/// and "Zgłoś problem", which hands a report to the share sheet.
class ProblemsScreen extends StatelessWidget {
  const ProblemsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.palette.surface,
        title: Text(l10n.problemsScreenTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            leading: const ThemedIcon(Icons.bug_report_outlined),
            title: Text(l10n.problemReportScreenTitle),
            subtitle: Text(l10n.problemsScreenReportHelp),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ProblemReportScreen(),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: ErrorLog.instance,
            builder: (context, _) => ListTile(
              leading: const ThemedIcon(Icons.receipt_long_outlined),
              title: Text(l10n.errorLogScreenTitle),
              subtitle: Text(
                ErrorLog.instance.entries.isEmpty
                    ? l10n.problemsScreenEmpty
                    : l10n.problemsScreenEntries(
                        ErrorLog.instance.entries.length,
                        ErrorLog.keepFor.inDays,
                      ),
              ),
              trailing: const ThemedIcon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ErrorLogScreen()),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: PerfLog.instance,
            builder: (context, _) {
              final perf = PerfLog.instance;
              return SwitchListTile(
                secondary: const ThemedIcon(Icons.speed),
                title: Text(l10n.problemsScreenPerfLog),
                subtitle: Text(
                  perf.enabled
                      ? l10n.problemsScreenPerfLogStalls(perf.events.length)
                      : l10n.problemsScreenPerfLogHelp(
                          PerfLog.keepFor.inMinutes,
                        ),
                ),
                value: perf.enabled,
                onChanged: (on) => perf
                    .setEnabled(on)
                    .catchError(
                      (Object e) => debugPrint(
                        'Switching the performance log failed: $e',
                      ),
                    ),
              );
            },
          ),
        ],
      ),
    );
  }
}
