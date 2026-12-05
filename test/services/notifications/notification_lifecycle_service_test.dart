import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:planning_app/localization/app_strings.dart';
import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/state/global_state.dart';

import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/notification_registration_service.dart';
import 'package:planning_app/services/notifications/notification_lifecycle_service.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/services/notifications/notification_session.dart';
import 'package:planning_app/services/notifications/local_notification_service.dart';

class FakeLifecycleStore extends Fake implements NotificationSessionStore {
  NotificationPreferences preferences =
      const NotificationPreferences.defaults();

  Completer<void>? restoreGate;
  final restoreStarted = Completer<void>();

  @override
  Future<NotificationSession?> restore({
    required String userId,
    required int generation,
  }) async {
    if (!restoreStarted.isCompleted) restoreStarted.complete();
    await restoreGate?.future;
    return NotificationSession(
      userId: userId,
      installationId: 'installation-$generation',
      generation: generation,
    );
  }

  @override
  Future<NotificationPreferences> readPreferences(String userId) async =>
      preferences;
}

class FakeLifecycleLocalNotifications extends Fake
    implements LocalNotificationService {
  final canceled = <(String, String)>[];

  @override
  Future<void> cancelDisabledNotifications({
    required String userId,
    required String installationId,
  }) async {
    canceled.add((userId, installationId));
  }
}

class FakeLifecycleAuth extends ChangeNotifier implements AuthState {
  String? _user;
  int _generation = 0;

  @override
  String? get userId => _user;

  @override
  int get sessionGeneration => _generation;

  @override
  bool get isLoggedIn => _user != null;

  @override
  bool isCurrentSession(int generation) =>
      isLoggedIn && generation == _generation;

  void login(String user) {
    _generation++;
    _user = user;
    notifyListeners();
  }

  void signOut() {
    _generation++;
    _user = null;
    notifyListeners();
  }

  void emitUnchangedState() {
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLifecycleTokens extends Fake implements FcmTokenService {
  final controller = StreamController<String>.broadcast();

  bool permitted = true;
  bool grantPermission = true;

  int permissionRequests = 0;

  Completer<bool>? permissionGate;

  @override
  Stream<String> get onTokenRefresh => controller.stream;

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;

    final gate = permissionGate;

    permitted = gate != null ? await gate.future : grantPermission;

    return permitted;
  }
}

class FakeLifecycleRegistration extends Fake
    implements NotificationRegistrationService {
  final List<String> registrations = [];

  bool shouldFail = false;
  int unregisterCalls = 0;

  @override
  Future<void> unregisterDisabledSession() async {
    unregisterCalls++;
  }

  Completer<void>? registrationGate;

  @override
  Future<void> registerCurrentSession({required String language}) async {
    registrations.add(language);

    if (shouldFail) {
      throw StateError('Simulated registration failure');
    }

    final gate = registrationGate;

    if (gate != null) {
      await gate.future;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeLifecycleAuth auth;
  late GlobalState global;
  late FakeLifecycleTokens tokens;
  late FakeLifecycleRegistration registration;
  late NotificationLifecycleService lifecycle;
  late FakeLifecycleStore store;
  late FakeLifecycleLocalNotifications localNotifications;

  Future<void> settle() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    auth = FakeLifecycleAuth();
    global = GlobalState();
    tokens = FakeLifecycleTokens();
    registration = FakeLifecycleRegistration();
    store = FakeLifecycleStore();
    localNotifications = FakeLifecycleLocalNotifications();

    lifecycle = NotificationLifecycleService(
      auth: auth,
      global: global,
      tokens: tokens,
      registration: registration,
      store: store,
      localNotifications: localNotifications,
    );
  });

  tearDown(() async {
    lifecycle.dispose();

    await tokens.controller.close();

    auth.dispose();
    global.dispose();

    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'master off skips the Android permission prompt and unregisters',
    () async {
      store.preferences = NotificationPreferences.fromRow({'master': 0});
      tokens.permitted = false;
      lifecycle.start();
      auth.login('100');
      await settle();

      expect(registration.unregisterCalls, 1);
      expect(tokens.permissionRequests, 0);
      expect(registration.registrations, isEmpty);

      store.preferences = const NotificationPreferences.defaults();
      await lifecycle.masterPreferenceChanged(true);
      await settle();

      expect(tokens.permissionRequests, 1);
      expect(registration.registrations, ['en']);
    },
  );

  test(
    'opt-out cancels the scoped tray notifications while network sync is blocked',
    () async {
      final registrationGate = Completer<void>();
      registration.registrationGate = registrationGate;
      lifecycle.start();
      auth.login('100');
      await settle();
      expect(registration.registrations, ['en']);

      store.preferences = NotificationPreferences.fromRow({'master': 0});
      await lifecycle.masterPreferenceChanged(false);

      expect(localNotifications.canceled, [
        ('100', 'installation-${auth.sessionGeneration}'),
      ]);
      expect(registration.unregisterCalls, 0);
      registrationGate.complete();
      await settle();
      expect(registration.unregisterCalls, 1);
    },
  );

  test(
    'same-account re-login invalidates cancellation awaiting the old installation',
    () async {
      auth.login('100');
      final gate = Completer<void>();
      store.restoreGate = gate;
      final pending = lifecycle.masterPreferenceChanged(false);
      await store.restoreStarted.future;

      auth.login('100');
      gate.complete();
      await pending;

      expect(localNotifications.canceled, isEmpty);
    },
  );

  test('does not register an anonymous session', () async {
    lifecycle.start();
    await settle();

    expect(registration.registrations, isEmpty);
    expect(tokens.permissionRequests, 0);
  });

  test('registers after login', () async {
    lifecycle.start();

    auth.login('100');

    await settle();

    expect(registration.registrations, ['en']);
  });

  test('registers restored authentication', () async {
    auth.login('100');

    lifecycle.start();

    await settle();

    expect(registration.registrations, ['en']);
  });

  test('requests missing permission', () async {
    tokens.permitted = false;

    auth.login('100');
    lifecycle.start();

    await settle();

    expect(tokens.permissionRequests, 1);
    expect(registration.registrations, ['en']);
  });

  test('does not register when permission is denied', () async {
    tokens.permitted = false;
    tokens.grantPermission = false;

    auth.login('100');
    lifecycle.start();

    await settle();

    expect(registration.registrations, isEmpty);
    expect(tokens.permissionRequests, 1);
  });

  test('does not repeatedly request denied permission', () async {
    tokens.permitted = false;
    tokens.grantPermission = false;

    auth.login('100');
    lifecycle.start();

    await settle();

    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);

    await settle();

    expect(tokens.permissionRequests, 1);
    expect(registration.registrations, isEmpty);
  });

  test('synchronizes German and Arabic languages', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    global.setLang(AppLang.de);
    await settle();

    global.setLang(AppLang.ar);
    await settle();

    expect(registration.registrations, ['en', 'de', 'ar']);
  });

  test('resynchronizes on FCM token refresh', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    tokens.controller.add('new-token');

    await settle();

    expect(registration.registrations, ['en', 'en']);
  });

  test('resynchronizes when app resumes', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);

    await settle();

    expect(registration.registrations, ['en', 'en']);
  });

  test('ignores unchanged authentication state', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    auth.emitUnchangedState();

    await settle();

    expect(registration.registrations, ['en']);
  });

  test('does not register after logout', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    auth.signOut();

    tokens.controller.add('late-token');

    global.setLang(AppLang.de);

    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);

    await settle();

    expect(registration.registrations, ['en']);
  });

  test('rejects logout during permission request', () async {
    tokens.permitted = false;
    tokens.permissionGate = Completer<bool>();

    auth.login('100');
    lifecycle.start();

    await settle();

    expect(tokens.permissionRequests, 1);

    auth.signOut();

    tokens.permissionGate!.complete(true);

    await settle();

    expect(registration.registrations, isEmpty);
  });

  test('continues after registration failure', () async {
    registration.shouldFail = true;

    auth.login('100');
    lifecycle.start();

    await settle();

    registration.shouldFail = false;

    lifecycle.didChangeAppLifecycleState(AppLifecycleState.resumed);

    await settle();

    expect(registration.registrations, ['en', 'en']);
  });

  test('coalesces overlapping synchronization requests', () async {
    registration.registrationGate = Completer<void>();

    auth.login('100');
    lifecycle.start();

    await settle();

    global.setLang(AppLang.de);
    global.setLang(AppLang.ar);

    tokens.controller.add('token-2');
    tokens.controller.add('token-3');

    await settle();

    expect(registration.registrations, ['en']);

    registration.registrationGate!.complete();

    await settle();

    expect(registration.registrations, ['en', 'ar']);
  });

  test('does not synchronize after disposal', () async {
    auth.login('100');
    lifecycle.start();

    await settle();

    lifecycle.dispose();

    global.setLang(AppLang.de);
    tokens.controller.add('new-token');

    await settle();

    expect(registration.registrations, ['en']);
  });

  test('skips unsupported desktop platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    auth.login('100');
    lifecycle.start();

    await settle();

    expect(registration.registrations, isEmpty);
  });
}
