import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/services/api_client.dart';
import '../../lib/services/firebase_auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthState auth;
  Future<void> login({String name = 'Test User'}) => auth.setUser(
    id: '1',
    email: 'test@example.invalid',
    name: name,
    accessToken: 'access',
    refreshToken: 'refresh',
    groups: [],
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});
    await login();
  });
  tearDown(() => auth.dispose());

  test('Same credentials do not reuse session generation', () async {
    final old = auth.sessionGeneration;
    await auth.logout();
    await login();
    expect(auth.isCurrentSession(old), isFalse);
    expect(auth.isCurrentSession(auth.sessionGeneration), isTrue);
  });

  test(
    'Old successful response is rejected after same account login',
    () async {
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final client = MockClient((_) {
        started.complete();
        return reply.future;
      });
      addTearDown(client.close);
      final api = ApiClient(auth: auth, client: client);
      final pending = api.get('/api/groups/my');
      final assertion = expectLater(pending, throwsA(isA<StateError>()));
      await started.future;
      await auth.logout();
      await login();
      reply.complete(http.Response('[]', 200));
      await assertion;
    },
  );

  for (final status in [200, 401]) {
    test(
      'Old refresh $status cannot change same account new session',
      () async {
        final started = Completer<void>();
        final reply = Completer<http.Response>();
        var requests = 0;
        final client = MockClient((request) async {
          if (request.url.path == '/api/auth/refresh') {
            started.complete();
            return reply.future;
          }
          requests++;
          return http.Response('{}', 401);
        });
        addTearDown(client.close);
        final api = ApiClient(auth: auth, client: client);
        final pending = api.get('/api/groups/my');
        await started.future;
        await auth.logout();
        await login();
        reply.complete(http.Response('{"accessToken":"stale"}', status));
        expect((await pending).statusCode, 401);
        expect(auth.isLoggedIn, isTrue);
        expect(auth.accessToken, 'access');
        expect(requests, 1);
      },
    );
  }

  test('Concurrent logout clears persisted session', () async {
    await auth.setAvatarUrl('https://example.invalid/avatar');
    await Future.wait([auth.logout(), auth.logout()]);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.avatarUrl, isNull);
    final prefs = await SharedPreferences.getInstance();
    for (final key in ['userId', 'accessToken', 'refreshToken', 'avatarUrl']) {
      expect(prefs.containsKey(key), isFalse);
    }
  });

  test('Queued updates cannot overwrite new login', () async {
    final update = auth.setName('Stale name');
    final avatar = auth.setAvatarUrl('https://example.invalid/old');
    final next = login(name: 'New name');
    await Future.wait([update, avatar, next]);
    expect(auth.name, 'New name');
    expect(auth.avatarUrl, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('name'), 'New name');
    expect(prefs.containsKey('avatarUrl'), isFalse);
  });

  test('Failed Firebase cleanup blocks custom token request', () async {
    auth.configureFirebaseSignOut(() async {
      throw StateError('test failure');
    });
    await login();
    expect(auth.isLoggedIn, isTrue);
    expect(auth.firebaseCleanupPending, isTrue);
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('{}', 500);
    });
    addTearDown(client.close);
    final service = FirebaseAuthService(
      api: ApiClient(auth: auth, client: client),
    );
    await expectLater(
      service.ensureAuthenticated(),
      throwsA(isA<StateError>()),
    );
    expect(calls, 0);
  });

  test('Successful cleanup on next login clears failure flag', () async {
    auth.configureFirebaseSignOut(() async {
      throw StateError('test failure');
    });
    await login();
    expect(auth.firebaseCleanupPending, isTrue);
    auth.configureFirebaseSignOut(() async {});
    await login();
    expect(auth.firebaseCleanupPending, isFalse);
  });

  test('Auto login restores persisted session after cleanup', () async {
    await auth.setAvatarUrl('https://example.invalid/avatar');
    final old = auth.sessionGeneration;
    await auth.autoLogin();
    expect(auth.isCurrentSession(old), isFalse);
    expect(auth.userId, '1');
    expect(auth.accessToken, 'access');
    expect(auth.avatarUrl, 'https://example.invalid/avatar');
    expect(auth.firebaseCleanupPending, isFalse);
  });
}
