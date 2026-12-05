import 'package:flutter/foundation.dart';

import '../../state/auth_state.dart';
import 'fcm_token_service.dart';
import 'notification_api.dart';
import 'notification_cleanup_api.dart';
import 'notification_session.dart';
import 'notification_session_store.dart';

class NotificationRegistrationService {
  final AuthState auth;
  final NotificationApi api;
  final FcmTokenService tokens;
  final NotificationSessionStore store;

  NotificationRegistrationService({
    required this.auth,
    required this.api,
    required this.tokens,
    required this.store,
  });

  Future<void> _queue = Future<void>.value();

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _queue.then((_) => operation());

    _queue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return next;
  }

  bool _isCurrentSession(String userId, int generation) {
    return auth.isCurrentSession(generation) && auth.userId == userId;
  }

  bool get isSupportedPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String get platform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';

  Future<void> registerCurrentSession({required String language}) {
    if (!isSupportedPlatform) {
      return Future<void>.value();
    }

    final userId = auth.userId;
    final generation = auth.sessionGeneration;

    if (userId == null || !_isCurrentSession(userId, generation)) {
      return Future<void>.value();
    }

    return _serialize(() async {
      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      if (!await tokens.hasPermission()) {
        return;
      }

      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      final session = await store.restoreOrCreate(
        userId: userId,
        generation: generation,
      );

      if (!_isCurrentSession(userId, generation)) {
        await store.clear();
        return;
      }

      await tokens.enableAutoInit();

      if (!_isCurrentSession(userId, generation)) {
        await tokens.disableAutoInit();
        await store.clear();
        return;
      }

      final token = await tokens.getToken();

      if (!_isCurrentSession(userId, generation)) {
        await tokens.disableAutoInit();
        await store.clear();
        return;
      }

      if (token == null) {
        return;
      }

      await api.register(
        installationId: session.installationId,
        fcmToken: token,
        platform: platform,
        language: language,
      );
    });
  }

  Future<void> updateToken({required String token, required String language}) {
    if (!isSupportedPlatform || token.trim().isEmpty || token.length > 512) {
      return Future<void>.value();
    }

    final userId = auth.userId;
    final generation = auth.sessionGeneration;

    if (userId == null || !_isCurrentSession(userId, generation)) {
      return Future<void>.value();
    }

    return _serialize(() async {
      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      final NotificationSession? session = await store.restore(
        userId: userId,
        generation: generation,
      );

      if (session == null || !_isCurrentSession(userId, generation)) {
        return;
      }

      if (!await tokens.hasPermission()) {
        return;
      }

      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      final currentToken = await tokens.getToken();

      if (currentToken != token || !_isCurrentSession(userId, generation)) {
        return;
      }

      await api.register(
        installationId: session.installationId,
        fcmToken: token,
        platform: platform,
        language: language,
      );
    });
  }

  Future<void> cleanupPreviousSession({
    required String? userId,
    required String? accessToken,
    required NotificationCleanupApi cleanupApi,
  }) {
    if (!isSupportedPlatform) {
      return Future<void>.value();
    }

    return _serialize(() async {
      NotificationSession? previousSession;

      try {
        if (userId != null) {
          previousSession = await store.restore(userId: userId, generation: 0);
        }
      } finally {
        // Remove the local notification session first.
        await store.clear();
      }

      try {
        await tokens.disableAutoInit();
      } catch (_) {
        debugPrint('FCM auto initialization cleanup failed');
      }

      if (previousSession != null && accessToken != null) {
        final removed = await cleanupApi.unregister(
          installationId: previousSession.installationId,
          accessToken: accessToken,
        );

        if (!removed) {
          debugPrint('Remote device cleanup incomplete');
        }
      }

      try {
        await tokens.deleteToken().timeout(const Duration(seconds: 5));
      } catch (_) {
        debugPrint('FCM token cleanup incomplete');
      }
    });
  }
}
