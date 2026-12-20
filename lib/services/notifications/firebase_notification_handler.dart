import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../firebase_environment.dart';
import '../../state/auth_state.dart';

import 'fcm_token_service.dart';
import 'local_notification_service.dart';
import 'notification_session_store.dart';
import 'notification_session_validator.dart';
import 'notification_deduplication_store.dart';
import 'notification_diagnostics.dart';
import 'notification_message_handler.dart';

NotificationMessageHandler createNotificationHandler({
  AuthState? auth,
  NotificationSessionStore? store,
  FcmTokenService? tokens,
  LocalNotificationService? localNotifications,
}) {
  final sessionStore = store ?? NotificationSessionStore();

  final local = localNotifications ?? LocalNotificationService();
  return NotificationMessageHandler(
    validator: NotificationSessionValidator(
      store: sessionStore,
      activeSessionCheck: auth == null
          ? null
          : (payload) =>
                auth.isLoggedIn && auth.userId == payload.recipientUserId,
    ),
    deduplication: NotificationDeduplicationStore(),
    localNotifications: local,
    showAuthorized: local.showAuthorized,
    tokens: tokens ?? FcmTokenService(),
  );
}

// Firebase invokes this entry point in a background isolate.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundMessageHandler(RemoteMessage message) async {
  const trace = NotificationTrace(NotificationSource.background);
  trace.stage(NotificationStage.received);
  try {
    WidgetsFlutterBinding.ensureInitialized();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      trace.reject(NotificationRejectReason.unsupportedPlatform);
      return;
    }
    if (message.notification != null) {
      trace.reject(NotificationRejectReason.nonDataMessage);
      return;
    }
    await initializeDulineFirebase();
  } catch (_) {
    trace.reject(NotificationRejectReason.firebaseInitializationFailed);
    return;
  }

  final handler = createNotificationHandler();
  await handler.handle(message.data, trace: trace);
}

class FirebaseNotificationHandler {
  final NotificationMessageHandler handler;

  StreamSubscription<RemoteMessage>? _subscription;

  FirebaseNotificationHandler({required this.handler});

  void start() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    if (_subscription != null) return;

    _subscription = FirebaseMessaging.onMessage.listen(
      (message) async {
        const trace = NotificationTrace(NotificationSource.foreground);
        trace.stage(NotificationStage.received);
        if (message.notification != null) {
          trace.reject(NotificationRejectReason.nonDataMessage);
          return;
        }

        await handler.handle(message.data, trace: trace);
      },
      onError: (Object error, StackTrace stackTrace) {
        const NotificationTrace(
          NotificationSource.foreground,
        ).reject(NotificationRejectReason.fcmStreamFailed);
      },
    );
  }

  Future<void> dispose() async {
    final subscription = _subscription;

    _subscription = null;

    await subscription?.cancel();
  }
}
