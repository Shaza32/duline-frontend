import 'package:flutter/foundation.dart';

import 'notification_payload.dart';
import 'notification_session_validator.dart';
import 'notification_deduplication_store.dart';
import 'local_notification_service.dart';
import 'fcm_token_service.dart';

enum NotificationHandlingResult {
  displayed,
  invalidPayload,
  invalidSession,
  duplicate,
  permissionDenied,
  unsupportedPlatform,
  failed,
}

class NotificationMessageHandler {
  final NotificationSessionValidator validator;
  final NotificationDeduplicationStore deduplication;
  final LocalNotificationService localNotifications;
  final FcmTokenService tokens;
  final Future<bool?> Function(NotificationPayload) showAuthorized;

  NotificationMessageHandler({
    required this.validator,
    required this.deduplication,
    required this.localNotifications,
    required this.tokens,
    required this.showAuthorized,
  });

  Future<void> _queue = Future<void>.value();

  Future<NotificationHandlingResult> handle(Map<String, dynamic> data) {
    final next = _queue.then((_) => _handle(data));

    _queue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return next;
  }

  Future<NotificationHandlingResult> _handle(Map<String, dynamic> data) async {
    try {
      if (!localNotifications.isSupportedPlatform) {
        return NotificationHandlingResult.unsupportedPlatform;
      }

      final payload = NotificationPayload.tryParse(data);

      if (payload == null) {
        return NotificationHandlingResult.invalidPayload;
      }

      if (!await validator.canDisplay(payload)) {
        return NotificationHandlingResult.invalidSession;
      }

      if (!await tokens.hasPermission()) {
        return NotificationHandlingResult.permissionDenied;
      }

      await localNotifications.initialize();

      if (!await validator.canDisplay(payload)) {
        return NotificationHandlingResult.invalidSession;
      }

      if (!await deduplication.claim(payload)) {
        return NotificationHandlingResult.duplicate;
      }

      // Recheck the session immediately before display.
      if (!await validator.canDisplay(payload)) {
        return NotificationHandlingResult.invalidSession;
      }

      bool? displayed;
      try {
        displayed = await showAuthorized(payload);
      } catch (_) {
        await localNotifications.cancel(payload);
        rethrow;
      }
      if (displayed == null) {
        return NotificationHandlingResult.invalidSession;
      }

      if (!displayed) {
        return NotificationHandlingResult.failed;
      }

      // Remove the notification if authentication
      // changed during the platform display operation.
      if (!await validator.canDisplay(payload)) {
        await localNotifications.cancel(payload);

        return NotificationHandlingResult.invalidSession;
      }

      return NotificationHandlingResult.displayed;
    } catch (_) {
      debugPrint('Notification processing failed');

      return NotificationHandlingResult.failed;
    }
  }
}
