import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/state/auth_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthState auth;
  late List<Map<String, String?>> cleanupCalls;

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});

    auth = AuthState();
    cleanupCalls = [];

    auth.configureFirebaseSignOut(() async {});

    auth.configureNotificationCleanup((userId, accessToken) async {
      cleanupCalls.add({'userId': userId, 'accessToken': accessToken});
    });
  });

  tearDown(() {
    auth.dispose();
  });

  test('first login does not clean a previous account', () async {
    await login('100');

    expect(cleanupCalls, isEmpty);
    expect(auth.userId, '100');
    expect(auth.isLoggedIn, isTrue);
  });

  test('logout passes previous account credentials', () async {
    await login('100');

    await auth.logout();

    expect(cleanupCalls, hasLength(1));
    expect(cleanupCalls.single['userId'], '100');
    expect(cleanupCalls.single['accessToken'], 'access-100');

    expect(auth.isLoggedIn, isFalse);
    expect(auth.accessToken, isNull);
  });

  test('account switching cleans the previous account', () async {
    await login('100');

    await login('200');

    expect(cleanupCalls, hasLength(1));
    expect(cleanupCalls.single['userId'], '100');
    expect(cleanupCalls.single['accessToken'], 'access-100');

    expect(auth.userId, '200');
    expect(auth.accessToken, 'access-200');
    expect(auth.isLoggedIn, isTrue);
  });

  test('old session is invalidated before cleanup', () async {
    await login('100');

    final previousGeneration = auth.sessionGeneration;

    auth.configureNotificationCleanup((userId, accessToken) async {
      expect(auth.isLoggedIn, isFalse);

      expect(auth.isCurrentSession(previousGeneration), isFalse);

      expect(userId, '100');
      expect(accessToken, 'access-100');
    });

    await auth.logout();
  });

  test('cleanup failure does not block logout', () async {
    await login('100');

    auth.configureNotificationCleanup((userId, accessToken) async {
      throw StateError('Simulated cleanup failure');
    });

    await auth.logout();

    expect(auth.isLoggedIn, isFalse);
    expect(auth.userId, isNull);
    expect(auth.accessToken, isNull);

    final prefs = await SharedPreferences.getInstance();

    expect(prefs.getString('accessToken'), isNull);
    expect(prefs.getString('refreshToken'), isNull);
    expect(prefs.getString('userId'), isNull);
  });

  test('cleanup failure does not block account switching', () async {
    await login('100');

    auth.configureNotificationCleanup((userId, accessToken) async {
      throw StateError('Simulated cleanup failure');
    });

    await login('200');

    expect(auth.isLoggedIn, isTrue);
    expect(auth.userId, '200');
    expect(auth.accessToken, 'access-200');
  });

  test('multiple account switches use correct credentials', () async {
    await login('100');
    await login('200');
    await login('300');

    expect(cleanupCalls, hasLength(2));

    expect(cleanupCalls[0]['userId'], '100');
    expect(cleanupCalls[0]['accessToken'], 'access-100');

    expect(cleanupCalls[1]['userId'], '200');
    expect(cleanupCalls[1]['accessToken'], 'access-200');

    expect(auth.userId, '300');
    expect(auth.accessToken, 'access-300');
  });

  test('superseded login still cleans previous account', () async {
    await login('100');

    final first = login('200');
    final second = login('300');

    await Future.wait([first, second]);

    expect(cleanupCalls, hasLength(1));
    expect(cleanupCalls.single['userId'], '100');
    expect(cleanupCalls.single['accessToken'], 'access-100');

    expect(auth.userId, '300');
    expect(auth.isLoggedIn, isTrue);
  });

  test('logout removes persisted credentials before cleanup', () async {
    await login('100');

    var cleanupExecuted = false;

    auth.configureNotificationCleanup((userId, accessToken) async {
      cleanupExecuted = true;

      final prefs = await SharedPreferences.getInstance();

      expect(prefs.getString('accessToken'), isNull);
      expect(prefs.getString('refreshToken'), isNull);
      expect(prefs.getString('userId'), isNull);

      expect(accessToken, 'access-100');
    });

    await auth.logout();

    expect(cleanupExecuted, isTrue);
    expect(auth.isLoggedIn, isFalse);
  });

  test('invalid auto login cleans stale notification session', () async {
    await auth.autoLogin();

    expect(cleanupCalls, hasLength(1));
    expect(cleanupCalls.single['userId'], isNull);
    expect(auth.isLoggedIn, isFalse);
  });
}
