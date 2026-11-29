import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/group_summary.dart';

class AuthState extends ChangeNotifier {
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

  Future<void> autoLogin() async {
    final prefs = await SharedPreferences.getInstance();

    userId = prefs.getString(_kUserId);
    email = prefs.getString(_kEmail);
    name = prefs.getString(_kName);

    accessToken = prefs.getString(_kAccessToken);
    refreshToken = prefs.getString(_kRefreshToken);

    if (!isLoggedIn || userId == null || userId!.isEmpty) {
      await clear();
      return;
    }

    // Remove legacy local image paths to prevent
    // displaying another user's cached image.
    profileImagePath = null;
    await prefs.remove(_kProfileImagePath);

    avatarUrl = _normalizeAvatarUrl(prefs.getString(_kAvatarUrl));

    final groupsStr = prefs.getString(_kGroupsJson);

    if (groupsStr != null && groupsStr.isNotEmpty) {
      try {
        final list = jsonDecode(groupsStr) as List<dynamic>;

        groups = list
            .map((e) => GroupSummary.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        groups = [];
      }
    } else {
      groups = [];
    }

    await _removeLegacyKeys(prefs);

    notifyListeners();
  }

  // ========= Name =========

  Future<void> setName(String newName) async {
    name = newName;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kName, newName);

    notifyListeners();
  }

  Future<void> setNameLocal(String newName) => setName(newName);

  // ========= Avatar URL =========

  Future<void> setAvatarUrl(String newUrl) async {
    final normalized = _normalizeAvatarUrl(newUrl);

    avatarUrl = normalized;
    profileImagePath = null;

    final prefs = await SharedPreferences.getInstance();

    if (normalized != null) {
      await prefs.setString(_kAvatarUrl, normalized);
    } else {
      await prefs.remove(_kAvatarUrl);
    }

    await prefs.remove(_kProfileImagePath);

    notifyListeners();
  }

  Future<void> clearAvatarUrl() async {
    avatarUrl = null;
    profileImagePath = null;

    final prefs = await SharedPreferences.getInstance();

    await prefs.remove(_kAvatarUrl);
    await prefs.remove(_kProfileImagePath);

    notifyListeners();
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
  }) async {
    userId = id;
    this.email = email;
    this.name = name;
    this.accessToken = accessToken;
    this.refreshToken = refreshToken;
    this.groups = groups;

    // Never reuse a local image from another session.
    profileImagePath = null;

    // The backend is the source of truth.
    final normalizedAvatar = _normalizeAvatarUrl(avatarUrl);
    this.avatarUrl = normalizedAvatar;

    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(_kUserId, id);
    await prefs.setString(_kEmail, email);
    await prefs.setString(_kName, name);
    await prefs.setString(_kAccessToken, accessToken);
    await prefs.setString(_kRefreshToken, refreshToken);

    await prefs.setString(_kGroupsJson, _encodeGroups(groups));

    await prefs.remove(_kProfileImagePath);

    if (normalizedAvatar != null) {
      await prefs.setString(_kAvatarUrl, normalizedAvatar);
    } else {
      await prefs.remove(_kAvatarUrl);
    }

    await _removeLegacyKeys(prefs);

    notifyListeners();
  }

  // ========= Access token =========

  Future<void> setAccessToken(String newAccessToken) async {
    accessToken = newAccessToken;

    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(_kAccessToken, newAccessToken);

    notifyListeners();
  }

  // ========= Groups =========

  Future<void> setGroupsFromJson(String body) async {
    final decoded = jsonDecode(body) as List<dynamic>;

    final newGroups = decoded
        .map((e) => GroupSummary.fromJson(e as Map<String, dynamic>))
        .toList();

    await setGroups(newGroups);
  }

  Future<void> setGroups(List<GroupSummary> newGroups) async {
    groups = newGroups;

    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(_kGroupsJson, _encodeGroups(newGroups));

    notifyListeners();
  }

  // ========= Logout =========

  Future<void> logout({bool clearAvatar = false}) async {
    // Keep the parameter for compatibility with
    // existing callers. Local avatar data is always
    // cleared when the user logs out.
    await clear();
  }

  // ========= Clear session =========

  Future<void> clear() async {
    userId = null;
    email = null;
    name = null;

    accessToken = null;
    refreshToken = null;

    groups = [];

    avatarUrl = null;
    profileImagePath = null;

    final prefs = await SharedPreferences.getInstance();

    await prefs.remove(_kUserId);
    await prefs.remove(_kEmail);
    await prefs.remove(_kName);
    await prefs.remove(_kAccessToken);
    await prefs.remove(_kRefreshToken);
    await prefs.remove(_kGroupsJson);
    await prefs.remove(_kAvatarUrl);
    await prefs.remove(_kProfileImagePath);

    await _removeLegacyKeys(prefs);

    notifyListeners();
  }
}
