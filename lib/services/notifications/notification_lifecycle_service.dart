import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../state/auth_state.dart';
import '../../state/global_state.dart';

import 'fcm_token_service.dart';
import 'local_notification_service.dart';
import 'notification_registration_service.dart';
import 'notification_revocation_service.dart';
import 'notification_session_store.dart';

class NotificationLifecycleService with WidgetsBindingObserver {
  final AuthState auth;
  final GlobalState global;
  final FcmTokenService tokens;
  final NotificationRegistrationService registration;
  final NotificationSessionStore store;
  final LocalNotificationService localNotifications;
  final NotificationRevocationService? revocations;

  StreamSubscription<String>? _tokenSubscription;

  bool _started = false;
  bool _permissionRequested = false;

  int? _lastGeneration;
  String? _lastLanguage;
  String? _lastUserId;

  bool _syncRunning = false;
  bool _syncPending = false;

  NotificationLifecycleService({
    required this.auth,
    required this.global,
    required this.tokens,
    required this.registration,
    required this.store,
    required this.localNotifications,
    this.revocations,
  });

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String get language {
    switch (global.currentLang.name) {
      case 'de':
        return 'de';
      case 'ar':
        return 'ar';
      default:
        return 'en';
    }
  }

  void start() {
    if (_started || !isSupportedPlatform) return;

    _started = true;

    WidgetsBinding.instance.addObserver(this);

    auth.addListener(_onStateChanged);
    global.addListener(_onStateChanged);

    _tokenSubscription = tokens.onTokenRefresh.listen(
      (_) => _scheduleSync(),
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('FCM token refresh stream failed');
      },
    );

    revocations?.resume();
    _onStateChanged();
  }

  void _onStateChanged() {
    if (!_started) return;

    final generation = auth.sessionGeneration;
    final userId = auth.userId;
    final currentLanguage = language;

    if (_lastGeneration == generation &&
        _lastUserId == userId &&
        _lastLanguage == currentLanguage) {
      return;
    }

    _lastGeneration = generation;
    _lastUserId = userId;
    _lastLanguage = currentLanguage;

    if (auth.isLoggedIn) {
      _scheduleSync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      revocations?.resume();
      _scheduleSync();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      revocations?.pause();
    }
  }

  Future<void> masterPreferenceChanged(bool enabled) async {
    final generation = auth.sessionGeneration;
    final userId = auth.userId;
    if (userId == null || !auth.isCurrentSession(generation)) return;

    revocations?.kick();
    if (!enabled) await _cancelDisabled(userId, generation);
    if (auth.isCurrentSession(generation)) _scheduleSync();
  }

  Future<void> _cancelDisabled(String userId, int generation) async {
    try {
      if (!auth.isCurrentSession(generation)) return;
      final session = await store.restore(
        userId: userId,
        generation: generation,
      );
      if (session == null || !auth.isCurrentSession(generation)) return;

      await localNotifications
          .cancelDisabledNotifications(
            userId: userId,
            installationId: session.installationId,
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      debugPrint('Disabled notification cleanup unavailable');
    }
  }

  void _scheduleSync() {
    if (!_started || !auth.isLoggedIn) return;

    _syncPending = true;
    if (_syncRunning) return;

    _syncRunning = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (_started && _syncPending) {
        _syncPending = false;
        try {
          await _synchronize();
        } catch (_) {
          if (kDebugMode) debugPrint('Notification registration sync failed');
        }
      }
    } finally {
      _syncRunning = false;
    }
  }

  Future<void> _synchronize() async {
    final generation = auth.sessionGeneration;

    if (!_started || !auth.isCurrentSession(generation)) {
      return;
    }

    final userId = auth.userId;
    if (userId == null) {
      return;
    }
    final preferences = await store.readPreferences(userId);
    if (!_started || !auth.isCurrentSession(generation)) {
      return;
    }
    if (!preferences.pushEnabled) {
      await _cancelDisabled(userId, generation);
      if (!_started || !auth.isCurrentSession(generation)) {
        return;
      }
      await registration.unregisterDisabledSession();
      return;
    }

    var permitted = await tokens.hasPermission();

    if (!_started || !auth.isCurrentSession(generation)) {
      return;
    }

    if (!permitted && !_permissionRequested) {
      final currentPreferences = await store.readPreferences(userId);
      if (!_started ||
          !auth.isCurrentSession(generation) ||
          !currentPreferences.pushEnabled) {
        return;
      }
      _permissionRequested = true;

      permitted = await tokens.requestPermission();
    }

    if (!permitted || !_started || !auth.isCurrentSession(generation)) {
      return;
    }

    await registration.registerCurrentSession(language: language);
  }

  void dispose() {
    if (!_started) return;

    _started = false;
    _syncPending = false;
    revocations?.pause();

    auth.removeListener(_onStateChanged);
    global.removeListener(_onStateChanged);

    WidgetsBinding.instance.removeObserver(this);

    final subscription = _tokenSubscription;

    _tokenSubscription = null;

    if (subscription != null) {
      unawaited(subscription.cancel());
    }
  }
}
