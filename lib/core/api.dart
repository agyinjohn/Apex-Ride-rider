import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;

  @override
  String toString() => message;
}

/// Small JSON client for the Apex Ride API.
class ApiClient {
  ApiClient({String? baseUrl}) : base = baseUrl ?? AppConfig.apiUrl;

  final String base;
  String? token;

  /// Called when a signed-in request is refused because the session expired or the
  /// account was suspended, so the app can sign out instead of retrying forever.
  void Function(ApiException error)? onSessionEnded;

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send(() => http.get(Uri.parse('$base$path').replace(queryParameters: query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => http.post(Uri.parse('$base$path'), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(() => http.put(Uri.parse('$base$path'), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> patch(String path, [Object? body]) =>
      _send(() => http.patch(Uri.parse('$base$path'), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> delete(String path, [Object? body]) => _send(() =>
      http.delete(Uri.parse('$base$path'), headers: _headers, body: body == null ? null : jsonEncode(body)));

  /// Multipart upload of one file (field `file`) with optional text [fields].
  Future<dynamic> upload(String path, List<int> bytes, String filename, {Map<String, String> fields = const {}}) =>
      _send(() async {
        final req = http.MultipartRequest('POST', Uri.parse('$base$path'))
          ..fields.addAll(fields)
          ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
        if (token != null) req.headers['authorization'] = 'Bearer $token';
        return http.Response.fromStream(await req.send());
      }, timeout: const Duration(seconds: 90));

  /// Raw bytes, e.g. a document the driver uploaded.
  Future<List<int>> bytes(String path) async {
    final res = await _raw(() => http.get(Uri.parse('$base$path'), headers: _headers));
    return res.bodyBytes;
  }

  Future<http.Response> _raw(Future<http.Response> Function() request) async {
    http.Response res;
    try {
      res = await request().timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException(0, 'No connection. Check your internet and try again.');
    }
    if (res.statusCode >= 300) throw ApiException(res.statusCode, _fallback(res.statusCode));
    return res;
  }

  Future<dynamic> _send(Future<http.Response> Function() request, {Duration timeout = const Duration(seconds: 20)}) async {
    http.Response res;
    try {
      res = await request().timeout(timeout);
    } catch (_) {
      throw ApiException(0, 'No connection. Check your internet and try again.');
    }
    dynamic body;
    try {
      body = res.body.isEmpty ? null : jsonDecode(res.body);
    } on FormatException {
      body = null; // e.g. an HTML error page from a proxy
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final msg = body is Map ? body['message'] : null;
    final error = ApiException(res.statusCode, msg is List ? msg.join('\n') : (msg?.toString() ?? _fallback(res.statusCode)));
    final suspended = res.statusCode == 403 && error.message.toLowerCase().contains('suspended');
    if (token != null && (res.statusCode == 401 || suspended)) onSessionEnded?.call(error);
    throw error;
  }

  static String _fallback(int status) => switch (status) {
        413 => 'That file is too big. The limit is 5 MB.',
        429 => 'Too many attempts. Please wait a moment.',
        >= 500 => 'Apex is having trouble right now. Please try again.',
        _ => 'Something went wrong',
      };
}
