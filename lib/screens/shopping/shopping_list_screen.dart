import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/checklist_item.dart';
import '../../models/family_task.dart';
import '../../state/auth_state.dart';
import '../../state/task_state.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_gradients.dart';

/// "3 of 7" in the app's language.
String shoppingProgressLabel(BuildContext context, int checked, int total) {
  switch (Localizations.localeOf(context).languageCode) {
    case 'de':
      return '$checked von $total';
    case 'ar':
      return '$checked من $total';
    default:
      return '$checked of $total';
  }
}

/// One shopping list: tick items, add, edit and remove them.
class ShoppingListScreen extends StatefulWidget {
  final int groupId;
  final int taskId;

  const ShoppingListScreen({
    super.key,
    required this.groupId,
    required this.taskId,
  });

  static Future<void> open(BuildContext context, int groupId, int taskId) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShoppingListScreen(groupId: groupId, taskId: taskId),
      ),
    );
  }

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final _nameController = TextEditingController();
  final _quantityController = TextEditingController();
  final _nameFocus = FocusNode();

  late final AuthState _auth;
  late final int _generation;

  bool get _valid =>
      mounted &&
      _auth.isCurrentSession(_generation) &&
      _auth.groups.any((group) => group.id == widget.groupId);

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
  }

  @override
  void dispose() {
    _nameController.dispose();
    _quantityController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _showFailure(TaskOperationResult result) {
    if (!_valid || result != TaskOperationResult.failed) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _tr(
            'Could not save. Please try again.',
            'Speichern fehlgeschlagen. Bitte erneut versuchen.',
            'ما انحفظ التغيير. جرّب مرة تانية.',
          ),
        ),
      ),
    );
  }

  Future<void> _addItem() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || !_valid) return;

    final result = await context.read<TaskState>().addItem(
      groupId: widget.groupId,
      taskId: widget.taskId,
      name: name,
      quantity: _quantityController.text,
    );
    if (!_valid) return;

    if (result == TaskOperationResult.success) {
      _nameController.clear();
      _quantityController.clear();
      _nameFocus.requestFocus();
    }
    _showFailure(result);
  }

  Future<void> _toggle(ChecklistItem item) async {
    final result = await context.read<TaskState>().setItemChecked(
      groupId: widget.groupId,
      taskId: widget.taskId,
      itemId: item.id,
      checked: !item.checked,
    );
    _showFailure(result);
  }

  Future<void> _delete(ChecklistItem item) async {
    final result = await context.read<TaskState>().deleteItem(
      groupId: widget.groupId,
      taskId: widget.taskId,
      itemId: item.id,
    );
    _showFailure(result);
  }

  Future<void> _edit(ChecklistItem item) async {
    final edited = await showDialog<ChecklistItemDraft>(
      context: context,
      builder: (_) => ShoppingItemDialog(item: item),
    );

    if (edited == null || !_valid || edited.name.trim().isEmpty) return;

    final result = await context.read<TaskState>().updateItem(
      groupId: widget.groupId,
      taskId: widget.taskId,
      itemId: item.id,
      name: edited.name,
      quantity: edited.quantity,
    );
    _showFailure(result);
  }

  Widget _field(
    TextEditingController controller,
    String hint, {
    int? maxLength,
    FocusNode? focusNode,
    ValueChanged<String>? onSubmitted,
    Key? key,
  }) => shoppingTextField(
    controller,
    hint,
    maxLength: maxLength,
    focusNode: focusNode,
    onSubmitted: onSubmitted,
    key: key,
  );

  @override
  Widget build(BuildContext context) {
    context.watch<AuthState>();
    final state = context.watch<TaskState>();
    final FamilyTask? task = _valid
        ? state.findTask(widget.groupId, widget.taskId)
        : null;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.gold,
        title: Text(
          task?.title ?? _tr('Shopping list', 'Einkaufsliste', 'لستة مشتريات'),
          style: const TextStyle(color: AppColors.lightGold),
        ),
      ),
      body: task == null
          ? Center(
              child: Text(
                _tr(
                  'This list is no longer available.',
                  'Diese Liste ist nicht mehr verfügbar.',
                  'هالّستة ما عادت موجودة.',
                ),
                style: const TextStyle(color: AppColors.textSecondary),
              ),
            )
          : _body(task, state.isItemBusy(widget.taskId)),
    );
  }

  Widget _body(FamilyTask task, bool busy) {
    final total = task.itemCount;
    final checked = task.checkedCount;
    final progress = total == 0 ? 0.0 : checked / total;

    // Open items first, ticked items after, each in list order.
    final items = [
      ...task.items.where((item) => !item.checked),
      ...task.items.where((item) => item.checked),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: AppGradients.darkSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.gold.withValues(alpha: 0.25)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.shopping_cart_outlined,
                      color: AppColors.gold,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        shoppingProgressLabel(context, checked, total),
                        key: const Key('shopping-progress'),
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.gold,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 7,
                    color: checked == total && total > 0
                        ? AppColors.success
                        : AppColors.gold,
                    backgroundColor: AppColors.border,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    _tr(
                      'Add the first item below.',
                      'Füge unten den ersten Artikel hinzu.',
                      'ضيف أول غرض من تحت.',
                    ),
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: items.length,
                  itemBuilder: (context, index) =>
                      _itemTile(items[index], busy),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _field(
                    _nameController,
                    _tr('Add item…', 'Artikel hinzufügen…', 'ضيف غرض…'),
                    maxLength: 120,
                    focusNode: _nameFocus,
                    onSubmitted: (_) => _addItem(),
                    key: const Key('shopping-new-name'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _field(
                    _quantityController,
                    _tr('Qty', 'Menge', 'الكمية'),
                    maxLength: 40,
                    onSubmitted: (_) => _addItem(),
                    key: const Key('shopping-new-quantity'),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const Key('shopping-add'),
                  tooltip: _tr('Add', 'Hinzufügen', 'إضافة'),
                  onPressed: busy || task.itemCount >= 100 ? null : _addItem,
                  icon: const Icon(
                    Icons.add_circle,
                    color: AppColors.gold,
                    size: 32,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _itemTile(ChecklistItem item, bool busy) {
    final by = item.checked ? item.checkedByName : null;

    return Dismissible(
      key: ValueKey('item-${item.id}'),
      direction: busy ? DismissDirection.none : DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        color: AppColors.error.withValues(alpha: 0.2),
        child: const Icon(Icons.delete_outline, color: AppColors.error),
      ),
      // Delete first; the row leaves when the list updates, or slides back on failure.
      confirmDismiss: (_) async {
        await _delete(item);
        return false;
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            onTap: busy ? null : () => _toggle(item),
            onLongPress: busy ? null : () => _edit(item),
            leading: Icon(
              item.checked ? Icons.check_circle : Icons.radio_button_unchecked,
              color: item.checked ? AppColors.success : AppColors.gold,
            ),
            title: Text(
              item.name,
              style: TextStyle(
                color: item.checked
                    ? AppColors.textSecondary
                    : AppColors.textPrimary,
                decoration: item.checked ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: by == null
                ? null
                : Text(
                    '✓ $by',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
            trailing: item.quantity == null
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.gold.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      item.quantity!,
                      style: const TextStyle(
                        color: AppColors.lightGold,
                        fontSize: 12,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

String _trFor(BuildContext context, String en, String de, String ar) {
  switch (Localizations.localeOf(context).languageCode) {
    case 'de':
      return de;
    case 'ar':
      return ar;
    default:
      return en;
  }
}

Widget shoppingTextField(
  TextEditingController controller,
  String hint, {
  int? maxLength,
  FocusNode? focusNode,
  ValueChanged<String>? onSubmitted,
  bool autofocus = false,
  Key? key,
}) {
  return TextField(
    key: key,
    controller: controller,
    focusNode: focusNode,
    autofocus: autofocus,
    maxLength: maxLength,
    onSubmitted: onSubmitted,
    textInputAction: onSubmitted == null ? null : TextInputAction.done,
    style: const TextStyle(color: AppColors.textPrimary),
    decoration: InputDecoration(
      hintText: hint,
      counterText: '',
      isDense: true,
      hintStyle: const TextStyle(color: AppColors.textSecondary),
      filled: true,
      fillColor: AppColors.card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
    ),
  );
}

/// Edit one item. Returns the new name and quantity, or null on cancel.
class ShoppingItemDialog extends StatefulWidget {
  final ChecklistItem item;

  const ShoppingItemDialog({super.key, required this.item});

  @override
  State<ShoppingItemDialog> createState() => _ShoppingItemDialogState();
}

class _ShoppingItemDialogState extends State<ShoppingItemDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.item.name,
  );
  late final TextEditingController _quantity = TextEditingController(
    text: widget.item.quantity ?? '',
  );

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String tr(String en, String de, String ar) => _trFor(context, en, de, ar);

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(
        tr('Edit item', 'Artikel bearbeiten', 'تعديل الغرض'),
        style: const TextStyle(color: AppColors.lightGold),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          shoppingTextField(
            _name,
            tr('Item', 'Artikel', 'الغرض'),
            maxLength: 120,
            autofocus: true,
          ),
          const SizedBox(height: 10),
          shoppingTextField(
            _quantity,
            tr('Quantity (optional)', 'Menge (optional)', 'الكمية (اختياري)'),
            maxLength: 40,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            tr('Cancel', 'Abbrechen', 'إلغاء'),
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            ChecklistItemDraft(_name.text, _quantity.text),
          ),
          child: Text(
            tr('Save', 'Speichern', 'حفظ'),
            style: const TextStyle(color: AppColors.gold),
          ),
        ),
      ],
    );
  }
}

/// Ask for the name of a new shopping list. Returns null on cancel.
class NewShoppingListDialog extends StatefulWidget {
  const NewShoppingListDialog({super.key});

  @override
  State<NewShoppingListDialog> createState() => _NewShoppingListDialogState();
}

class _NewShoppingListDialogState extends State<NewShoppingListDialog> {
  TextEditingController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller ??= TextEditingController(
      text: _trFor(context, 'Shopping list', 'Einkaufsliste', 'لستة مشتريات'),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String tr(String en, String de, String ar) => _trFor(context, en, de, ar);
    final controller = _controller!;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(
        tr('New shopping list', 'Neue Einkaufsliste', 'لستة مشتريات جديدة'),
        style: const TextStyle(color: AppColors.lightGold),
      ),
      content: shoppingTextField(
        controller,
        tr('List name', 'Name der Liste', 'اسم اللستة'),
        maxLength: 255,
        autofocus: true,
        onSubmitted: (value) => Navigator.pop(context, value),
        key: const Key('shopping-list-title'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            tr('Cancel', 'Abbrechen', 'إلغاء'),
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
        TextButton(
          key: const Key('shopping-list-create'),
          onPressed: () => Navigator.pop(context, controller.text),
          child: Text(
            tr('Create', 'Erstellen', 'إنشاء'),
            style: const TextStyle(color: AppColors.gold),
          ),
        ),
      ],
    );
  }
}
