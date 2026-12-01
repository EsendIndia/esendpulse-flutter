import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Why a call did not produce an answer, and whether asking again could help.
class TransportException implements Exception {
  const TransportException(this.kind, {this.status = 0, this.body = ''});

  final TransportErrorKind kind;

  /// The HTTP status, or 0 when the request never reached a server.
  final int status;
  final String body;

  /// A 4xx is the request being wrong, and repeating it repeats the mistake
  /// forever while everything behind it waits. A network fault, a 5xx or a
  /// 429 is the other end having a moment.
  bool get isWorthRetrying => switch (kind) {
        TransportErrorKind.http => status >= 500 || status == 429,
        TransportErrorKind.network => true,
        TransportErrorKind.badUrl || TransportErrorKind.decoding => false,
      };

  @override
  String toString() => '[esendpulse] ${kind.name} ${status > 0 ? status : ''} $body'.trim();
}

enum TransportErrorKind {
  badUrl,
  http,

  /// A fault below HTTP: no route, DNS, TLS, a timeout.
  network,

  /// A body this SDK could not read as JSON.
  decoding,
}

/// HTTP, and nothing else: `dart:io` with a key header and JSON both ways.
///
/// No `http` or `dio` dependency. An analytics SDK that pins somebody's HTTP
/// package is one more version their app has to agree with, to save itself
/// forty lines.
class Transport {
  Transport({required this.key, required String host, this.headers})
      : host = host.endsWith('/') ? host.substring(0, host.length - 1) : host;

  static const sdkVersion = '0.1.0';
  static const _connectTimeout = Duration(seconds: 10);
  static const _requestTimeout = Duration(seconds: 20);

  final String key;
  final String host;

  /// Extra headers per request, such as the identity hash.
  final Map<String, String> Function()? headers;

  HttpClient? _client;
  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = _connectTimeout
    ..userAgent = 'esendpulse-flutter/$sdkVersion';

  Future<Map<String, dynamic>> getJson(String path, [Map<String, String> query = const {}]) async {
    final text = await _send('GET', path, query: query);
    try {
      final json = text.isEmpty ? const <String, dynamic>{} : jsonDecode(text);
      if (json is Map<String, dynamic>) return json;
      throw const TransportException(TransportErrorKind.decoding);
    } on FormatException {
      throw const TransportException(TransportErrorKind.decoding);
    }
  }

  Future<Map<String, dynamic>> postJson(String path, Map<String, Object?> body) async {
    final text = await _send('POST', path, body: body);
    try {
      final json = text.isEmpty ? null : jsonDecode(text);
      return json is Map<String, dynamic> ? json : const {};
    } on FormatException {
      return const {};
    }
  }

  Future<String> _send(String method, String path, {Map<String, String>? query, Object? body}) async {
    final Uri uri;
    try {
      uri = Uri.parse('$host$path').replace(queryParameters: query == null || query.isEmpty ? null : query);
      if (!uri.hasScheme || uri.host.isEmpty) throw const FormatException();
    } on FormatException {
      throw TransportException(TransportErrorKind.badUrl, body: host);
    }

    try {
      final request = await _http.openUrl(method, uri).timeout(_requestTimeout);
      request.headers
        ..set('X-Api-Key', key)
        ..set(HttpHeaders.acceptHeader, 'application/json');
      headers?.call().forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(_requestTimeout);
      final text = await response.transform(utf8.decoder).join().timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode > 299) {
        throw TransportException(TransportErrorKind.http, status: response.statusCode, body: text);
      }
      return text;
    } on TransportException {
      rethrow;
    } catch (_) {
      throw const TransportException(TransportErrorKind.network);
    }
  }

  void close() {
    _client?.close(force: true);
    _client = null;
  }
}

/// Fire-and-forget `POST /t/p`: what somebody did to a notification.
///
/// No key: the delivery's own token is the credential, and this runs from
/// places where the SDK may not have been started at all.
Future<void> reportPushResponse(
  String host,
  String token,
  String kind, {
  String? value,
  String? eventName,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final base = host.endsWith('/') ? host.substring(0, host.length - 1) : host;
    final request = await client.postUrl(Uri.parse('$base/t/p')).timeout(const Duration(seconds: 5));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode({
      'token': token,
      'kind': kind,
      if (value != null) 'value': value,
      if (eventName != null) 'event': eventName,
    })));
    final response = await request.close().timeout(const Duration(seconds: 5));
    await response.drain<void>();
  } catch (_) {
    // A lost report costs one rating; the endpoint is idempotent, so nothing
    // is worth retrying here and nothing is worth showing the person.
  } finally {
    client.close(force: true);
  }
}
