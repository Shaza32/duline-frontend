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

  const GroupManagementDialog({
    super.key,
    required this.group,
    this.deleteMode = false,
  });

  static Future<void> show(
    BuildContext context,
    GroupSummary group, {
    bool deleteMode = false,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          GroupManagementDialog(group: group, deleteMode: deleteMode),
    );
  }

  @override
  State<GroupManagementDialog> createState() => _GroupManagementDialogState();
}

class _GroupManagementDialogState extends State<GroupManagementDialog> {
  late final TextEditingController _controller;
  late final int _dialogGeneration;

  bool _loading = false;
  String? _error;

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
    _dialogGeneration = context.read<AuthState>().sessionGeneration;
    _controller = TextEditingController(text: widget.group.name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;

    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();
    final tasks = context.read<TaskState>();

    final userId = auth.userId;
    final groupId = widget.group.id;
    final name = _controller.text.trim();

    if (!auth.isCurrentSession(_dialogGeneration) ||
        userId == null ||
        !auth.groups.any((g) => g.id == groupId && g.role == 'OWNER')) {
      setState(() {
        _error = _tr(
          'Permission denied',
          'Keine Berechtigung',
          'ليس لديك صلاحية',
        );
      });
      return;
    }

    if (!widget.deleteMode && (name.isEmpty || name.length > 255)) {
      setState(() {
        _error = _tr(
          'Enter a valid group name',
          'Gültigen Gruppennamen eingeben',
          'أدخل اسماً صالحاً للمجموعة',
        );
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (widget.deleteMode) {
        final response = await api.delete('/api/groups/$groupId');

        if (response.statusCode != 204) {
          throw Exception('HTTP ${response.statusCode}');
        }

        if (!mounted ||
            !auth.isCurrentSession(_dialogGeneration) ||
            auth.userId != userId)
          return;

        tasks.removeGroupTasks(groupId);

        await auth.setGroups(
          auth.groups.where((g) => g.id != groupId).toList(),
        );
      } else {
        final response = await api.put(
          '/api/groups/$groupId',
          body: {'name': name},
        );

        if (response.statusCode != 200) {
          throw Exception('HTTP ${response.statusCode}');
        }

        if (!mounted ||
            !auth.isCurrentSession(_dialogGeneration) ||
            auth.userId != userId)
          return;

        final updatedGroup = GroupSummary.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );

        await auth.setGroups(
          auth.groups.map((g) => g.id == groupId ? updatedGroup : g).toList(),
        );
      }

      if (!mounted || !auth.isCurrentSession(_dialogGeneration)) return;

      final message = widget.deleteMode
          ? _tr('Group deleted', 'Gruppe gelöscht', 'تم حذف المجموعة')
          : _tr('Group updated', 'Gruppe aktualisiert', 'تم تعديل المجموعة');

      final messenger = ScaffoldMessenger.of(context);

      Navigator.of(context).pop();

      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.card,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted || !auth.isCurrentSession(_dialogGeneration)) return;

      setState(() {
        _error = _tr(
          'Operation could not be confirmed. Refresh and check the group.',
          'Vorgang konnte nicht bestätigt werden. Bitte aktualisieren und prüfen.',
          'تعذر تأكيد العملية. حدّث القائمة وتحقق من المجموعة.',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final deleting = widget.deleteMode;

    final accent = deleting ? AppColors.error : AppColors.gold;

    return PopScope(
      canPop: !_loading,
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
                  enabled: !_loading,
                  autofocus: true,
                  maxLength: 255,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    labelText: _tr('Group name', 'Gruppenname', 'اسم المجموعة'),
                    labelStyle: const TextStyle(color: AppColors.textSecondary),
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
          ),
        ),
        actions: [
          TextButton(
            onPressed: _loading ? null : () => Navigator.of(context).pop(),
            child: Text(
              _tr('Cancel', 'Abbrechen', 'إلغاء'),
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: _loading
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
