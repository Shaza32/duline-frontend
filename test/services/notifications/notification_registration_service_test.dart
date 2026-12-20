import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:planning_app/services/api_client.dart';
import 'package:planning_app/services/notifications/notification_cleanup_api.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/notification_api.dart';
import 'package:planning_app/services/notifications/notification_session.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_registration_service.dart';

class FakeTokens extends Fake implements FcmTokenService {
  bool permission = true;
  bool autoInit = false;
  bool tokenDeleted = false;
  bool failDeletion = false;
  String? token = 'test-fcm-token';

  Completer<bool>? permissionGate;
  void Function()? onPermissionCheck;
  Completer<void>? deletionGate;
  String? replacementToken;
  int deletionAttempts = 0;

  @override
  Future<bool> hasPermission() async {
    onPermissionCheck?.call();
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
    deletionAttempts++;
    await deletionGate?.future;
    if (failDeletion) {
      throw StateError('Simulated offline failure');
    }

    autoInit = false;
    tokenDeleted = true;
    token = replacementToken;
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

class _ManagedApi extends FakeNotificationApi {
  Future<void> Function()? onReserve;
  final revisions = <int>[];
  final sentTokens = <String>[];
  int reservations = 0;

  @override
  Future<void> reserveAuthorization({
    required String installationId,
    required String revocationSecret,
  }) async {
    reservations++;
    await onReserve?.call();
  }

  @override
  Future<void> registerManaged({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
    required int revision,
  }) async {
    revisions.add(revision);
    sentTokens.add(fcmToken);
  }
}

class _LegacyPreferences extends Fake implements SharedPreferencesAsync {
  final _keys = {NotificationRegistrationService.legacySessionKey};
  bool get present => _keys.isNotEmpty;

  void markPresent() {
    _keys.add(NotificationRegistrationService.legacySessionKey);
  }

  @override
  Future<bool> containsKey(String key) async => _keys.contains(key);

  @override
  Future<void> remove(String key) async {
    _keys.remove(key);
  }
}

class _ConflictingRegistration extends FakeNotificationApi {
  final attemptedTokens = <String>[];

  @override
  Future<void> register({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
  }) async {
    attemptedTokens.add(fcmToken);
    if (attemptedTokens.length == 1) {
      throw const NotificationRegistrationConflict();
    }
    await super.register(
      installationId: installationId,
      fcmToken: fcmToken,
      platform: platform,
      language: language,
    );
  }
}

class FakeSessionStore extends Fake implements NotificationSessionStore {
  NotificationPreferences preferences =
      const NotificationPreferences.defaults();

  @override
  Future<NotificationPreferences> readPreferences(String userId) async =>
      preferences;

  @override
  Future<bool> canRegister(NotificationSession session) async =>
      preferences.pushEnabled &&
      current?.userId == session.userId &&
      current?.installationId == session.installationId;

  NotificationSession? current;
  int revision = 0;

  @override
  Future<String> reservationSecret(NotificationSession session) async =>
      '00' * 32;

  @override
  Future<int?> nextRegistrationRevision(
    NotificationSession session, {
    required bool Function() isCurrent,
  }) async => isCurrent() && await canRegister(session) ? ++revision : null;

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

  NotificationSession? revoked;

  @override
  Future<void> revoke() async {
    revoked = current ?? revoked;
    current = null;
  }

  @override
  Future<NotificationSession?> restoreRevoked(String userId) async {
    return revoked?.userId == userId ? revoked : null;
  }
}

class FakeCleanupApi extends Fake implements NotificationCleanupApi {
  bool succeeds = true;
  bool throwOnUnregister = false;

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

    if (throwOnUnregister) throw StateError('Network failure');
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

    store = FakeSessionStore();
    auth = AuthState();
    auth.configureNotificationAuthorization(
      revoke: store.revoke,
      authorize: (userId, generation, _) async {
        store.current = NotificationSession.create(
          userId: userId,
          generation: generation,
        );
      },
    );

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

  NotificationRegistrationService managed(_ManagedApi api) {
    store.current = NotificationSession(
      userId: '100',
      installationId: 'auth-v1:${'a' * 64}',
      generation: auth.sessionGeneration,
    );
    return NotificationRegistrationService(
      auth: auth,
      api: api,
      tokens: tokens,
      store: store,
    );
  }

  test(
    'managed registration uses monotonic revisions across concurrent attempts',
    () async {
      final managedApi = _ManagedApi();
      final registration = managed(managedApi);
      await Future.wait([
        registration.registerCurrentSession(language: 'en'),
        registration.registerCurrentSession(language: 'de'),
      ]);
      expect(managedApi.reservations, 2);
      expect(managedApi.revisions, [1, 2]);
      expect(managedApi.registrations, isEmpty);
    },
  );

  test(
    'FCM rotation during reservation avoids sending the old token',
    () async {
      final managedApi = _ManagedApi()
        ..onReserve = () async {
          tokens.token = 'new-token';
        };
      final registration = managed(managedApi);
      await registration.registerCurrentSession(language: 'en');
      expect(managedApi.revisions, isEmpty);
      await registration.registerCurrentSession(language: 'en');
      expect(managedApi.sentTokens, ['new-token']);
    },
  );

  test(
    'reservation response after logout cannot register the retired authorization',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final managedApi = _ManagedApi()
        ..onReserve = () async {
          started.complete();
          await release.future;
        };
      final registration = managed(managedApi);
      final attempting = registration.registerCurrentSession(language: 'en');
      await started.future;
      await auth.logout();
      release.complete();
      await attempting;
      expect(managedApi.revisions, isEmpty);
      expect(managedApi.registrations, isEmpty);
    },
  );

  test(
    'managed reservation failure does not fall back to legacy registration',
    () async {
      final managedApi = _ManagedApi();
      final registration = managed(managedApi);
      await registration.registerCurrentSession(language: 'en');
      managedApi.onReserve = () async {
        throw StateError('Managed protocol unavailable');
      };
      await expectLater(
        registration.registerCurrentSession(language: 'en'),
        throwsStateError,
      );
      expect(managedApi.revisions, [1]);
      expect(managedApi.registrations, isEmpty);
    },
  );

  test(
    'managed reservation refreshes once outside the registration queue',
    () async {
      var refreshes = 0;
      final managedApi = _ManagedApi();
      managedApi.onReserve = () async {
        if (managedApi.reservations == 1) {
          throw NotificationRegistrationUnauthorized(() async {
            refreshes++;
            return true;
          });
        }
      };
      final registration = managed(managedApi);
      await registration.registerCurrentSession(language: 'en');
      expect(refreshes, 1);
      expect(managedApi.reservations, 2);
      expect(managedApi.revisions, [1]);
    },
  );

  test(
    'rejected refresh can log out a managed session without deadlocking',
    () async {
      final managedApi = _ManagedApi()
        ..onReserve = () async {
          throw NotificationRegistrationUnauthorized(() async {
            await auth.logout();
            return false;
          });
        };
      final registration = managed(managedApi);
      final cleanup = FakeCleanupApi();
      auth.configureNotificationCleanup(
        (userId, accessToken) => registration.cleanupPreviousSession(
          userId: userId,
          accessToken: accessToken,
          cleanupApi: cleanup,
        ),
      );
      await expectLater(
        registration
            .registerCurrentSession(language: 'en')
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<NotificationRegistrationUnauthorized>()),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(managedApi.revisions, isEmpty);
      expect(cleanup.requests, isEmpty);
      expect(tokens.deletionAttempts, 0);
    },
  );

  test(
    'legacy token retirement must settle before a new token can register',
    () async {
      final legacy = _LegacyPreferences();
      final pendingDeletion = Completer<void>();
      tokens.deletionGate = pendingDeletion;
      tokens.replacementToken = 'new-token';
      service = NotificationRegistrationService(
        auth: auth,
        api: api,
        tokens: tokens,
        store: store,
        legacyPreferences: legacy,
        tokenOperationTimeout: Duration.zero,
      );

      await service.registerCurrentSession(language: 'en');
      await service.registerCurrentSession(language: 'en');
      expect(api.registrations, isEmpty);
      expect(tokens.deletionAttempts, 1);
      expect(legacy.present, isTrue);

      pendingDeletion.complete();
      await pumpEventQueue();
      await service.registerCurrentSession(language: 'en');
      await service.registerCurrentSession(language: 'en');

      expect(legacy.present, isFalse);
      expect(api.registrations.map((entry) => entry['fcmToken']), [
        'new-token',
        'new-token',
      ]);
      expect(tokens.deletionAttempts, 1);
    },
  );

  test(
    'a server token conflict rotates and retries with the current installation',
    () async {
      final conflictingApi = _ConflictingRegistration();
      final currentId = store.current!.installationId;
      tokens.replacementToken = 'unclaimed-token';
      service = NotificationRegistrationService(
        auth: auth,
        api: conflictingApi,
        tokens: tokens,
        store: store,
      );

      await service.registerCurrentSession(language: 'en');

      expect(tokens.deletionAttempts, 1);
      expect(conflictingApi.attemptedTokens, [
        'test-fcm-token',
        'unclaimed-token',
      ]);
      expect(conflictingApi.registrations.single['installationId'], currentId);
    },
  );

  ApiClient useHttpApi(
    Future<http.Response> Function(http.Request) handler, {
    SharedPreferencesAsync? legacyPreferences,
  }) {
    final client = MockClient(handler);
    addTearDown(client.close);
    final apiClient = ApiClient(auth: auth, client: client);
    service = NotificationRegistrationService(
      auth: auth,
      api: NotificationApi(api: apiClient),
      tokens: tokens,
      store: store,
      legacyPreferences: legacyPreferences,
    );
    return apiClient;
  }

  test(
    'registration and an ordinary request share a refresh and retry with the new JWT',
    () async {
      final enteredRefresh = Completer<void>();
      final ordinaryRejected = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final registrations = <http.Request>[];
      var refreshCalls = 0;
      final apiClient = useHttpApi((request) async {
        final original =
            request.headers['authorization'] == 'Bearer access-token';
        switch (request.url.path) {
          case '/api/auth/refresh':
            refreshCalls++;
            enteredRefresh.complete();
            return refreshResponse.future;
          case '/api/devices/register':
            registrations.add(request);
            return http.Response('', original ? 401 : 204);
          case '/api/tasks':
            if (original) ordinaryRejected.complete();
            return http.Response('', original ? 401 : 200);
          default:
            fail('Unexpected HTTP path');
        }
      });

      final registration = service.registerCurrentSession(language: 'en');
      await enteredRefresh.future;
      final ordinary = apiClient.get('/api/tasks');
      await ordinaryRejected.future;
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );

      expect((await ordinary).statusCode, 200);
      await registration;
      expect(refreshCalls, 1);
      expect(registrations, hasLength(2));
      expect(registrations.last.headers['authorization'], 'Bearer new-access');
      expect(registrations.last.body, registrations.first.body);
      expect(
        (await SharedPreferences.getInstance()).getString('accessToken'),
        'new-access',
      );
      expect(tokens.deletionAttempts, 0);
    },
  );

  test(
    'a superseded registration cannot replay its older language after refresh',
    () async {
      final refreshStarted = Completer<void>();
      final newerRejected = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final languages = <String>[];
      var refreshCalls = 0;
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshCalls++;
          refreshStarted.complete();
          return refreshResponse.future;
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        languages.add(body['language'] as String);
        if (request.headers['authorization'] == 'Bearer new-access') {
          return http.Response('', 204);
        }
        if (languages.length == 2) newerRejected.complete();
        return http.Response('', 401);
      });

      final older = service.registerCurrentSession(language: 'en');
      await refreshStarted.future;
      final newer = service.registerCurrentSession(language: 'ar');
      await newerRejected.future;
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );

      await Future.wait([older, newer]);
      expect(refreshCalls, 1);
      expect(languages, ['en', 'ar', 'ar']);
    },
  );

  test('a changed FCM token is not replayed after JWT renewal', () async {
    final refreshStarted = Completer<void>();
    final refreshResponse = Completer<http.Response>();
    var registerCalls = 0;
    useHttpApi((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshStarted.complete();
        return refreshResponse.future;
      }
      registerCalls++;
      return http.Response('', 401);
    });

    final registration = service.registerCurrentSession(language: 'en');
    await refreshStarted.future;
    tokens.token = 'new-fcm';
    refreshResponse.complete(
      http.Response('{"accessToken":"new-access"}', 200),
    );
    await registration;

    expect(registerCalls, 1);
    expect(auth.accessToken, 'new-access');
  });

  test(
    'logout during retry permission check prevents further FCM work',
    () async {
      final legacy = _LegacyPreferences();
      await legacy.remove(NotificationRegistrationService.legacySessionKey);
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final retryPermissionStarted = Completer<void>();
      var registrationCalls = 0;
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return refreshResponse.future;
        }
        registrationCalls++;
        return http.Response('', 401);
      }, legacyPreferences: legacy);

      final registration = service.registerCurrentSession(language: 'en');
      await refreshStarted.future;
      final permissionGate = Completer<bool>();
      tokens.permissionGate = permissionGate;
      tokens.onPermissionCheck = retryPermissionStarted.complete;
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );
      await retryPermissionStarted.future;

      legacy.markPresent();
      await auth.logout();
      permissionGate.complete(true);
      await registration;

      expect(legacy.present, isTrue);
      expect(tokens.deletionAttempts, 0);
      expect(registrationCalls, 1);
    },
  );

  test(
    'a concurrent token conflict supersedes the older unauthorized registration',
    () async {
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final requests = <Map<String, dynamic>>[];
      tokens.replacementToken = 'replacement-fcm';
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return refreshResponse.future;
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        if (body['language'] == 'en') return http.Response('', 401);
        if (body['fcmToken'] == 'test-fcm-token') return http.Response('', 409);
        return http.Response('', 204);
      });

      final older = service.registerCurrentSession(language: 'en');
      await refreshStarted.future;
      await service.registerCurrentSession(language: 'ar');
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );
      await older;

      expect(requests.map((request) => request['language']), [
        'en',
        'ar',
        'ar',
      ]);
      expect(requests.last['fcmToken'], 'replacement-fcm');
      expect(tokens.deletionAttempts, 1);
    },
  );

  test('a second registration 401 is terminal for that attempt', () async {
    var refreshCalls = 0;
    var registerCalls = 0;
    useHttpApi((request) async {
      if (request.url.path == '/api/auth/refresh') {
        refreshCalls++;
        return http.Response('{"accessToken":"new-access"}', 200);
      }
      registerCalls++;
      return http.Response('', 401);
    });

    await expectLater(
      service.registerCurrentSession(language: 'en'),
      throwsA(isA<NotificationRegistrationUnauthorized>()),
    );
    expect(refreshCalls, 1);
    expect(registerCalls, 2);
    expect(auth.isLoggedIn, isTrue);
    expect(tokens.deletionAttempts, 0);
  });

  for (final status in [401, 403]) {
    test(
      'refresh rejection $status permits queued logout cleanup to finish',
      () async {
        var registerCalls = 0;
        var refreshCalls = 0;
        final cleanupApi = FakeCleanupApi();
        final cleanupCompleted = Completer<void>();
        useHttpApi((request) async {
          if (request.url.path == '/api/auth/refresh') {
            refreshCalls++;
            return http.Response('', status);
          }
          registerCalls++;
          return http.Response('', 401);
        });
        auth.configureNotificationCleanup((userId, accessToken) async {
          await service.cleanupPreviousSession(
            userId: userId,
            accessToken: accessToken,
            cleanupApi: cleanupApi,
          );
          cleanupCompleted.complete();
        });

        await expectLater(
          service
              .registerCurrentSession(language: 'en')
              .timeout(const Duration(seconds: 2)),
          throwsA(isA<NotificationRegistrationUnauthorized>()),
        );
        expect(cleanupCompleted.isCompleted, isTrue);
        expect(cleanupApi.requests, hasLength(1));
        expect(registerCalls, 1);
        expect(refreshCalls, 1);
        expect(auth.isLoggedIn, isFalse);
        expect(store.current, isNull);
      },
    );
  }

  test(
    'a transient refresh network failure leaves the session available for later recovery',
    () async {
      var refreshCalls = 0;
      var registerCalls = 0;
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshCalls++;
          if (refreshCalls == 1) throw http.ClientException('Offline');
          return http.Response('{"accessToken":"new-access"}', 200);
        }
        registerCalls++;
        return http.Response(
          '',
          request.headers['authorization'] == 'Bearer new-access' ? 204 : 401,
        );
      });

      await expectLater(
        service.registerCurrentSession(language: 'en'),
        throwsA(isA<NotificationRegistrationUnauthorized>()),
      );
      expect(auth.isLoggedIn, isTrue);
      expect(store.current, isNotNull);
      expect(registerCalls, 1);

      await service.registerCurrentSession(language: 'en');
      expect(refreshCalls, 2);
      expect(registerCalls, 3);
      expect(tokens.deletionAttempts, 0);
    },
  );

  test(
    'a device transport failure causes neither JWT refresh nor a retry',
    () async {
      final paths = <String>[];
      useHttpApi((request) async {
        paths.add(request.url.path);
        throw http.ClientException('Offline');
      });

      await expectLater(
        service.registerCurrentSession(language: 'en'),
        throwsA(isA<http.ClientException>()),
      );
      expect(paths, ['/api/devices/register']);
      expect(auth.isLoggedIn, isTrue);
    },
  );

  for (final transition in ['logout', 'switch account', 'same-account login']) {
    test('rejects a stale refresh after $transition', () async {
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final registrations = <http.Request>[];
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return refreshResponse.future;
        }
        registrations.add(request);
        return http.Response('', 401);
      });

      final originalId = store.current!.installationId;
      final pending = service.registerCurrentSession(language: 'en');
      final failed = expectLater(
        pending,
        throwsA(isA<NotificationRegistrationUnauthorized>()),
      );
      await refreshStarted.future;

      if (transition == 'logout') {
        await auth.logout().timeout(const Duration(seconds: 2));
      } else {
        await auth
            .setUser(
              id: transition == 'switch account' ? '200' : '100',
              email: 'next@example.invalid',
              name: 'Next session',
              accessToken: 'next-access',
              // The same account can have an identical refresh token on re-login.
              refreshToken: 'refresh-token',
              groups: [],
            )
            .timeout(const Duration(seconds: 2));
      }

      refreshResponse.complete(
        transition == 'switch account'
            ? http.Response('', 401)
            : http.Response('{"accessToken":"stale-access"}', 200),
      );
      await failed;
      expect(registrations, hasLength(1));
      if (transition == 'logout') {
        expect(auth.accessToken, isNull);
        expect(store.current, isNull);
      } else {
        expect(auth.accessToken, 'next-access');
        expect(store.current!.installationId, isNot(originalId));
        expect(auth.isLoggedIn, isTrue);
      }
    });
  }

  test(
    'a 401 after FCM conflict recovery retries the replacement token only',
    () async {
      final submitted = <String>[];
      var refreshCalls = 0;
      tokens.replacementToken = 'replacement-fcm';
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshCalls++;
          return http.Response('{"accessToken":"new-access"}', 200);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        submitted.add(body['fcmToken'] as String);
        if (submitted.length == 1) return http.Response('', 409);
        return http.Response(
          '',
          request.headers['authorization'] == 'Bearer new-access' ? 204 : 401,
        );
      });

      await service.updateToken(token: tokens.token!, language: 'en');
      expect(submitted, [
        'test-fcm-token',
        'replacement-fcm',
        'replacement-fcm',
      ]);
      expect(refreshCalls, 1);
      expect(tokens.deletionAttempts, 1);
    },
  );

  test(
    'a 409 after JWT renewal does not restart JWT or FCM recovery',
    () async {
      var registerCalls = 0;
      var refreshCalls = 0;
      tokens.replacementToken = 'replacement-fcm';
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshCalls++;
          return http.Response('{"accessToken":"new-access"}', 200);
        }
        registerCalls++;
        return http.Response('', registerCalls == 1 ? 401 : 409);
      });

      await expectLater(
        service.registerCurrentSession(language: 'en'),
        throwsA(isA<NotificationRegistrationConflict>()),
      );
      expect(registerCalls, 3);
      expect(refreshCalls, 1);
      expect(tokens.deletionAttempts, 1);
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test(
    'offline unregister keeps local settings off and re-enable uses JWT recovery',
    () async {
      final paths = <String>[];
      final requests = <http.Request>[];
      useHttpApi((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/devices/unregister') {
          throw http.ClientException('Offline');
        }
        if (request.url.path == '/api/auth/refresh') {
          return http.Response('{"accessToken":"new-access"}', 200);
        }
        requests.add(request);
        final renewed = request.headers['authorization'] == 'Bearer new-access';
        return http.Response('', renewed ? 204 : 401);
      });

      store.preferences = NotificationPreferences.fromRow({'master': 0});
      await service.registerCurrentSession(language: 'en');
      await service.updateToken(token: tokens.token!, language: 'en');
      expect(paths, isEmpty);
      await expectLater(
        service.unregisterDisabledSession(),
        throwsA(isA<http.ClientException>()),
      );
      expect(store.preferences.pushEnabled, isFalse);
      expect(paths, ['/api/devices/unregister']);

      store.preferences = const NotificationPreferences.defaults();
      await service.registerCurrentSession(language: 'en');
      expect(paths, [
        '/api/devices/unregister',
        '/api/devices/register',
        '/api/auth/refresh',
        '/api/devices/register',
      ]);
      expect(requests.last.body, requests.first.body);
      expect(tokens.deletionAttempts, 0);
    },
  );

  test(
    'disabling during JWT renewal blocks the retry while unregister can proceed',
    () async {
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final paths = <String>[];
      useHttpApi((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return refreshResponse.future;
        }
        return http.Response(
          '',
          request.url.path == '/api/devices/unregister' ? 204 : 401,
        );
      });

      final registering = service.registerCurrentSession(language: 'en');
      await refreshStarted.future;
      store.preferences = NotificationPreferences.fromRow({'master': 0});
      await service.unregisterDisabledSession().timeout(
        const Duration(seconds: 2),
      );
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );
      await registering;

      expect(paths, [
        '/api/devices/register',
        '/api/auth/refresh',
        '/api/devices/unregister',
      ]);
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test(
    'an opt-out before the registration 401 is handled prevents JWT renewal',
    () async {
      final requestStarted = Completer<void>();
      final response = Completer<http.Response>();
      final paths = <String>[];
      useHttpApi((request) async {
        paths.add(request.url.path);
        requestStarted.complete();
        return response.future;
      });

      final registering = service.registerCurrentSession(language: 'en');
      await requestStarted.future;
      store.preferences = NotificationPreferences.fromRow({'master': 0});
      response.complete(http.Response('', 401));
      await registering;
      expect(paths, ['/api/devices/register']);
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test(
    're-enabling waits for an in-flight unregister before registering the device',
    () async {
      final unregisterStarted = Completer<void>();
      final response = Completer<http.Response>();
      final paths = <String>[];
      final installations = <String>[];
      final oldInstallation = store.current!.installationId;
      useHttpApi((request) async {
        paths.add(request.url.path);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        installations.add(body['installationId'] as String);
        if (request.url.path == '/api/devices/unregister') {
          unregisterStarted.complete();
          return response.future;
        }
        return http.Response('', 204);
      });

      store.preferences = NotificationPreferences.fromRow({'master': 0});
      final unregistering = service.unregisterDisabledSession();
      await unregisterStarted.future;
      final replacement = NotificationSession.create(
        userId: '100',
        generation: auth.sessionGeneration,
      );
      store.current = replacement;
      store.preferences = const NotificationPreferences.defaults();
      final registering = service.registerCurrentSession(language: 'en');
      await pumpEventQueue();
      expect(paths, ['/api/devices/unregister']);

      response.complete(http.Response('', 204));
      await Future.wait([unregistering, registering]);
      expect(paths, ['/api/devices/unregister', '/api/devices/register']);
      expect(installations, [oldInstallation, replacement.installationId]);
    },
  );

  test(
    'an old installation cannot retry JWT registration after re-enable',
    () async {
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final registrations = <String>[];
      useHttpApi((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return refreshResponse.future;
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        registrations.add(body['installationId'] as String);
        return http.Response('', registrations.length == 1 ? 401 : 204);
      });

      final oldId = store.current!.installationId;
      final original = service.registerCurrentSession(language: 'en');
      await refreshStarted.future;
      final replacement = NotificationSession.create(
        userId: '100',
        generation: auth.sessionGeneration,
      );
      store.current = replacement;
      refreshResponse.complete(
        http.Response('{"accessToken":"new-access"}', 200),
      );
      await original;
      await service.registerCurrentSession(language: 'en');

      expect(registrations, [oldId, replacement.installationId]);
    },
  );

  test(
    'opting out while checking permission prevents FCM provisioning',
    () async {
      final permissionStarted = Completer<void>();
      final permission = Completer<bool>();
      tokens.onPermissionCheck = permissionStarted.complete;
      tokens.permissionGate = permission;
      final registering = service.registerCurrentSession(language: 'en');
      await permissionStarted.future;
      store.preferences = NotificationPreferences.fromRow({'master': 0});
      permission.complete(true);
      await registering;

      expect(tokens.autoInit, isFalse);
      expect(api.registrations, isEmpty);
    },
  );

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
    expect(store.current, isNotNull);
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
    await store.revoke();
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

  test('token retirement still runs when remote unregister throws', () async {
    await store.revoke();
    final cleanupApi = FakeCleanupApi()..throwOnUnregister = true;

    await expectLater(
      service.cleanupPreviousSession(
        userId: '100',
        accessToken: 'access-token',
        cleanupApi: cleanupApi,
      ),
      throwsStateError,
    );

    expect(tokens.tokenDeleted, isTrue);
    expect(store.current, isNull);
  });

  test('logout clears the local notification session', () async {
    await service.registerCurrentSession(language: 'en');

    final cleanupApi = FakeCleanupApi();

    await store.revoke();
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

    await store.revoke();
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

    await store.revoke();
    await service.cleanupPreviousSession(
      userId: '100',
      accessToken: 'access-token',
      cleanupApi: cleanupApi,
    );

    expect(store.current, isNull);
    expect(tokens.autoInit, isFalse);
    expect(tokens.tokenDeleted, isFalse);
  });

  test('logout works without a previous authorization', () async {
    store.current = null;
    final cleanupApi = FakeCleanupApi();

    await store.revoke();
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

    await store.revoke();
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

  test(
    'account switch revokes authorization while registration is blocked',
    () async {
      final blockingApi = BlockingNotificationApi();
      final cleanupApi = FakeCleanupApi();
      service = NotificationRegistrationService(
        auth: auth,
        api: blockingApi,
        tokens: tokens,
        store: store,
      );

      final cleanupStarted = Completer<void>();
      auth.configureNotificationCleanup((userId, accessToken) {
        cleanupStarted.complete();
        return service.cleanupPreviousSession(
          userId: userId,
          accessToken: accessToken,
          cleanupApi: cleanupApi,
        );
      });

      final registration = service.registerCurrentSession(language: 'en');
      await blockingApi.started.future;
      final oldId = store.current!.installationId;
      final switching = auth.setUser(
        id: '200',
        email: 'next@example.invalid',
        name: 'Next User',
        accessToken: 'next-access',
        refreshToken: 'next-refresh',
        groups: [],
      );
      await cleanupStarted.future;
      expect(store.current, isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(cleanupApi.requests, isEmpty);

      blockingApi.release.complete();
      await Future.wait([registration, switching]);
      expect(cleanupApi.requests.single['installationId'], oldId);
      expect(store.current!.userId, '200');
      expect(store.current!.installationId, isNot(oldId));
    },
  );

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
