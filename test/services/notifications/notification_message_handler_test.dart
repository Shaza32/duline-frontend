import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:planning_app/services/notifications/notification_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:planning_app/services/notifications/notification_payload.dart';
import 'package:planning_app/services/notifications/notification_session_validator.dart';
import 'package:planning_app/services/notifications/notification_deduplication_store.dart';
import 'package:planning_app/services/notifications/local_notification_service.dart';
import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/notification_message_handler.dart';

class FakeValidator extends Fake implements NotificationSessionValidator {
  bool valid = true;
  bool preferencesAllowed = true;
  int checks = 0;
  int? invalidateAt;

  @override
  Future<NotificationValidation> validate(
    NotificationPayload payload, {
    NotificationTrace? trace,
  }) async {
    checks++;
    if (!valid || (invalidateAt != null && checks >= invalidateAt!)) {
      return NotificationValidation.invalidSession;
    }
    trace?.stage(NotificationStage.sessionAuthorized);
    if (!preferencesAllowed) return NotificationValidation.preferencesDisabled;
    trace?.stage(NotificationStage.preferencesAllowed);
    return NotificationValidation.allowed;
  }
}

class FakeDeduplication extends Fake implements NotificationDeduplicationStore {
  final Set<String> processed = {};

  int claims = 0;
  bool unavailable = false;

  @override
  Future<NotificationClaim> claimResult(NotificationPayload payload) async {
    claims++;

    if (unavailable) return NotificationClaim.unavailable;
    final claimed = processed.add(
      '${payload.recipientUserId}:'
      '${payload.installationId}:'
      '${payload.notificationId}',
    );
    return claimed ? NotificationClaim.accepted : NotificationClaim.duplicate;
  }
}

class FakeLocalService extends Fake implements LocalNotificationService {
  bool supported = true;
  bool displaySucceeds = true;
  bool failDisplay = false;

  int initializationCount = 0;
  int displayCount = 0;
  int cancelCount = 0;

  @override
  bool get isSupportedPlatform => supported;

  @override
  Future<void> initialize() async {
    initializationCount++;
  }

  @override
  Future<bool> show(NotificationPayload payload) async {
    displayCount++;

    if (failDisplay) {
      throw StateError('Simulated display failure');
    }

    return displaySucceeds;
  }

  @override
  Future<void> cancel(NotificationPayload payload) async {
    cancelCount++;
  }
}

class FakePermissionService extends Fake implements FcmTokenService {
  bool permission = true;

  @override
  Future<bool> hasPermission() async => permission;
}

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
  late FakeValidator validator;
  late FakeDeduplication deduplication;
  late FakeLocalService local;
  late FakePermissionService tokens;
  late NotificationMessageHandler handler;

  late List<String> logs;
  setUp(() {
    logs = [];
    final previous = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = previous);
    validator = FakeValidator();
    deduplication = FakeDeduplication();
    local = FakeLocalService();
    tokens = FakePermissionService();

    handler = NotificationMessageHandler(
      validator: validator,
      deduplication: deduplication,
      localNotifications: local,
      showAuthorized: local.show,
      tokens: tokens,
    );
  });

  test(
    'native denial prevents display after a successful Dart precheck',
    () async {
      handler = NotificationMessageHandler(
        validator: validator,
        deduplication: deduplication,
        tokens: tokens,
        localNotifications: local,
        showAuthorized: (_) async => null,
      );

      expect(
        await handler.handle(validPayload()),
        NotificationHandlingResult.invalidSession,
      );
      expect(local.displayCount, 0);
    },
  );

  test('traces an accepted message without identifiers or content', () async {
    const trace = NotificationTrace(NotificationSource.foreground);
    trace.stage(NotificationStage.received);
    expect(
      await handler.handle(validPayload(), trace: trace),
      NotificationHandlingResult.displayed,
    );
    expect(
      logs.map((line) => RegExp(r'stage=([A-Z_]+)').firstMatch(line)!.group(1)),
      [
        'FCM_RECEIVED',
        'PAYLOAD_VALIDATED',
        'SESSION_AUTHORIZED',
        'PREFERENCES_ALLOWED',
        'DEDUP_ACCEPTED',
        'NATIVE_GATE_ACCEPTED',
        'NOTIFICATION_DISPLAYED',
      ],
    );
    expect(logs.join(), isNot(contains('installation-100')));
    expect(logs.join(), isNot(contains('A new task')));
  });

  test(
    'logs preference denial separately and never claims deduplication',
    () async {
      validator.preferencesAllowed = false;
      expect(
        await handler.handle(
          validPayload(),
          trace: const NotificationTrace(NotificationSource.background),
        ),
        NotificationHandlingResult.invalidSession,
      );
      expect(
        logs.join(),
        contains('stage=SESSION_AUTHORIZED source=background'),
      );
      expect(
        logs.join(),
        contains(
          'stage=NOTIFICATION_REJECTED source=background reason=preferencesDisabled',
        ),
      );
      expect(logs.join(), isNot(contains('PREFERENCES_ALLOWED')));
      expect(deduplication.claims, 0);
    },
  );

  test('platform display rejection never logs success', () async {
    local.displaySucceeds = false;
    expect(
      await handler.handle(
        validPayload(),
        trace: const NotificationTrace(NotificationSource.foreground),
      ),
      NotificationHandlingResult.failed,
    );
    expect(logs.join(), contains('reason=nativeDisplayUnavailable'));
    expect(logs.join(), isNot(contains('NATIVE_GATE_ACCEPTED')));
    expect(logs.join(), isNot(contains('NOTIFICATION_DISPLAYED')));
  });

  test(
    'missing native plugin is distinguishable and exception details stay private',
    () async {
      handler = NotificationMessageHandler(
        validator: validator,
        deduplication: deduplication,
        tokens: tokens,
        localNotifications: local,
        showAuthorized: (_) async =>
            throw MissingPluginException('private platform error'),
      );
      expect(
        await handler.handle(
          validPayload(),
          trace: const NotificationTrace(NotificationSource.background),
        ),
        NotificationHandlingResult.failed,
      );
      expect(logs.join(), contains('reason=nativePluginMissing'));
      expect(logs.join(), isNot(contains('private platform error')));
      expect(local.cancelCount, 1);
    },
  );

  test(
    'deduplication storage failure is distinct from a duplicate and fails closed',
    () async {
      deduplication.unavailable = true;
      expect(
        await handler.handle(
          validPayload(),
          trace: const NotificationTrace(NotificationSource.background),
        ),
        NotificationHandlingResult.failed,
      );
      expect(logs.join(), contains('reason=deduplicationUnavailable'));
      expect(logs.join(), isNot(contains('DEDUP_ACCEPTED')));
      expect(local.displayCount, 0);
    },
  );

  test('displays a valid authenticated notification', () async {
    final result = await handler.handle(validPayload());

    expect(result, NotificationHandlingResult.displayed);

    expect(local.displayCount, 1);
    expect(deduplication.claims, 1);
    expect(validator.checks, 4);
  });

  test('displays a group-only message once through the same gate', () async {
    final data = validPayload()
      ..['type'] = 'NEW_MEMBER'
      ..remove('taskId');
    expect(await handler.handle(data), NotificationHandlingResult.displayed);
    expect(await handler.handle(data), NotificationHandlingResult.duplicate);
    expect(local.displayCount, 1);
  });

  test('rejects invalid payload before display', () async {
    final data = validPayload()..remove('recipientUserId');

    expect(
      await handler.handle(data),
      NotificationHandlingResult.invalidPayload,
    );

    expect(local.displayCount, 0);
    expect(deduplication.claims, 0);
  });

  test('rejects notifications for invalid sessions', () async {
    validator.valid = false;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.invalidSession,
    );

    expect(local.displayCount, 0);
    expect(deduplication.claims, 0);
  });

  test('rejects display without permission', () async {
    tokens.permission = false;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.permissionDenied,
    );

    expect(local.displayCount, 0);
    expect(deduplication.claims, 0);
  });

  test('rejects duplicate notifications', () async {
    await handler.handle(validPayload());

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.duplicate,
    );

    expect(local.displayCount, 1);
  });

  test('serializes concurrent duplicate messages', () async {
    final results = await Future.wait(
      List.generate(10, (_) => handler.handle(validPayload())),
    );

    expect(
      results.where((result) => result == NotificationHandlingResult.displayed),
      hasLength(1),
    );

    expect(
      results.where((result) => result == NotificationHandlingResult.duplicate),
      hasLength(9),
    );

    expect(local.displayCount, 1);
  });

  test('rejects logout during notification initialization', () async {
    validator.invalidateAt = 2;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.invalidSession,
    );

    expect(local.initializationCount, 1);
    expect(local.displayCount, 0);
    expect(deduplication.claims, 0);
  });

  test('rejects session changes immediately before display', () async {
    validator.invalidateAt = 3;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.invalidSession,
    );

    expect(deduplication.claims, 1);
    expect(local.displayCount, 0);
  });

  test('cancels notification when session changes during display', () async {
    validator.invalidateAt = 4;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.invalidSession,
    );

    expect(local.displayCount, 1);
    expect(local.cancelCount, 1);
  });

  test('skips unsupported platforms', () async {
    local.supported = false;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.unsupportedPlatform,
    );

    expect(local.displayCount, 0);
    expect(validator.checks, 0);
  });

  test('handles unsuccessful local display', () async {
    local.displaySucceeds = false;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.failed,
    );
  });

  test('handles display exceptions without crashing', () async {
    local.failDisplay = true;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.failed,
    );
  });

  test('continues processing after previous display failure', () async {
    local.failDisplay = true;

    expect(
      await handler.handle(validPayload()),
      NotificationHandlingResult.failed,
    );

    local.failDisplay = false;

    final next = validPayload()..['notificationId'] = '2';

    expect(await handler.handle(next), NotificationHandlingResult.displayed);
  });
}
