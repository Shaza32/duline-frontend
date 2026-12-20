import 'package:flutter/services.dart';

import 'fcm_token_service.dart';
import 'local_notification_service.dart';
import 'notification_deduplication_store.dart';
import 'notification_diagnostics.dart';
import 'notification_payload.dart';
import 'notification_session_validator.dart';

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

  Future<NotificationHandlingResult> handle(
    Map<String, dynamic> data, {
    NotificationTrace? trace,
  }) {
    final next = _queue.then((_) => _handle(data, trace));

    _queue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return next;
  }

  Future<NotificationHandlingResult> _handle(
    Map<String, dynamic> data,
    NotificationTrace? trace,
  ) async {
    NotificationHandlingResult reject(
      NotificationRejectReason reason,
      NotificationHandlingResult result,
    ) {
      trace?.reject(reason);
      return result;
    }

    Future<NotificationRejectReason?> validate(
      NotificationPayload payload, {
      NotificationTrace? initialTrace,
    }) async {
      return switch (await validator.validate(payload, trace: initialTrace)) {
        NotificationValidation.allowed => null,
        NotificationValidation.invalidSession =>
          NotificationRejectReason.invalidSession,
        NotificationValidation.preferencesDisabled =>
          NotificationRejectReason.preferencesDisabled,
        NotificationValidation.storageUnavailable =>
          NotificationRejectReason.sessionStorageUnavailable,
      };
    }

    var failure = NotificationRejectReason.permissionDenied;
    try {
      if (!localNotifications.isSupportedPlatform) {
        return reject(
          NotificationRejectReason.unsupportedPlatform,
          NotificationHandlingResult.unsupportedPlatform,
        );
      }

      final payload = NotificationPayload.tryParse(data);
      if (payload == null) {
        return reject(
          NotificationRejectReason.invalidPayload,
          NotificationHandlingResult.invalidPayload,
        );
      }
      trace?.stage(NotificationStage.payloadValidated);

      var rejection = await validate(payload, initialTrace: trace);
      if (rejection != null) {
        return reject(rejection, NotificationHandlingResult.invalidSession);
      }
      if (!await tokens.hasPermission()) {
        return reject(
          NotificationRejectReason.permissionDenied,
          NotificationHandlingResult.permissionDenied,
        );
      }
      failure = NotificationRejectReason.localInitializationFailed;
      await localNotifications.initialize();
      rejection = await validate(payload);
      if (rejection != null) {
        return reject(rejection, NotificationHandlingResult.invalidSession);
      }
      failure = NotificationRejectReason.deduplicationUnavailable;
      final claim = await deduplication.claimResult(payload);
      if (claim == NotificationClaim.unavailable) {
        return reject(failure, NotificationHandlingResult.failed);
      }
      if (claim == NotificationClaim.duplicate) {
        return reject(
          NotificationRejectReason.duplicate,
          NotificationHandlingResult.duplicate,
        );
      }
      trace?.stage(NotificationStage.dedupAccepted);

      // Recheck the session immediately before display.
      rejection = await validate(payload);
      if (rejection != null) {
        return reject(rejection, NotificationHandlingResult.invalidSession);
      }

      bool? displayed;
      failure = NotificationRejectReason.nativeOperationFailed;
      try {
        displayed = await showAuthorized(payload);
      } catch (error) {
        if (error is MissingPluginException) {
          failure = NotificationRejectReason.nativePluginMissing;
        }
        await localNotifications.cancel(payload);
        rethrow;
      }
      if (displayed == null) {
        return reject(
          NotificationRejectReason.nativeGateRejected,
          NotificationHandlingResult.invalidSession,
        );
      }
      if (!displayed) {
        return reject(
          NotificationRejectReason.nativeDisplayUnavailable,
          NotificationHandlingResult.failed,
        );
      }
      trace?.stage(NotificationStage.nativeGateAccepted);

      // Remove the notification if authentication changed during display.
      failure = NotificationRejectReason.postDisplayCheckFailed;
      rejection = await validate(payload);
      if (rejection != null) {
        await localNotifications.cancel(payload);
        return reject(rejection, NotificationHandlingResult.invalidSession);
      }

      trace?.stage(NotificationStage.displayed);
      return NotificationHandlingResult.displayed;
    } catch (_) {
      return reject(failure, NotificationHandlingResult.failed);
    }
  }
}
