import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A YouTube link the app was given.
sealed class YouTubeLinkTarget {
  const YouTubeLinkTarget();
}

/// A video (`watch?v=`, `youtu.be/`, `shorts/`); [listId] when it was opened inside a playlist.
class YouTubeVideoLink extends YouTubeLinkTarget {
  const YouTubeVideoLink(this.videoId, {this.listId});

  final String videoId;
  final String? listId;
}

/// A whole playlist (`playlist?list=`).
class YouTubePlaylistLink extends YouTubeLinkTarget {
  const YouTubePlaylistLink(this.listId);

  final String listId;
}

final _url = RegExp(r'https?://\S+');
final _videoId = RegExp(r'^[\w-]{11}$');

/// The YouTube link in [text] — shared text may have words around the address ("Obejrzyj …:
/// https://youtu.be/…"); `null` when there's none.
YouTubeLinkTarget? parseYouTubeLink(String text) {
  final match = _url.firstMatch(text);
  final uri = match == null ? null : Uri.tryParse(match.group(0)!);
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst(
    RegExp(r'^(www|m|music)\.'),
    '',
  );
  final list = uri.queryParameters['list'];
  final listId = list != null && list.isNotEmpty ? list : null;
  String? videoId;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (host == 'youtu.be') {
    videoId = segments.firstOrNull;
  } else if (host == 'youtube.com') {
    final first = segments.firstOrNull;
    if (first == 'watch') {
      videoId = uri.queryParameters['v'];
    } else if (const {'shorts', 'live', 'embed'}.contains(first)) {
      videoId = segments.elementAtOrNull(1);
    } else if (first != 'playlist') {
      return null;
    }
  } else {
    return null;
  }
  if (videoId != null && _videoId.hasMatch(videoId)) {
    return YouTubeVideoLink(videoId, listId: listId);
  }
  return listId == null ? null : YouTubePlaylistLink(listId);
}

/// How a video or track link opened in the app plays — asked by the native chooser after
/// "Leina Player" (`LinkChooserActivity.kt`); playlists and albums are imported whatever it says.
enum LinkPlay {
  now,

  /// "Odtwórz jako następny".
  next,

  /// "Dodaj do kolejki".
  end,
}

/// A link given to the app: [text] as shared or opened, [play] as chosen in the chooser.
class IncomingLink {
  const IncomingLink(
    this.text, {
    this.play = LinkPlay.now,
    this.reply,
    this.replyAtOnce = false,
  });

  final String text;
  final LinkPlay play;

  /// Set for a video or track played in the background ("Odtwarzaj w tle"): nothing on screen
  /// changes, and what was done goes back to the native chooser as a short note.
  final Completer<String?>? reply;

  /// The music's foreground service already runs (the chooser asked Android): the chooser closes
  /// at once — [reply] is completed before the work, and the note goes as [showLinkToast].
  /// Otherwise it stays until [reply] has the note, as only a shown window lets Android 12+
  /// start the service.
  final bool replyAtOnce;

  static IncomingLink? _of(Object? raw, {Completer<String?>? reply}) {
    if (raw is String) return IncomingLink(raw, reply: reply);
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String) return null;
    return IncomingLink(
      url,
      play: LinkPlay.values.asNameMap()[raw['play']] ?? LinkPlay.now,
      reply: reply,
      replyAtOnce: reply != null && raw['atOnce'] == true,
    );
  }
}

/// Native side: `MainActivity.kt` (`LinksBridge`).
const _channel = MethodChannel('music_database_app/links');

/// Links given to the app on Android: shared to it ("Udostępnij") or opened with it (after the
/// native chooser, `LinkChooserActivity.kt`). The one that started the app comes first, once
/// [start] is called.
class IncomingLinks {
  final _links = StreamController<IncomingLink>.broadcast();

  Stream<IncomingLink> get links => _links.stream;

  Future<void> start() async {
    if (kIsWeb || !Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'link':
          final link = IncomingLink._of(call.arguments);
          if (link != null) _links.add(link);
        // null: nobody to take it yet — the chooser opens the app instead.
        case 'backgroundLink':
          final reply = Completer<String?>();
          final link = IncomingLink._of(call.arguments, reply: reply);
          if (link == null || !_links.hasListener) return null;
          _links.add(link);
          return {'message': await reply.future, 'later': link.replyAtOnce};
      }
      return null;
    });
    try {
      final initial = IncomingLink._of(
        await _channel.invokeMethod<Object?>('initialLink'),
      );
      if (initial != null) _links.add(initial);
    } on PlatformException catch (e) {
      debugPrint('Reading the link the app was opened with failed: $e');
    }
  }

  void dispose() {
    if (!kIsWeb && Platform.isAndroid) _channel.setMethodCallHandler(null);
    _links.close();
  }
}

/// Opens [uri] in the YouTube app itself (else a browser), never in this app — which may be
/// the phone's choice for YouTube links. `null` off Android, where the caller uses url_launcher.
Future<bool?> openInYouTubeApp(Uri uri) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  return await _channel.invokeMethod<bool>('openYouTube', {
        'url': uri.toString(),
      }) ??
      false;
}

/// Opens [uri] in the Spotify app itself (else a browser), never in this app; `null` off
/// Android, like [openInYouTubeApp].
Future<bool?> openInSpotifyApp(Uri uri) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  return await _channel.invokeMethod<bool>('openSpotify', {
        'url': uri.toString(),
      }) ??
      false;
}

/// The phone's "Otwieraj domyślnie" settings for this app, where YouTube links can be given to
/// it; `false` when they couldn't be opened (or off Android).
Future<bool> openLinkSettings() async {
  if (kIsWeb || !Platform.isAndroid) return false;
  return await _channel.invokeMethod<bool>('openLinkSettings') ?? false;
}

/// A service whose tapped links the app takes over.
enum LinkService {
  youtube('YouTube'),
  spotify('Spotify');

  const LinkService(this.label);

  final String label;
}

/// What a tapped link of a [LinkService] does; the native chooser keeps it
/// (`LinkTargets.kt`), its `key`s are these names. [app] and [browser] open the apps picked
/// as default ([readDefaultLinkApps]).
enum LinkChoice { ask, leina, app, browser }

/// "Domyślna aplikacja YouTube / Spotify", "Domyślna przeglądarka": which app stands for each
/// when a link goes out of the app (`DefaultApp` in `LinkTargets.kt`).
enum DefaultLinkApp {
  youtube,
  spotify,
  browser;

  static DefaultLinkApp of(LinkService service) =>
      service == LinkService.youtube ? youtube : spotify;
}

/// An app on the phone that opens a service's links.
class LinkApp {
  const LinkApp({required this.package, this.label, this.icon});

  final String package;

  /// Null when the app picked before is no longer installed.
  final String? label;

  /// A PNG.
  final Uint8List? icon;
}

/// Every app but this one that opens [target]'s links; empty off Android.
Future<List<LinkApp>> linkAppsFor(DefaultLinkApp target) async {
  if (kIsWeb || !Platform.isAndroid) return const [];
  try {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'linkApps',
      {'target': target.name},
    );
    return [
      for (final app in raw ?? const <Map<Object?, Object?>>[])
        LinkApp(
          package: app['package'] as String,
          label: app['label'] as String?,
          icon: app['icon'] as Uint8List?,
        ),
    ];
  } on PlatformException catch (e) {
    debugPrint('Listing apps for ${target.name} links failed: $e');
    return const [];
  }
}

/// The app picked for each [DefaultLinkApp]; one left out is the automatic one.
Future<Map<DefaultLinkApp, LinkApp>> readDefaultLinkApps() async {
  if (kIsWeb || !Platform.isAndroid) return const {};
  try {
    final raw = await _channel.invokeMapMethod<String, Map<Object?, Object?>>(
      'defaultLinkApps',
    );
    return {
      for (final t in DefaultLinkApp.values)
        if (raw?[t.name] case final app?)
          t: LinkApp(
            package: app['package'] as String,
            label: app['label'] as String?,
          ),
    };
  } on PlatformException catch (e) {
    debugPrint('Reading the default link apps failed: $e');
    return const {};
  }
}

/// [package] null: back to the automatic app.
Future<void> saveDefaultLinkApp(DefaultLinkApp target, String? package) async {
  if (kIsWeb || !Platform.isAndroid) return;
  await _channel.invokeMethod<void>('setDefaultLinkApp', {
    'target': target.name,
    'package': ?package,
  });
}

/// The remembered choice for each service — [LinkChoice.ask] off Android or when unknown.
Future<Map<LinkService, LinkChoice>> readLinkChoices() async {
  final ask = {for (final s in LinkService.values) s: LinkChoice.ask};
  if (kIsWeb || !Platform.isAndroid) return ask;
  try {
    final raw = await _channel.invokeMapMethod<String, String>('linkChoices');
    return {
      for (final s in LinkService.values)
        s: LinkChoice.values.asNameMap()[raw?[s.name]] ?? LinkChoice.ask,
    };
  } on PlatformException catch (e) {
    debugPrint('Reading link choices failed: $e');
    return ask;
  }
}

/// Ustawienia › Otwieranie linków › "Odtwarzaj w tle" (kept natively, read by the chooser; on
/// unless switched off).
Future<bool> readPlayLinksInBackground() async {
  if (kIsWeb || !Platform.isAndroid) return true;
  try {
    return await _channel.invokeMethod<bool>('playInBackground') ?? true;
  } on PlatformException catch (e) {
    debugPrint('Reading "play links in the background" failed: $e');
    return true;
  }
}

/// Ustawienia › Otwieranie linków › "Pokazuj nazwę z linku" (kept natively like
/// [readPlayLinksInBackground]; on unless switched off).
Future<bool> readShowLinkNames() async {
  // Only Android has the sheet.
  if (kIsWeb || !Platform.isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('showLinkNames') ?? true;
  } on PlatformException catch (e) {
    debugPrint('Reading "show names from links" failed: $e');
    return true;
  }
}

Future<void> saveShowLinkNames(bool on) async {
  if (kIsWeb || !Platform.isAndroid) return;
  await _channel.invokeMethod<void>('setShowLinkNames', on);
}

/// A short note over whatever is on screen (Android's toast) — what a link played in the
/// background did, once its chooser has closed.
Future<void> showLinkToast(String message) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('showToast', message);
  } on PlatformException catch (e) {
    debugPrint('Showing a toast failed: $e');
  }
}

Future<void> savePlayLinksInBackground(bool on) async {
  if (kIsWeb || !Platform.isAndroid) return;
  await _channel.invokeMethod<void>('setPlayInBackground', on);
}

Future<void> saveLinkChoice(LinkService service, LinkChoice choice) async {
  if (kIsWeb || !Platform.isAndroid) return;
  await _channel.invokeMethod<void>('setLinkChoice', {
    'service': service.name,
    'choice': choice.name,
  });
}

/// Colours of the app's light and dark theme and which one shows ('system', 'light', 'dark'),
/// for the native chooser to look like the app; each theme as colour name → ARGB, plus
/// `fontFamily`.
Future<void> setLinkChooserLook({
  required String mode,
  required Map<String, Object?> light,
  required Map<String, Object?> dark,
}) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>(
      'setChooserLook',
      jsonEncode({'mode': mode, 'light': light, 'dark': dark}),
    );
  } on PlatformException catch (e) {
    debugPrint('Saving the link chooser look failed: $e');
  }
}
