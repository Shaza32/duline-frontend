import 'package:flutter_test/flutter_test.dart';

import 'package:planning_app/services/notifications/notification_payload.dart';

Map<String, dynamic> validPayload() => {
  'schemaVersion': '1',
  'notificationId': '1',
  'recipientUserId': '100',
  'installationId': 'installation-100',
  'groupId': '20',
  'taskId': '30',
  'type': 'NEW_TASK',
  'title': 'Duline',
  'body': 'A new task has been created.',
};

void main() {
  test('parses valid data-only notification', () {
    final payload = NotificationPayload.tryParse(validPayload());

    expect(payload, isNotNull);
    expect(payload!.notificationId, '1');
    expect(payload.recipientUserId, '100');
    expect(payload.installationId, 'installation-100');
    expect(payload.groupId, '20');
    expect(payload.taskId, '30');
    expect(payload.type, 'NEW_TASK');
    expect(payload.title, 'Duline');
  });

  test('rejects unsupported schema version', () {
    final data = validPayload()..['schemaVersion'] = '2';

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects missing recipient identifier', () {
    final data = validPayload()..remove('recipientUserId');

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects missing installation identifier', () {
    final data = validPayload()..remove('installationId');

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects empty installation identifier', () {
    final data = validPayload()..['installationId'] = ' ';

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects oversized installation identifier', () {
    final data = validPayload()..['installationId'] = 'x' * 129;

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects unsupported notification type', () {
    final data = validPayload()..['type'] = 'UNKNOWN_TYPE';

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects invalid notification identifiers', () {
    for (final value in ['0', '-1', 'abc', '1.5', '99999999999999999999']) {
      final data = validPayload()..['notificationId'] = value;

      expect(NotificationPayload.tryParse(data), isNull);
    }
  });

  test('rejects non-string identifiers', () {
    final data = validPayload()..['recipientUserId'] = 100;

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects oversized notification body', () {
    final data = validPayload()..['body'] = 'x' * 501;

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects unexpected notification title', () {
    final data = validPayload()..['title'] = 'Unexpected title';

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('rejects fields outside the approved schema', () {
    final data = validPayload()..['privateTaskDetails'] = 'Sensitive content';

    expect(NotificationPayload.tryParse(data), isNull);
  });

  test('accepts matching notification session', () {
    final payload = NotificationPayload.tryParse(validPayload())!;

    expect(
      payload.matchesSession(userId: '100', installationId: 'installation-100'),
      isTrue,
    );
  });

  test('rejects notification for another account', () {
    final payload = NotificationPayload.tryParse(validPayload())!;

    expect(
      payload.matchesSession(userId: '200', installationId: 'installation-100'),
      isFalse,
    );
  });

  test('rejects notification for an old installation', () {
    final payload = NotificationPayload.tryParse(validPayload())!;

    expect(
      payload.matchesSession(userId: '100', installationId: 'new-installation'),
      isFalse,
    );
  });

  test('accepts all supported notification types', () {
    for (final type in NotificationPayload.supportedTypes) {
      final data = validPayload()..['type'] = type;
      if (type == 'NEW_MEMBER') data.remove('taskId');

      expect(NotificationPayload.tryParse(data), isNotNull);
    }
  });

  test(
    'membership payloads omit task identity and preserve group identity',
    () {
      final data = validPayload()
        ..['type'] = 'NEW_MEMBER'
        ..remove('taskId');
      final payload = NotificationPayload.tryParse(data)!;
      expect(payload.taskId, isNull);
      expect(payload.groupId, '20');
      expect(NotificationPayload.tryParse({...data, 'taskId': '30'}), isNull);
      expect(NotificationPayload.tryParse({...data, 'taskId': null}), isNull);
      expect(NotificationPayload.tryParse(data..remove('groupId')), isNull);
    },
  );

  test('task events still require their task identity', () {
    expect(
      NotificationPayload.tryParse(validPayload()..remove('taskId')),
      isNull,
    );
  });
}
