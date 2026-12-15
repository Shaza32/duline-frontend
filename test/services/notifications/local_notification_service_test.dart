import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:planning_app/services/notifications/local_notification_service.dart';
import 'package:planning_app/services/notifications/notification_payload.dart';

class FakeLocalNotifications extends Fake
    implements FlutterLocalNotificationsPlugin {
  int initializationCount = 0;
  int showCount = 0;
  int cancelCount = 0;
  int cancelAllCount = 0;

  bool initializationSucceeds = true;

  int? lastId;
  String? lastTitle;
  String? lastBody;
  String? lastTag;

  NotificationDetails? lastDetails;

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    initializationCount++;
    return initializationSucceeds;
  }

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async {
    showCount++;

    lastId = id;
    lastTitle = title;
    lastBody = body;
    lastDetails = notificationDetails;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    cancelCount++;

    lastId = id;
    lastTag = tag;
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeLocalNotifications plugin;
  late LocalNotificationService service;

  NotificationPayload payload({
    String id = '1',
    String userId = '100',
    String installationId = 'installation-100',
  }) {
    return NotificationPayload.tryParse({
      'schemaVersion': '1',
      'notificationId': id,
      'recipientUserId': userId,
      'installationId': installationId,
      'groupId': '20',
      'taskId': '30',
      'type': 'NEW_TASK',
      'title': 'Duline',
      'body': 'A new task has been created.',
    })!;
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    plugin = FakeLocalNotifications();

    service = LocalNotificationService(plugin: plugin);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'passes the message type and recipient to the native authorization gate',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('duline/notification_gate');
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'show');
        expect(call.arguments['type'], 'NEW_TASK');
        expect(call.arguments['userId'], '100');
        expect(call.arguments['installationId'], 'installation-100');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      expect(await service.showAuthorized(payload()), isNull);
      expect(plugin.showCount, 0);
    },
  );

  test(
    'opt-out invokes only the installation-scoped native cancellation',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('duline/notification_gate');
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        expect(call.method, 'cancelDisabled');
        expect(call.arguments, {
          'userId': '100',
          'installationId': 'installation-100',
        });
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await service.cancelDisabledNotifications(
        userId: '100',
        installationId: 'installation-100',
      );

      expect(calls, 1);
      expect(plugin.cancelAllCount, 0);
    },
  );

  test(
    'revocation cancels only the exact old account and authorization',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('duline/notification_gate');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final retired = 'auth-v1:${'a' * 64}';
      await service.cancelRevokedNotifications(
        userId: '100',
        installationId: retired,
      );
      expect(calls.single.method, 'cancelRevoked');
      expect(calls.single.arguments, {
        'userId': '100',
        'installationId': retired,
      });
      expect(plugin.cancelAllCount, 0);
    },
  );

  test('initializes Android notification service', () async {
    await service.initialize();

    expect(plugin.initializationCount, 1);
  });

  test('initializes only once', () async {
    await service.initialize();
    await service.initialize();
    await service.initialize();

    expect(plugin.initializationCount, 1);
  });

  test('shares concurrent initialization', () async {
    await Future.wait(List.generate(10, (_) => service.initialize()));

    expect(plugin.initializationCount, 1);
  });

  test('retries failed initialization', () async {
    plugin.initializationSucceeds = false;

    await expectLater(service.initialize(), throwsA(isA<StateError>()));

    plugin.initializationSucceeds = true;

    await service.initialize();

    expect(plugin.initializationCount, 2);
  });

  test('displays notification with expected content', () async {
    expect(await service.show(payload()), isTrue);

    expect(plugin.showCount, 1);
    expect(plugin.lastId, 1);
    expect(plugin.lastTitle, 'Duline');

    expect(plugin.lastBody, 'A new task has been created.');
  });

  test('uses private high priority Android channel', () async {
    await service.show(payload());

    final details = plugin.lastDetails!.android!;

    expect(details.channelId, 'duline_tasks');
    expect(details.importance, Importance.high);
    expect(details.priority, Priority.high);
    expect(details.playSound, isTrue);
    expect(details.enableVibration, isTrue);
    expect(details.onlyAlertOnce, isTrue);

    expect(details.visibility, NotificationVisibility.private);
  });

  test('generates stable notification identifier', () {
    final first = LocalNotificationService.notificationId(payload());

    final second = LocalNotificationService.notificationId(payload());

    expect(first, second);
  });

  test('supports large backend identifiers', () {
    final id = LocalNotificationService.notificationId(
      payload(id: '9223372036854775807'),
    );

    expect(id, inInclusiveRange(0, 2147483646));
  });

  test('separates notification tags by account', () {
    final first = LocalNotificationService.notificationTag(
      payload(userId: '100'),
    );

    final second = LocalNotificationService.notificationTag(
      payload(userId: '200'),
    );

    expect(first, isNot(second));
  });

  test('separates tags by installation', () {
    final first = LocalNotificationService.notificationTag(
      payload(installationId: 'first-installation'),
    );

    final second = LocalNotificationService.notificationTag(
      payload(installationId: 'second-installation'),
    );

    expect(first, isNot(second));
  });

  test('cancels the correct notification', () async {
    final message = payload();

    await service.cancel(message);

    expect(plugin.cancelCount, 1);

    expect(plugin.lastId, LocalNotificationService.notificationId(message));

    expect(plugin.lastTag, LocalNotificationService.notificationTag(message));
  });

  test('removes all local notifications', () async {
    await service.cancelAll();

    expect(plugin.cancelAllCount, 1);
  });

  test('skips unsupported desktop platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    expect(await service.show(payload()), isFalse);

    await service.cancelAll();

    expect(plugin.initializationCount, 0);
    expect(plugin.showCount, 0);
    expect(plugin.cancelAllCount, 0);
  });
}
