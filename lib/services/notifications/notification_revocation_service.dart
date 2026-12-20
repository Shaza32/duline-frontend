import 'dart:async';

import 'package:flutter/foundation.dart';

import 'local_notification_service.dart';
import 'notification_authorization_secret.dart';
import 'notification_cleanup_api.dart';
import 'notification_session_store.dart';

class NotificationRevocationService {
  final NotificationSessionStore store;
  final NotificationCleanupApi api;
  final LocalNotificationService localNotifications;

  Timer? _timer;
  bool _enabled = false;
  bool _running = false;
  bool _requested = false;
  int _delaySeconds = 5;

  NotificationRevocationService({
    required this.store,
    required this.api,
    required this.localNotifications,
  });

  void resume() {
    _enabled = true;
    kick();
  }

  void pause() {
    _enabled = false;
    _requested = false;
    _timer?.cancel();
    _timer = null;
  }

  void kick() {
    if (!_enabled) return;
    _timer?.cancel();
    _timer = null;
    _requested = true;
    if (_running) return;
    _running = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    bool retry = false;
    try {
      while (_enabled && _requested) {
        _requested = false;
        retry = await _attemptPending();
      }
    } finally {
      _running = false;
      if (_enabled && retry) {
        _timer = Timer(Duration(seconds: _delaySeconds), kick);
        _delaySeconds = (_delaySeconds * 2).clamp(5, 300);
      } else {
        _delaySeconds = 5;
      }
    }
  }

  Future<bool> _cancel(PendingNotificationRevocation pending) async {
    try {
      await localNotifications
          .cancelRevokedNotifications(
            userId: pending.userId,
            installationId: pending.installationId,
          )
          .timeout(const Duration(seconds: 5));
      return true;
    } catch (_) {
      debugPrint('Notification cancellation remains pending');
      return false;
    }
  }

  Future<bool> _revoke(PendingNotificationRevocation pending) async {
    if (!NotificationAuthorizationSecret.isManaged(pending.installationId))
      return true;
    try {
      final secret = await store.openRevocationSecret(
        pending.installationId,
        pending.sealedSecret,
      );
      return await api.revokeAuthorization(
        installationId: pending.installationId,
        revocationSecret: secret,
      );
    } catch (_) {
      debugPrint('Notification revocation remains pending');
      return false;
    }
  }

  Future<bool> _attemptPending() async {
    try {
      var retry = false;
      for (final pending in await store.pendingRevocations()) {
        if (!_enabled) return true;
        final cancelled = await _cancel(pending);
        final revoked = await _revoke(pending);
        if (cancelled && revoked) {
          await store.acknowledgeRevocation(pending);
        } else {
          retry = true;
        }
      }
      return retry;
    } catch (_) {
      debugPrint('Pending notification revocations unavailable');
      return true;
    }
  }
}
