import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../firebase_options.dart';
import '../../state/auth_state.dart';

import 'fcm_token_service.dart';
import 'local_notification_service.dart';
import 'notification_session_store.dart';
import 'notification_session_validator.dart';
import 'notification_deduplication_store.dart';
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
  WidgetsFlutterBinding.ensureInitialized();

  try {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }

    // Only the approved data-only schema is accepted.
    if (message.notification != null) {
      return;
    }

    final handler = createNotificationHandler();

    await handler.handle(message.data);
  } catch (_) {
    debugPrint('Background notification processing failed');
  }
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
        if (message.notification != null) {
          return;
        }

        await handler.handle(message.data);
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Foreground notification stream failed');
      },
    );
  }

  Future<void> dispose() async {
    final subscription = _subscription;

    _subscription = null;

    await subscription?.cancel();
  }
}
