import 'package:sqflite/sqflite.dart';

import 'notification_session.dart';

class NotificationSessionStore {
  static const _table = 'notification_authorization';
  static const _slot = 1;

  final DatabaseFactory? _factory;
  final String? _databasePath;

  NotificationSessionStore({DatabaseFactory? factory, String? databasePath})
    : _factory = factory,
      _databasePath = databasePath;

  Future<Database> _open() async {
    final factory = _factory ?? databaseFactory;
    final path =
        _databasePath ??
        '${await factory.getDatabasesPath()}/duline_notification_authorization.db';
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        // An independent Flutter engine can open the same native handle.
        // Its first open must never roll back a live transaction.
        rollbackActiveTransactionOnOpen: false,
        onCreate: (db, _) => db.execute("""
          CREATE TABLE IF NOT EXISTS notification_authorization (
            slot INTEGER PRIMARY KEY CHECK (slot = 1),
            user_id TEXT,
            installation_id TEXT,
            active INTEGER NOT NULL CHECK (active IN (0, 1))
          )
        """),
      ),
    );
  }

  Future<Map<String, Object?>?> _read(DatabaseExecutor db) async {
    final rows = await db.query(_table, where: 'slot = ?', whereArgs: [_slot]);
    return rows.singleOrNull;
  }

  NotificationSession? _session(
    Map<String, Object?>? row, {
    required String userId,
    required int generation,
    required bool active,
  }) {
    final installationId = row?['installation_id'];
    if (row?['active'] != (active ? 1 : 0) ||
        row?['user_id'] != userId ||
        installationId is! String ||
        installationId.trim().isEmpty ||
        installationId.length > 128) {
      return null;
    }
    return NotificationSession(
      userId: userId,
      installationId: installationId,
      generation: generation,
    );
  }

  Future<void> authorize({
    required String userId,
    required int generation,
    required bool restoring,
    required bool Function() isCurrent,
  }) async {
    final db = await _open();
    await db.transaction((txn) async {
      // On restart, keep the current row, including a durable revocation.
      // An absent row is a first launch with this authorization store.
      if (restoring && await _read(txn) != null) return;
      if (!isCurrent()) return;

      final session = NotificationSession.create(
        userId: userId,
        generation: generation,
      );
      await txn.insert(_table, {
        'slot': _slot,
        'user_id': userId,
        'installation_id': session.installationId,
        'active': 1,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }, exclusive: true);
  }

  Future<NotificationSession?> restore({
    required String userId,
    required int generation,
  }) async {
    final db = await _open();
    return _session(
      await _read(db),
      userId: userId,
      generation: generation,
      active: true,
    );
  }

  Future<NotificationSession?> restoreRevoked(String userId) async {
    final db = await _open();
    return _session(
      await _read(db),
      userId: userId,
      generation: 0,
      active: false,
    );
  }

  Future<bool> matches({
    required String userId,
    required String installationId,
  }) async {
    final session = await restore(userId: userId, generation: 0);
    return session?.installationId == installationId;
  }

  Future<void> revoke() async {
    final db = await _open();
    await db.transaction((txn) async {
      final updated = await txn.update(_table, {'active': 0});
      if (updated == 0) {
        await txn.insert(_table, {'slot': _slot, 'active': 0});
      }
    }, exclusive: true);
  }
}
