import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/auth_state.dart';
import 'fcm_token_service.dart';
import 'notification_api.dart';
import 'notification_authorization_secret.dart';
import 'notification_cleanup_api.dart';
import 'notification_session.dart';
import 'notification_session_store.dart';

class _RegistrationNeedsRefresh implements Exception {
  final NotificationRegistrationUnauthorized challenge;
  final Future<bool> Function() canRefresh;
  final Future<void> Function() retry;

  _RegistrationNeedsRefresh(this.challenge, this.canRefresh, this.retry);
}

class NotificationRegistrationService {
  final AuthState auth;
  final NotificationApi api;
  final FcmTokenService tokens;
  final NotificationSessionStore store;
  final SharedPreferencesAsync? legacyPreferences;
  final Duration tokenOperationTimeout;

  static const legacySessionKey = 'duline.notification.session.v1';
  Future<bool>? _tokenDeletion;
  bool _tokenNeedsRetirement = false;
  bool _removeLegacySessionAfterDeletion = false;
  String? _conflictRecoveryInstallation;
  int _lastRegistrationRequest = 0;

  NotificationRegistrationService({
    required this.auth,
    required this.api,
    required this.tokens,
    required this.store,
    this.legacyPreferences,
    this.tokenOperationTimeout = const Duration(seconds: 5),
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

  Future<bool> _retireToken() async {
    _tokenNeedsRetirement = true;
    final deletion = _tokenDeletion ??= Future<bool>.microtask(_deleteToken);
    return deletion.timeout(tokenOperationTimeout, onTimeout: () => false);
  }

  Future<bool> _deleteToken() async {
    try {
      await tokens.deleteToken();
      if (_removeLegacySessionAfterDeletion) {
        await legacyPreferences!.remove(legacySessionKey);
        _removeLegacySessionAfterDeletion = false;
      }
      _tokenNeedsRetirement = false;
      return true;
    } catch (_) {
      debugPrint('FCM token cleanup incomplete');
      return false;
    } finally {
      _tokenDeletion = null;
    }
  }

  Future<bool> _prepareToken() async {
    final preferences = legacyPreferences;
    final hasLegacy = await preferences?.containsKey(legacySessionKey) ?? false;
    if (hasLegacy) _removeLegacySessionAfterDeletion = true;
    if (hasLegacy || _tokenNeedsRetirement) return _retireToken();
    return true;
  }

  Future<bool> _canRegister(NotificationSession session) async {
    if (!_isCurrentSession(session.userId, session.generation)) {
      return false;
    }
    final allowed = await store.canRegister(session);
    if (!allowed) return false;
    if (!_isCurrentSession(session.userId, session.generation)) {
      return false;
    }
    return true;
  }

  Future<bool> _prepareEnabledToken(NotificationSession session) async {
    return await _canRegister(session) &&
        _isCurrentSession(session.userId, session.generation) &&
        await _prepareToken() &&
        await _canRegister(session);
  }

  Future<void> _registerWithAuthRecovery(
    Future<void> Function() attempt,
  ) async {
    try {
      await _serialize(attempt);
    } on _RegistrationNeedsRefresh catch (pending) {
      // Refresh can persist authentication or log out. Both may wait for
      // notification cleanup, so release the registration queue first.
      if (!await pending.canRefresh()) {
        return;
      }
      if (!await pending.challenge.refresh()) {
        throw pending.challenge;
      }

      try {
        await _serialize(pending.retry);
      } on _RegistrationNeedsRefresh catch (retry) {
        throw retry.challenge;
      }
    }
  }

  Future<void> _sendRegistration(
    NotificationSession session,
    String token,
    String language,
  ) async {
    if (!await _canRegister(session) ||
        !_isCurrentSession(session.userId, session.generation)) {
      return;
    }
    final request = ++_lastRegistrationRequest;
    try {
      if (NotificationAuthorizationSecret.isManaged(session.installationId)) {
        await _sendManagedRegistration(session, token, language);
      } else {
        await api.register(
          installationId: session.installationId,
          fcmToken: token,
          platform: platform,
          language: language,
        );
      }
    } on NotificationRegistrationUnauthorized catch (challenge) {
      throw _RegistrationNeedsRefresh(
        challenge,
        () async =>
            request == _lastRegistrationRequest && await _canRegister(session),
        () async {
          if (request != _lastRegistrationRequest ||
              !_isCurrentSession(session.userId, session.generation)) {
            return;
          }

          if (!await _canRegister(session) ||
              !await tokens.hasPermission().timeout(tokenOperationTimeout) ||
              !_isCurrentSession(session.userId, session.generation)) {
            return;
          }
          if (!await _prepareEnabledToken(session) ||
              !_isCurrentSession(session.userId, session.generation)) {
            return;
          }
          final currentToken = await tokens.getToken().timeout(
            tokenOperationTimeout,
          );
          if (currentToken != token ||
              !_isCurrentSession(session.userId, session.generation)) {
            return;
          }

          await _registerToken(session, token, language);
        },
      );
    }
  }

  Future<void> _sendManagedRegistration(
    NotificationSession session,
    String token,
    String language,
  ) async {
    final secret = await store.reservationSecret(session);
    if (!await _canRegister(session)) return;
    // Require a fresh managed handshake before using the shared register route.
    // Older servers can ignore the revision field in that route.
    await api.reserveAuthorization(
      installationId: session.installationId,
      revocationSecret: secret,
    );
    if (!await _canRegister(session)) return;
    // The FCM token can rotate while the reservation request is in flight.
    final currentToken = await tokens.getToken().timeout(tokenOperationTimeout);
    if (currentToken != token) {
      return;
    }
    if (!await _canRegister(session)) return;
    final revision = await store.nextRegistrationRevision(
      session,
      isCurrent: () => _isCurrentSession(session.userId, session.generation),
    );
    if (revision == null || !await _canRegister(session)) return;
    await api.registerManaged(
      installationId: session.installationId,
      fcmToken: token,
      platform: platform,
      language: language,
      revision: revision,
    );
  }

  Future<void> _registerToken(
    NotificationSession session,
    String token,
    String language,
  ) async {
    try {
      await _sendRegistration(session, token, language);
    } on NotificationRegistrationConflict {
      // The API rejects a token owned by another installation. Rotate once
      // per installation, including after a crash interrupted previous cleanup.
      if (!_isCurrentSession(session.userId, session.generation) ||
          _conflictRecoveryInstallation == session.installationId) {
        rethrow;
      }
      if (!await _canRegister(session) ||
          !_isCurrentSession(session.userId, session.generation)) {
        return;
      }
      _conflictRecoveryInstallation = session.installationId;
      if (!await _retireToken() || !await _canRegister(session)) {
        return;
      }
      await tokens.enableAutoInit().timeout(tokenOperationTimeout);
      if (!_isCurrentSession(session.userId, session.generation)) return;
      final replacement = await tokens.getToken().timeout(
        tokenOperationTimeout,
      );
      if (replacement == null ||
          replacement == token ||
          !_isCurrentSession(session.userId, session.generation)) {
        return;
      }
      await _sendRegistration(session, replacement, language);
    }
  }

  bool _isCurrentSession(String userId, int generation) {
    return auth.isCurrentSession(generation) && auth.userId == userId;
  }

  Future<bool> _pushEnabled(String userId, int generation) async {
    if (!_isCurrentSession(userId, generation)) return false;
    final preferences = await store.readPreferences(userId);
    return preferences.pushEnabled && _isCurrentSession(userId, generation);
  }

  Future<void> unregisterDisabledSession() {
    final userId = auth.userId;
    final generation = auth.sessionGeneration;
    if (!isSupportedPlatform ||
        userId == null ||
        !_isCurrentSession(userId, generation)) {
      return Future<void>.value();
    }

    return _serialize(() async {
      if (!_isCurrentSession(userId, generation)) return;
      final session = await store.restore(
        userId: userId,
        generation: generation,
      );
      if (session == null) return;

      final preferences = await store.readPreferences(userId);
      if (preferences.pushEnabled || !_isCurrentSession(userId, generation)) {
        return;
      }

      // Local policy has already committed. This raw request is best effort
      // and never refreshes JWT or waits for logout from inside this queue.
      if (!NotificationAuthorizationSecret.isManaged(session.installationId)) {
        await api.unregister(installationId: session.installationId);
      }
    });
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

    return _registerWithAuthRecovery(() async {
      if (!await _pushEnabled(userId, generation)) {
        return;
      }

      if (!await tokens.hasPermission().timeout(tokenOperationTimeout)) {
        return;
      }

      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      final session = await store.restore(
        userId: userId,
        generation: generation,
      );

      if (session == null || !_isCurrentSession(userId, generation)) {
        return;
      }

      if (!await _prepareEnabledToken(session) ||
          !_isCurrentSession(userId, generation)) {
        return;
      }

      await tokens.enableAutoInit().timeout(tokenOperationTimeout);

      if (!_isCurrentSession(userId, generation)) {
        await tokens.disableAutoInit().timeout(tokenOperationTimeout);
        return;
      }

      final token = await tokens.getToken().timeout(tokenOperationTimeout);

      if (!_isCurrentSession(userId, generation)) {
        await tokens.disableAutoInit().timeout(tokenOperationTimeout);
        return;
      }

      if (token == null) {
        return;
      }

      await _registerToken(session, token, language);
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

    return _registerWithAuthRecovery(() async {
      if (!await _pushEnabled(userId, generation)) {
        return;
      }

      final NotificationSession? session = await store.restore(
        userId: userId,
        generation: generation,
      );

      if (session == null || !_isCurrentSession(userId, generation)) {
        return;
      }

      if (!await tokens.hasPermission().timeout(tokenOperationTimeout)) {
        return;
      }

      if (!_isCurrentSession(userId, generation)) {
        return;
      }

      if (!await _prepareEnabledToken(session) ||
          !_isCurrentSession(userId, generation)) {
        return;
      }

      final currentToken = await tokens.getToken().timeout(
        tokenOperationTimeout,
      );

      if (currentToken != token || !_isCurrentSession(userId, generation)) {
        return;
      }

      await _registerToken(session, token, language);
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
      if (userId != null) {
        try {
          previousSession = await store.restoreRevoked(userId);
        } catch (_) {
          debugPrint('Previous notification installation unavailable');
        }
      }

      if (previousSession != null &&
          NotificationAuthorizationSecret.isManaged(
            previousSession.installationId,
          )) {
        // Durable revocation is independent of the authentication queue.
        try {
          await tokens.disableAutoInit().timeout(tokenOperationTimeout);
        } catch (_) {
          debugPrint('FCM auto initialization cleanup failed');
        }
        return;
      }

      try {
        await tokens.disableAutoInit().timeout(tokenOperationTimeout);
      } catch (_) {
        debugPrint('FCM auto initialization cleanup failed');
      }

      try {
        if (previousSession != null && accessToken != null) {
          final removed = await cleanupApi.unregister(
            installationId: previousSession.installationId,
            accessToken: accessToken,
          );
          if (!removed) {
            debugPrint('Remote device cleanup incomplete');
          }
        }
      } finally {
        if (!await _retireToken()) {
          debugPrint('FCM token retirement pending');
        }
      }
    });
  }
}
