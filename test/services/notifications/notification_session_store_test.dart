import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:planning_app/services/notifications/notification_session_store.dart';

class FakePreferences extends Fake implements SharedPreferencesAsync {
  final Map<String, String> values = {};

  @override
  Future<String?> getString(String key) async {
    return values[key];
  }

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

void main() {
  late FakePreferences preferences;
  late NotificationSessionStore store;

  setUp(() {
    preferences = FakePreferences();

    store = NotificationSessionStore(preferences: preferences);
  });

  group('NotificationSessionStore', () {
    test('returns null when no session exists', () async {
      final result = await store.restore(userId: '100', generation: 1);

      expect(result, isNull);
    });

    test('creates and persists a new session', () async {
      final session = await store.restoreOrCreate(userId: '100', generation: 1);

      expect(session.userId, '100');
      expect(session.installationId, isNotEmpty);

      expect(
        preferences.values[NotificationSessionStore.storageKey],
        isNotNull,
      );
    });

    test('restores installation after app restart', () async {
      final first = await store.restoreOrCreate(userId: '100', generation: 1);

      final restartedStore = NotificationSessionStore(preferences: preferences);

      final restored = await restartedStore.restoreOrCreate(
        userId: '100',
        generation: 2,
      );

      expect(restored.installationId, first.installationId);

      expect(restored.generation, 2);
    });

    test('rejects a session belonging to another user', () async {
      await store.restoreOrCreate(userId: '100', generation: 1);

      final restored = await store.restore(userId: '200', generation: 2);

      expect(restored, isNull);
    });

    test('creates a new installation when account changes', () async {
      final first = await store.restoreOrCreate(userId: '100', generation: 1);

      final second = await store.restoreOrCreate(userId: '200', generation: 2);

      expect(second.userId, '200');

      expect(second.installationId, isNot(first.installationId));
    });

    test('clears persisted session on logout', () async {
      await store.restoreOrCreate(userId: '100', generation: 1);

      await store.clear();

      final restored = await store.restore(userId: '100', generation: 1);

      expect(restored, isNull);
      expect(preferences.values, isEmpty);
    });

    test('creates a new identifier after logout', () async {
      final first = await store.restoreOrCreate(userId: '100', generation: 1);

      await store.clear();

      final second = await store.restoreOrCreate(userId: '100', generation: 2);

      expect(second.installationId, isNot(first.installationId));
    });

    test('rejects malformed stored JSON', () async {
      preferences.values[NotificationSessionStore.storageKey] = '{invalid-json';

      final result = await store.restore(userId: '100', generation: 1);

      expect(result, isNull);
    });

    test('rejects empty installation identifier', () async {
      preferences.values[NotificationSessionStore.storageKey] =
          '{"userId":"100","installationId":""}';

      final result = await store.restore(userId: '100', generation: 1);

      expect(result, isNull);
    });

    test('matches the correct notification session', () async {
      final session = await store.restoreOrCreate(userId: '100', generation: 1);

      expect(
        await store.matches(
          userId: '100',
          installationId: session.installationId,
        ),
        isTrue,
      );
    });

    test('rejects messages from another account', () async {
      final session = await store.restoreOrCreate(userId: '100', generation: 1);

      expect(
        await store.matches(
          userId: '200',
          installationId: session.installationId,
        ),
        isFalse,
      );
    });

    test('rejects messages from an outdated installation', () async {
      final first = await store.restoreOrCreate(userId: '100', generation: 1);

      await store.clear();

      await store.restoreOrCreate(userId: '100', generation: 2);

      expect(
        await store.matches(
          userId: '100',
          installationId: first.installationId,
        ),
        isFalse,
      );
    });
  });
}
