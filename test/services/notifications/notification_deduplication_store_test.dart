import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:planning_app/services/notifications/notification_payload.dart';
import 'package:planning_app/services/notifications/notification_deduplication_store.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late NotificationDeduplicationStore store;
  late DateTime now;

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

  NotificationDeduplicationStore createStore() {
    return NotificationDeduplicationStore(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
      now: () => now,
    );
  }

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'duline_notification_test_',
    );

    databasePath = '${directory.path}/notifications.db';

    now = DateTime.utc(2026, 12, 5);

    store = createStore();
  });

  tearDown(() async {
    await store.close();

    await databaseFactoryFfi.deleteDatabase(databasePath);

    await directory.delete(recursive: true);
  });

  test('accepts a new notification', () async {
    expect(await store.claim(payload()), isTrue);
  });

  test('rejects duplicate notification', () async {
    expect(await store.claim(payload()), isTrue);
    expect(await store.claim(payload()), isFalse);
  });

  test('accepts different notification identifiers', () async {
    expect(await store.claim(payload(id: '1')), isTrue);
    expect(await store.claim(payload(id: '2')), isTrue);
  });

  test('separates notification history by account', () async {
    expect(await store.claim(payload(userId: '100')), isTrue);

    expect(await store.claim(payload(userId: '200')), isTrue);
  });

  test('separates notification history by installation', () async {
    expect(
      await store.claim(payload(installationId: 'installation-a')),
      isTrue,
    );

    expect(
      await store.claim(payload(installationId: 'installation-b')),
      isTrue,
    );
  });

  test('preserves history after closing database', () async {
    expect(await store.claim(payload()), isTrue);

    await store.close();

    store = createStore();

    expect(await store.claim(payload()), isFalse);
  });

  test('atomically claims concurrent duplicates', () async {
    final results = await Future.wait(
      List.generate(20, (_) => store.claim(payload())),
    );

    expect(results.where((value) => value), hasLength(1));
  });

  test('prevents duplicates across store instances', () async {
    final stores = List.generate(10, (_) => createStore());

    final results = await Future.wait(
      stores.map((instance) => instance.claim(payload())),
    );

    expect(results.where((value) => value), hasLength(1));

    // The factory shares the open database connection.
    // Close it once rather than closing every reference.
    await stores.first.close();
  });

  test('does not lose different concurrent notifications', () async {
    final results = await Future.wait(
      List.generate(20, (index) => store.claim(payload(id: '${index + 1}'))),
    );

    expect(results.every((value) => value), isTrue);
  });

  test('removes expired history', () async {
    await store.claim(payload());

    now = now.add(const Duration(days: 8));

    expect(await store.claim(payload()), isTrue);
  });

  test('retains recent history', () async {
    await store.claim(payload());

    now = now.add(const Duration(days: 6));

    expect(await store.claim(payload()), isFalse);
  });

  test('does not remove history when clock moves backwards', () async {
    await store.claim(payload());

    now = now.subtract(const Duration(hours: 1));

    expect(await store.claim(payload()), isFalse);
  });

  test('limits stored notification history', () async {
    await store.claim(payload(id: '1'));

    final db = await databaseFactoryFfi.openDatabase(databasePath);

    final batch = db.batch();

    for (var i = 2; i <= 1000; i++) {
      batch.insert(NotificationDeduplicationStore.tableName, {
        'user_id': '100',
        'installation_id': 'installation-100',
        'notification_id': '$i',
        'processed_at': now.millisecondsSinceEpoch,
      });
    }

    await batch.commit(noResult: true);

    now = now.add(const Duration(seconds: 1));

    expect(await store.claim(payload(id: '1001')), isTrue);

    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS count '
      'FROM processed_notifications',
    );

    expect(rows.single['count'], 1000);

    expect(await store.claim(payload(id: '1001')), isFalse);
  });

  test('clears notification history', () async {
    await store.claim(payload());

    await store.clear();

    expect(await store.claim(payload()), isTrue);
  });

  test('rejects claim when database cannot be opened', () async {
    final invalid = NotificationDeduplicationStore(
      factory: databaseFactoryFfi,
      databasePath: directory.path,
    );

    expect(await invalid.claim(payload()), isFalse);
    expect(await invalid.claimResult(payload()), NotificationClaim.unavailable);
  });

  test('rejects claim when database writes fail', () async {
    await store.claim(payload(id: '1'));

    final db = await databaseFactoryFfi.openDatabase(databasePath);

    await db.execute("""
      CREATE TRIGGER reject_notification_insert
      BEFORE INSERT ON processed_notifications
      BEGIN
        SELECT RAISE(ABORT, 'Simulated failure');
      END
    """);

    expect(await store.claim(payload(id: '2')), isFalse);
    expect(
      await store.claimResult(payload(id: '2')),
      NotificationClaim.unavailable,
    );
  });
}
