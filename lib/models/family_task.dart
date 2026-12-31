// lib/models/family_task.dart
import 'checklist_item.dart';
import 'task_deadline.dart';

const String kTaskKindTask = 'TASK';
const String kTaskKindShoppingList = 'SHOPPING_LIST';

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

  /// TASK or SHOPPING_LIST. Older servers send nothing, which means TASK.
  final String kind;

  /// Items of a shopping list, in display order. Empty for ordinary tasks.
  final List<ChecklistItem> items;

  bool get isShoppingList => kind == kTaskKindShoppingList;
  int get itemCount => items.length;
  int get checkedCount => items.where((item) => item.checked).length;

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
    this.kind = kTaskKindTask,
    this.items = const [],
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
      kind: (json['kind'] as String?) ?? kTaskKindTask,
      items: ((json['items'] as List<dynamic>?) ?? const [])
          .map((e) => ChecklistItem.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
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
      'kind': kind,
      if (items.isNotEmpty) 'items': items.map((e) => e.toJson()).toList(),
    };
  }
}
