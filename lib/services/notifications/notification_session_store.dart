import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'notification_authorization_secret.dart';
import 'notification_preferences.dart';
import 'notification_session.dart';

class _PreferenceSessionChanged implements Exception {}

class PendingNotificationRevocation {
  final String userId;
  final String installationId;
  final Uint8List? sealedSecret;

  const PendingNotificationRevocation({
    required this.userId,
    required this.installationId,
    required this.sealedSecret,
  });
}

class NotificationSessionStore {
  static const _table = 'notification_authorization';
  static const _slot = 1;
  static const _preferencesTable = 'notification_preferences';
  static const _pendingTable = 'pending_notification_revocations';

  final DatabaseFactory? _factory;
  final String? _databasePath;

  final bool createManagedAuthorizations;
  final NotificationSecretVault? secretVault;

  NotificationSessionStore({
    DatabaseFactory? factory,
    String? databasePath,
    this.createManagedAuthorizations = false,
    this.secretVault,
  }) : _factory = factory,
       _databasePath = databasePath;

  Future<Database> _open() async {
    final factory = _factory ?? databaseFactory;
    final path =
        _databasePath ??
        '${await factory.getDatabasesPath()}/duline_notification_authorization.db';
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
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
          await _addRevocations(db);
        },
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _createPreferences(db);
          if (oldVersion < 3) await _addRevocations(db);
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

  Future<void> _addRevocations(Database db) async {
    await db.execute('ALTER TABLE $_table ADD COLUMN sealed_secret BLOB');
    await db.execute(
      'ALTER TABLE $_table ADD COLUMN registration_revision INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute("""
      CREATE TABLE $_pendingTable (
        installation_id TEXT PRIMARY KEY NOT NULL,
        user_id TEXT NOT NULL,
        sealed_secret BLOB
      )
    """);
    await db.execute("""
      INSERT INTO $_pendingTable (installation_id, user_id)
      SELECT installation_id, user_id FROM $_table
      WHERE active = 0 AND installation_id IS NOT NULL AND user_id IS NOT NULL
    """);
  }

  Future<void> _enqueueRevocation(
    DatabaseExecutor db,
    Map<String, Object?>? row,
  ) async {
    final id = row?['installation_id'];
    final userId = row?['user_id'];
    if (id is! String || userId is! String) return;
    if (NotificationAuthorizationSecret.isManaged(id) &&
        row?['sealed_secret'] == null)
      return;
    await db.insert(_pendingTable, {
      'installation_id': id,
      'user_id': userId,
      'sealed_secret': row?['sealed_secret'],
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<PendingNotificationRevocation>> pendingRevocations() async {
    final db = await _open();
    return (await db.query(_pendingTable, orderBy: 'rowid')).map((row) {
      return PendingNotificationRevocation(
        userId: row['user_id']! as String,
        installationId: row['installation_id']! as String,
        sealedSecret: row['sealed_secret'] as Uint8List?,
      );
    }).toList();
  }

  Future<void> acknowledgeRevocation(
    PendingNotificationRevocation pending,
  ) async {
    final db = await _open();
    await db.delete(
      _pendingTable,
      where: 'installation_id = ? AND user_id = ?',
      whereArgs: [pending.installationId, pending.userId],
    );
  }

  Future<String> openRevocationSecret(String id, Uint8List? sealed) async {
    if (sealed == null || secretVault == null) {
      throw StateError('Authorization secret unavailable');
    }
    // Platform message replies can be read-only views. Own the buffer we wipe.
    final secret = Uint8List.fromList(await secretVault!.open(id, sealed));
    try {
      if (NotificationAuthorizationSecret.installationId(secret) != id) {
        throw StateError('Authorization secret mismatch');
      }
      return NotificationAuthorizationSecret.hex(secret);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  Future<Map<String, Object?>> _newAuthorization(
    String userId, {
    bool forceManaged = false,
  }) async {
    if (!createManagedAuthorizations && !forceManaged) {
      return {
        'user_id': userId,
        'installation_id': NotificationSession.create(
          userId: userId,
          generation: 0,
        ).installationId,
        'sealed_secret': null,
        'registration_revision': 0,
      };
    }
    final vault = secretVault;
    if (vault == null)
      throw StateError('Authorization secret vault unavailable');
    final secret = NotificationAuthorizationSecret.generate();
    try {
      final id = NotificationAuthorizationSecret.installationId(secret);
      return {
        'user_id': userId,
        'installation_id': id,
        'sealed_secret': await vault.seal(id, secret),
        'registration_revision': 0,
      };
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  Future<Map<String, Object?>?> _managedRow(
    DatabaseExecutor db,
    NotificationSession session,
  ) async {
    final rows = await db.rawQuery(
      'SELECT a.sealed_secret, a.registration_revision FROM $_table a '
      'LEFT JOIN $_preferencesTable p ON p.user_id = a.user_id '
      'WHERE a.slot = ? AND a.active = 1 AND a.user_id = ? '
      'AND a.installation_id = ? AND a.sealed_secret IS NOT NULL '
      'AND (p.user_id IS NULL OR p.master = 1)',
      [_slot, session.userId, session.installationId],
    );
    return rows.singleOrNull;
  }

  Future<String> reservationSecret(NotificationSession session) async {
    final row = await _managedRow(await _open(), session);
    if (row == null) throw StateError('Notification authorization changed');
    return openRevocationSecret(
      session.installationId,
      row['sealed_secret'] as Uint8List?,
    );
  }

  Future<int?> nextRegistrationRevision(
    NotificationSession session, {
    required bool Function() isCurrent,
  }) async {
    final db = await _open();
    return db.transaction((txn) async {
      final row = await _managedRow(txn, session);
      if (row == null || !isCurrent()) return null;
      final previous = row['registration_revision']! as int;
      if (previous == 0x7fffffffffffffff) {
        throw StateError('Registration revision exhausted');
      }
      final revision = previous + 1;
      await txn.update(
        _table,
        {'registration_revision': revision},
        where: 'slot = ?',
        whereArgs: [_slot],
      );
      return revision;
    }, exclusive: true);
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
        final row = await _read(txn);
        final current = _session(
          row,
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

          await _enqueueRevocation(txn, row);
          final replacement = await _newAuthorization(
            userId,
            forceManaged: NotificationAuthorizationSecret.isManaged(
              current.installationId,
            ),
          );
          if (!isCurrent()) throw _PreferenceSessionChanged();
          await txn.update(
            _table,
            replacement,
            where: 'slot = ?',
            whereArgs: [_slot],
          );
        } else if (preference == NotificationPreference.master &&
            !enabled &&
            previous.pushEnabled &&
            NotificationAuthorizationSecret.isManaged(current.installationId)) {
          await _enqueueRevocation(txn, row);
          await txn.update(
            _table,
            {'sealed_secret': null},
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
      final previous = await _read(txn);
      if (restoring && previous != null) return;
      if (!isCurrent()) return;

      final previousId = previous?['installation_id'];
      final replacement = await _newAuthorization(
        userId,
        forceManaged:
            previousId is String &&
            NotificationAuthorizationSecret.isManaged(previousId),
      );
      if (!isCurrent()) return;
      if (previous?['active'] == 1) await _enqueueRevocation(txn, previous);
      await txn.insert(_table, {
        'slot': _slot,
        ...replacement,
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
      final previous = await _read(txn);
      if (previous?['active'] == 1) await _enqueueRevocation(txn, previous);
      final updated = await txn.update(_table, {
        'active': 0,
        'sealed_secret': null,
      });
      if (updated == 0) {
        await txn.insert(_table, {'slot': _slot, 'active': 0});
      }
    }, exclusive: true);
  }
}
