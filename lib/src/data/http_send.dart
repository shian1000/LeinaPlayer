import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A server's whole answer; [uri] is where it came from in the end, after redirects.
class HttpAnswer {
  const HttpAnswer(this.status, this.bytes, this.uri);

  final int status;
  final Uint8List bytes;
  final Uri uri;

  bool get ok => status == HttpStatus.ok;
  String get text => utf8.decode(bytes);
  Object? get json => jsonDecode(text);

  /// This answer, or an [HttpException] when it isn't 200.
  HttpAnswer orThrow() =>
      ok ? this : throw HttpException('HTTP $status', uri: uri);
}

/// One request (a POST with [body], else a GET) on a connection of its own; any status is an
/// answer, only no connection or silence longer than [timeout] throws. An answer over [limit]
/// bytes throws too. MusicDatabase's server needs `ServerTrust`'s [client].
Future<HttpAnswer> httpSend(
  Uri uri, {
  String? body,
  Map<String, String> headers = const {},
  String? userAgent,
  HttpClient? client,
  Duration connectTimeout = const Duration(seconds: 10),
  Duration timeout = const Duration(seconds: 15),
  int? limit,
}) async {
  final http = client ?? HttpClient();
  http.connectionTimeout = connectTimeout;
  if (userAgent != null) http.userAgent = userAgent;
  try {
    final request = body == null
        ? await http.getUrl(uri)
        : await http.postUrl(uri);
    headers.forEach(request.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(timeout);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      bytes.add(chunk);
      if (limit != null && bytes.length > limit) {
        throw HttpException('File too large', uri: uri);
      }
    }
    return HttpAnswer(
      response.statusCode,
      bytes.takeBytes(),
      response.redirects.isEmpty
          ? uri
          : uri.resolveUri(response.redirects.last.location),
    );
  } finally {
    http.close(force: true);
  }
}
