enum NotificationPreference {
  master('master'),
  newTasks('new_tasks'),
  taskChanges('task_changes'),
  dueSoon('due_soon'),
  overdue('overdue');

  final String column;
  const NotificationPreference(this.column);
}

class NotificationPreferences {
  final Set<NotificationPreference> _disabled;

  const NotificationPreferences.defaults() : _disabled = const {};

  NotificationPreferences.fromRow(Map<String, Object?> row)
    : _disabled = {
        for (final setting in NotificationPreference.values)
          if (row[setting.column] != 1) setting,
      };

  bool enabled(NotificationPreference preference) =>
      !_disabled.contains(preference);

  bool get pushEnabled => enabled(NotificationPreference.master);

  bool allows(String type) {
    if (!pushEnabled) return false;

    return switch (type) {
      'NEW_TASK' => enabled(NotificationPreference.newTasks),
      'TASK_ASSIGNED' ||
      'TASK_COMPLETED' ||
      'TASK_UPDATED' ||
      'TASK_DELETED' ||
      'TASK_RELEASED' ||
      'TASK_REOPENED' => enabled(NotificationPreference.taskChanges),
      'DUE_SOON' => enabled(NotificationPreference.dueSoon),
      'OVERDUE' => enabled(NotificationPreference.overdue),
      'NEW_MEMBER' => true,
      _ => false,
    };
  }
}
