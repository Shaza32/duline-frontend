import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/family_task.dart';
import '../../state/auth_state.dart';
import '../../state/task_state.dart';
import '../../localization/strings_ext.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_gradients.dart';

enum TaskFilter { all, today, upcoming, overdue, completed }

class MyTasksScreen extends StatefulWidget {
  const MyTasksScreen({super.key});

  @override
  State<MyTasksScreen> createState() => _MyTasksScreenState();
}

class _MyTasksScreenState extends State<MyTasksScreen> {
  TaskFilter _filter = TaskFilter.all;

  bool _loaded = false;
  bool _busy = false;
  late final AuthState _auth;
  late final int _generation;

  bool get _current => mounted && _auth.isCurrentSession(_generation);

  bool _canAccess(int groupId) =>
      _current && _auth.groups.any((group) => group.id == groupId);

  bool _canAct(int groupId, FamilyTask task, TaskState state) =>
      _canAccess(groupId) &&
      (state.tasksByGroup[groupId] ?? <FamilyTask>[]).any(
        (item) => item.id == task.id && item.takenById == _auth.userId,
      );

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthState>();
    _generation = _auth.sessionGeneration;
  }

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
  void didChangeDependencies() {
    super.didChangeDependencies();

    if (_loaded) return;
    _loaded = true;

    Future.microtask(() {
      if (mounted) _reload();
    });
  }

  Future<void> _reload() async {
    final auth = context.read<AuthState>();
    final state = context.read<TaskState>();

    if (!_current || auth.userId == null || state.loadingTasks || _busy) {
      return;
    }

    await state.loadAllTasksFromGroups(
      auth.groups.map((group) => group.id).toList(),
    );
  }

  bool _isToday(FamilyTask task) {
    final due = task.dueDate;

    return due != null && DateUtils.isSameDay(due, DateTime.now());
  }

  bool _isOverdue(FamilyTask task) {
    return !task.completed &&
        task.dueDate != null &&
        task.dueDate!.isBefore(DateTime.now());
  }

  String _formatDate(DateTime date) {
    final l = MaterialLocalizations.of(context);

    final day = l.formatCompactDate(date);

    final time = l.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );

    return '$day · $time';
  }

  String _filterLabel(TaskFilter filter) {
    switch (filter) {
      case TaskFilter.all:
        return _tr('All', 'Alle', 'الكل');

      case TaskFilter.today:
        return _tr('Today', 'Heute', 'اليوم');

      case TaskFilter.upcoming:
        return _tr('Upcoming', 'Bevorstehend', 'القادمة');

      case TaskFilter.overdue:
        return _tr('Overdue', 'Überfällig', 'متأخرة');

      case TaskFilter.completed:
        return _tr('Done', 'Erledigt', 'مكتملة');
    }
  }

  bool _matchesFilter(FamilyTask task) {
    switch (_filter) {
      case TaskFilter.all:
        return true;

      case TaskFilter.today:
        return !task.completed && _isToday(task);

      case TaskFilter.upcoming:
        return !task.completed &&
            task.dueDate != null &&
            !_isToday(task) &&
            task.dueDate!.isAfter(DateTime.now());

      case TaskFilter.overdue:
        return _isOverdue(task);

      case TaskFilter.completed:
        return task.completed;
    }
  }

  Future<void> _runAction(
    int groupId,
    FamilyTask task,
    Future<void> Function() action,
  ) async {
    final state = context.read<TaskState>();

    if (!_canAct(groupId, task, state) || _busy || state.loadingTasks) return;

    setState(() => _busy = true);

    try {
      await action();
      if (!_canAccess(groupId)) return;

      if (state.error != null) {
        throw Exception(state.error);
      }
    } catch (_) {
      if (!_canAccess(groupId)) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.card,
          content: Text(
            _tr(
              'Operation failed. Please refresh.',
              'Vorgang fehlgeschlagen. Bitte aktualisieren.',
              'تعذرت العملية. يرجى تحديث القائمة.',
            ),
            style: const TextStyle(color: AppColors.error),
          ),
        ),
      );
    } finally {
      if (_current) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmDelete(FamilyTask task, int groupId) async {
    final state = context.read<TaskState>();

    if (!_canAct(groupId, task, state) || _busy || state.loadingTasks) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: Listenable.merge([_auth, state]),
        builder: (context, _) {
          final allowed = _canAct(groupId, task, state);
          if (!allowed) {
            return AlertDialog(
              backgroundColor: AppColors.surface,
              content: Text(context.strings.pleaseLoginAgain),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(context.strings.closeBtn),
                ),
              ],
            );
          }
          return AlertDialog(
            backgroundColor: AppColors.surface,
            title: Text(
              _tr('Delete task?', 'Aufgabe löschen?', 'حذف المهمة؟'),
              style: const TextStyle(color: AppColors.error),
            ),
            content: Text(
              task.title,
              style: const TextStyle(color: AppColors.textPrimary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(
                  _tr('Cancel', 'Abbrechen', 'إلغاء'),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _canAct(groupId, task, state)),
                child: Text(
                  _tr('Delete', 'Löschen', 'حذف'),
                  style: const TextStyle(color: AppColors.error),
                ),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !_canAct(groupId, task, state)) return;

    await _runAction(
      groupId,
      task,
      () => state.deleteTask(int.parse(task.id), groupId: groupId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final state = context.watch<TaskState>();
    final s = context.strings;

    final userId = auth.userId;

    if (!_current || userId == null) {
      return Center(
        child: Text(
          s.pleaseLoginAgain,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    final groupNames = {for (final group in auth.groups) group.id: group.name};

    final myTasks = <MapEntry<int, FamilyTask>>[];

    // Only include tasks from the user's current groups.
    for (final group in auth.groups) {
      final groupTasks = state.tasksByGroup[group.id] ?? <FamilyTask>[];

      for (final task in groupTasks) {
        if (task.takenById == userId) {
          myTasks.add(MapEntry(group.id, task));
        }
      }
    }

    final pending = myTasks.where((entry) => !entry.value.completed).length;

    final completed = myTasks.where((entry) => entry.value.completed).length;

    final overdue = myTasks.where((entry) => _isOverdue(entry.value)).length;

    final hasAllData = auth.groups.every(
      (group) => state.tasksByGroup.containsKey(group.id),
    );

    final showTotals = hasAllData && !state.loadingTasks && state.error == null;

    final visibleTasks = myTasks
        .where((entry) => _matchesFilter(entry.value))
        .toList();

    visibleTasks.sort((a, b) {
      final first = a.value;
      final second = b.value;

      // Completed tasks appear last.
      if (first.completed != second.completed) {
        return first.completed ? 1 : -1;
      }

      final firstDue = first.dueDate;
      final secondDue = second.dueDate;

      if (firstDue == null && secondDue == null) {
        return second.createdAt.compareTo(first.createdAt);
      }

      if (firstDue == null) return 1;
      if (secondDue == null) return -1;

      return firstDue.compareTo(secondDue);
    });

    return Container(
      color: AppColors.background,
      child: RefreshIndicator(
        color: AppColors.gold,
        backgroundColor: AppColors.card,
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 30),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _tr(
                      'All your tasks in one place',
                      'Alle deine Aufgaben an einem Ort',
                      'جميع مهامك في مكان واحد',
                    ),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: state.loadingTasks || _busy ? null : _reload,
                  icon: const Icon(Icons.refresh, color: AppColors.gold),
                ),
              ],
            ),

            const SizedBox(height: 14),

            Row(
              children: [
                _statCard(
                  value: showTotals ? '$pending' : '—',
                  label: _tr('Pending', 'Offen', 'معلقة'),
                  icon: Icons.schedule,
                  color: AppColors.gold,
                ),
                const SizedBox(width: 8),
                _statCard(
                  value: showTotals ? '$completed' : '—',
                  label: _tr('Done', 'Erledigt', 'مكتملة'),
                  icon: Icons.check_circle_outline,
                  color: AppColors.success,
                ),
                const SizedBox(width: 8),
                _statCard(
                  value: showTotals ? '$overdue' : '—',
                  label: _tr('Overdue', 'Überfällig', 'متأخرة'),
                  icon: Icons.warning_amber_rounded,
                  color: AppColors.error,
                ),
              ],
            ),

            const SizedBox(height: 24),

            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: TaskFilter.values.map((filter) {
                final selected = filter == _filter;

                return ChoiceChip(
                  label: Text(_filterLabel(filter)),
                  selected: selected,
                  showCheckmark: false,
                  selectedColor: AppColors.gold,
                  backgroundColor: AppColors.card,
                  side: BorderSide(
                    color: selected ? AppColors.gold : AppColors.border,
                  ),
                  labelStyle: TextStyle(
                    color: selected ? Colors.black : AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) {
                    setState(() => _filter = filter);
                  },
                );
              }).toList(),
            ),

            const SizedBox(height: 20),

            if (state.loadingTasks || _busy)
              const LinearProgressIndicator(
                color: AppColors.gold,
                backgroundColor: AppColors.card,
              ),

            if (state.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _tr(
                    'Could not load or update tasks.',
                    'Aufgaben konnten nicht geladen oder aktualisiert werden.',
                    'تعذر تحميل المهام أو تحديثها.',
                  ),
                  style: const TextStyle(color: AppColors.error),
                ),
              ),

            if (visibleTasks.isEmpty &&
                !state.loadingTasks &&
                !_busy &&
                state.error == null &&
                hasAllData)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    const Icon(
                      Icons.checklist_rounded,
                      size: 58,
                      color: AppColors.gold,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _tr(
                        'No tasks in this category',
                        'Keine Aufgaben in dieser Kategorie',
                        'لا توجد مهام في هذه الفئة',
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),

            ...visibleTasks.map(
              (entry) => _taskCard(
                task: entry.value,
                groupId: entry.key,
                groupName: groupNames[entry.key] ?? '-',
                userId: userId,
                state: state,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard({
    required String value,
    required String label,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
        decoration: BoxDecoration(
          gradient: AppGradients.darkSurface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Column(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _taskCard({
    required FamilyTask task,
    required int groupId,
    required String groupName,
    required String userId,
    required TaskState state,
  }) {
    final s = context.strings;

    final overdue = _isOverdue(task);

    final color = task.completed
        ? AppColors.success
        : overdue
        ? AppColors.error
        : AppColors.gold;

    final disabled =
        !_canAct(groupId, task, state) || state.loadingTasks || _busy;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color.withValues(alpha: overdue ? 0.8 : 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  style: TextStyle(
                    color: task.completed
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    decoration: task.completed
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              Icon(
                task.completed
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                color: color,
              ),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              const Icon(
                Icons.groups_outlined,
                color: AppColors.gold,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  groupName,
                  style: const TextStyle(
                    color: AppColors.lightGold,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          Row(
            children: [
              Icon(Icons.calendar_today_outlined, color: color, size: 17),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  task.dueDate == null
                      ? _tr('No deadline', 'Keine Frist', 'بدون موعد')
                      : _formatDate(task.dueDate!),
                  style: TextStyle(color: color, fontSize: 13),
                ),
              ),
            ],
          ),

          if (overdue) ...[
            const SizedBox(height: 8),
            Text(
              _tr('Overdue', 'Überfällig', 'متأخرة'),
              style: const TextStyle(color: AppColors.error, fontSize: 12),
            ),
          ],

          const Divider(color: AppColors.border, height: 24),

          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: disabled
                    ? null
                    : () => _runAction(
                        groupId,
                        task,
                        () => state.toggleDone(
                          int.parse(task.id),
                          groupId: groupId,
                        ),
                      ),
                style: TextButton.styleFrom(foregroundColor: AppColors.success),
                icon: Icon(
                  task.completed ? Icons.undo : Icons.check_circle_outline,
                  size: 18,
                ),
                label: Text(
                  task.completed
                      ? _tr('Undo', 'Rückgängig', 'تراجع')
                      : s.doneBtn,
                ),
              ),

              if (!task.completed)
                TextButton.icon(
                  onPressed: disabled
                      ? null
                      : () => _runAction(
                          groupId,
                          task,
                          () => state.toggleTake(
                            int.parse(task.id),
                            groupId: groupId,
                            currentUserId: userId,
                          ),
                        ),
                  style: TextButton.styleFrom(foregroundColor: AppColors.gold),
                  icon: const Icon(Icons.person_remove_outlined, size: 18),
                  label: Text(s.releaseTask),
                ),

              IconButton(
                onPressed: disabled
                    ? null
                    : () => _confirmDelete(task, groupId),
                icon: const Icon(
                  Icons.delete_outline,
                  color: AppColors.error,
                  size: 21,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
