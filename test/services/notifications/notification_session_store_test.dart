import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/local_notification_service.dart';
import 'package:planning_app/services/notifications/notification_deduplication_store.dart';
import 'package:planning_app/services/notifications/notification_message_handler.dart';
import 'package:planning_app/services/notifications/notification_payload.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/services/notifications/notification_session_validator.dart';
import 'package:planning_app/state/auth_state.dart';

class _LocalNotifications extends Fake implements LocalNotificationService {
  int shown = 0;

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> show(NotificationPayload payload) async {
    shown++;
    return true;
  }
}

class _Permission extends Fake implements FcmTokenService {
  final entered = Completer<void>();
  final release = Completer<bool>();

  @override
  Future<bool> hasPermission() {
    entered.complete();
    return release.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late String path;
  late AuthState auth;
  late NotificationSessionStore foreground;
  late NotificationSessionStore background;
  late NotificationSessionValidator validator;

  AuthState createAuth(NotificationSessionStore store) {
    final auth = AuthState();
    auth.configureNotificationAuthorization(
      revoke: store.revoke,
      authorize: (userId, generation, restoring) => store.authorize(
        userId: userId,
        generation: generation,
        restoring: restoring,
        isCurrent: () => auth.sessionGeneration == generation,
      ),
    );
    return auth;
  }

  NotificationSessionStore openStore() =>
      NotificationSessionStore(factory: databaseFactoryFfi, databasePath: path);

  Future<void> login() => auth.setUser(
    id: '100',
    email: 'user@example.invalid',
    name: 'User',
    accessToken: 'access',
    refreshToken: 'refresh',
    groups: [],
  );

  Future<String> installation() async {
    final session = await foreground.restore(
      userId: '100',
      generation: auth.sessionGeneration,
    );
    return session!.installationId;
  }

  Map<String, String> data(String installationId) => {
    'schemaVersion': '1',
    'notificationId': '1',
    'recipientUserId': '100',
    'installationId': installationId,
    'groupId': '20',
    'taskId': '30',
    'type': 'NEW_TASK',
    'title': 'Duline',
    'body': 'A new task has been created.',
  };

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('duline_authorization_');
    path = '${directory.path}/authorization.db';
    foreground = openStore();
    background = openStore();
    validator = NotificationSessionValidator(store: background);
    auth = createAuth(foreground);
    await login();
  });

  tearDown(() async {
    auth.dispose();
    await databaseFactoryFfi.deleteDatabase(path);
    await directory.delete(recursive: true);
  });

  Future<NotificationPreferences?> save(
    NotificationPreference preference,
    bool value,
  ) {
    final generation = auth.sessionGeneration;
    return foreground.writePreference(
      userId: '100',
      preference: preference,
      enabled: value,
      isCurrent: () =>
          auth.isCurrentSession(generation) && auth.userId == '100',
    );
  }

  test('notification categories cover the existing payload schema', () {
    const types = {
      NotificationPreference.newTasks: {'NEW_TASK'},
      NotificationPreference.taskChanges: {
        'TASK_ASSIGNED',
        'TASK_UPDATED',
        'TASK_COMPLETED',
        'TASK_DELETED',
        'TASK_RELEASED',
        'TASK_REOPENED',
      },
      NotificationPreference.dueSoon: {'DUE_SOON'},
      NotificationPreference.overdue: {'OVERDUE'},
    };
    expect({
      ...types.values.expand((types) => types),
      'NEW_MEMBER',
    }, NotificationPayload.supportedTypes);

    for (final entry in types.entries) {
      final preferences = NotificationPreferences.fromRow({
        for (final setting in NotificationPreference.values) setting.column: 1,
        entry.key.column: 0,
      });
      for (final type in NotificationPayload.supportedTypes) {
        expect(
          preferences.allows(type),
          !entry.value.contains(type),
          reason: type,
        );
      }
    }

    expect(const NotificationPreferences.defaults().allows('UNKNOWN'), isFalse);
  });

  test(
    'preserves preferences after reopening the database without sharing them with another account',
    () async {
      await save(NotificationPreference.newTasks, false);
      await save(NotificationPreference.master, false);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.close();
      foreground = openStore();

      final owner = await foreground.readPreferences('100');
      final other = await foreground.readPreferences('200');
      expect(owner.pushEnabled, isFalse);
      expect(owner.enabled(NotificationPreference.newTasks), isFalse);
      expect(other.pushEnabled, isTrue);
      expect(other.allows('NEW_TASK'), isTrue);
    },
  );

  test(
    'version 1 migration preserves the active installation and defaults to enabled',
    () async {
      final oldPath = '${directory.path}/v1.db';
      final old = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE notification_authorization (slot INTEGER PRIMARY KEY, '
            'user_id TEXT, installation_id TEXT, active INTEGER NOT NULL)',
          ),
        ),
      );
      await old.insert('notification_authorization', {
        'slot': 1,
        'user_id': '100',
        'installation_id': 'installation-v1',
        'active': 1,
      });
      await old.close();
      final upgraded = NotificationSessionStore(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      try {
        expect(
          await upgraded.matches(
            userId: '100',
            installationId: 'installation-v1',
          ),
          isTrue,
        );
        final preferences = await upgraded.readPreferences('100');
        expect(
          NotificationPayload.supportedTypes.every(preferences.allows),
          isTrue,
        );
      } finally {
        await databaseFactoryFfi.deleteDatabase(oldPath);
      }
    },
  );

  test(
    'both session validation paths suppress delivery after a local opt-out',
    () async {
      final id = await installation();
      final message = NotificationPayload.tryParse(data(id))!;
      final foregroundValidator = NotificationSessionValidator(
        store: foreground,
        activeSessionCheck: (_) => auth.isLoggedIn,
      );
      expect(await foregroundValidator.canDisplay(message), isTrue);
      expect(await validator.canDisplay(message), isTrue);

      await save(NotificationPreference.master, false);
      expect(await foregroundValidator.canDisplay(message), isFalse);
      expect(await validator.canDisplay(message), isFalse);

      await save(NotificationPreference.newTasks, false);
      await save(NotificationPreference.master, true);
      final replacement = await installation();
      expect(replacement, isNot(id));
      expect(await validator.canDisplay(message), isFalse);
      expect(
        await validator.canDisplay(
          NotificationPayload.tryParse(data(replacement))!,
        ),
        isFalse,
      );
      expect(
        await validator.canDisplay(
          NotificationPayload.tryParse({
            ...data(replacement),
            'type': 'OVERDUE',
          })!,
        ),
        isTrue,
      );
    },
  );

  test(
    'serializes independent preference writes without losing either category change',
    () async {
      final gen = auth.sessionGeneration;
      final result = await Future.wait([
        save(NotificationPreference.dueSoon, false),
        background.writePreference(
          userId: '100',
          preference: NotificationPreference.overdue,
          enabled: false,
          isCurrent: () => auth.isCurrentSession(gen),
        ),
      ]);
      expect(result, everyElement(isNotNull));
      final saved = await foreground.readPreferences('100');
      expect(saved.pushEnabled, isTrue);
      expect(saved.allows('DUE_SOON'), isFalse);
      expect(saved.allows('OVERDUE'), isFalse);
    },
  );

  test(
    're-enable atomically replaces registration authorization and retains category settings',
    () async {
      final generation = auth.sessionGeneration;
      final session = (await foreground.restore(
        userId: '100',
        generation: generation,
      ))!;
      await save(NotificationPreference.dueSoon, false);
      await save(NotificationPreference.master, false);

      expect(await background.canRegister(session), isFalse);
      await save(NotificationPreference.master, true);
      final replacement = (await background.restore(
        userId: '100',
        generation: generation,
      ))!;

      expect(replacement.installationId, isNot(session.installationId));
      expect(await foreground.canRegister(session), isFalse);
      expect(await foreground.canRegister(replacement), isTrue);
      expect(
        (await foreground.readPreferences('100')).allows('DUE_SOON'),
        isFalse,
      );
      await save(NotificationPreference.master, true);
      expect(await installation(), replacement.installationId);
    },
  );

  test('rolls back a setting if the session changes before commit', () async {
    await save(NotificationPreference.newTasks, false);
    var guards = 0;
    final result = await foreground.writePreference(
      userId: '100',
      preference: NotificationPreference.master,
      enabled: false,
      isCurrent: () => ++guards <= 2,
    );

    expect(result, isNull);
    final persisted = await background.readPreferences('100');
    expect(persisted.pushEnabled, isTrue);
    expect(persisted.enabled(NotificationPreference.newTasks), isFalse);
  });

  test('drops a queued setting write from a superseded session', () async {
    final db = await databaseFactoryFfi.openDatabase(path);
    final holding = Completer<void>();
    final release = Completer<void>();
    final blocker = db.transaction((_) async {
      holding.complete();
      await release.future;
    }, exclusive: true);
    await holding.future;
    final stale = save(NotificationPreference.master, false);
    final logout = auth.logout();
    release.complete();
    await blocker;

    expect(await stale, isNull);
    await logout;
    expect((await foreground.readPreferences('100')).pushEnabled, isTrue);
  });

  test('an empty authorization database has no matching session', () async {
    final emptyPath = '${directory.path}/empty.db';
    final empty = NotificationSessionStore(
      factory: databaseFactoryFfi,
      databasePath: emptyPath,
    );
    try {
      expect(await empty.restore(userId: '100', generation: 1), isNull);
      expect(
        await empty.matches(
          userId: '100',
          installationId: await installation(),
        ),
        isFalse,
      );
    } finally {
      await databaseFactoryFfi.deleteDatabase(emptyPath);
    }
  });

  test(
    'rejects malformed or empty persisted installation identifiers',
    () async {
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final invalid in ['', ' ', List.filled(129, 'x').join()]) {
        await db.update('notification_authorization', {
          'installation_id': invalid,
        });
        expect(await foreground.restore(userId: '100', generation: 1), isNull);
        expect(
          await foreground.matches(userId: '100', installationId: invalid),
          isFalse,
        );
      }
    },
  );

  test(
    'another account cannot restore or match the stored installation',
    () async {
      final existing = await installation();
      expect(await foreground.restore(userId: '200', generation: 1), isNull);
      expect(
        await foreground.matches(userId: '200', installationId: existing),
        isFalse,
      );
      expect(
        await validator.canDisplay(
          NotificationPayload.tryParse({
            ...data(existing),
            'recipientUserId': '200',
          })!,
        ),
        isFalse,
      );
    },
  );

  test(
    'a fresh authorization database rejects a legacy installation',
    () async {
      final oldId = await installation();
      auth.dispose();
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.close();
      path = '${directory.path}/new-authorization.db';
      foreground = openStore();
      auth = createAuth(foreground);
      final newValidator = NotificationSessionValidator(store: foreground);
      final oldMessage = NotificationPayload.tryParse(data(oldId))!;

      expect(await newValidator.canDisplay(oldMessage), isFalse);
      await auth.autoLogin();

      expect(await installation(), isNot(oldId));
      expect(await newValidator.canDisplay(oldMessage), isFalse);
    },
  );

  test('restores the same installation after reopening the database', () async {
    final original = await installation();
    auth.dispose();
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.close();
    foreground = openStore();
    auth = createAuth(foreground);
    await auth.autoLogin();

    expect(await installation(), original);
    expect(
      await validator.canDisplay(NotificationPayload.tryParse(data(original))!),
      isTrue,
    );
  });

  test(
    'same-account login rotates the identity and rejects old messages',
    () async {
      final oldId = await installation();
      final oldMessage = NotificationPayload.tryParse(data(oldId))!;
      expect(await validator.canDisplay(oldMessage), isTrue);
      await login();

      final newId = await installation();
      expect(newId, isNot(oldId));
      expect(await validator.canDisplay(oldMessage), isFalse);
      expect(
        await validator.canDisplay(NotificationPayload.tryParse(data(newId))!),
        isTrue,
      );
    },
  );

  test('failed cleanup cannot leave an authorization active', () async {
    final oldId = await installation();
    final oldMessage = NotificationPayload.tryParse(data(oldId))!;
    final cleanupStarted = Completer<void>();
    final cleanupResult = Completer<void>();
    auth.configureNotificationCleanup((_, _) {
      cleanupStarted.complete();
      return cleanupResult.future;
    });

    final logout = auth.logout();
    await cleanupStarted.future;
    expect(await validator.canDisplay(oldMessage), isFalse);
    expect(
      await background.matches(userId: '100', installationId: oldId),
      isFalse,
    );
    cleanupResult.completeError(StateError('Cleanup failed'));
    await logout;

    expect(
      await background.matches(userId: '100', installationId: oldId),
      isFalse,
    );
  });

  test('logout while processing prevents platform display', () async {
    final permission = _Permission();
    final local = _LocalNotifications();
    final deduplication = NotificationDeduplicationStore(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/deduplication.db',
    );
    addTearDown(deduplication.close);
    final handler = NotificationMessageHandler(
      validator: validator,
      deduplication: deduplication,
      tokens: permission,
      localNotifications: local,
      showAuthorized: local.show,
    );
    final pending = handler.handle(data(await installation()));
    await permission.entered.future;
    await auth.logout();
    permission.release.complete(true);

    expect(await pending, NotificationHandlingResult.invalidSession);
    expect(local.shown, 0);
  });

  test(
    'an exclusive SQLite display lock excludes independent connections',
    () async {
      final independent = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      final foregroundDb = await databaseFactoryFfi.openDatabase(path);
      await independent.execute('PRAGMA busy_timeout = 0');
      try {
        await foregroundDb.transaction((_) async {
          await expectLater(
            independent.update('notification_authorization', {'active': 0}),
            throwsA(isA<DatabaseException>()),
          );
        }, exclusive: true);
        expect(
          await independent.update('notification_authorization', {'active': 0}),
          1,
        );
      } finally {
        await independent.close();
      }
    },
  );

  test(
    'invalidating waits for an in-flight display and blocks subsequent displays',
    () async {
      final oldMessage = NotificationPayload.tryParse(
        data(await installation()),
      )!;
      final entered = Completer<void>();
      final release = Completer<bool>();
      final cleanupStarted = Completer<void>();
      auth.configureNotificationCleanup((_, _) async {
        cleanupStarted.complete();
      });

      final db = await databaseFactoryFfi.openDatabase(path);
      final pending = db.transaction((transaction) async {
        final rows = await transaction.query(
          'notification_authorization',
          where: 'active = ? AND installation_id = ?',
          whereArgs: [1, oldMessage.installationId],
        );
        expect(rows, hasLength(1));
        entered.complete();
        return release.future;
      }, exclusive: true);
      await entered.future;
      final logout = auth.logout();
      await pumpEventQueue();
      expect(auth.isLoggedIn, isFalse);
      expect(cleanupStarted.isCompleted, isFalse);

      release.complete(true);
      expect(await pending, isTrue);
      await logout;
      expect(cleanupStarted.isCompleted, isTrue);
      expect(await validator.canDisplay(oldMessage), isFalse);
    },
  );

  test(
    'failed revocation clears the authentication gate and blocks switching',
    () async {
      final oldId = await installation();
      auth.configureNotificationAuthorization(
        revoke: () async => throw StateError('Storage unavailable'),
        authorize: (_, _, _) async => fail('Must not authorize a new session'),
      );

      await expectLater(login(), throwsStateError);

      final oldMessage = NotificationPayload.tryParse(data(oldId))!;
      expect(auth.isLoggedIn, isFalse);
      expect(await validator.canDisplay(oldMessage), isFalse);
    },
  );

  test(
    'closes the durable auth gate before waiting for SQLite revocation',
    () async {
      final oldId = await installation();
      final revoking = Completer<void>();
      final waitingForWrite = Completer<void>();
      auth.configureNotificationAuthorization(
        revoke: () async {
          revoking.complete();
          await waitingForWrite.future;
          await foreground.revoke();
        },
        authorize: (_, _, _) async {},
      );

      final logout = auth.logout();
      await revoking.future;
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString('userId'), isNull);
      expect(
        await background.matches(userId: '100', installationId: oldId),
        isTrue,
      );
      expect(
        await validator.canDisplay(NotificationPayload.tryParse(data(oldId))!),
        isFalse,
      );
      waitingForWrite.complete();
      await logout;
    },
  );

  test(
    'does not publish an authenticated user while creating authorization',
    () async {
      await auth.logout();
      final creating = Completer<void>();
      final resume = Completer<void>();
      auth.configureNotificationAuthorization(
        revoke: foreground.revoke,
        authorize: (_, _, _) async {
          creating.complete();
          await resume.future;
        },
      );
      final signingIn = login();
      await creating.future;

      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString('userId'), isNull);
      expect(prefs.getString('accessToken'), 'access');
      expect(auth.isLoggedIn, isFalse);

      resume.complete();
      await signingIn;
      expect(prefs.getString('userId'), '100');
      expect(auth.isLoggedIn, isTrue);
    },
  );

  test(
    'restart does not reactivate a revoked row with stale credentials',
    () async {
      final old = await installation();
      await foreground.revoke();
      auth.dispose();
      auth = createAuth(openStore());
      await auth.autoLogin();

      expect(
        await background.matches(userId: '100', installationId: old),
        isFalse,
      );
      expect(
        await foreground.restore(
          userId: '100',
          generation: auth.sessionGeneration,
        ),
        isNull,
      );
    },
  );
}
