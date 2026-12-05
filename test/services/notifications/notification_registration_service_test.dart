import 'dart:async';
import 'package:planning_app/services/notifications/notification_cleanup_api.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/notification_api.dart';
import 'package:planning_app/services/notifications/notification_session.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/services/notifications/notification_registration_service.dart';

class FakeTokens extends Fake implements FcmTokenService {
  bool permission = true;
  bool autoInit = false;
  bool tokenDeleted = false;
  bool failDeletion = false;
  String? token = 'test-fcm-token';

  Completer<bool>? permissionGate;

  @override
  Future<bool> hasPermission() async {
    return permissionGate == null ? permission : await permissionGate!.future;
  }

  @override
  Future<void> enableAutoInit() async {
    autoInit = true;
  }

  @override
  Future<void> disableAutoInit() async {
    autoInit = false;
  }

  @override
  Future<String?> getToken() async => token;

  @override
  Future<void> deleteToken() async {
    if (failDeletion) {
      throw StateError('Simulated offline failure');
    }

    autoInit = false;
    tokenDeleted = true;
    token = null;
  }
}

class FakeNotificationApi extends Fake implements NotificationApi {
  final List<Map<String, String>> registrations = [];

  @override
  Future<void> register({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
  }) async {
    registrations.add({
      'installationId': installationId,
      'fcmToken': fcmToken,
      'platform': platform,
      'language': language,
    });
  }
}

class FakeSessionStore extends Fake implements NotificationSessionStore {
  NotificationSession? current;

  @override
  Future<NotificationSession?> restore({
    required String userId,
    required int generation,
  }) async {
    final session = current;

    if (session == null || session.userId != userId) {
      return null;
    }

    return NotificationSession(
      userId: userId,
      installationId: session.installationId,
      generation: generation,
    );
  }

  @override
  Future<NotificationSession> restoreOrCreate({
    required String userId,
    required int generation,
  }) async {
    final existing = await restore(userId: userId, generation: generation);

    current =
        existing ??
        NotificationSession.create(userId: userId, generation: generation);

    return current!;
  }

  @override
  Future<void> clear() async {
    current = null;
  }
}

class FakeCleanupApi extends Fake implements NotificationCleanupApi {
  bool succeeds = true;

  final List<Map<String, String>> requests = [];

  @override
  Future<bool> unregister({
    required String installationId,
    required String accessToken,
  }) async {
    requests.add({
      'installationId': installationId,
      'accessToken': accessToken,
    });

    return succeeds;
  }
}

class BlockingNotificationApi extends FakeNotificationApi {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> register({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
  }) async {
    started.complete();

    await release.future;

    await super.register(
      installationId: installationId,
      fcmToken: fcmToken,
      platform: platform,
      language: language,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthState auth;
  late FakeTokens tokens;
  late FakeNotificationApi api;
  late FakeSessionStore store;
  late NotificationRegistrationService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    auth = AuthState();

    auth.configureFirebaseSignOut(() async {});

    await auth.setUser(
      id: '100',
      email: 'test@example.invalid',
      name: 'Test User',
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      groups: [],
    );

    tokens = FakeTokens();
    api = FakeNotificationApi();
    store = FakeSessionStore();

    service = NotificationRegistrationService(
      auth: auth,
      api: api,
      tokens: tokens,
      store: store,
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    auth.dispose();
  });

  test('registers the authenticated Android device', () async {
    await service.registerCurrentSession(language: 'de');

    expect(api.registrations, hasLength(1));
    expect(tokens.autoInit, isTrue);

    final registration = api.registrations.single;

    expect(registration['platform'], 'ANDROID');
    expect(registration['language'], 'de');
    expect(registration['fcmToken'], tokens.token);

    expect(registration['installationId'], store.current!.installationId);
  });

  test('does not register without permission', () async {
    tokens.permission = false;

    await service.registerCurrentSession(language: 'en');

    expect(api.registrations, isEmpty);
    expect(tokens.autoInit, isFalse);
    expect(store.current, isNull);
  });

  test('does not register without authentication', () async {
    await auth.logout();

    await service.registerCurrentSession(language: 'en');

    expect(api.registrations, isEmpty);
  });

  test('does not register when token is unavailable', () async {
    tokens.token = null;

    await service.registerCurrentSession(language: 'en');

    expect(api.registrations, isEmpty);
  });

  test('skips unsupported desktop platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    await service.registerCurrentSession(language: 'en');

    expect(api.registrations, isEmpty);
    expect(tokens.autoInit, isFalse);
  });

  test('updates token for the existing installation', () async {
    await service.registerCurrentSession(language: 'en');

    final installationId = store.current!.installationId;

    tokens.token = 'new-fcm-token';

    await service.updateToken(token: 'new-fcm-token', language: 'ar');

    expect(api.registrations, hasLength(2));

    expect(api.registrations.last['installationId'], installationId);

    expect(api.registrations.last['fcmToken'], 'new-fcm-token');

    expect(api.registrations.last['language'], 'ar');
  });

  test('rejects an outdated token refresh', () async {
    await service.registerCurrentSession(language: 'en');

    tokens.token = 'current-token';

    await service.updateToken(token: 'outdated-token', language: 'en');

    expect(api.registrations, hasLength(1));
  });

  test('does not update token without stored session', () async {
    await service.updateToken(token: tokens.token!, language: 'en');

    expect(api.registrations, isEmpty);
  });

  test('rejects registration after session invalidation', () async {
    final permissionGate = Completer<bool>();

    tokens.permissionGate = permissionGate;

    final registration = service.registerCurrentSession(language: 'en');

    await Future<void>.delayed(Duration.zero);

    await auth.logout();

    permissionGate.complete(true);

    await registration;

    expect(api.registrations, isEmpty);
    expect(tokens.autoInit, isFalse);
    expect(store.current, isNull);
  });

  test('preserves installation across repeated registration', () async {
    await service.registerCurrentSession(language: 'en');

    final installationId = store.current!.installationId;

    await service.registerCurrentSession(language: 'de');

    expect(api.registrations, hasLength(2));

    expect(api.registrations.last['installationId'], installationId);
  });

  test('logout clears the local notification session', () async {
    await service.registerCurrentSession(language: 'en');

    final cleanupApi = FakeCleanupApi();

    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: 'access-token',
      cleanupApi: cleanupApi,
    );

    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isTrue);
  });

  test('logout unregisters the correct installation', () async {
    await service.registerCurrentSession(language: 'de');

    final installationId = store.current!.installationId;
    final cleanupApi = FakeCleanupApi();

    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: 'previous-access-token',
      cleanupApi: cleanupApi,
    );

    expect(cleanupApi.requests, hasLength(1));

    expect(cleanupApi.requests.single['installationId'], installationId);

    expect(cleanupApi.requests.single['accessToken'], 'previous-access-token');
  });

  test('offline logout still clears the local session', () async {
    await service.registerCurrentSession(language: 'en');

    final cleanupApi = FakeCleanupApi()..succeeds = false;

    tokens.failDeletion = true;

    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: 'access-token',
      cleanupApi: cleanupApi,
    );

    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isFalse);
  });

  test('logout works without a previous registration', () async {
    final cleanupApi = FakeCleanupApi();

    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: 'access-token',
      cleanupApi: cleanupApi,
    );

    expect(store.current, isNull);
    expect(cleanupApi.requests, isEmpty);
    expect(tokens.tokenDeleted, isTrue);
  });

  test('logout does not unregister without credentials', () async {
    await service.registerCurrentSession(language: 'en');

    final cleanupApi = FakeCleanupApi();

    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: null,
      cleanupApi: cleanupApi,
    );

    expect(store.current, isNull);
    expect(cleanupApi.requests, isEmpty);
    expect(tokens.tokenDeleted, isTrue);
  });

  test('logout waits safely for an in-flight registration', () async {
    final blockingApi = BlockingNotificationApi();
    final cleanupApi = FakeCleanupApi();

    service = NotificationRegistrationService(
      auth: auth,
      api: blockingApi,
      tokens: tokens,
      store: store,
    );

    auth.configureNotificationCleanup((userId, accessToken) {
      return service.cleanupPreviousSession(
        userId: userId,
        accessToken: accessToken,
        cleanupApi: cleanupApi,
      );
    });

    final registration = service.registerCurrentSession(language: 'en');

    await blockingApi.started.future.timeout(const Duration(seconds: 2));

    final installationId = store.current!.installationId;

    final logout = auth.logout();

    expect(auth.isLoggedIn, isFalse);

    blockingApi.release.complete();

    await Future.wait([
      registration,
      logout,
    ]).timeout(const Duration(seconds: 2));

    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isTrue);

    expect(cleanupApi.requests, hasLength(1));

    expect(cleanupApi.requests.single['installationId'], installationId);
  });

  test('failed registration does not block queued logout', () async {
    final blockingApi = BlockingNotificationApi();
    final cleanupApi = FakeCleanupApi();

    service = NotificationRegistrationService(
      auth: auth,
      api: blockingApi,
      tokens: tokens,
      store: store,
    );

    auth.configureNotificationCleanup((userId, accessToken) {
      return service.cleanupPreviousSession(
        userId: userId,
        accessToken: accessToken,
        cleanupApi: cleanupApi,
      );
    });

    final registration = service.registerCurrentSession(language: 'en');

    final assertion = expectLater(registration, throwsA(isA<StateError>()));

    await blockingApi.started.future.timeout(const Duration(seconds: 2));

    final logout = auth.logout();

    blockingApi.release.completeError(
      StateError('Simulated registration failure'),
    );

    await Future.wait([assertion, logout]).timeout(const Duration(seconds: 2));

    expect(auth.isLoggedIn, isFalse);
    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isTrue);
    expect(cleanupApi.requests, hasLength(1));
  });

  test('queued registration cannot reactivate a logged-out session', () async {
    final blockingApi = BlockingNotificationApi();
    final cleanupApi = FakeCleanupApi();

    service = NotificationRegistrationService(
      auth: auth,
      api: blockingApi,
      tokens: tokens,
      store: store,
    );

    auth.configureNotificationCleanup((userId, accessToken) {
      return service.cleanupPreviousSession(
        userId: userId,
        accessToken: accessToken,
        cleanupApi: cleanupApi,
      );
    });

    final first = service.registerCurrentSession(language: 'en');

    await blockingApi.started.future.timeout(const Duration(seconds: 2));

    final second = service.registerCurrentSession(language: 'de');

    final logout = auth.logout();

    blockingApi.release.complete();

    await Future.wait([
      first,
      second,
      logout,
    ]).timeout(const Duration(seconds: 2));

    expect(blockingApi.registrations, hasLength(1));
    expect(auth.isLoggedIn, isFalse);
    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isTrue);
  });
}
