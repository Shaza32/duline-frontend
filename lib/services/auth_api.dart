// lib/services/auth_api.dart
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/group_summary.dart';

import 'config.dart'; // ✅ هون apiBaseUrl

class AuthResult {
  final int userId;
  final String email;
  final String name;
  final String accessToken;
  final String refreshToken;
  final List<GroupSummary> groups;
  final String? avatarUrl;

  AuthResult({
    required this.userId,
    required this.email,
    required this.name,
    required this.accessToken,
    required this.refreshToken,
    required this.groups,
    this.avatarUrl,
  });

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    final groupsJson = (json['groups'] as List?) ?? [];

    return AuthResult(
      userId: (json['id'] as num).toInt(),
      email: (json['email'] ?? '') as String,
      name: (json['name'] ?? '') as String,
      accessToken: (json['accessToken'] ?? '') as String,
      refreshToken: (json['refreshToken'] ?? '') as String,
      groups: groupsJson
          .map((g) => GroupSummary.fromJson(g as Map<String, dynamic>))
          .toList(),
      avatarUrl: json['avatarUrl'] as String?,
    );
  }
}

class AuthRefreshException implements Exception {
  final int statusCode;

  const AuthRefreshException(this.statusCode);

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  @override
  String toString() => 'Token refresh failed (HTTP $statusCode)';
}

class AuthLoginException implements Exception {
  final int statusCode;

  const AuthLoginException(this.statusCode);

  bool get isInvalidCredentials => statusCode == 401;

  @override
  String toString() => 'Login failed (HTTP $statusCode)';
}

class AuthApi {
  // ✅ حطي هاد هون (قبل register)
  static String _extractMsg(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map && j['message'] != null) return j['message'].toString();
    } catch (_) {}
    return body;
  }

  static Future<AuthResult> register({
    required String email,
    required String password,
    required String name,
    String? inviteCode,
    String? familyName,
  }) async {
    final url = Uri.parse('$apiBaseUrl/api/auth/register');

    final res = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': email,
        'password': password,
        'name': name,
        'inviteCode': inviteCode,
        'familyName': familyName,
      }),
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      return AuthResult.fromJson(jsonDecode(res.body));
    }
    throw Exception(_extractMsg(res.body));
  }

  static Future<AuthResult> login({
    required String email,
    required String password,
  }) async {
    final url = Uri.parse('$apiBaseUrl/api/auth/login');
    final request = http.Request('POST', url)
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..body = jsonEncode({'email': email, 'password': password});
    final client = http.Client();
    try {
      final stream = await client.send(request);
      final res = await http.Response.fromStream(stream);
      if (res.statusCode != 200) throw AuthLoginException(res.statusCode);
      return AuthResult.fromJson(
        jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
      );
    } finally {
      client.close();
    }
  }

  // ✅ نفس الاسم اللي ApiClient عم يناديه
  static Future<String> refresh({
    required String refreshToken,
    http.Client? client,
  }) async {
    final url = Uri.parse('$apiBaseUrl/api/auth/refresh');

    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    final body = jsonEncode({'refreshToken': refreshToken});

    final res =
        await (client == null
                ? http.post(url, headers: headers, body: body)
                : client.post(url, headers: headers, body: body))
            .timeout(const Duration(seconds: 30));

    if (res.statusCode != 200) {
      throw AuthRefreshException(res.statusCode);
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final token = data['accessToken'];

    if (token is! String || token.trim().isEmpty) {
      throw const FormatException('Invalid access token in refresh response');
    }

    return token.trim();
  }

  static Future<void> forgotPassword(String email) async {
    final res = await http.post(
      Uri.parse('$apiBaseUrl/api/auth/forgot-password'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email}),
    );

    // الـ backend بيرجع 200 حتى لو الإيميل مو موجود
    if (res.statusCode != 200) {
      throw Exception('forgot-password failed: ${res.statusCode} ${res.body}');
    }
  }

  static Future<String> verifyResetCode(String email, String code) async {
    final res = await http.post(
      Uri.parse('$apiBaseUrl/api/auth/verify-reset-code'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'code': code}),
    );

    if (res.statusCode >= 400) {
      throw Exception('Invalid code');
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['resetSessionToken'] ?? '') as String;
  }

  static Future<void> resetPassword(
    String resetSessionToken,
    String newPassword,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBaseUrl/api/auth/reset-password'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'resetSessionToken': resetSessionToken,
        'newPassword': newPassword,
      }),
    );

    if (res.statusCode >= 400) {
      throw Exception('Reset failed');
    }
  }
}
