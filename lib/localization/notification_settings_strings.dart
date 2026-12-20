class NotificationSettingsStrings {
  final String title;
  final String summary;
  final (String, String) master;
  final (String, String) newTasks;
  final (String, String) taskChanges;
  final (String, String) dueSoon;
  final (String, String) overdue;
  final String androidPermission;
  final String androidAllowed;
  final String androidBlocked;
  final String androidUnknown;
  final String unavailable;
  final String loadFailed;
  final String saveFailed;
  final String sessionEnded;
  final String retry;

  const NotificationSettingsStrings({
    required this.title,
    required this.summary,
    required this.master,
    required this.newTasks,
    required this.taskChanges,
    required this.dueSoon,
    required this.overdue,
    required this.androidPermission,
    required this.androidAllowed,
    required this.androidBlocked,
    required this.androidUnknown,
    required this.unavailable,
    required this.loadFailed,
    required this.saveFailed,
    required this.sessionEnded,
    required this.retry,
  });

  static const en = NotificationSettingsStrings(
    title: 'Notifications',
    summary: 'Choose what Duline sends to this device.',
    master: (
      'Push notifications',
      'Allow Duline notifications for this account on this device.',
    ),
    newTasks: ('New tasks', 'Get notified when a task is created.'),
    taskChanges: (
      'Task activity',
      'Get notified about edits, assignments, completions and other task changes.',
    ),
    dueSoon: ('Upcoming deadlines', 'Get a reminder before a task is due.'),
    overdue: ('Overdue tasks', 'Get a reminder when a task is overdue.'),
    androidPermission: 'Android notification permission',
    androidAllowed: 'Android allows Duline to show notifications.',
    androidBlocked:
        'Android is blocking notifications. You can allow them in your device settings.',
    androidUnknown: 'The current Android permission could not be determined.',
    unavailable: 'Push notification settings are available on Android.',
    loadFailed: 'Notification settings could not be loaded.',
    saveFailed: 'The change could not be saved.',
    sessionEnded: 'This account session has ended.',
    retry: 'Try again',
  );

  static const de = NotificationSettingsStrings(
    title: 'Benachrichtigungen',
    summary: 'Lege fest, welche Meldungen Duline auf diesem Gerät anzeigt.',
    master: (
      'Push-Benachrichtigungen',
      'Erlaube Duline-Benachrichtigungen für dieses Konto auf diesem Gerät.',
    ),
    newTasks: (
      'Neue Aufgaben',
      'Erhalte eine Meldung, wenn eine Aufgabe erstellt wird.',
    ),
    taskChanges: (
      'Aufgabenaktivität',
      'Erhalte Meldungen zu Änderungen, Zuweisungen und abgeschlossenen Aufgaben.',
    ),
    dueSoon: (
      'Anstehende Fristen',
      'Erhalte eine Erinnerung, bevor eine Aufgabe fällig wird.',
    ),
    overdue: (
      'Überfällige Aufgaben',
      'Erhalte eine Erinnerung, wenn eine Aufgabe überfällig ist.',
    ),
    androidPermission: 'Android-Benachrichtigungsberechtigung',
    androidAllowed: 'Android erlaubt Duline, Benachrichtigungen anzuzeigen.',
    androidBlocked:
        'Android blockiert Benachrichtigungen. Du kannst sie in den Geräteeinstellungen erlauben.',
    androidUnknown: 'Die Android-Berechtigung konnte nicht ermittelt werden.',
    unavailable:
        'Die Einstellungen für Push-Benachrichtigungen sind unter Android verfügbar.',
    loadFailed:
        'Die Benachrichtigungseinstellungen konnten nicht geladen werden.',
    saveFailed: 'Die Änderung konnte nicht gespeichert werden.',
    sessionEnded: 'Diese Kontositzung ist beendet.',
    retry: 'Erneut versuchen',
  );

  static const ar = NotificationSettingsStrings(
    title: 'الإشعارات',
    summary: 'اختر الإشعارات التي يرسلها دولاين إلى هذا الجهاز.',
    master: (
      'الإشعارات الفورية',
      'اسمح بإشعارات دولاين لهذا الحساب على هذا الجهاز.',
    ),
    newTasks: ('المهام الجديدة', 'استلم إشعارًا عند إنشاء مهمة.'),
    taskChanges: (
      'نشاط المهام',
      'استلم إشعارات عند تعديل المهام أو إسنادها أو إكمالها أو تغييرها.',
    ),
    dueSoon: ('المواعيد القريبة', 'استلم تذكيرًا قبل حلول موعد المهمة.'),
    overdue: ('المهام المتأخرة', 'استلم تذكيرًا عند تجاوز موعد المهمة.'),
    androidPermission: 'إذن الإشعارات في أندرويد',
    androidAllowed: 'يسمح أندرويد لدولاين بعرض الإشعارات.',
    androidBlocked:
        'يحظر أندرويد الإشعارات حاليًا. يمكنك السماح بها من إعدادات الجهاز.',
    androidUnknown: 'تعذّر معرفة حالة إذن الإشعارات في أندرويد.',
    unavailable: 'إعدادات الإشعارات الفورية متاحة على أندرويد.',
    loadFailed: 'تعذّر تحميل إعدادات الإشعارات.',
    saveFailed: 'تعذّر حفظ التغيير.',
    sessionEnded: 'انتهت جلسة هذا الحساب.',
    retry: 'إعادة المحاولة',
  );
}
