import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthState auth;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    auth = AuthState();

    await auth.setUser(
      id: '1',
      email: 'test@example.invalid',
      name: 'Test User',
      accessToken: 'old-access-token',
      refreshToken: 'valid-refresh-token',
      groups: [],
    );
  });

  tearDown(() {
    auth.dispose();
  });

  test('Sends authorization header with access token', () async {
    final mock = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer old-access-token');

      return http.Response('{"success":true}', 200);
    });

    final api = ApiClient(auth: auth, client: mock);

    final response = await api.get('/api/groups/my');

    expect(response.statusCode, 200);
  });

  test('Refreshes expired token and retries request', () async {
    int requestCount = 0;
    int refreshCount = 0;

    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshCount++;

        expect(jsonDecode(request.body)['refreshToken'], 'valid-refresh-token');

        return http.Response('{"accessToken":"new-access-token"}', 200);
      }

      requestCount++;

      if (request.headers['authorization'] == 'Bearer old-access-token') {
        return http.Response('{}', 401);
      }

      expect(request.headers['authorization'], 'Bearer new-access-token');

      return http.Response('{}', 200);
    });

    final api = ApiClient(auth: auth, client: mock);

    final response = await api.get('/api/groups/my');

    expect(response.statusCode, 200);
    expect(auth.accessToken, 'new-access-token');
    expect(requestCount, 2);
    expect(refreshCount, 1);
  });

  test('Logs out when refresh token is rejected', () async {
    final mock = MockClient((request) async {
      return http.Response('{}', 401);
    });

    final api = ApiClient(auth: auth, client: mock);

    final response = await api.get('/api/groups/my');

    expect(response.statusCode, 401);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.accessToken, isNull);
    expect(auth.refreshToken, isNull);
  });

  test('Preserves session during server failure', () async {
    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        return http.Response('{}', 503);
      }

      return http.Response('{}', 401);
    });

    final api = ApiClient(auth: auth, client: mock);

    final response = await api.get('/api/groups/my');

    expect(response.statusCode, 401);
    expect(auth.isLoggedIn, isTrue);
    expect(auth.accessToken, 'old-access-token');
  });

  test('Does not retry indefinitely', () async {
    int requestCount = 0;
    int refreshCount = 0;

    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshCount++;

        return http.Response('{"accessToken":"new-access-token"}', 200);
      }

      requestCount++;

      return http.Response('{}', 401);
    });

    final api = ApiClient(auth: auth, client: mock);

    final response = await api.get('/api/groups/my');

    expect(response.statusCode, 401);
    expect(requestCount, 2);
    expect(refreshCount, 1);
  });
  test(
    'A freshly refreshed token rejected by the startup probe ends the session',
    () async {
      final paths = <String>[];
      final mock = MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/auth/refresh') {
          return http.Response('{"accessToken":"new-access-token"}', 200);
        }
        return http.Response('{}', 401);
      });
      final api = ApiClient(auth: auth, client: mock);

      await api.validateRestoredSession();

      expect(paths, ['/api/auth/me', '/api/auth/refresh', '/api/auth/me']);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.refreshToken, isNull);
    },
  );

  test(
    'A refreshed token rejected by the JWT filter ends the active session',
    () async {
      final paths = <String>[];
      final mock = MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/auth/refresh') {
          return http.Response('{"accessToken":"new-access-token"}', 200);
        }
        return http.Response('{"code":"invalid_token"}', 401);
      });
      final api = ApiClient(auth: auth, client: mock);

      final response = await api.get('/api/groups/my');

      expect(response.statusCode, 401);
      expect(paths, ['/api/groups/my', '/api/auth/refresh', '/api/groups/my']);
      expect(auth.isLoggedIn, isFalse);
    },
  );

  test('Concurrent requests share a single token refresh', () async {
    int refreshCount = 0;
    int requestCount = 0;

    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshCount++;

        await Future<void>.delayed(const Duration(milliseconds: 100));

        return http.Response('{"accessToken":"new-access-token"}', 200);
      }

      requestCount++;

      if (request.headers['authorization'] == 'Bearer old-access-token') {
        return http.Response('{}', 401);
      }

      expect(request.headers['authorization'], 'Bearer new-access-token');

      return http.Response('{}', 200);
    });

    final api = ApiClient(auth: auth, client: mock);

    final responses = await Future.wait([
      api.get('/api/groups/my'),
      api.get('/api/groups/my'),
      api.get('/api/groups/my'),
    ]);

    expect(responses.map((response) => response.statusCode), everyElement(200));

    expect(refreshCount, 1);
    expect(requestCount, 6);
    expect(auth.accessToken, 'new-access-token');
  });
  test('Old refresh cannot overwrite a new user session', () async {
    final refreshStarted = Completer<void>();
    final refreshResponse = Completer<http.Response>();

    int requestCount = 0;

    final mock = MockClient((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshStarted.complete();
        return refreshResponse.future;
      }

      requestCount++;
      return http.Response('{}', 401);
    });

    final api = ApiClient(auth: auth, client: mock);

    // Start a request using the first account.
    final pendingRequest = api.get('/api/groups/my');

    // Wait until token refresh begins.
    await refreshStarted.future;

    // Switch to a different account.
    await auth.logout();

    await auth.setUser(
      id: '2',
      email: 'second@example.invalid',
      name: 'Second User',
      accessToken: 'second-access-token',
      refreshToken: 'second-refresh-token',
      groups: [],
    );

    // Complete the old account's refresh request.
    refreshResponse.complete(
      http.Response('{"accessToken":"refreshed-old-token"}', 200),
    );

    final response = await pendingRequest;

    expect(response.statusCode, 401);
    expect(auth.userId, '2');
    expect(auth.accessToken, 'second-access-token');
    expect(auth.refreshToken, 'second-refresh-token');
    expect(auth.isLoggedIn, isTrue);
    expect(requestCount, 1);
  });
}
