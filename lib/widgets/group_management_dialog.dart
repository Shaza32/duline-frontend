import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/group_summary.dart';
import '../services/api_client.dart';
import '../state/auth_state.dart';
import '../state/task_state.dart';
import '../theme/app_colors.dart';

class GroupManagementDialog extends StatefulWidget {
  final GroupSummary group;
  final bool deleteMode;
  final int? sessionGeneration;

  const GroupManagementDialog({
    super.key,
    required this.group,
    this.deleteMode = false,
    this.sessionGeneration,
  });

  static Future<void> show(
    BuildContext context,
    GroupSummary group, {
    bool deleteMode = false,
  }) async {
    final auth = context.read<AuthState>();
    final generation = auth.sessionGeneration;
    if (!auth.isCurrentSession(generation) ||
        !auth.groups.any((g) => g.id == group.id && g.role == 'OWNER')) {
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => GroupManagementDialog(
        group: group,
        deleteMode: deleteMode,
        sessionGeneration: generation,
      ),
    );
  }

  @override
  State<GroupManagementDialog> createState() => _GroupManagementDialogState();
}

class _GroupManagementDialogState extends State<GroupManagementDialog> {
  late final TextEditingController _controller;
  late final AuthState _auth;
  late final int _dialogGeneration;
  bool _loading = false;
  bool _invalidated = false;
  bool _unconfirmed = false;
  bool _applyingResult = false;
  String? _error;

  bool get _sameSession => _auth.isCurrentSession(_dialogGeneration);
  bool get _authorized =>
      !_invalidated &&
      _sameSession &&
      _auth.groups.any((g) => g.id == widget.group.id && g.role == 'OWNER');
  bool get _disabled => !_authorized || _loading || _unconfirmed;

  String _tr(String en, String de, String ar) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'de':
        return de;
      case 'ar':
        return ar;
      default:
        return en;
    }
  }

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthState>();
    _dialogGeneration = widget.sessionGeneration ?? _auth.sessionGeneration;
    _invalidated = !_authorized;
    _controller = TextEditingController(
      text: _authorized ? widget.group.name : '',
    );
    _auth.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    if (!mounted || _invalidated) return;
    // A successful deletion removes our own membership locally.
    if (_sameSession && (_applyingResult || _authorized)) return;
    _invalidated = true;
    _controller.clear();
    setState(() {
      _loading = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _submit() async {
    if (_disabled) return;
    final api = context.read<ApiClient>();
    final tasks = context.read<TaskState>();
    final groupId = widget.group.id;
    final name = _controller.text.trim();
    if (!widget.deleteMode && (name.isEmpty || name.length > 255)) {
      setState(
        () => _error = _tr(
          'Enter a valid group name',
          'Gültigen Gruppennamen eingeben',
          'أدخل اسماً صالحاً للمجموعة',
        ),
      );
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.deleteMode) {
        final response = await api.delete('/api/groups/$groupId');
        if (!mounted || !_authorized) return;
        if (response.statusCode != 204)
          throw Exception('HTTP ${response.statusCode}');
        _applyingResult = true;
        tasks.removeGroupTasks(groupId);
        if (!mounted || !_authorized) return;
        await _auth.setGroups(
          _auth.groups.where((g) => g.id != groupId).toList(),
        );
      } else {
        final response = await api.put(
          '/api/groups/$groupId',
          body: {'name': name},
        );
        if (!mounted || !_authorized) return;
        if (response.statusCode != 200)
          throw Exception('HTTP ${response.statusCode}');
        final updatedGroup = GroupSummary.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        if (updatedGroup.id != groupId) throw StateError('Unexpected group ID');
        await _auth.setGroups(
          _auth.groups.map((g) => g.id == groupId ? updatedGroup : g).toList(),
        );
      }
      if (!mounted || !_sameSession || _invalidated) return;
      if (!widget.deleteMode && !_authorized) return;
      // Do not allow another submission if this route is no longer current.
      _unconfirmed = true;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final message = widget.deleteMode
          ? _tr('Group deleted', 'Gruppe gelöscht', 'تم حذف المجموعة')
          : _tr('Group updated', 'Gruppe aktualisiert', 'تم تعديل المجموعة');
      final messenger = ScaffoldMessenger.of(context);
      _close();
      if (_sameSession) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: AppColors.card,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (!mounted || !_sameSession || _invalidated) return;
      setState(() {
        _unconfirmed = true;
        _error = _tr(
          'Operation could not be confirmed. Close this dialog, refresh and check the group.',
          'Vorgang konnte nicht bestätigt werden. Dialog schließen, aktualisieren und Gruppe prüfen.',
          'تعذر تأكيد العملية. أغلق النافذة وحدّث القائمة وتحقق من المجموعة.',
        );
      });
    } finally {
      _applyingResult = false;
      if (mounted && _sameSession && !_invalidated) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final deleting = widget.deleteMode;
    final accent = deleting ? AppColors.error : AppColors.gold;
    final authorized = _authorized;
    return PopScope(
      canPop: !_loading || !authorized,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: accent.withValues(alpha: 0.35)),
        ),
        title: Row(
          children: [
            Icon(
              deleting ? Icons.delete_outline : Icons.edit_outlined,
              color: accent,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                deleting
                    ? _tr('Delete group', 'Gruppe löschen', 'حذف المجموعة')
                    : _tr('Edit group', 'Gruppe bearbeiten', 'تعديل المجموعة'),
                style: TextStyle(color: accent),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!authorized)
                Text(
                  _tr(
                    'Access is no longer available.',
                    'Zugriff nicht mehr verfügbar.',
                    'لم يعد الوصول متاحاً.',
                  ),
                  style: const TextStyle(color: AppColors.error),
                )
              else ...[
                if (deleting) ...[
                  Text(
                    widget.group.name,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _tr(
                      'This group and all its tasks will be permanently deleted for all members. This cannot be undone.',
                      'Diese Gruppe und alle Aufgaben werden für alle Mitglieder dauerhaft gelöscht. Dies kann nicht rückgängig gemacht werden.',
                      'سيتم حذف المجموعة وجميع مهامها نهائياً لجميع الأعضاء. لا يمكن التراجع عن هذه العملية.',
                    ),
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ] else
                  TextField(
                    controller: _controller,
                    enabled: !_disabled,
                    autofocus: true,
                    maxLength: 255,
                    style: const TextStyle(color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      labelText: _tr(
                        'Group name',
                        'Gruppenname',
                        'اسم المجموعة',
                      ),
                      labelStyle: const TextStyle(
                        color: AppColors.textSecondary,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.gold),
                      ),
                    ),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.error)),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _loading && authorized ? null : _close,
            child: Text(
              _tr('Cancel', 'Abbrechen', 'إلغاء'),
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: _disabled ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: _loading && authorized
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black,
                    ),
                  )
                : Text(
                    deleting
                        ? _tr('Delete', 'Löschen', 'حذف')
                        : _tr('Save', 'Speichern', 'حفظ'),
                  ),
          ),
        ],
      ),
    );
  }
}
