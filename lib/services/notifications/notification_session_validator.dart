import 'package:shared_preferences/shared_preferences.dart';

import 'notification_diagnostics.dart';
import 'notification_payload.dart';
import 'notification_session_store.dart';

enum NotificationValidation {
  allowed,
  invalidSession,
  preferencesDisabled,
  storageUnavailable,
}

class NotificationSessionValidator {
  final NotificationSessionStore store;
  final bool Function(NotificationPayload payload)? activeSessionCheck;

  NotificationSessionValidator({required this.store, this.activeSessionCheck});

  Future<bool> canDisplay(NotificationPayload payload) async =>
      await validate(payload) == NotificationValidation.allowed;

  Future<NotificationValidation> validate(
    NotificationPayload payload, {
    NotificationTrace? trace,
  }) async {
    const invalid = NotificationValidation.invalidSession;
    try {
      if (activeSessionCheck?.call(payload) == false) return invalid;

      final prefs = await SharedPreferences.getInstance();
      // Background isolates may have a separate authentication cache.
      await prefs.reload();

      final userId = payload.recipientUserId;
      final credentials = _credentials(prefs, userId);
      if (credentials == null) return invalid;

      final session = await store.restore(userId: userId, generation: 0);
      if (session == null ||
          !payload.matchesSession(
            userId: session.userId,
            installationId: session.installationId,
          )) {
        return invalid;
      }

      // Recheck authentication after asynchronous storage access.
      await prefs.reload();
      if (_credentials(prefs, userId) != credentials) return invalid;
      if (!await store.matches(
        userId: userId,
        installationId: payload.installationId,
      )) {
        return invalid;
      }
      trace?.stage(NotificationStage.sessionAuthorized);

      final preferences = await store.readPreferences(userId);
      if (!preferences.allows(payload.type)) {
        return NotificationValidation.preferencesDisabled;
      }
      trace?.stage(NotificationStage.preferencesAllowed);
      return (activeSessionCheck?.call(payload) ?? true)
          ? NotificationValidation.allowed
          : invalid;
    } catch (_) {
      return NotificationValidation.storageUnavailable;
    }
  }

  (String, String)? _credentials(SharedPreferences prefs, String userId) {
    final accessToken = prefs.getString('accessToken');
    final refreshToken = prefs.getString('refreshToken');
    if (prefs.getString('userId') != userId ||
        accessToken == null ||
        accessToken.trim().isEmpty ||
        refreshToken == null ||
        refreshToken.trim().isEmpty) {
      return null;
    }
    return (accessToken, refreshToken);
  }
}
