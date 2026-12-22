import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n.dart';
import 'playlist_sync.dart';
import 'problem_report.dart';
import 'server_trust.dart';

/// The MusicDatabase user logged in on this phone ([ADR 0006](../../../docs/decisions/0006-musicdatabase-login.md)).
/// Users are created in MusicDatabase (main menu › Users); the phone logs in with a username and
/// password checked by the sharing server (`POST /login`), which answers with a token. Only the
/// username and the token are kept (in `shared_preferences`), never the password. The token goes
/// with every request sent to the inbox, so MusicDatabase knows who sent it; the username goes
/// into the request file names ([Outbox]).
///
/// The owner grants users permissions in MusicDatabase (main menu › Users › Permissions); the
/// phone shows what they allow only while the user has them ([hasPermission]).
///
/// The login also names the phone ([loginDeviceName]), so the owner can tell which token is
/// which phone when revoking one.
class Account extends ChangeNotifier {
  /// [deviceName] stands in for reading the phone's model (tests).
  Account({Future<String?> Function()? deviceName})
    : _deviceName = deviceName ?? _phoneName;

  final Future<String?> Function() _deviceName;

  static Future<String?> _phoneName() async {
    final info = await deviceInfo();
    return loginDeviceName(info.manufacturer, info.model);
  }

  static const _userKey = 'account.user_name';
  static const _tokenKey = 'account.token';
  static const _permissionsKey = 'account.permissions';

  /// Adding songs to and removing them from global moods ([ADR 0008](../../../docs/decisions/0008-moods.md)).
  static const editGlobalMoods = 'edit_global_moods';

  /// Sending where a recording's music starts and ends ([ADR 0019](../../../docs/decisions/0019-recording-trims.md)):
  /// MusicDatabase drops trims from anyone else.
  static const editRecordingTrims = 'edit_recording_trims';

  /// How long to wait for the server before trying the next address (or giving up).
  static const timeout = Duration(seconds: 8);

  String? _userName;
  String? _token;
  Set<String> _permissions = const {};
  bool _busy = false;

  /// The logged-in user (MusicDatabase's lowercase name), or the last one when the server no
  /// longer accepts the token ([needsLogin]); `null` when nobody logged in.
  String? get userName => _userName;

  /// Sent with requests to MusicDatabase; `null` while logged out.
  String? get token => _token;

  bool get loggedIn => _token != null;

  /// What the owner allowed the logged-in user in MusicDatabase, as of the last login or
  /// [refreshPermissions]; nothing while logged out.
  bool hasPermission(String permission) =>
      loggedIn && _permissions.contains(permission);

  /// The server stopped accepting the saved login (token revoked, user deleted or renamed):
  /// the name is kept for the form, the password has to be typed again.
  bool get needsLogin => _userName != null && _token == null;

  /// A login or logout is under way.
  bool get busy => _busy;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _userName = prefs.getString(_userKey);
    _token = prefs.getString(_tokenKey);
    _permissions = {...?prefs.getStringList(_permissionsKey)};
    notifyListeners();
  }

  /// Logs in on the first of [servers] (MusicDatabase's sharing server, best address first)
  /// that answers. Returns why it failed (Polish, for display), `null` on success.
  Future<String?> logIn(
    List<Uri> servers,
    String userName,
    String password,
  ) async {
    if (_busy) return l10n.accountLoginInProgress;
    if (servers.isEmpty) {
      return l10n.accountNoServer;
    }
    _busy = true;
    notifyListeners();
    final client = ServerTrust.instance.client()..connectionTimeout = timeout;
    String? problem;
    try {
      final device = await _deviceName();
      for (final server in servers) {
        try {
          final request = await client
              .postUrl(server.resolve('/login'))
              .timeout(timeout);
          // MusicDatabase's server needs Content-Length (411 for a chunked body).
          final body = utf8.encode(
            jsonEncode({
              'username': userName.trim(),
              'password': password,
              'device': ?device,
            }),
          );
          request.headers.contentType = ContentType.json;
          request.contentLength = body.length;
          request.add(body);
          final response = await request.close().timeout(timeout);
          final answerText = await utf8.decodeStream(response).timeout(timeout);
          switch (response.statusCode) {
            case HttpStatus.ok:
              final answer = jsonDecode(answerText) as Map<String, Object?>;
              await _save(
                answer['username'] as String? ?? userName.trim().toLowerCase(),
                answer['token']! as String,
                _permissionsOf(answer),
              );
              return null;
            case HttpStatus.unauthorized:
              return l10n.accountWrongPassword;
            case HttpStatus.tooManyRequests:
              final seconds =
                  int.tryParse(
                    response.headers.value(HttpHeaders.retryAfterHeader) ?? '',
                  ) ??
                  300;
              return l10n.accountTooManyAttempts((seconds / 60).ceil());
            case HttpStatus.serviceUnavailable:
              return l10n.commonServerDiskMissing;
            case HttpStatus.notFound:
              problem = l10n.accountLoginUnsupported;
            default:
              problem = l10n.accountHttpError(response.statusCode);
          }
        } catch (e) {
          debugPrint('Login on $server failed: $e');
          problem = l10n.commonNoServerConnection;
        }
      }
      return problem;
    } finally {
      client.close(force: true);
      _busy = false;
      notifyListeners();
    }
  }

  /// Forgets the login on the phone and asks the server (best effort) to revoke the token.
  Future<void> logOut(List<Uri> servers) async {
    final token = _token;
    _userName = null;
    _token = null;
    _permissions = const {};
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
    await prefs.remove(_tokenKey);
    await prefs.remove(_permissionsKey);
    if (token == null || servers.isEmpty) return;
    final client = ServerTrust.instance.client()..connectionTimeout = timeout;
    try {
      for (final server in servers) {
        try {
          final request = await client
              .postUrl(server.resolve('/logout'))
              .timeout(timeout);
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
          request.contentLength = 0;
          final response = await request.close().timeout(timeout);
          await response.drain<void>();
          return;
        } catch (e) {
          debugPrint('Logout on $server failed: $e');
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  /// The server answered 401 to the saved token: log in again ([needsLogin]).
  Future<void> tokenRejected() async {
    if (_token == null) return;
    _token = null;
    notifyListeners();
    await (await SharedPreferences.getInstance()).remove(_tokenKey);
  }

  /// Asks MusicDatabase (`GET /users/<name>`) what the user may do now, so a permission
  /// granted or revoked since the login shows without logging in again. Quietly keeps what
  /// it knew when no server answers.
  Future<void> refreshPermissions(List<Uri> servers) async {
    final user = _userName;
    final token = _token;
    if (user == null || token == null) return;
    for (final server in servers) {
      final client = PlaylistSyncClient(server, user, token);
      try {
        final answer = await client.user();
        if (_token != token) return;
        switch (answer.status) {
          case HttpStatus.ok when answer.body is Map:
            await _setPermissions(
              _permissionsOf(answer.body! as Map<String, Object?>),
            );
            return;
          case HttpStatus.unauthorized:
            await tokenRejected();
            return;
        }
        // An older server without this call (404) or another problem: try the next address.
      } catch (e) {
        debugPrint('Reading permissions on $server failed: $e');
      } finally {
        client.close();
      }
    }
  }

  /// MusicDatabase said the user no longer has [permission] (a 403 naming it).
  Future<void> permissionRevoked(String permission) async {
    if (!_permissions.contains(permission)) return;
    await _setPermissions({..._permissions}..remove(permission));
  }

  static Set<String> _permissionsOf(Map<String, Object?> answer) => {
    for (final p in answer['permissions'] as List? ?? const [])
      if (p is String) p,
  };

  Future<void> _setPermissions(Set<String> permissions) async {
    if (setEquals(permissions, _permissions)) return;
    _permissions = permissions;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _permissionsKey,
      [...permissions],
    );
  }

  Future<void> _save(
    String userName,
    String token,
    Set<String> permissions,
  ) async {
    _userName = userName;
    _token = token;
    _permissions = permissions;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, userName);
    await prefs.setString(_tokenKey, token);
    await prefs.setStringList(_permissionsKey, [...permissions]);
  }
}

class AccountScope extends InheritedNotifier<Account> {
  const AccountScope({
    super.key,
    required Account super.notifier,
    required super.child,
  });

  static Account of(BuildContext context) => maybeOf(context)!;

  /// `null` outside the app (widget tests that pump a single screen).
  static Account? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AccountScope>()?.notifier;
}

/// The phone's name sent with `POST /login` (MusicDatabase keeps it with the token):
/// `Build.MODEL` with `Build.MANUFACTURER` in front (first letter capitalised) unless the model
/// already starts with it — "Google Pixel 7a", "HUAWEI ELE-L29", "Samsung SM-G991B", but
/// "OnePlus 9" stays as it is for maker "OnePlus" — cut to 64 characters; `null` when Android
/// doesn't give a model (or not Android), so the field is left out.
String? loginDeviceName(String? manufacturer, String? model) {
  final maker = manufacturer?.trim() ?? '';
  final name = model?.trim() ?? '';
  if (name.isEmpty) return null;
  final full =
      maker.isEmpty || name.toLowerCase().startsWith(maker.toLowerCase())
      ? name
      : '${maker[0].toUpperCase()}${maker.substring(1)} $name';
  return full.length <= 64 ? full : full.substring(0, 64).trimRight();
}
