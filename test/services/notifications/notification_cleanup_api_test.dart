import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:planning_app/services/notifications/notification_cleanup_api.dart';

void main() {
  test('unregisters using the previous session token', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');

      expect(request.url.path, endsWith('/api/devices/unregister'));

      expect(request.headers['Authorization'], 'Bearer old-access-token');

      expect(jsonDecode(request.body)['installationId'], 'old-installation');

      return http.Response('', 204);
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(
        installationId: 'old-installation',
        accessToken: 'old-access-token',
      ),
      isTrue,
    );
  });

  test('handles expired access token', () async {
    final client = MockClient((request) async {
      return http.Response('', 401);
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(
        installationId: 'installation',
        accessToken: 'expired-token',
      ),
      isFalse,
    );
  });

  test('handles offline logout', () async {
    final client = MockClient((request) async {
      throw http.ClientException('Network unavailable');
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(
        installationId: 'installation',
        accessToken: 'access-token',
      ),
      isFalse,
    );
  });

  test('rejects empty installation identifier', () async {
    final client = MockClient((request) async {
      fail('HTTP request must not be sent');
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(installationId: '', accessToken: 'access-token'),
      isFalse,
    );
  });

  test('rejects empty access token', () async {
    final client = MockClient((request) async {
      fail('HTTP request must not be sent');
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(installationId: 'installation', accessToken: ''),
      isFalse,
    );
  });

  test('normalizes bearer authorization', () async {
    final client = MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer access-token');

      return http.Response('', 204);
    });

    final api = NotificationCleanupApi(client: client);

    expect(
      await api.unregister(
        installationId: 'installation',
        accessToken: 'Bearer access-token',
      ),
      isTrue,
    );
  });
}
