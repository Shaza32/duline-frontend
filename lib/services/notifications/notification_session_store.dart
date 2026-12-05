import 'package:sqflite/sqflite.dart';

import 'notification_preferences.dart';
import 'notification_session.dart';

class _PreferenceSessionChanged implements Exception {}

class NotificationSessionStore {
  static const _table = 'notification_authorization';
  static const _slot = 1;
  static const _preferencesTable = 'notification_preferences';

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
        version: 2,
        // An independent Flutter engine can open the same native handle.
        // Its first open must never roll back a live transaction.
        rollbackActiveTransactionOnOpen: false,
        onCreate: (db, _) async {
          await db.execute("""
          CREATE TABLE IF NOT EXISTS notification_authorization (
            slot INTEGER PRIMARY KEY CHECK (slot = 1),
            user_id TEXT,
            installation_id TEXT,
            active INTEGER NOT NULL CHECK (active IN (0, 1))
          )
          """);
          await _createPreferences(db);
        },
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _createPreferences(db);
        },
      ),
    );
  }

  Future<void> _createPreferences(Database db) {
    return db.execute("""
      CREATE TABLE IF NOT EXISTS notification_preferences (
        user_id TEXT PRIMARY KEY NOT NULL,
        master INTEGER NOT NULL DEFAULT 1 CHECK (master IN (0, 1)),
        new_tasks INTEGER NOT NULL DEFAULT 1 CHECK (new_tasks IN (0, 1)),
        task_changes INTEGER NOT NULL DEFAULT 1 CHECK (task_changes IN (0, 1)),
        due_soon INTEGER NOT NULL DEFAULT 1 CHECK (due_soon IN (0, 1)),
        overdue INTEGER NOT NULL DEFAULT 1 CHECK (overdue IN (0, 1))
      )
    """);
  }

  Future<NotificationPreferences> readPreferences(String userId) async {
    return _readPreferences(await _open(), userId);
  }

  Future<NotificationPreferences> _readPreferences(
    DatabaseExecutor db,
    String userId,
  ) async {
    final rows = await db.query(
      _preferencesTable,
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    final row = rows.singleOrNull;
    return row == null
        ? const NotificationPreferences.defaults()
        : NotificationPreferences.fromRow(row);
  }

  Future<NotificationPreferences?> writePreference({
    required String userId,
    required NotificationPreference preference,
    required bool enabled,
    required bool Function() isCurrent,
  }) async {
    final db = await _open();
    try {
      return await db.transaction((txn) async {
        final current = _session(
          await _read(txn),
          userId: userId,
          generation: 0,
          active: true,
        );
        if (current == null || !isCurrent()) return null;

        final previous = await _readPreferences(txn, userId);
        if (!isCurrent()) return null;

        final updated = await txn.update(
          _preferencesTable,
          {preference.column: enabled ? 1 : 0},
          where: 'user_id = ?',
          whereArgs: [userId],
        );
        if (updated == 0) {
          if (!isCurrent()) return null;
          await txn.insert(_preferencesTable, {
            'user_id': userId,
            preference.column: enabled ? 1 : 0,
          });
        }
        if (preference == NotificationPreference.master &&
            enabled &&
            !previous.pushEnabled) {
          if (!isCurrent()) throw _PreferenceSessionChanged();

          // A timed-out unregister can still reach the server. It must only
          // affect the disabled installation, even after re-registration.
          final replacement = NotificationSession.create(
            userId: userId,
            generation: 0,
          );
          await txn.update(
            _table,
            {'installation_id': replacement.installationId},
            where: 'slot = ?',
            whereArgs: [_slot],
          );
        }

        final preferences = await _readPreferences(txn, userId);
        if (!isCurrent()) throw _PreferenceSessionChanged();
        return preferences;
      }, exclusive: true);
    } on _PreferenceSessionChanged {
      return null;
    }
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

  Future<bool> canRegister(NotificationSession session) async {
    final db = await _open();
    final rows = await db.rawQuery(
      'SELECT 1 FROM $_table a '
      'LEFT JOIN $_preferencesTable p ON p.user_id = a.user_id '
      'WHERE a.slot = ? AND a.active = 1 AND a.user_id = ? '
      'AND a.installation_id = ? AND (p.user_id IS NULL OR p.master = 1)',
      [_slot, session.userId, session.installationId],
    );
    return rows.isNotEmpty;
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
