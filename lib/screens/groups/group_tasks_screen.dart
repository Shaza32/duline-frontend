import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/family_task.dart';
import '../../state/auth_state.dart';
import '../../state/task_state.dart';
import '../../localization/strings_ext.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_gradients.dart';
import '../../widgets/gold_button.dart';
import '../../widgets/task_creation_dialog.dart';
import '../shopping/shopping_list_screen.dart';

class GroupTasksScreen extends StatefulWidget {
  final int groupId;
  final String? groupName;

  const GroupTasksScreen({super.key, required this.groupId, this.groupName});

  @override
  State<GroupTasksScreen> createState() => _GroupTasksScreenState();
}

class _GroupTasksScreenState extends State<GroupTasksScreen> {
  late final AuthState _auth;
  late final int _generation;

  bool _canAccess(int groupId) =>
      mounted &&
      _auth.isCurrentSession(_generation) &&
      widget.groupId == groupId &&
      _auth.groups.any((group) => group.id == groupId);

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
    _generation = _auth.sessionGeneration;

    Future.microtask(() {
      if (mounted) _refresh();
    });
  }

  @override
  void didUpdateWidget(covariant GroupTasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.groupId != widget.groupId) {
      Future.microtask(() {
        if (mounted) _refresh();
      });
    }
  }

  Future<void> _refresh() async {
    final groupId = widget.groupId;
    if (!_canAccess(groupId)) return;
    await context.read<TaskState>().loadTasks(groupId);
  }

  String _formatDate(DateTime date) {
    final localizations = MaterialLocalizations.of(context);

    final day = localizations.formatCompactDate(date);

    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );

    return '$day · $time';
  }

  List<FamilyTask> _sortedTasks(List<FamilyTask> source) {
    final result = List<FamilyTask>.of(source);

    result.sort((a, b) {
      // Completed tasks are displayed last.
      if (a.completed != b.completed) {
        return a.completed ? 1 : -1;
      }

      final aDue = a.dueDate;
      final bDue = b.dueDate;

      if (aDue == null && bDue == null) {
        return b.createdAt.compareTo(a.createdAt);
      }

      if (aDue == null) return 1;
      if (bDue == null) return -1;

      return aDue.compareTo(bDue);
    });

    return result;
  }

  Future<void> _runAction(int groupId, Future<void> Function() action) async {
    if (!_canAccess(groupId)) return;
    final state = context.read<TaskState>();

    if (state.loadingTasks) return;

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
          content: Text(
            _tr(
              'Operation failed. Please refresh.',
              'Vorgang fehlgeschlagen. Bitte aktualisieren.',
              'تعذرت العملية. يرجى تحديث القائمة.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _createShoppingList(int groupId) async {
    if (!_canAccess(groupId)) return;
    final state = context.read<TaskState>();
    if (state.loadingTasks) return;

    final title = await showDialog<String>(
      context: context,
      builder: (_) => const NewShoppingListDialog(),
    );

    if (title == null || title.trim().isEmpty || !_canAccess(groupId)) return;

    final created = await state.addShoppingList(groupId: groupId, title: title);
    if (!_canAccess(groupId)) return;

    final createdId = created == null ? null : int.tryParse(created.id);
    if (createdId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _tr(
              'Operation failed. Please refresh.',
              'Vorgang fehlgeschlagen. Bitte aktualisieren.',
              'تعذرت العملية. يرجى تحديث القائمة.',
            ),
          ),
        ),
      );
      return;
    }

    await ShoppingListScreen.open(context, groupId, createdId);
  }

  Future<void> _confirmDelete(FamilyTask task, int groupId) async {
    if (!_canAccess(groupId)) return;
    final state = context.read<TaskState>();
    final taskId = int.tryParse(task.id);
    if (taskId == null || state.loadingTasks) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Consumer<AuthState>(
        builder: (context, auth, child) {
          final valid = _canAccess(groupId);
          String tr(String en, String de, String ar) {
            switch (Localizations.localeOf(context).languageCode) {
              case 'de':
                return de;
              case 'ar':
                return ar;
              default:
                return en;
            }
          }

          return AlertDialog(
            backgroundColor: AppColors.surface,
            title: Text(
              valid
                  ? tr('Delete task?', 'Aufgabe löschen?', 'حذف المهمة؟')
                  : tr(
                      'Access expired',
                      'Zugriff abgelaufen',
                      'انتهت صلاحية الوصول',
                    ),
              style: const TextStyle(color: AppColors.error),
            ),
            content: valid
                ? Text(
                    task.title,
                    style: const TextStyle(color: AppColors.textPrimary),
                  )
                : null,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(
                  tr('Cancel', 'Abbrechen', 'إلغاء'),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ),
              if (valid)
                TextButton(
                  onPressed: () {
                    if (_canAccess(groupId)) Navigator.pop(dialogContext, true);
                  },
                  child: Text(
                    tr('Delete', 'Löschen', 'حذف'),
                    style: const TextStyle(color: AppColors.error),
                  ),
                ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !_canAccess(groupId)) return;
    await _runAction(groupId, () => state.deleteTask(taskId, groupId: groupId));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final state = context.watch<TaskState>();
    final s = context.strings;

    if (!auth.isCurrentSession(_generation) || auth.userId == null) {
      return Center(child: Text(s.pleaseLoginAgain));
    }

    final groupId = widget.groupId;
    if (!_canAccess(groupId)) {
      return Center(
        child: Text(
          _tr(
            'Group unavailable',
            'Gruppe nicht verfügbar',
            'المجموعة غير متاحة',
          ),
        ),
      );
    }

    final hasData = state.tasksByGroup.containsKey(widget.groupId);

    final tasks = _sortedTasks(
      state.tasksByGroup[widget.groupId] ?? <FamilyTask>[],
    );

    final completed = tasks.where((task) => task.completed).length;

    final pending = tasks.length - completed;

    final progress = tasks.isEmpty ? 0.0 : completed / tasks.length;

    return Container(
      color: AppColors.background,
      child: RefreshIndicator(
        color: AppColors.gold,
        backgroundColor: AppColors.card,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
          children: [
            if (hasData)
              _progressCard(
                total: tasks.length,
                completed: completed,
                pending: pending,
                progress: progress,
              ),

            const SizedBox(height: 20),

            GoldButton(
              text: _tr(
                'Add new task',
                'Neue Aufgabe hinzufügen',
                'إضافة مهمة جديدة',
              ),
              icon: Icons.add,
              onPressed: state.loadingTasks
                  ? null
                  : () {
                      if (_canAccess(groupId)) {
                        TaskCreationDialog.show(context, groupId);
                      }
                    },
            ),

            const SizedBox(height: 10),

            OutlinedButton.icon(
              key: const Key('add-shopping-list'),
              onPressed: state.loadingTasks
                  ? null
                  : () => _createShoppingList(groupId),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.gold,
                minimumSize: const Size.fromHeight(48),
                side: BorderSide(color: AppColors.gold.withValues(alpha: 0.6)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              icon: const Icon(Icons.add_shopping_cart_outlined),
              label: Text(
                _tr('Shopping list', 'Einkaufsliste', 'لستة مشتريات'),
              ),
            ),

            const SizedBox(height: 26),

            Row(
              children: [
                Expanded(
                  child: Text(
                    _tr('Group tasks', 'Gruppenaufgaben', 'مهام المجموعة'),
                    style: const TextStyle(
                      color: AppColors.lightGold,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),

                IconButton(
                  onPressed: state.loadingTasks ? null : _refresh,
                  icon: const Icon(Icons.refresh, color: AppColors.gold),
                ),
              ],
            ),

            if (state.loadingTasks)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(
                  color: AppColors.gold,
                  backgroundColor: AppColors.card,
                ),
              ),

            if (state.error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _tr(
                    'Could not load or update tasks.',
                    'Aufgaben konnten nicht geladen oder aktualisiert werden.',
                    'تعذر تحميل المهام أو تحديثها.',
                  ),
                  style: const TextStyle(color: AppColors.error),
                ),
              ),

            if (tasks.isEmpty &&
                hasData &&
                !state.loadingTasks &&
                state.error == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  children: [
                    const Icon(
                      Icons.checklist_rounded,
                      size: 52,
                      color: AppColors.gold,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      s.noTasksYet,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),

            ...tasks.map(
              (task) => _taskCard(task, state, auth.userId!, groupId),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progressCard({
    required int total,
    required int completed,
    required int pending,
    required double progress,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _tr('Group progress', 'Gruppenfortschritt', 'تقدم المجموعة'),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ),
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(
                  color: AppColors.gold,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              color: AppColors.gold,
              backgroundColor: AppColors.border,
            ),
          ),

          const SizedBox(height: 20),

          Row(
            children: [
              _stat(
                '$total',
                _tr('Total', 'Gesamt', 'المجموع'),
                AppColors.gold,
              ),
              _stat(
                '$completed',
                _tr('Done', 'Erledigt', 'مكتملة'),
                AppColors.success,
              ),
              _stat(
                '$pending',
                _tr('Pending', 'Offen', 'معلقة'),
                AppColors.warning,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label, Color color) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _taskCard(
    FamilyTask task,
    TaskState state,
    String currentUserId,
    int groupId,
  ) {
    final s = context.strings;
    final now = DateTime.now();
    final due = task.dueDate;

    final isMine = task.takenById == currentUserId;

    final isOverdue = !task.completed && due != null && due.isBefore(now);

    final isSoon =
        !task.completed &&
        due != null &&
        !isOverdue &&
        due.difference(now) <= const Duration(hours: 24);

    final accent = task.completed
        ? AppColors.success
        : isOverdue
        ? AppColors.error
        : isSoon
        ? AppColors.warning
        : AppColors.gold;

    final creator = state.displayName(task.createdByName);

    final takenBy = task.takenById == null
        ? null
        : state.displayName(task.takenByName);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: isOverdue || isSoon ? 0.8 : 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (task.isShoppingList)
                const Padding(
                  padding: EdgeInsetsDirectional.only(end: 8),
                  child: Icon(
                    Icons.shopping_cart_outlined,
                    color: AppColors.gold,
                    size: 20,
                  ),
                ),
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

              if (task.completed)
                const Icon(Icons.check_circle, color: AppColors.success),
            ],
          ),

          if (task.isShoppingList) ...[
            const SizedBox(height: 12),
            _shoppingSummary(task, groupId),
          ],

          if (isOverdue || isSoon) ...[
            const SizedBox(height: 8),
            Text(
              isOverdue ? s.taskOverdue : s.taskDueSoon,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          const SizedBox(height: 14),

          if (due != null)
            _infoRow(Icons.calendar_today_outlined, _formatDate(due), accent),

          _infoRow(
            Icons.person_outline,
            '${s.addedBy}: $creator',
            AppColors.textSecondary,
          ),

          _infoRow(
            Icons.schedule,
            '${s.createdAt}: ${_formatDate(task.createdAt)}',
            AppColors.textSecondary,
          ),

          _infoRow(
            Icons.assignment_ind_outlined,
            takenBy == null ? s.taskFree : '${s.taskTakenBy}: $takenBy',
            isMine ? AppColors.gold : AppColors.textSecondary,
          ),

          const Divider(color: AppColors.border, height: 24),

          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed:
                    state.loadingTasks ||
                        task.completed ||
                        (task.takenById != null && !isMine)
                    ? null
                    : () => _runAction(
                        groupId,
                        () => state.toggleTake(
                          int.parse(task.id),
                          groupId: groupId,
                          currentUserId: currentUserId,
                        ),
                      ),
                style: TextButton.styleFrom(foregroundColor: AppColors.gold),
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: Text(
                  task.takenById == null
                      ? s.takeTask
                      : isMine
                      ? s.releaseTask
                      : s.reservedTask,
                ),
              ),

              TextButton.icon(
                onPressed: state.loadingTasks
                    ? null
                    : () => _runAction(
                        groupId,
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

              IconButton(
                tooltip: _tr('Edit task', 'Aufgabe bearbeiten', 'تعديل المهمة'),
                onPressed: state.loadingTasks || task.completed
                    ? null
                    : () =>
                          TaskCreationDialog.show(context, groupId, task: task),
                icon: const Icon(
                  Icons.edit_outlined,
                  color: AppColors.gold,
                  size: 21,
                ),
              ),

              IconButton(
                onPressed: state.loadingTasks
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

  Widget _shoppingSummary(FamilyTask task, int groupId) {
    final total = task.itemCount;
    final checked = task.checkedCount;
    final taskId = int.tryParse(task.id);

    return InkWell(
      key: Key('open-shopping-list-${task.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: taskId == null || !_canAccess(groupId)
          ? null
          : () => ShoppingListScreen.open(context, groupId, taskId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : checked / total,
                  minHeight: 6,
                  color: total > 0 && checked == total
                      ? AppColors.success
                      : AppColors.gold,
                  backgroundColor: AppColors.border,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              shoppingProgressLabel(context, checked, total),
              style: const TextStyle(
                color: AppColors.lightGold,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.gold),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          Icon(icon, color: color, size: 17),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
