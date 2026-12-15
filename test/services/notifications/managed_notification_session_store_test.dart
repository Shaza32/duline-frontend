import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/services/notifications/notification_authorization_secret.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Vault extends NotificationSecretVault {
  _Vault() : super(scope: 'https://example.invalid');

  @override
  Future<Uint8List> seal(String id, Uint8List secret) async =>
      Uint8List.fromList(secret.map((byte) => byte ^ 0xff).toList());

  @override
  Future<Uint8List> open(String id, Uint8List sealed) => seal(id, sealed);
}

void main() {
  late Directory directory;
  late String path;
  late NotificationSessionStore store;

  NotificationSessionStore open({bool managed = true}) =>
      NotificationSessionStore(
        factory: databaseFactoryFfi,
        databasePath: path,
        createManagedAuthorizations: managed,
        secretVault: _Vault(),
      );

  Future<void> authorize({String user = '100', bool restoring = false}) =>
      store.authorize(
        userId: user,
        generation: 1,
        restoring: restoring,
        isCurrent: () => true,
      );

  setUp(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('notification_007_');
    path = '${directory.path}/authorization.db';
    store = open();
  });

  tearDown(() async {
    if (await directory.exists()) {
      if (await databaseFactoryFfi.databaseExists(path)) {
        await databaseFactoryFfi.deleteDatabase(path);
      }
      await directory.delete(recursive: true);
    }
  });

  test(
    'upgrades v2 without replacing a valid legacy installation or preferences',
    () async {
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(version: 2),
      );
      await old.execute(
        'CREATE TABLE notification_authorization (slot INTEGER PRIMARY KEY, user_id TEXT, installation_id TEXT, active INTEGER NOT NULL)',
      );
      await old.execute(
        'INSERT INTO notification_authorization VALUES (1, ?, ?, 1)',
        ['100', 'existing-legacy-id'],
      );
      await old.execute(
        'CREATE TABLE notification_preferences (user_id TEXT PRIMARY KEY, master INTEGER, new_tasks INTEGER, task_changes INTEGER, due_soon INTEGER, overdue INTEGER)',
      );
      await old.execute(
        'INSERT INTO notification_preferences VALUES (?, 1, 0, 1, 0, 1)',
        ['100'],
      );
      await old.close();

      await authorize(restoring: true);
      final restored = await store.restore(userId: '100', generation: 2);
      expect(restored!.installationId, 'existing-legacy-id');
      expect((await store.readPreferences('100')).allows('NEW_TASK'), isFalse);
      expect(await store.pendingRevocations(), isEmpty);
    },
  );

  test(
    'offline revoke persists sealed cleanup through restart and account switch',
    () async {
      await authorize();
      final before = (await store.restore(userId: '100', generation: 1))!;
      final secret = await store.reservationSecret(before);
      await store.revoke();
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.close();
      store = open();
      expect(await store.restore(userId: '100', generation: 2), isNull);

      await authorize(user: '200');
      final after = (await store.restore(userId: '200', generation: 3))!;
      final pending = (await store.pendingRevocations()).single;
      expect(pending.userId, '100');
      expect(pending.installationId, before.installationId);
      expect(
        NotificationAuthorizationSecret.hex(pending.sealedSecret!),
        isNot(secret),
      );
      expect(
        await store.openRevocationSecret(
          pending.installationId,
          pending.sealedSecret,
        ),
        secret,
      );
      await store.acknowledgeRevocation(pending);
      expect(await store.pendingRevocations(), isEmpty);
      expect(await store.canRegister(after), isTrue);
    },
  );

  test(
    'retains increasing revisions after closing and reopening the database',
    () async {
      await authorize();
      final session = (await store.restore(userId: '100', generation: 1))!;
      expect(
        await store.nextRegistrationRevision(session, isCurrent: () => true),
        1,
      );
      expect(
        await store.nextRegistrationRevision(session, isCurrent: () => false),
        isNull,
      );
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.close();
      store = open();
      await authorize(restoring: true);
      expect(
        await store.reservationSecret(session),
        matches(r'^[0-9a-f]{64}$'),
      );
      final revisions = await Future.wait(
        List.generate(
          2,
          (_) => store.nextRegistrationRevision(session, isCurrent: () => true),
        ),
      );
      expect(revisions, unorderedEquals([2, 3]));
    },
  );

  test(
    'preference changes and re-login never reactivate a managed authorization',
    () async {
      await authorize();
      final first = (await store.restore(userId: '100', generation: 1))!;
      Future<void> master(bool enabled) => store.writePreference(
        userId: '100',
        preference: NotificationPreference.master,
        enabled: enabled,
        isCurrent: () => true,
      );
      await master(false);
      expect(await store.canRegister(first), isFalse);
      expect(
        (await store.pendingRevocations()).single.installationId,
        first.installationId,
      );
      store = open(managed: false);
      await master(true);
      final second = (await store.restore(userId: '100', generation: 2))!;
      expect(second.installationId, isNot(first.installationId));
      expect(
        NotificationAuthorizationSecret.isManaged(second.installationId),
        isTrue,
      );
      await store.revoke();
      await authorize();
      final third = (await store.restore(userId: '100', generation: 3))!;
      expect(
        NotificationAuthorizationSecret.isManaged(third.installationId),
        isTrue,
      );
      expect(
        await store.nextRegistrationRevision(first, isCurrent: () => true),
        isNull,
      );
      expect(
        (await store.pendingRevocations()).map((entry) => entry.installationId),
        unorderedEquals([first.installationId, second.installationId]),
      );
    },
  );

  test('failed queue write rolls back local revocation', () async {
    await authorize();
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.execute("""
      CREATE TRIGGER reject_revocation BEFORE INSERT ON pending_notification_revocations
      BEGIN SELECT RAISE(ABORT, 'fixture failure'); END
    """);
    await expectLater(store.revoke(), throwsA(isA<DatabaseException>()));
    expect(await store.restore(userId: '100', generation: 1), isNotNull);
    expect(await store.pendingRevocations(), isEmpty);
  });
}
