import 'package:shared_preferences/shared_preferences.dart';

import 'notification_payload.dart';
import 'notification_session_store.dart';

class NotificationSessionValidator {
  final NotificationSessionStore store;

  final bool Function(NotificationPayload payload)? activeSessionCheck;

  NotificationSessionValidator({required this.store, this.activeSessionCheck});

  Future<bool> canDisplay(NotificationPayload payload) async {
    try {
      if (activeSessionCheck?.call(payload) == false) {
        return false;
      }

      final prefs = await SharedPreferences.getInstance();

      // Reload persisted authentication data because
      // background isolates may have a separate cache.
      await prefs.reload();

      final userId = prefs.getString('userId');
      final accessToken = prefs.getString('accessToken');
      final refreshToken = prefs.getString('refreshToken');

      if (userId == null ||
          userId.trim().isEmpty ||
          accessToken == null ||
          accessToken.trim().isEmpty ||
          refreshToken == null ||
          refreshToken.trim().isEmpty) {
        return false;
      }

      if (payload.recipientUserId != userId) {
        return false;
      }

      final session = await store.restore(userId: userId, generation: 0);

      if (session == null) {
        return false;
      }

      if (!payload.matchesSession(
        userId: session.userId,
        installationId: session.installationId,
      )) {
        return false;
      }

      // Recheck authentication after asynchronous storage access.
      await prefs.reload();

      if (prefs.getString('userId') != userId ||
          prefs.getString('accessToken') != accessToken ||
          prefs.getString('refreshToken') != refreshToken) {
        return false;
      }

      final matches = await store.matches(
        userId: userId,
        installationId: payload.installationId,
      );

      return matches && (activeSessionCheck?.call(payload) ?? true);
    } catch (_) {
      // Fail closed when local session validation fails.
      return false;
    }
  }
}
