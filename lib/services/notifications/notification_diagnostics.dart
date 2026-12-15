import 'package:flutter/foundation.dart';

enum NotificationSource { foreground, background }

enum NotificationStage {
  received('FCM_RECEIVED'),
  payloadValidated('PAYLOAD_VALIDATED'),
  sessionAuthorized('SESSION_AUTHORIZED'),
  preferencesAllowed('PREFERENCES_ALLOWED'),
  dedupAccepted('DEDUP_ACCEPTED'),
  nativeGateAccepted('NATIVE_GATE_ACCEPTED'),
  displayed('NOTIFICATION_DISPLAYED'),
  rejected('NOTIFICATION_REJECTED');

  const NotificationStage(this.code);
  final String code;
}

enum NotificationRejectReason {
  unsupportedPlatform,
  nonDataMessage,
  firebaseInitializationFailed,
  fcmStreamFailed,
  invalidPayload,
  invalidSession,
  preferencesDisabled,
  sessionStorageUnavailable,
  permissionDenied,
  localInitializationFailed,
  deduplicationUnavailable,
  duplicate,
  nativeGateRejected,
  nativeDisplayUnavailable,
  nativePluginMissing,
  nativeOperationFailed,
  postDisplayCheckFailed,
}

class NotificationTrace {
  final NotificationSource source;

  const NotificationTrace(this.source);

  void stage(NotificationStage stage) => _emit(stage);
  void reject(NotificationRejectReason reason) =>
      _emit(NotificationStage.rejected, reason);

  void _emit(NotificationStage stage, [NotificationRejectReason? reason]) {
    if (!kDebugMode) return;
    debugPrint(
      'DULINE_NOTIFICATION stage=${stage.code} source=${source.name}'
      '${reason == null ? '' : ' reason=${reason.name}'}',
    );
  }
}
