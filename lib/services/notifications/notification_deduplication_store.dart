import 'package:sqflite/sqflite.dart';

import 'notification_payload.dart';

class NotificationDeduplicationStore {
  static const databaseName = 'duline_notifications.db';
  static const tableName = 'processed_notifications';

  static const retention = Duration(days: 7);
  static const maxEntries = 1000;

  final DatabaseFactory? _factory;
  final String? _databasePath;
  final DateTime Function() _now;

  Future<Database>? _opening;

  NotificationDeduplicationStore({
    DatabaseFactory? factory,
    String? databasePath,
    DateTime Function()? now,
  }) : _factory = factory,
       _databasePath = databasePath,
       _now = now ?? DateTime.now;

  Future<Database> _open() async {
    final factory = _factory ?? databaseFactory;

    final path =
        _databasePath ?? '${await factory.getDatabasesPath()}/$databaseName';

    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute("""
            CREATE TABLE processed_notifications (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              user_id TEXT NOT NULL,
              installation_id TEXT NOT NULL,
              notification_id TEXT NOT NULL,
              processed_at INTEGER NOT NULL,
              UNIQUE (
                user_id,
                installation_id,
                notification_id
              )
            )
          """);

          await db.execute("""
            CREATE INDEX idx_processed_at
            ON processed_notifications(processed_at)
          """);
        },
      ),
    );
  }

  Future<Database> _database() async {
    final opening = _opening ??= _open();

    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) {
        _opening = null;
      }

      rethrow;
    }
  }

  Future<bool> claim(NotificationPayload payload) async {
    try {
      final db = await _database();

      return await db.transaction((txn) async {
        final now = _now().millisecondsSinceEpoch;

        final cutoff = now - retention.inMilliseconds;

        // Remove expired notification identifiers.
        await txn.delete(
          tableName,
          where: 'processed_at < ?',
          whereArgs: [cutoff],
        );

        // The unique constraint makes this claim atomic.
        await txn.rawInsert(
          """
          INSERT OR IGNORE INTO processed_notifications (
            user_id,
            installation_id,
            notification_id,
            processed_at
          )
          VALUES (?, ?, ?, ?)
        """,
          [
            payload.recipientUserId,
            payload.installationId,
            payload.notificationId,
            now,
          ],
        );

        final result = await txn.rawQuery('SELECT changes() AS affected');

        final inserted = result.single['affected'] == 1;

        if (!inserted) {
          return false;
        }

        // Keep only the most recent records.
        await txn.rawDelete(
          """
          DELETE FROM processed_notifications
          WHERE id IN (
            SELECT id
            FROM processed_notifications
            ORDER BY processed_at DESC, id DESC
            LIMIT -1 OFFSET ?
          )
        """,
          [maxEntries],
        );

        return true;
      });
    } catch (_) {
      // Fail closed when persistent storage is unavailable.
      return false;
    }
  }

  Future<void> clear() async {
    final db = await _database();

    await db.delete(tableName);
  }

  Future<void> close() async {
    final opening = _opening;

    _opening = null;

    if (opening != null) {
      final db = await opening;

      await db.close();
    }
  }
}
