import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/services/api_client.dart';
import 'package:planning_app/services/notifications/notification_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthState auth;

  Future<void> login(String id) async {
    await auth.setUser(
      id: id,
      email: 'user$id@example.invalid',
      name: 'User $id',
      accessToken: 'access-$id',
      refreshToken: 'refresh-$id',
      groups: [],
    );
  }

  Future<void> register(NotificationApi api) {
    return api.register(
      installationId: 'test-installation',
      fcmToken: 'test-fcm-token',
      platform: 'ANDROID',
      language: 'de',
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});

    await login('100');
  });

  tearDown(() {
    auth.dispose();
  });

  test('device registration sends correct authorization and payload', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/devices/register');

      expect(request.headers['authorization'], 'Bearer access-100');

      final body = jsonDecode(request.body);

      expect(body['installationId'], 'test-installation');
      expect(body['fcmToken'], 'test-fcm-token');
      expect(body['platform'], 'ANDROID');
      expect(body['language'], 'de');

      return http.Response('', 204);
    });

    final api = NotificationApi(
      api: ApiClient(auth: auth, client: mock),
    );

    await register(api);

    expect(auth.isLoggedIn, isTrue);
  });

  test(
    'registration 401 exposes recovery without refreshing or logging out',
    () async {
      var requestCount = 0;
      var cleanupCount = 0;

      auth.configureNotificationCleanup((_, _) async {
        cleanupCount++;
      });

      final mock = MockClient((request) async {
        requestCount++;

        expect(request.url.path, '/api/devices/register');

        return http.Response('{}', 401);
      });

      final api = NotificationApi(
        api: ApiClient(auth: auth, client: mock),
      );

      await expectLater(
        register(api).timeout(const Duration(seconds: 2)),
        throwsA(isA<NotificationRegistrationUnauthorized>()),
      );

      expect(requestCount, 1);
      expect(cleanupCount, 0);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.accessToken, 'access-100');
    },
  );

  test('unregistration 401 does not trigger refresh or logout', () async {
    var requestCount = 0;
    var cleanupCount = 0;

    auth.configureNotificationCleanup((_, _) async {
      cleanupCount++;
    });

    final mock = MockClient((request) async {
      requestCount++;

      expect(request.url.path, '/api/devices/unregister');

      return http.Response('{}', 401);
    });

    final api = NotificationApi(
      api: ApiClient(auth: auth, client: mock),
    );

    await expectLater(
      api
          .unregister(installationId: 'test-installation')
          .timeout(const Duration(seconds: 2)),
      throwsA(isA<StateError>()),
    );

    expect(requestCount, 1);
    expect(cleanupCount, 0);
    expect(auth.isLoggedIn, isTrue);
  });

  test('registration rejects response after logout', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();

    final mock = MockClient((request) async {
      started.complete();
      return response.future;
    });

    final api = NotificationApi(
      api: ApiClient(auth: auth, client: mock),
    );

    final pending = register(api);

    final assertion = expectLater(pending, throwsA(isA<StateError>()));

    await started.future;

    await auth.logout();

    response.complete(http.Response('', 204));

    await assertion;

    expect(auth.isLoggedIn, isFalse);
  });

  for (final nextUser in ['200', '100']) {
    final description = nextUser == '200'
        ? 'old registration cannot complete for a new account'
        : 'old registration cannot complete after same-account re-login';
    test(description, () async {
      final started = Completer<void>();
      final response = Completer<http.Response>();

      final mock = MockClient((request) async {
        started.complete();
        return response.future;
      });

      final api = NotificationApi(
        api: ApiClient(auth: auth, client: mock),
      );

      final pending = register(api);

      final assertion = expectLater(pending, throwsA(isA<StateError>()));

      await started.future;

      await login(nextUser);

      response.complete(http.Response('', 204));

      await assertion;

      expect(auth.userId, nextUser);
      expect(auth.accessToken, 'access-$nextUser');
      expect(auth.isLoggedIn, isTrue);
    });
  }

  test('registration without authentication sends no request', () async {
    await auth.logout();

    final mock = MockClient((request) async {
      fail('Unauthenticated request must not be sent');
    });

    final api = NotificationApi(
      api: ApiClient(auth: auth, client: mock),
    );

    await expectLater(register(api), throwsA(isA<StateError>()));
  });

  test('normal API requests still refresh expired access tokens', () async {
    var refreshCount = 0;

    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshCount++;

        return http.Response('{"accessToken":"refreshed-token"}', 200);
      }

      if (request.headers['authorization'] == 'Bearer access-100') {
        return http.Response('{}', 401);
      }

      expect(request.headers['authorization'], 'Bearer refreshed-token');

      return http.Response('{}', 200);
    });

    final client = ApiClient(auth: auth, client: mock);

    final result = await client.get('/api/groups/my');

    expect(result.statusCode, 200);
    expect(refreshCount, 1);
    expect(auth.accessToken, 'refreshed-token');
    expect(auth.isLoggedIn, isTrue);
  });
}
