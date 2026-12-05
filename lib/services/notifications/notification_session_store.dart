import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'notification_session.dart';

class NotificationSessionStore {
  static const storageKey = 'duline.notification.session.v1';

  final SharedPreferencesAsync _preferences;

  NotificationSessionStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  Future<void> save(NotificationSession session) async {
    await _preferences.setString(
      storageKey,
      jsonEncode({
        'userId': session.userId,
        'installationId': session.installationId,
      }),
    );
  }

  Future<NotificationSession?> restore({
    required String userId,
    required int generation,
  }) async {
    final raw = await _preferences.getString(storageKey);

    if (raw == null || raw.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(raw);

      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final storedUserId = decoded['userId'];
      final installationId = decoded['installationId'];

      if (storedUserId != userId ||
          installationId is! String ||
          installationId.trim().isEmpty ||
          installationId.length > 128) {
        return null;
      }

      return NotificationSession(
        userId: userId,
        installationId: installationId,
        generation: generation,
      );
    } on FormatException {
      return null;
    }
  }

  Future<NotificationSession> restoreOrCreate({
    required String userId,
    required int generation,
  }) async {
    final existing = await restore(userId: userId, generation: generation);

    if (existing != null) {
      return existing;
    }

    final session = NotificationSession.create(
      userId: userId,
      generation: generation,
    );

    await save(session);

    return session;
  }

  Future<bool> matches({
    required String userId,
    required String installationId,
  }) async {
    final session = await restore(userId: userId, generation: 0);

    return session != null && session.installationId == installationId;
  }

  Future<void> clear() async {
    await _preferences.remove(storageKey);
  }
}
