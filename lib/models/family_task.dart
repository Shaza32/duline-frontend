// lib/models/family_task.dart
import 'task_deadline.dart';

class FamilyTask {
  String id;
  String title;

  // IDs
  String createdById;
  String? takenById;

  // ✅ Names (NEW)
  String? createdByName;
  String? takenByName;

  DateTime createdAt;
  final DateTime? _legacyDueDate;
  final DateTime? dueDateUtc;

  bool completed;

  // Project the authoritative instant when read, not only when decoded.
  DateTime? get dueDate => dueDateUtc?.toLocal() ?? _legacyDueDate;

  FamilyTask({
    required this.id,
    required this.title,
    required this.createdById,
    required this.createdAt,
    DateTime? dueDate,
    this.dueDateUtc,
    this.takenById,
    this.createdByName,
    this.takenByName,
    this.completed = false,
  }) : _legacyDueDate = dueDate;

  factory FamilyTask.fromJson(Map<String, dynamic> json) {
    final utc = json['dueDateUtc'] as String?;
    final instant = utc == null ? null : parseAbsoluteDeadline(utc);
    return FamilyTask(
      id: json['id'].toString(),
      title: (json['title'] ?? '') as String,

      createdById: json['createdById']?.toString() ?? '',
      createdByName: json['createdByName'] as String?, // ✅

      takenById: json['takenById']?.toString(),
      takenByName: json['takenByName'] as String?, // ✅

      createdAt: DateTime.parse(json['createdAt'] as String),
      dueDateUtc: instant,
      dueDate: instant == null && json['dueDate'] != null
          ? DateTime.parse(json['dueDate'] as String)
          : null,
      completed: (json['completed'] ?? false) as bool,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': int.tryParse(id),
      'title': title,
      'createdById': createdById,
      'createdByName': createdByName, // ✅ optional

      'createdAt': createdAt.toIso8601String(),
      if (dueDateUtc != null)
        ...deadlineApiFields(dueDateUtc)
      else
        'dueDate': dueDate?.toIso8601String(),

      'takenById': takenById,
      'takenByName': takenByName, // ✅ optional

      'completed': completed,
    };
  }
}
