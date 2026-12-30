import 'package:flutter/material.dart';

import '../app_name.dart';
import '../data/incoming_links.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Otwieranie linków": what a tapped YouTube or Spotify link does — the sheet
/// asking each time (`LinkChooserActivity.kt`) or a remembered choice —, which apps stand for
/// "Aplikacja YouTube / Spotify" and "Przeglądarka" (any app on the phone that opens such
/// links), and how to make the phone give these links to the app at all.
class LinkSettingsScreen extends StatefulWidget {
  const LinkSettingsScreen({super.key});

  @override
  State<LinkSettingsScreen> createState() => _LinkSettingsScreenState();
}

class _LinkSettingsScreenState extends State<LinkSettingsScreen> {
  Map<LinkService, LinkChoice>? _choices;
  Map<DefaultLinkApp, LinkApp> _defaultApps = const {};
  bool _inBackground = true;
  bool _showNames = true;

  @override
  void initState() {
    super.initState();
    Future.wait([
      readLinkChoices(),
      readDefaultLinkApps(),
      readPlayLinksInBackground(),
      readShowLinkNames(),
    ]).then((loaded) {
      if (!mounted) return;
      setState(() {
        _choices = loaded[0] as Map<LinkService, LinkChoice>;
        _defaultApps = loaded[1] as Map<DefaultLinkApp, LinkApp>;
        _inBackground = loaded[2] as bool;
        _showNames = loaded[3] as bool;
      });
    });
  }

  Future<void> _pick(LinkService service) async {
    final current = _choices?[service] ?? LinkChoice.ask;
    final picked = await showDialog<LinkChoice>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_linksFrom(service)),
        children: [
          for (final choice in LinkChoice.values)
            ListTile(
              title: Text(linkChoiceLabel(service, choice)),
              trailing: choice == current
                  ? ThemedIcon(Icons.check, color: context.palette.accent)
                  : null,
              onTap: () => Navigator.of(dialogContext).pop(choice),
            ),
        ],
      ),
    );
    if (picked == null || picked == current) return;
    await saveLinkChoice(service, picked);
    if (mounted) setState(() => _choices = {...?_choices, service: picked});
  }

  /// "Domyślna aplikacja YouTube"…: "Automatycznie" or one of the phone's apps that open
  /// [target]'s links.
  Future<void> _pickDefaultApp(DefaultLinkApp target) async {
    final apps = await linkAppsFor(target);
    if (!mounted) return;
    final current = _defaultApps[target]?.package;
    final check = ThemedIcon(Icons.check, color: context.palette.accent);
    // An empty package stands for "Automatycznie"; null is a dismissed dialog.
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_defaultAppTitle(target)),
        children: [
          ListTile(
            leading: const ThemedIcon(Icons.auto_awesome_outlined),
            title: Text(l10n.linkSettingsScreenAutomatic),
            subtitle: Text(_automaticApp(target)),
            trailing: current == null ? check : null,
            onTap: () => Navigator.of(dialogContext).pop(''),
          ),
          if (apps.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(l10n.linkSettingsScreenNoApps),
            ),
          for (final app in apps)
            ListTile(
              leading: app.icon == null
                  ? const ThemedIcon(Icons.apps)
                  : Image.memory(app.icon!, width: 40, height: 40),
              title: ScrollingText(app.label ?? app.package),
              trailing: app.package == current ? check : null,
              onTap: () => Navigator.of(dialogContext).pop(app.package),
            ),
        ],
      ),
    );
    if (picked == null || picked == (current ?? '')) return;
    final package = picked.isEmpty ? null : picked;
    await saveDefaultLinkApp(target, package);
    if (!mounted) return;
    setState(() {
      final defaults = {..._defaultApps}..remove(target);
      if (package != null) {
        defaults[target] = apps.firstWhere((app) => app.package == package);
      }
      _defaultApps = defaults;
    });
  }

  String _defaultAppSubtitle(DefaultLinkApp target) {
    final app = _defaultApps[target];
    if (app == null) {
      return '${l10n.linkSettingsScreenAutomatic}: ${_automaticApp(target)}';
    }
    return app.label ?? l10n.linkSettingsScreenAppUninstalled(app.package);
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
              leading: ThemedIcon(
                service == LinkService.youtube
                    ? Icons.smart_display_outlined
                    : Icons.graphic_eq,
              ),
              title: Text(_linksFrom(service)),
              subtitle: Text(
                linkChoiceLabel(service, choices?[service] ?? LinkChoice.ask),
              ),
              onTap: () => _pick(service),
            ),
          paragraph(l10n.linkSettingsScreenIntro(appName)),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.playlist_add),
            title: Text(l10n.linkSettingsScreenPlayInBackground),
            subtitle: Text(l10n.linkSettingsScreenPlayInBackgroundSubtitle),
            value: _inBackground,
            onChanged: choices == null
                ? null
                : (on) async {
                    setState(() => _inBackground = on);
                    await savePlayLinksInBackground(on);
                  },
          ),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.music_note),
            title: Text(l10n.linkSettingsScreenShowName),
            subtitle: Text(l10n.linkSettingsScreenShowNameSubtitle),
            value: _showNames,
            onChanged: choices == null
                ? null
                : (on) async {
                    setState(() => _showNames = on);
                    await saveShowLinkNames(on);
                  },
          ),
          SectionTitle(l10n.linkSettingsScreenDefaultApps),
          for (final target in DefaultLinkApp.values)
            ListTile(
              enabled: choices != null,
              leading: ThemedIcon(switch (target) {
                DefaultLinkApp.youtube => Icons.smart_display_outlined,
                DefaultLinkApp.spotify => Icons.graphic_eq,
                DefaultLinkApp.browser => Icons.public,
              }),
              title: Text(_defaultAppTitle(target)),
              subtitle: ScrollingText(_defaultAppSubtitle(target)),
              onTap: () => _pickDefaultApp(target),
            ),
          paragraph(l10n.linkSettingsScreenDefaultAppsHowTo(appName)),
          SectionTitle(l10n.linkSettingsScreenPhoneSettings),
          paragraph(l10n.linkSettingsScreenPhoneSettingsHowTo(appName)),
          ListTile(
            leading: const ThemedIcon(Icons.open_in_new),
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
    };

String _defaultAppTitle(DefaultLinkApp target) => switch (target) {
  DefaultLinkApp.youtube => l10n.linkSettingsScreenDefaultServiceApp('YouTube'),
  DefaultLinkApp.spotify => l10n.linkSettingsScreenDefaultServiceApp('Spotify'),
  DefaultLinkApp.browser => l10n.linkSettingsScreenDefaultBrowser,
};

/// What a [DefaultLinkApp] left on "Automatycznie" opens.
String _automaticApp(DefaultLinkApp target) => switch (target) {
  DefaultLinkApp.youtube => l10n.linkSettingsScreenServiceApp('YouTube'),
  DefaultLinkApp.spotify => l10n.linkSettingsScreenServiceApp('Spotify'),
  DefaultLinkApp.browser => l10n.linkSettingsScreenPhoneBrowser,
};
