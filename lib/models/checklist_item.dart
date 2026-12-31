// lib/models/checklist_item.dart

/// One line of a shopping-list task.
class ChecklistItem {
  final int id;
  final String name;
  final String? quantity;
  final bool checked;
  final String? checkedById;
  final String? checkedByName;
  final int position;

  const ChecklistItem({
    required this.id,
    required this.name,
    this.quantity,
    this.checked = false,
    this.checkedById,
    this.checkedByName,
    this.position = 0,
  });

  factory ChecklistItem.fromJson(Map<String, dynamic> json) {
    return ChecklistItem(
      id: (json['id'] as num).toInt(),
      name: (json['name'] ?? '') as String,
      quantity: json['quantity'] as String?,
      checked: (json['checked'] ?? false) as bool,
      checkedById: json['checkedById']?.toString(),
      checkedByName: json['checkedByName'] as String?,
      position: (json['position'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'quantity': quantity,
    'checked': checked,
    'checkedById': checkedById,
    'checkedByName': checkedByName,
    'position': position,
  };
}

/// A new item typed by the user, before the server gives it an id.
class ChecklistItemDraft {
  final String name;
  final String? quantity;

  const ChecklistItemDraft(this.name, [this.quantity]);

  Map<String, dynamic> toJson() => {
    'name': name.trim(),
    if (quantity != null && quantity!.trim().isNotEmpty)
      'quantity': quantity!.trim(),
  };
}
