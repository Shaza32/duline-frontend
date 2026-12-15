import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';

class NotificationCleanupApi {
  final http.Client _client;
  final bool _ownsClient;

  NotificationCleanupApi({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  Future<bool> unregister({
    required String installationId,
    required String accessToken,
  }) async {
    final id = installationId.trim();

    var token = accessToken.trim();

    if (token.toLowerCase().startsWith('bearer ')) {
      token = token.substring(7).trim();
    }

    if (id.isEmpty || id.length > 128 || token.isEmpty) {
      return false;
    }

    try {
      final response = await _client
          .post(
            Uri.parse('$apiBaseUrl/api/devices/unregister'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'installationId': id}),
          )
          .timeout(const Duration(seconds: 5));

      return response.statusCode == 204;
    } catch (_) {
      // Local logout must remain possible without a network.
      return false;
    }
  }

  Future<bool> revokeAuthorization({
    required String installationId,
    required String revocationSecret,
  }) async {
    try {
      final request =
          http.Request(
              'POST',
              Uri.parse('$apiBaseUrl/api/devices/authorizations/revoke'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            })
            ..body = jsonEncode({
              'installationId': installationId,
              'revocationSecret': revocationSecret,
            });
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
