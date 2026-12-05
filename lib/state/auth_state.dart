import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/group_summary.dart';

class AuthState extends ChangeNotifier {
  int _sessionGeneration = 0;

  int get sessionGeneration => _sessionGeneration;

  bool isCurrentSession(int generation) {
    return isLoggedIn && _sessionGeneration == generation;
  }

  Future<void> _stateQueue = Future<void>.value();

  Future<void> _serializeState(Future<void> Function() operation) {
    final next = _stateQueue.then((_) => operation());

    _stateQueue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return next;
  }

  void _invalidateSession() {
    _sessionGeneration++;
    _firebaseCleanupPending = true;

    userId = null;
    email = null;
    name = null;

    accessToken = null;
    refreshToken = null;

    groups = [];

    avatarUrl = null;
    profileImagePath = null;

    // Notify listeners immediately when the session is invalidated.
    notifyListeners();
  }

  Future<void> Function()? _revokeNotificationAuthorization;
  Future<void> Function(String userId, int generation, bool restoring)?
  _authorizeNotifications;

  void configureNotificationAuthorization({
    required Future<void> Function() revoke,
    required Future<void> Function(
      String userId,
      int generation,
      bool restoring,
    )
    authorize,
  }) {
    _revokeNotificationAuthorization = revoke;
    _authorizeNotifications = authorize;
  }

  Future<bool> _revokeNotificationSession() async {
    final revoke = _revokeNotificationAuthorization;
    if (revoke == null) return true;

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      debugPrint('Persisted authentication unavailable during invalidation');
    }

    // Android commits legacy preferences synchronously on its worker. Closing
    // this gate first also covers a process death while SQLite is busy.
    final removedUser = await _removeCredential(prefs, _kUserId);
    try {
      await revoke();
      if (removedUser) return true;
    } catch (_) {
      debugPrint('Notification authorization could not be revoked');
    }

    final removedAccess = await _removeCredential(prefs, _kAccessToken);
    final removedRefresh = await _removeCredential(prefs, _kRefreshToken);
    if (!removedUser && !removedAccess && !removedRefresh) {
      throw StateError('Authentication could not be invalidated');
    }
    return false;
  }

  Future<bool> _removeCredential(SharedPreferences? prefs, String key) async {
    if (prefs == null) return false;
    try {
      return await prefs.remove(key);
    } catch (_) {
      return false;
    }
  }

  Future<void> _authorizeNotificationSession(
    String userId,
    int generation, {
    required bool restoring,
  }) async {
    try {
      await _authorizeNotifications?.call(userId, generation, restoring);
    } catch (_) {
      debugPrint('Notification authorization unavailable');
    }
  }

  Future<void> Function(String? userId, String? accessToken)?
  _notificationCleanup;

  void configureNotificationCleanup(
    Future<void> Function(String? userId, String? accessToken) callback,
  ) {
    _notificationCleanup = callback;
  }

  Future<void> _clearNotificationSession(
    String? previousUserId,
    String? previousAccessToken,
  ) async {
    final cleanup = _notificationCleanup;

    if (cleanup == null) return;

    try {
      await cleanup(previousUserId, previousAccessToken);
    } catch (_) {
      debugPrint('Notification session cleanup failed');
    }
  }

  Future<void> Function()? _firebaseSignOut;

  bool _firebaseCleanupPending = true;

  bool get firebaseCleanupPending => _firebaseCleanupPending;
  void configureFirebaseSignOut(Future<void> Function() callback) {
    _firebaseSignOut = callback;
  }

  Future<void> _clearFirebaseSession() async {
    _firebaseCleanupPending = true;

    final signOut = _firebaseSignOut;

    if (signOut == null) return;

    try {
      await signOut();

      _firebaseCleanupPending = false;
    } catch (_) {
      debugPrint('Firebase session cleanup failed');
    }
  }

  // ========= User =========
  String? userId;
  String? email;
  String? name;

  // ========= Tokens (JWT) =========
  String? accessToken;
  String? refreshToken;

  // ========= Groups =========
  List<GroupSummary> groups = [];

  // ========= Profile image =========
  String? profileImagePath;
  String? avatarUrl;

  // ========= SharedPreferences keys =========
  static const _kUserId = 'userId';
  static const _kEmail = 'email';
  static const _kName = 'name';
  static const _kAccessToken = 'accessToken';
  static const _kRefreshToken = 'refreshToken';
  static const _kProfileImagePath = 'profileImagePath';
  static const _kGroupsJson = 'groupsJson';
  static const _kAvatarUrl = 'avatarUrl';

  // ========= Legacy keys =========
  static const _kFamilyId = 'familyId';
  static const _kFamilyName = 'familyName';
  static const _kFamilyCode = 'familyCode';

  bool get isLoggedIn =>
      accessToken != null &&
      refreshToken != null &&
      accessToken!.isNotEmpty &&
      refreshToken!.isNotEmpty;

  // ========= Helpers =========

  String? _normalizeAvatarUrl(String? value) {
    final normalized = value?.trim();

    if (normalized == null || normalized.isEmpty) {
      return null;
    }

    return normalized;
  }

  Future<void> _removeLegacyKeys(SharedPreferences prefs) async {
    await prefs.remove(_kFamilyId);
    await prefs.remove(_kFamilyName);
    await prefs.remove(_kFamilyCode);
  }

  String _encodeGroups(List<GroupSummary> items) {
    return jsonEncode(
      items
          .map(
            (g) => {'id': g.id, 'name': g.name, 'code': g.code, 'role': g.role},
          )
          .toList(),
    );
  }

  // ========= Boot / Auto login =========

  Future<void> autoLogin() {
    // Invalidate any previous in-memory session.
    _invalidateSession();

    final generation = _sessionGeneration;

    return _serializeState(() async {
      if (_sessionGeneration != generation) return;

      final prefs = await SharedPreferences.getInstance();

      final storedUserId = prefs.getString(_kUserId);
      final storedEmail = prefs.getString(_kEmail);
      final storedName = prefs.getString(_kName);
      final storedAccessToken = prefs.getString(_kAccessToken);
      final storedRefreshToken = prefs.getString(_kRefreshToken);

      final hasValidSession =
          storedUserId != null &&
          storedUserId.trim().isNotEmpty &&
          storedAccessToken != null &&
          storedAccessToken.trim().isNotEmpty &&
          storedRefreshToken != null &&
          storedRefreshToken.trim().isNotEmpty;

      if (!hasValidSession) {
        await _revokeNotificationSession();
        await _clearNotificationSession(storedUserId, storedAccessToken);

        // Clear invalid persisted session data directly.
        // Do not call clear() inside the state queue.
        await prefs.remove(_kAccessToken);
        await prefs.remove(_kRefreshToken);
        await prefs.remove(_kUserId);
        await prefs.remove(_kEmail);
        await prefs.remove(_kName);
        await prefs.remove(_kGroupsJson);
        await prefs.remove(_kAvatarUrl);
        await prefs.remove(_kProfileImagePath);

        await _removeLegacyKeys(prefs);
        await _clearFirebaseSession();

        if (_sessionGeneration == generation) {
          notifyListeners();
        }

        return;
      }

      await _clearFirebaseSession();
      if (_sessionGeneration != generation) return;

      final storedAvatar = _normalizeAvatarUrl(prefs.getString(_kAvatarUrl));

      List<GroupSummary> storedGroups = [];

      final groupsStr = prefs.getString(_kGroupsJson);

      if (groupsStr != null && groupsStr.isNotEmpty) {
        try {
          final list = jsonDecode(groupsStr) as List<dynamic>;

          storedGroups = list
              .map((e) => GroupSummary.fromJson(e as Map<String, dynamic>))
              .toList();
        } catch (_) {
          storedGroups = [];
        }
      }

      await prefs.remove(_kProfileImagePath);
      await _removeLegacyKeys(prefs);

      if (_sessionGeneration != generation) return;
      await _authorizeNotificationSession(
        storedUserId,
        generation,
        restoring: true,
      );

      // Never restore a superseded session.
      if (_sessionGeneration != generation) return;

      userId = storedUserId;
      email = storedEmail;
      name = storedName;
      accessToken = storedAccessToken;
      refreshToken = storedRefreshToken;

      groups = storedGroups;
      avatarUrl = storedAvatar;
      profileImagePath = null;

      notifyListeners();
    });
  }

  // ========= Name =========

  Future<void> setName(String newName) {
    return _updateSession((prefs) async {
      name = newName;

      await prefs.setString(_kName, newName);
    });
  }

  Future<void> setNameLocal(String newName) => setName(newName);

  // ========= Avatar URL =========

  Future<void> setAvatarUrl(String newUrl) {
    return _updateSession((prefs) async {
      final normalized = _normalizeAvatarUrl(newUrl);

      avatarUrl = normalized;
      profileImagePath = null;

      if (normalized != null) {
        await prefs.setString(_kAvatarUrl, normalized);
      } else {
        await prefs.remove(_kAvatarUrl);
      }

      await prefs.remove(_kProfileImagePath);
    });
  }

  Future<void> clearAvatarUrl() {
    return _updateSession((prefs) async {
      avatarUrl = null;
      profileImagePath = null;

      await prefs.remove(_kAvatarUrl);
      await prefs.remove(_kProfileImagePath);
    });
  }

  // ========= Temporary local profile image =========

  Future<void> loadProfileImage() async {
    // Local images are temporary and must not
    // be restored from a previous session.
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove(_kProfileImagePath);

    if (!isLoggedIn) {
      profileImagePath = null;
    }

    notifyListeners();
  }

  Future<void> setProfileImage(String path) async {
    if (!isLoggedIn) return;

    // Keep the local preview in memory only.
    profileImagePath = path;

    notifyListeners();
  }

  Future<void> clearProfileImage() async {
    profileImagePath = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kProfileImagePath);

    notifyListeners();
  }

  // ========= Authentication =========

  Future<void> setUser({
    required String id,
    required String email,
    required String name,
    required String accessToken,
    required String refreshToken,
    required List<GroupSummary> groups,
    String? avatarUrl,
  }) {
    // Invalidate the previous session immediately.
    final previousUserId = userId;
    final previousAccessToken = this.accessToken;

    _invalidateSession();

    final generation = _sessionGeneration;

    return _serializeState(() async {
      final revoked = await _revokeNotificationSession();

      // Always clean the captured previous session,
      // even if this login operation was superseded.
      if (previousUserId != null) {
        await _clearNotificationSession(previousUserId, previousAccessToken);
      }

      if (_sessionGeneration != generation) return;
      if (!revoked) {
        throw StateError('Notification session could not be revoked');
      }

      await _clearFirebaseSession();

      if (_sessionGeneration != generation) return;

      final prefs = await SharedPreferences.getInstance();

      if (_sessionGeneration != generation) return;

      final normalizedAvatar = _normalizeAvatarUrl(avatarUrl);

      await prefs.setString(_kEmail, email);
      await prefs.setString(_kName, name);
      if (!await prefs.setString(_kAccessToken, accessToken) ||
          !await prefs.setString(_kRefreshToken, refreshToken)) {
        throw StateError('Authentication could not be saved');
      }

      await prefs.setString(_kGroupsJson, _encodeGroups(groups));

      await prefs.remove(_kProfileImagePath);

      if (normalizedAvatar != null) {
        await prefs.setString(_kAvatarUrl, normalizedAvatar);
      } else {
        await prefs.remove(_kAvatarUrl);
      }

      await _removeLegacyKeys(prefs);

      if (_sessionGeneration != generation) return;
      await _authorizeNotificationSession(id, generation, restoring: false);
      if (_sessionGeneration != generation) return;
      if (!await prefs.setString(_kUserId, id)) {
        throw StateError('Authentication could not be published');
      }

      // Do not activate an outdated session.
      if (_sessionGeneration != generation) return;

      userId = id;
      this.email = email;
      this.name = name;
      this.accessToken = accessToken;
      this.refreshToken = refreshToken;
      this.groups = List<GroupSummary>.of(groups);

      profileImagePath = null;
      this.avatarUrl = normalizedAvatar;

      notifyListeners();
    });
  }

  Future<void> _updateSession(
    Future<void> Function(SharedPreferences prefs) operation,
  ) {
    final generation = _sessionGeneration;

    if (!isCurrentSession(generation)) {
      return Future<void>.value();
    }

    return _serializeState(() async {
      if (!isCurrentSession(generation)) return;

      final prefs = await SharedPreferences.getInstance();

      if (!isCurrentSession(generation)) return;

      await operation(prefs);

      if (isCurrentSession(generation)) {
        notifyListeners();
      }
    });
  }
  // ========= Access token =========

  Future<void> setAccessToken(String newAccessToken) {
    final generation = _sessionGeneration;
    return _updateSession((prefs) async {
      if (!await prefs.setString(_kAccessToken, newAccessToken)) {
        throw StateError('Access token could not be saved');
      }

      if (isCurrentSession(generation)) {
        accessToken = newAccessToken;
      }
    });
  }

  // ========= Groups =========

  Future<void> setGroupsFromJson(String body) async {
    final decoded = jsonDecode(body) as List<dynamic>;

    final newGroups = decoded
        .map((e) => GroupSummary.fromJson(e as Map<String, dynamic>))
        .toList();

    await setGroups(newGroups);
  }

  Future<void> setGroups(List<GroupSummary> newGroups) {
    final snapshot = List<GroupSummary>.of(newGroups);

    return _updateSession((prefs) async {
      groups = snapshot;

      await prefs.setString(_kGroupsJson, _encodeGroups(snapshot));
    });
  }

  // ========= Logout =========

  Future<void> logout({bool clearAvatar = false}) async {
    // Keep the parameter for compatibility with
    // existing callers. Local avatar data is always
    // cleared when the user logs out.
    await clear();
  }

  // ========= Clear session =========

  Future<void> clear() {
    final previousUserId = userId;
    final previousAccessToken = accessToken;

    // Invalidate the current session immediately.
    _invalidateSession();

    return _serializeState(() async {
      await _revokeNotificationSession();
      final prefs = await SharedPreferences.getInstance();

      await prefs.remove(_kAccessToken);
      await prefs.remove(_kRefreshToken);
      await prefs.remove(_kUserId);
      await prefs.remove(_kEmail);
      await prefs.remove(_kName);
      await prefs.remove(_kGroupsJson);
      await prefs.remove(_kAvatarUrl);
      await prefs.remove(_kProfileImagePath);

      await _removeLegacyKeys(prefs);

      await _clearNotificationSession(previousUserId, previousAccessToken);

      await _clearFirebaseSession();

      notifyListeners();
    });
  }
}
