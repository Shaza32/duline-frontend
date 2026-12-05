import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../localization/strings_ext.dart';
import '../services/notifications/fcm_token_service.dart';
import '../services/notifications/notification_preferences.dart';
import '../services/notifications/notification_session_store.dart';
import '../state/auth_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_gradients.dart';

class NotificationSettingsScreen extends StatefulWidget {
  final String userId;
  final int generation;
  final Future<void> Function(bool enabled) onMasterChanged;

  const NotificationSettingsScreen({
    super.key,
    required this.userId,
    required this.generation,
    required this.onMasterChanged,
  });

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen>
    with WidgetsBindingObserver {
  late final AuthState _auth;
  NotificationPreferences? _preferences;
  bool? _androidAllowed;
  bool _loadFailed = false;
  bool _saving = false;
  int _permissionRequest = 0;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _current =>
      _auth.userId == widget.userId &&
      _auth.isCurrentSession(widget.generation);

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthState>();
    if (_supported) {
      WidgetsBinding.instance.addObserver(this);
      unawaited(_load());
      unawaited(_readAndroidPermission());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _current) {
      unawaited(_readAndroidPermission());
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      final preferences = await context
          .read<NotificationSessionStore>()
          .readPreferences(widget.userId);
      if (mounted && _current) setState(() => _preferences = preferences);
    } catch (_) {
      if (mounted && _current) setState(() => _loadFailed = true);
    }
  }

  Future<void> _readAndroidPermission() async {
    final request = ++_permissionRequest;
    bool? allowed;
    try {
      allowed = await context.read<FcmTokenService>().hasPermission().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      // The app preference remains editable when Android status is unavailable.
    }
    if (mounted && _current && request == _permissionRequest) {
      setState(() => _androidAllowed = allowed);
    }
  }

  Future<void> _save(NotificationPreference preference, bool value) async {
    if (!_current || _saving) return;
    final onMasterChanged = widget.onMasterChanged;
    setState(() => _saving = true);
    try {
      final updated = await context
          .read<NotificationSessionStore>()
          .writePreference(
            userId: widget.userId,
            preference: preference,
            enabled: value,
            isCurrent: () => _current,
          );
      if (_current && updated != null) {
        if (mounted) setState(() => _preferences = updated);
        if (preference == NotificationPreference.master) {
          await onMasterChanged(updated.pushEnabled);
        }
      } else if (_current) {
        throw StateError('Notification settings session unavailable');
      }
    } catch (_) {
      if (mounted && _current) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.stringsRead.notificationSettings.saveFailed),
          ),
        );
      }
    } finally {
      if (mounted && _current) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthState>();
    final strings = context.strings.notificationSettings;
    final preferences = _preferences;
    final Widget body;
    if (!_current) {
      body = _status(strings.sessionEnded);
    } else if (!_supported) {
      body = _status(strings.unavailable);
    } else if (_loadFailed) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _status(strings.loadFailed),
            TextButton(
              onPressed: _load,
              style: TextButton.styleFrom(foregroundColor: AppColors.gold),
              child: Text(strings.retry),
            ),
          ],
        ),
      );
    } else if (preferences == null) {
      body = const Center(
        child: CircularProgressIndicator(color: AppColors.gold),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.all(18),
        children: [
          _card([
            _switch(NotificationPreference.master, strings.master, preferences),
            _switch(
              NotificationPreference.newTasks,
              strings.newTasks,
              preferences,
            ),
            _switch(
              NotificationPreference.taskChanges,
              strings.taskChanges,
              preferences,
            ),
            _switch(
              NotificationPreference.dueSoon,
              strings.dueSoon,
              preferences,
            ),
            _switch(
              NotificationPreference.overdue,
              strings.overdue,
              preferences,
            ),
          ]),
          const SizedBox(height: 16),
          _card([
            ListTile(
              leading: const Icon(Icons.android, color: AppColors.gold),
              title: Text(
                strings.androidPermission,
                style: const TextStyle(color: AppColors.textPrimary),
              ),
              subtitle: Semantics(
                liveRegion: true,
                child: Text(switch (_androidAllowed) {
                  true => strings.androidAllowed,
                  false => strings.androidBlocked,
                  null => strings.androidUnknown,
                }, style: const TextStyle(color: AppColors.textSecondary)),
              ),
            ),
          ]),
        ],
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(strings.title),
        foregroundColor: AppColors.gold,
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(child: body),
    );
  }

  Widget _status(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(color: AppColors.textPrimary),
      ),
    ),
  );

  Widget _card(List<Widget> children) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: AppGradients.darkSurface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(children: children),
  );

  Widget _switch(
    NotificationPreference preference,
    (String, String) copy,
    NotificationPreferences preferences,
  ) {
    final editable =
        !_saving &&
        (preference == NotificationPreference.master ||
            preferences.pushEnabled);

    return SwitchListTile(
      key: ValueKey(preference),
      contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
      title: Text(
        copy.$1,
        style: const TextStyle(color: AppColors.textPrimary),
      ),
      subtitle: Text(
        copy.$2,
        style: const TextStyle(color: AppColors.textSecondary),
      ),
      value: preferences.enabled(preference),
      activeThumbColor: AppColors.black,
      activeTrackColor: AppColors.gold,
      inactiveThumbColor: AppColors.textSecondary,
      inactiveTrackColor: AppColors.border,
      onChanged: editable
          ? (value) => unawaited(_save(preference, value))
          : null,
    );
  }
}
