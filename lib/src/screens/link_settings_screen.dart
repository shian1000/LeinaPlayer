import 'package:flutter/material.dart';

import '../app_name.dart';
import '../data/incoming_links.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/scrolling_text.dart';

/// "Ustawienia › Otwieranie linków": what a tapped YouTube or Spotify link does — the sheet
/// asking each time (`LinkChooserActivity.kt`) or a remembered choice, incl. any app on the
/// phone that opens such links ("Inna aplikacja…") — and how to make the phone give these links
/// to the app at all.
class LinkSettingsScreen extends StatefulWidget {
  const LinkSettingsScreen({super.key});

  @override
  State<LinkSettingsScreen> createState() => _LinkSettingsScreenState();
}

class _LinkSettingsScreenState extends State<LinkSettingsScreen> {
  Map<LinkService, LinkChoice>? _choices;
  Map<LinkService, LinkApp> _otherApps = const {};

  @override
  void initState() {
    super.initState();
    Future.wait([readLinkChoices(), readOtherLinkApps()]).then((loaded) {
      if (!mounted) return;
      setState(() {
        _choices = loaded[0] as Map<LinkService, LinkChoice>;
        _otherApps = loaded[1] as Map<LinkService, LinkApp>;
      });
    });
  }

  String _choiceLabel(LinkService service, LinkChoice choice) =>
      choice == LinkChoice.other
      ? _otherApps[service]?.label ?? l10n.linkSettingsScreenOtherApp
      : linkChoiceLabel(service, choice);

  Future<void> _pick(LinkService service) async {
    final current = _choices?[service] ?? LinkChoice.ask;
    final picked = await showDialog<LinkChoice>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_linksFrom(service)),
        children: [
          for (final choice in LinkChoice.values)
            ListTile(
              title: Text(
                choice == LinkChoice.other
                    ? l10n.linkSettingsScreenOtherApp
                    : linkChoiceLabel(service, choice),
              ),
              subtitle: choice == LinkChoice.other && current == choice
                  ? Text(_choiceLabel(service, choice))
                  : null,
              trailing: choice == current
                  ? Icon(Icons.check, color: context.palette.accent)
                  : null,
              onTap: () => Navigator.of(dialogContext).pop(choice),
            ),
        ],
      ),
    );
    if (picked == null) return;
    if (picked == LinkChoice.other) {
      final app = await _pickApp(service);
      if (app == null) return;
      await saveLinkChoice(service, picked, package: app.package);
      if (mounted) {
        setState(() {
          _choices = {...?_choices, service: picked};
          _otherApps = {..._otherApps, service: app};
        });
      }
      return;
    }
    if (picked == current) return;
    await saveLinkChoice(service, picked);
    if (mounted) setState(() => _choices = {...?_choices, service: picked});
  }

  /// "Inna aplikacja…": the phone's apps that open [service]'s links.
  Future<LinkApp?> _pickApp(LinkService service) async {
    final apps = await linkAppsFor(service);
    if (!mounted) return null;
    final current = _choices?[service] == LinkChoice.other
        ? _otherApps[service]?.package
        : null;
    return showDialog<LinkApp>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(l10n.linkSettingsScreenOtherAppTitle),
        children: [
          if (apps.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(l10n.linkSettingsScreenNoOtherApps),
            ),
          for (final app in apps)
            ListTile(
              leading: app.icon == null
                  ? const Icon(Icons.apps)
                  : Image.memory(app.icon!, width: 40, height: 40),
              title: ScrollingText(app.label ?? app.package),
              trailing: app.package == current
                  ? Icon(Icons.check, color: context.palette.accent)
                  : null,
              onTap: () => Navigator.of(dialogContext).pop(app),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget paragraph(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppFontSize.body,
          color: palette.textSecondary,
        ),
      ),
    );
    final choices = _choices;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.linkSettingsScreenTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 24),
        children: [
          for (final service in LinkService.values)
            ListTile(
              enabled: choices != null,
              leading: Icon(
                service == LinkService.youtube
                    ? Icons.smart_display_outlined
                    : Icons.graphic_eq,
              ),
              title: Text(_linksFrom(service)),
              subtitle: Text(
                _choiceLabel(service, choices?[service] ?? LinkChoice.ask),
              ),
              onTap: () => _pick(service),
            ),
          paragraph(l10n.linkSettingsScreenIntro(appName)),
          SectionTitle(l10n.linkSettingsScreenPhoneSettings),
          paragraph(l10n.linkSettingsScreenPhoneSettingsHowTo(appName)),
          ListTile(
            leading: const Icon(Icons.open_in_new),
            title: Text(l10n.linkSettingsScreenOpenLinksIn(appName)),
            subtitle: Text(l10n.linkSettingsScreenOpenByDefaultPath),
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              if (!await openLinkSettings()) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(l10n.linkSettingsScreenSettingsFailed),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

String _linksFrom(LinkService service) => service == LinkService.youtube
    ? l10n.linkSettingsScreenYouTubeLinks
    : l10n.linkSettingsScreenSpotifyLinks;

/// "Pytaj za każdym razem", "Aplikacja Spotify"…
String linkChoiceLabel(LinkService service, LinkChoice choice) =>
    switch (choice) {
      LinkChoice.ask => l10n.linkSettingsScreenAskEveryTime,
      LinkChoice.leina => appName,
      LinkChoice.app => l10n.linkSettingsScreenServiceApp(service.label),
      LinkChoice.browser => l10n.linkSettingsScreenBrowser,
      LinkChoice.other => l10n.linkSettingsScreenOtherApp,
    };
