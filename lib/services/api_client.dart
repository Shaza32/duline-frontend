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
  int? _refreshSession;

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

  Future<void> validateRestoredSession() async {
    if (!auth.isLoggedIn) return;

    try {
      await _sendWithRefresh(
        () => _client.get(
          Uri.parse('$apiBaseUrl/api/auth/me'),
          headers: _headers(),
        ),
        validatesSession: true,
      );
    } catch (_) {
      // Startup remains usable offline. Only confirmed rejection ends a session.
    }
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

  // Device requests must not trigger logout while
  // holding the notification registration queue.
  Future<http.Response> postWithoutAutoLogout(
    String path, {
    Object? body,
  }) async {
    final generation = auth.sessionGeneration;

    if (!auth.isCurrentSession(generation)) {
      throw StateError('No active authentication session');
    }

    final request = http.Request('POST', Uri.parse('$apiBaseUrl$path'))
      ..followRedirects = false
      ..headers.addAll(_headers());
    if (body != null) request.body = jsonEncode(body);
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(_timeout);

    if (!auth.isCurrentSession(generation)) {
      throw StateError('Authentication session changed');
    }

    return response;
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

  bool _isSameSession(String? userId, String? refreshToken, int generation) {
    return auth.sessionGeneration == generation &&
        auth.userId == userId &&
        auth.refreshToken == refreshToken;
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
    Future<http.Response> Function() request, {
    bool validatesSession = false,
  }) async {
    final userId = auth.userId;
    final refreshToken = auth.refreshToken;
    final originalAccessToken = auth.accessToken;
    final generation = auth.sessionGeneration;

    final response = await request().timeout(_timeout);

    if (!_isSameSession(userId, refreshToken, generation)) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode != 401) {
      return response;
    }

    if (userId == null || refreshToken == null || refreshToken.isEmpty) {
      return response;
    }

    final refreshed = await refreshAfterUnauthorized(
      generation: generation,
      rejectedAccessToken: originalAccessToken,
    );
    if (!refreshed || !_isSameSession(userId, refreshToken, generation)) {
      return response;
    }

    return _retry(
      request,
      userId,
      refreshToken,
      generation,
      validatesSession: validatesSession,
    );
  }

  Future<http.Response> _retry(
    Future<http.Response> Function() request,
    String userId,
    String refreshToken,
    int generation, {
    required bool validatesSession,
  }) async {
    if (!_isSameSession(userId, refreshToken, generation)) {
      throw StateError('Authentication session changed');
    }

    final retriedAccessToken = auth.accessToken;
    final response = await request().timeout(_timeout);

    if (!_isSameSession(userId, refreshToken, generation)) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode == 401 &&
        auth.accessToken == retriedAccessToken &&
        (validatesSession || _isAccessTokenRejected(response))) {
      await auth.logout();
    }
    return response;
  }

  bool _isAccessTokenRejected(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic>) return false;
      final code = body['code'];
      return code == 'invalid_token' || code == 'token_expired';
    } on FormatException {
      return false;
    }
  }

  // Call outside queues that logout cleanup may need to acquire.
  Future<bool> refreshAfterUnauthorized({
    required int generation,
    required String? rejectedAccessToken,
  }) async {
    if (!auth.isCurrentSession(generation)) return false;

    final userId = auth.userId;
    final refreshToken = auth.refreshToken;
    if (userId == null || refreshToken == null || refreshToken.isEmpty) {
      return false;
    }

    if (auth.accessToken != rejectedAccessToken && _accessToken() != null) {
      return true;
    }

    final refreshed = await _refreshOnce(userId, refreshToken, generation);
    return refreshed && _isSameSession(userId, refreshToken, generation);
  }

  // ========= Single-flight token refresh =========

  Future<bool> _refreshOnce(
    String userId,
    String refreshToken,
    int generation,
  ) async {
    if (!_isSameSession(userId, refreshToken, generation)) {
      return false;
    }

    final existing = _refreshFuture;

    if (existing != null && _refreshSession == generation) {
      return existing;
    }

    final future = _performRefresh(userId, refreshToken, generation);

    _refreshFuture = future;
    _refreshSession = generation;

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

  Future<bool> _performRefresh(
    String userId,
    String refreshToken,
    int generation,
  ) async {
    try {
      final newAccessToken = await AuthApi.refresh(
        refreshToken: refreshToken,
        client: _client,
      );

      if (!_isSameSession(userId, refreshToken, generation)) {
        return false;
      }

      await auth.setAccessToken(newAccessToken);

      return _isSameSession(userId, refreshToken, generation);
    } on AuthRefreshException catch (error) {
      if (error.isUnauthorized &&
          _isSameSession(userId, refreshToken, generation)) {
        await auth.logout();
      }

      return false;
    } catch (_) {
      return false;
    }
  }
}
