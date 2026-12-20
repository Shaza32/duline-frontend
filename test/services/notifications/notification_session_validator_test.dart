import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/services/notifications/notification_payload.dart';
import 'package:planning_app/services/notifications/notification_session.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_session_validator.dart';

class FakeValidatorStore extends Fake implements NotificationSessionStore {
  NotificationPreferences preferences =
      const NotificationPreferences.defaults();

  @override
  Future<NotificationPreferences> readPreferences(String userId) async =>
      preferences;

  NotificationSession? current;
  bool failRead = false;
  Future<void> Function()? beforeRestore;

  @override
  Future<NotificationSession?> restore({
    required String userId,
    required int generation,
  }) async {
    if (failRead) {
      throw StateError('Storage unavailable');
    }

    await beforeRestore?.call();

    final session = current;

    if (session == null || session.userId != userId) {
      return null;
    }

    return session;
  }

  @override
  Future<bool> matches({
    required String userId,
    required String installationId,
  }) async {
    return current?.userId == userId &&
        current?.installationId == installationId;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeValidatorStore store;
  late NotificationSessionValidator validator;

  NotificationPayload payload({
    String userId = '100',
    String installationId = 'installation-100',
  }) {
    return NotificationPayload.tryParse({
      'schemaVersion': '1',
      'notificationId': '1',
      'recipientUserId': userId,
      'installationId': installationId,
      'groupId': '20',
      'taskId': '30',
      'type': 'NEW_TASK',
      'title': 'Duline',
      'body': 'A new task has been created.',
    })!;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'userId': '100',
      'accessToken': 'access-100',
      'refreshToken': 'refresh-100',
    });

    store = FakeValidatorStore();

    store.current = const NotificationSession(
      userId: '100',
      installationId: 'installation-100',
      generation: 0,
    );

    validator = NotificationSessionValidator(store: store);
  });

  test('accepts a matching persisted session', () async {
    expect(await validator.canDisplay(payload()), isTrue);
  });

  test('rejects notification after logout', () async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.clear();

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects missing access token', () async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove('accessToken');

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects missing refresh token', () async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove('refreshToken');

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects notification for another account', () async {
    expect(await validator.canDisplay(payload(userId: '200')), isFalse);
  });

  test('rejects notification from an old installation', () async {
    expect(
      await validator.canDisplay(payload(installationId: 'old-installation')),
      isFalse,
    );
  });

  test('rejects missing notification session', () async {
    store.current = null;

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects notification when storage access fails', () async {
    store.failRead = true;

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects logout during session validation', () async {
    store.beforeRestore = () async {
      final prefs = await SharedPreferences.getInstance();

      await prefs.clear();
    };

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects account switching during validation', () async {
    store.beforeRestore = () async {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setString('userId', '200');
      await prefs.setString('accessToken', 'access-200');
      await prefs.setString('refreshToken', 'refresh-200');
    };

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('accepts matching active foreground session', () async {
    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (_) => true,
    );

    expect(await validator.canDisplay(payload()), isTrue);
  });

  test('rejects inactive foreground session', () async {
    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (_) => false,
    );

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects account mismatch in foreground', () async {
    const activeUserId = '200';

    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (message) => message.recipientUserId == activeUserId,
    );

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects foreground logout during storage access', () async {
    var loggedIn = true;

    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (_) => loggedIn,
    );

    store.beforeRestore = () async {
      loggedIn = false;
    };

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('rejects foreground account switch during validation', () async {
    var activeUserId = '100';

    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (message) => message.recipientUserId == activeUserId,
    );

    store.beforeRestore = () async {
      activeUserId = '200';
    };

    expect(await validator.canDisplay(payload()), isFalse);
  });

  test('fails closed when active session check throws', () async {
    validator = NotificationSessionValidator(
      store: store,
      activeSessionCheck: (_) {
        throw StateError('Session unavailable');
      },
    );

    expect(await validator.canDisplay(payload()), isFalse);
  });
}
