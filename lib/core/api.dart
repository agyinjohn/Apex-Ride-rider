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

  Future<dynamic> delete(String path) => _send(() => http.delete(Uri.parse('$base$path'), headers: _headers));

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    http.Response res;
    try {
      res = await request().timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException(0, 'No connection. Check your internet and try again.');
    }
    final body = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final msg = body is Map ? body['message'] : null;
    throw ApiException(res.statusCode, msg is List ? msg.join('\n') : (msg?.toString() ?? 'Something went wrong'));
  }
}
