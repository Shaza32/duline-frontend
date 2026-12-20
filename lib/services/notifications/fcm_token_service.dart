import 'package:firebase_messaging/firebase_messaging.dart';

class FcmTokenService {
  final FirebaseMessaging _messaging;

  FcmTokenService({FirebaseMessaging? messaging})
    : _messaging = messaging ?? FirebaseMessaging.instance;

  Future<void> enableAutoInit() async {
    await _messaging.setAutoInitEnabled(true);
  }

  Future<void> disableAutoInit() async {
    await _messaging.setAutoInitEnabled(false);
  }

  Future<bool> hasPermission() async {
    final settings = await _messaging.getNotificationSettings();

    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  Future<String?> getToken() async {
    final token = await _messaging.getToken();

    if (token == null || token.trim().isEmpty || token.length > 512) {
      return null;
    }

    return token;
  }

  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  Future<void> deleteToken() async {
    await disableAutoInit();
    await _messaging.deleteToken();
  }
}
