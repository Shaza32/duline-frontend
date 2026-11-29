import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../state/auth_state.dart';
import 'auth_api.dart';
import 'config.dart';

class ApiClient {
  final AuthState auth;
  final http.Client _client;
  final bool _ownsClient;

  static const _timeout = Duration(seconds: 30);

  Future<bool>? _refreshFuture;
  String? _refreshSession;

  ApiClient({required this.auth, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  // ========= Resource lifecycle =========

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  // ========= HTTP Methods =========

  Future<http.Response> get(String path) {
    return _sendWithRefresh(
      () => _client.get(Uri.parse('$apiBaseUrl$path'), headers: _headers()),
    );
  }

  Future<http.Response> post(String path, {Object? body}) {
    return _sendWithRefresh(
      () => _client.post(
        Uri.parse('$apiBaseUrl$path'),
        headers: _headers(),
        body: body == null ? null : jsonEncode(body),
      ),
    );
  }

  Future<http.Response> put(String path, {Map<String, dynamic>? body}) {
    return _sendWithRefresh(
      () => _client.put(
        Uri.parse('$apiBaseUrl$path'),
        headers: _headers(),
        body: jsonEncode(body ?? {}),
      ),
    );
  }

  Future<http.Response> patch(String path, {Object? body}) {
    return _sendWithRefresh(
      () => _client.patch(
        Uri.parse('$apiBaseUrl$path'),
        headers: _headers(),
        body: body == null ? null : jsonEncode(body),
      ),
    );
  }

  Future<http.Response> delete(String path) {
    return _sendWithRefresh(
      () => _client.delete(Uri.parse('$apiBaseUrl$path'), headers: _headers()),
    );
  }

  // ========= Authorization =========

  String? _accessToken() {
    var token = auth.accessToken?.trim();

    if (token == null || token.isEmpty) {
      return null;
    }

    if (token.toLowerCase().startsWith('bearer ')) {
      token = token.substring(7).trim();
    }

    return token.isEmpty ? null : token;
  }

  Map<String, String> _headers({bool multipart = false}) {
    final headers = <String, String>{'Accept': 'application/json'};

    if (!multipart) {
      headers['Content-Type'] = 'application/json';
    }

    final token = _accessToken();

    if (token != null) {
      headers['Authorization'] = 'Bearer $token';
    }

    return headers;
  }

  // ========= Session protection =========

  bool _isSameSession(String? userId, String? refreshToken) {
    return auth.userId == userId && auth.refreshToken == refreshToken;
  }

  // ========= Multipart upload =========

  Future<http.Response> uploadImage(String path, File file) {
    return _sendWithRefresh(() async {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$apiBaseUrl$path'),
      );

      request.headers.addAll(_headers(multipart: true));

      request.files.add(await http.MultipartFile.fromPath('file', file.path));

      final streamed = await _client.send(request);

      return http.Response.fromStream(streamed);
    });
  }

  // ========= Request and retry =========

  Future<http.Response> _sendWithRefresh(
    Future<http.Response> Function() request,
  ) async {
    final userId = auth.userId;
    final refreshToken = auth.refreshToken;
    final originalAccessToken = auth.accessToken;

    final response = await request().timeout(_timeout);

    if (!_isSameSession(userId, refreshToken)) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode != 401) {
      return response;
    }

    if (userId == null || refreshToken == null || refreshToken.isEmpty) {
      return response;
    }

    // Another request may have already refreshed the token.
    if (auth.accessToken != originalAccessToken && _accessToken() != null) {
      return _retry(request, userId, refreshToken);
    }

    final refreshed = await _refreshOnce(userId, refreshToken);

    if (!refreshed || !_isSameSession(userId, refreshToken)) {
      return response;
    }

    // Retry only once to avoid an infinite loop.
    return _retry(request, userId, refreshToken);
  }

  Future<http.Response> _retry(
    Future<http.Response> Function() request,
    String userId,
    String refreshToken,
  ) async {
    if (!_isSameSession(userId, refreshToken)) {
      throw StateError('Authentication session changed');
    }

    final response = await request().timeout(_timeout);

    if (!_isSameSession(userId, refreshToken)) {
      throw StateError('Authentication session changed');
    }

    return response;
  }

  // ========= Single-flight token refresh =========

  Future<bool> _refreshOnce(String userId, String refreshToken) async {
    final existing = _refreshFuture;

    if (existing != null && _refreshSession == refreshToken) {
      return existing;
    }

    final future = _performRefresh(userId, refreshToken);

    _refreshFuture = future;
    _refreshSession = refreshToken;

    try {
      return await future;
    } finally {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
        _refreshSession = null;
      }
    }
  }

  // ========= Refresh implementation =========

  Future<bool> _performRefresh(String userId, String refreshToken) async {
    try {
      final newAccessToken = await AuthApi.refresh(
        refreshToken: refreshToken,
        client: _client,
      );

      if (!_isSameSession(userId, refreshToken)) {
        return false;
      }

      await auth.setAccessToken(newAccessToken);

      return _isSameSession(userId, refreshToken);
    } on AuthRefreshException catch (error) {
      // Logout only when authentication is rejected.
      if (error.isUnauthorized && _isSameSession(userId, refreshToken)) {
        await auth.logout();
      }

      return false;
    } catch (_) {
      // Preserve the session during temporary failures.
      return false;
    }
  }
}
