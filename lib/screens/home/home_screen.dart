import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../widgets/group_management_dialog.dart';
import '../../state/auth_state.dart';
import '../../state/task_state.dart';
import '../../models/group_summary.dart';
import '../../localization/strings_ext.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_gradients.dart';
import '../../widgets/dashboard_stat_card.dart';
import '../../widgets/group_progress_card.dart';
import '../../widgets/gold_button.dart';

class HomeScreen extends StatelessWidget {
  final void Function(int groupId, String groupName) onOpenGroup;
  final VoidCallback onAddGroup;

  const HomeScreen({
    super.key,
    required this.onOpenGroup,
    required this.onAddGroup,
  });

  // Dashboard translations
  String _tr(
    BuildContext context, {
    required String en,
    required String de,
    required String ar,
  }) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'de':
        return de;
      case 'ar':
        return ar;
      default:
        return en;
    }
  }

  // Refresh all group tasks
  Future<void> _refresh(BuildContext context, int generation) async {
    final auth = context.read<AuthState>();
    final tasks = context.read<TaskState>();

    if (!auth.isCurrentSession(generation) || tasks.loadingTasks) return;

    final groupIds = auth.groups.map((g) => g.id).toList();

    await tasks.loadAllTasksFromGroups(groupIds);
  }

  // Group invitation actions
  void _showGroupActions(
    BuildContext context,
    GroupSummary group,
    int generation,
  ) {
    final auth = context.read<AuthState>();
    bool allowed({bool owner = false}) =>
        context.mounted &&
        auth.isCurrentSession(generation) &&
        auth.groups.any(
          (g) =>
              g.id == group.id &&
              g.code == group.code &&
              g.name == group.name &&
              (!owner || g.role == 'OWNER'),
        );
    if (!allowed()) return;
    final s = context.stringsRead;

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return ListenableBuilder(
          listenable: auth,
          builder: (liveContext, child) {
            if (!allowed()) {
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(s.pleaseLoginAgain),
                ),
              );
            }
            bool active({bool owner = false}) =>
                sheetContext.mounted &&
                ModalRoute.of(sheetContext)?.isCurrent == true &&
                allowed(owner: owner);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      group.name,
                      style: const TextStyle(
                        color: AppColors.lightGold,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      s.inviteCodeTitle,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    SelectableText(
                      group.code,
                      style: const TextStyle(
                        color: AppColors.gold,
                        fontSize: 26,
                        letterSpacing: 3,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Divider(color: AppColors.border),
                    ListTile(
                      leading: const Icon(
                        Icons.copy_outlined,
                        color: AppColors.gold,
                      ),
                      title: Text(
                        s.copyCode,
                        style: const TextStyle(color: AppColors.textPrimary),
                      ),
                      onTap: () async {
                        if (!active()) return;
                        await Clipboard.setData(
                          ClipboardData(text: group.code),
                        );

                        if (!active()) return;

                        Navigator.pop(sheetContext);

                        if (!allowed()) return;

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(s.codeCopied),
                            backgroundColor: AppColors.card,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.share_outlined,
                        color: AppColors.gold,
                      ),
                      title: Text(
                        s.shareCode,
                        style: const TextStyle(color: AppColors.textPrimary),
                      ),
                      onTap: () {
                        if (!active()) return;
                        Navigator.pop(sheetContext);

                        final message = s.shareInviteTemplate.replaceAll(
                          '{code}',
                          group.code,
                        );

                        Share.share(message);
                      },
                    ),

                    // Owner-only group management actions
                    if (allowed(owner: true)) ...[
                      const Divider(color: AppColors.border),

                      ListTile(
                        leading: const Icon(
                          Icons.edit_outlined,
                          color: AppColors.gold,
                        ),
                        title: Text(
                          _tr(
                            context,
                            en: 'Edit group',
                            de: 'Gruppe bearbeiten',
                            ar: 'تعديل المجموعة',
                          ),
                          style: const TextStyle(color: AppColors.textPrimary),
                        ),
                        onTap: () {
                          if (!active(owner: true)) return;
                          Navigator.pop(sheetContext);

                          GroupManagementDialog.show(context, group);
                        },
                      ),

                      ListTile(
                        leading: const Icon(
                          Icons.delete_outline,
                          color: AppColors.error,
                        ),
                        title: Text(
                          _tr(
                            context,
                            en: 'Delete group',
                            de: 'Gruppe löschen',
                            ar: 'حذف المجموعة',
                          ),
                          style: const TextStyle(color: AppColors.error),
                        ),
                        onTap: () {
                          if (!active(owner: true)) return;
                          Navigator.pop(sheetContext);

                          GroupManagementDialog.show(
                            context,
                            group,
                            deleteMode: true,
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final taskState = context.watch<TaskState>();
    final s = context.strings;

    if (!auth.isLoggedIn) {
      return Center(
        child: Text(
          s.pleaseLoginAgain,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    final generation = auth.sessionGeneration;
    bool current() => context.mounted && auth.isCurrentSession(generation);
    final groups = auth.groups;

    // Only count tasks belonging to current groups.
    final allTasks = groups
        .expand((group) => taskState.tasksByGroup[group.id] ?? [])
        .toList();

    final hasAllData = groups.every(
      (group) => taskState.tasksByGroup.containsKey(group.id),
    );

    final showTotals =
        hasAllData && !taskState.loadingTasks && taskState.error == null;

    final total = allTasks.length;

    final completed = allTasks.where((task) => task.completed).length;

    final pending = total - completed;

    final name = auth.name?.trim() ?? '';

    final welcome = _tr(
      context,
      en: 'Welcome back',
      de: 'Willkommen zurück',
      ar: 'أهلاً بعودتك',
    );

    final totalLabel = _tr(
      context,
      en: 'Total tasks',
      de: 'Alle Aufgaben',
      ar: 'جميع المهام',
    );

    final completedLabel = _tr(
      context,
      en: 'Completed',
      de: 'Erledigt',
      ar: 'المكتملة',
    );

    final pendingLabel = _tr(
      context,
      en: 'Pending',
      de: 'Offen',
      ar: 'المتبقية',
    );

    final progressLabel = _tr(
      context,
      en: 'Progress',
      de: 'Fortschritt',
      ar: 'التقدم',
    );

    return Container(
      color: AppColors.background,
      child: RefreshIndicator(
        color: AppColors.gold,
        backgroundColor: AppColors.surface,
        onRefresh: () => _refresh(context, generation),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 20, 18, 30),
          children: [
            // Welcome section
            Text(
              welcome,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 15,
              ),
            ),

            const SizedBox(height: 6),

            ShaderMask(
              shaderCallback: (bounds) =>
                  AppGradients.gold.createShader(bounds),
              child: Text(
                name.isEmpty ? s.appTitle : name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            const SizedBox(height: 8),

            Text(
              s.appTagline,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
            ),

            const SizedBox(height: 24),

            // Gold decorative separator
            Container(
              height: 2,
              decoration: BoxDecoration(
                gradient: AppGradients.goldBorder,
                borderRadius: BorderRadius.circular(10),
              ),
            ),

            const SizedBox(height: 26),

            // Overview header
            Row(
              children: [
                Expanded(
                  child: Text(
                    _tr(
                      context,
                      en: 'Your overview',
                      de: 'Deine Übersicht',
                      ar: 'نظرة عامة',
                    ),
                    style: const TextStyle(
                      color: AppColors.lightGold,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: taskState.loadingTasks
                      ? null
                      : () => _refresh(context, generation),
                  tooltip: _tr(
                    context,
                    en: 'Refresh',
                    de: 'Aktualisieren',
                    ar: 'تحديث',
                  ),
                  icon: const Icon(Icons.refresh, color: AppColors.gold),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // Dashboard statistics
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: DashboardStatCard(
                    title: totalLabel,
                    value: showTotals ? '$total' : '—',
                    icon: Icons.checklist_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DashboardStatCard(
                    title: completedLabel,
                    value: showTotals ? '$completed' : '—',
                    icon: Icons.check_circle_outline,
                    accentColor: AppColors.success,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DashboardStatCard(
                    title: pendingLabel,
                    value: showTotals ? '$pending' : '—',
                    icon: Icons.schedule_outlined,
                    accentColor: AppColors.warning,
                  ),
                ),
              ],
            ),

            if (taskState.loadingTasks) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(
                color: AppColors.gold,
                backgroundColor: AppColors.border,
              ),
            ],

            if (taskState.error != null) ...[
              const SizedBox(height: 16),
              Text(
                _tr(
                  context,
                  en: 'Could not load tasks',
                  de: 'Aufgaben konnten nicht geladen werden',
                  ar: 'تعذر تحميل المهام',
                ),
                style: const TextStyle(color: AppColors.error, fontSize: 13),
              ),
            ],

            const SizedBox(height: 30),

            // Groups header
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.titleMyGroups,
                    style: const TextStyle(
                      color: AppColors.lightGold,
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.gold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${groups.length}',
                    style: const TextStyle(
                      color: AppColors.gold,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 18),

            // Empty groups state
            if (groups.isEmpty)
              Container(
                padding: const EdgeInsets.all(30),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.groups_outlined,
                      color: AppColors.gold,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      s.groupsEmptyHint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),

            // Group progress cards
            ...groups.map((group) {
              final groupTasks = taskState.tasksByGroup[group.id];

              final groupCompleted = groupTasks
                  ?.where((task) => task.completed)
                  .length;

              return GroupProgressCard(
                groupName: group.name,
                role: '${s.roleLabel}: ${group.role}',
                totalTasks: groupTasks?.length,
                completedTasks: groupCompleted,
                totalLabel: totalLabel,
                completedLabel: completedLabel,
                pendingLabel: pendingLabel,
                progressLabel: progressLabel,
                onTap: () {
                  if (!current()) return;
                  for (final liveGroup in auth.groups) {
                    if (liveGroup.id == group.id) {
                      onOpenGroup(liveGroup.id, liveGroup.name);
                      break;
                    }
                  }
                },
                onMore: () => _showGroupActions(context, group, generation),
              );
            }),

            const SizedBox(height: 16),

            // Create or join group
            GoldButton(
              text: _tr(
                context,
                en: 'Create or join group',
                de: 'Gruppe hinzufügen',
                ar: 'إضافة مجموعة',
              ),
              icon: Icons.add,
              onPressed: () {
                if (current()) onAddGroup();
              },
            ),

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
