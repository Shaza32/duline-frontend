import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_payload.dart';

class LocalNotificationService {
  static const channelId = 'duline_tasks';
  static const channelName = 'Duline Tasks';
  static const channelDescription = 'Task updates and deadline reminders';

  final FlutterLocalNotificationsPlugin _plugin;

  Future<void>? _initialization;

  LocalNotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> initialize() async {
    if (!isSupportedPlatform) return;

    final existing = _initialization;

    if (existing != null) {
      await existing;
      return;
    }

    final future = _initialize();

    _initialization = future;

    try {
      await future;
    } catch (_) {
      if (identical(_initialization, future)) {
        _initialization = null;
      }

      rethrow;
    }
  }

  Future<void> _initialize() async {
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_duline'),
    );

    final initialized = await _plugin.initialize(settings: settings);

    if (initialized != true) {
      throw StateError('Local notification initialization failed');
    }
  }

  static int notificationId(NotificationPayload payload) {
    final id = BigInt.parse(payload.notificationId);

    return (id % BigInt.from(2147483647)).toInt();
  }

  static String notificationTag(NotificationPayload payload) {
    return 'duline:${payload.recipientUserId}:'
        '${payload.installationId}:'
        '${payload.notificationId}';
  }

  Future<bool?> showAuthorized(NotificationPayload payload) {
    const channel = MethodChannel('duline/notification_gate');
    return channel.invokeMethod<bool>('show', {
      'userId': payload.recipientUserId,
      'installationId': payload.installationId,
      'type': payload.type,
      'id': notificationId(payload),
      'tag': notificationTag(payload),
      'title': payload.title,
      'body': payload.body,
      'channelId': channelId,
      'channelName': channelName,
      'channelDescription': channelDescription,
    });
  }

  Future<void> cancelDisabledNotifications({
    required String userId,
    required String installationId,
  }) async {
    if (!isSupportedPlatform) return;

    const channel = MethodChannel('duline/notification_gate');
    await channel.invokeMethod<void>('cancelDisabled', {
      'userId': userId,
      'installationId': installationId,
    });
  }

  Future<void> cancelRevokedNotifications({
    required String userId,
    required String installationId,
  }) async {
    if (!isSupportedPlatform) return;
    const channel = MethodChannel('duline/notification_gate');
    await channel.invokeMethod<void>('cancelRevoked', {
      'userId': userId,
      'installationId': installationId,
    });
  }

  Future<bool> show(NotificationPayload payload) async {
    if (!isSupportedPlatform) return false;

    await initialize();

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        onlyAlertOnce: true,
        visibility: NotificationVisibility.private,
        tag: notificationTag(payload),
      ),
    );

    await _plugin.show(
      id: notificationId(payload),
      title: payload.title,
      body: payload.body,
      notificationDetails: details,
    );

    return true;
  }

  Future<void> cancel(NotificationPayload payload) async {
    if (!isSupportedPlatform) return;

    await initialize();

    await _plugin.cancel(
      id: notificationId(payload),
      tag: notificationTag(payload),
    );
  }

  Future<void> cancelAll() async {
    if (!isSupportedPlatform) return;

    await initialize();

    await _plugin.cancelAll();
  }
}
