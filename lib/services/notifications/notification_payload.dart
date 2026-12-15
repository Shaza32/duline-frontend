class NotificationPayload {
  final String notificationId;
  final String recipientUserId;
  final String installationId;
  final String groupId;
  final String? taskId;
  final String type;
  final String title;
  final String body;

  const NotificationPayload._({
    required this.notificationId,
    required this.recipientUserId,
    required this.installationId,
    required this.groupId,
    required this.taskId,
    required this.type,
    required this.title,
    required this.body,
  });

  static const supportedTypes = {
    'NEW_TASK',
    'TASK_ASSIGNED',
    'TASK_COMPLETED',
    'TASK_UPDATED',
    'TASK_DELETED',
    'TASK_RELEASED',
    'TASK_REOPENED',
    'DUE_SOON',
    'OVERDUE',
    'NEW_MEMBER',
  };

  static const _allowedFields = {
    'schemaVersion',
    'notificationId',
    'recipientUserId',
    'installationId',
    'groupId',
    'taskId',
    'type',
    'title',
    'body',
  };

  static String? _readString(
    Map<String, dynamic> data,
    String key,
    int maxLength,
  ) {
    final value = data[key];

    if (value is! String || value.trim().isEmpty || value.length > maxLength) {
      return null;
    }

    return value;
  }

  static String? _readId(Map<String, dynamic> data, String key) {
    final value = _readString(data, key, 19);

    if (value == null || !RegExp(r'^[1-9][0-9]*$').hasMatch(value)) {
      return null;
    }

    final parsed = int.tryParse(value);

    if (parsed == null || parsed <= 0) {
      return null;
    }

    return value;
  }

  static NotificationPayload? tryParse(Map<String, dynamic> data) {
    if (data['schemaVersion'] != '1') {
      return null;
    }

    if (data.keys.any((key) => !_allowedFields.contains(key))) {
      return null;
    }

    final notificationId = _readId(data, 'notificationId');

    final recipientUserId = _readId(data, 'recipientUserId');

    final installationId = _readString(data, 'installationId', 128);

    final groupId = _readId(data, 'groupId');
    final taskId = _readId(data, 'taskId');

    final type = _readString(data, 'type', 50);
    final title = _readString(data, 'title', 50);
    final body = _readString(data, 'body', 500);

    if (notificationId == null ||
        recipientUserId == null ||
        installationId == null ||
        groupId == null ||
        type == null ||
        title == null ||
        body == null) {
      return null;
    }

    if (!supportedTypes.contains(type)) {
      return null;
    }
    if (type == 'NEW_MEMBER' ? data.containsKey('taskId') : taskId == null) {
      return null;
    }

    if (title != 'Duline') {
      return null;
    }

    return NotificationPayload._(
      notificationId: notificationId,
      recipientUserId: recipientUserId,
      installationId: installationId,
      groupId: groupId,
      taskId: taskId,
      type: type,
      title: title,
      body: body,
    );
  }

  bool matchesSession({
    required String userId,
    required String installationId,
  }) {
    return recipientUserId == userId && this.installationId == installationId;
  }
}
