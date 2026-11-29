import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/task_state.dart';
import '../theme/app_colors.dart';
import '../widgets/gold_button.dart';

class TaskCreationDialog extends StatefulWidget {
  final int groupId;

  const TaskCreationDialog({super.key, required this.groupId});

  static Future<void> show(BuildContext context, int groupId) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TaskCreationDialog(groupId: groupId),
    );
  }

  @override
  State<TaskCreationDialog> createState() => _TaskCreationDialogState();
}

class _TaskCreationDialogState extends State<TaskCreationDialog> {
  final _titleController = TextEditingController();

  DateTime _dueAt = DateTime.now().add(const Duration(hours: 1));

  bool _hasDeadline = true;
  bool _loading = false;
  String? _error;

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
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final now = DateTime.now();

    final date = await showDatePicker(
      context: context,
      initialDate: _dueAt.isBefore(now) ? now : _dueAt,
      firstDate: DateUtils.dateOnly(now),
      lastDate: now.add(const Duration(days: 365)),
      builder: (context, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: AppColors.gold,
            onPrimary: Colors.black,
            surface: AppColors.surface,
          ),
        ),
        child: child!,
      ),
    );

    if (date == null || !mounted) return;

    setState(() {
      _dueAt = DateTime(
        date.year,
        date.month,
        date.day,
        _dueAt.hour,
        _dueAt.minute,
      );
    });
  }

  Future<void> _createTask() async {
    if (_loading) return;

    final title = _titleController.text.trim();

    if (title.isEmpty) {
      setState(() {
        _error = _tr(
          'Enter a task name',
          'Aufgabennamen eingeben',
          'أدخل اسم المهمة',
        );
      });
      return;
    }

    if (_hasDeadline && !_dueAt.isAfter(DateTime.now())) {
      setState(() {
        _error = _tr(
          'Select a future date and time',
          'Bitte einen zukünftigen Zeitpunkt auswählen',
          'اختر تاريخاً ووقتاً في المستقبل',
        );
      });
      return;
    }

    final tasks = context.read<TaskState>();

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      await tasks.addTask(
        groupId: widget.groupId,
        title: title,
        dueDate: _hasDeadline ? _dueAt : null,
      );

      if (!mounted) return;

      if (tasks.error != null) {
        throw Exception(tasks.error);
      }

      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _error = _tr(
          'Could not confirm task creation. Refresh the list before retrying.',
          'Aufgabe konnte nicht bestätigt werden. Bitte Liste aktualisieren.',
          'تعذر تأكيد إضافة المهمة. حدّث القائمة قبل المحاولة مجدداً.',
        );
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Widget _timeDropdown({
    required int value,
    required int count,
    required ValueChanged<int?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isExpanded: true,
          dropdownColor: AppColors.card,
          iconEnabledColor: AppColors.gold,
          style: const TextStyle(color: AppColors.textPrimary, fontSize: 18),
          items: List.generate(
            count,
            (index) => DropdownMenuItem(
              value: index,
              child: Text(index.toString().padLeft(2, '0')),
            ),
          ),
          onChanged: _loading ? null : onChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel = MaterialLocalizations.of(
      context,
    ).formatMediumDate(_dueAt);

    return PopScope(
      canPop: !_loading,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: AppColors.gold.withValues(alpha: 0.3)),
        ),
        title: Text(
          _tr('New task', 'Neue Aufgabe', 'مهمة جديدة'),
          style: const TextStyle(
            color: AppColors.lightGold,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _tr('Task name', 'Aufgabenname', 'اسم المهمة'),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),

                const SizedBox(height: 8),

                TextField(
                  controller: _titleController,
                  autofocus: true,
                  enabled: !_loading,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: _tr(
                      'Enter task name',
                      'Aufgabe eingeben',
                      'أدخل اسم المهمة',
                    ),
                    hintStyle: const TextStyle(color: AppColors.textSecondary),
                    filled: true,
                    fillColor: AppColors.card,
                    prefixIcon: const Icon(
                      Icons.edit_outlined,
                      color: AppColors.gold,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _tr(
                      'Set deadline',
                      'Fälligkeit festlegen',
                      'تحديد موعد التسليم',
                    ),
                    style: const TextStyle(color: AppColors.textPrimary),
                  ),
                  value: _hasDeadline,
                  activeThumbColor: AppColors.gold,
                  onChanged: _loading
                      ? null
                      : (value) {
                          setState(() {
                            _hasDeadline = value;
                          });
                        },
                ),

                if (_hasDeadline) ...[
                  const SizedBox(height: 10),

                  Text(
                    _tr('Date', 'Datum', 'التاريخ'),
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),

                  const SizedBox(height: 8),

                  ListTile(
                    tileColor: AppColors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: const Icon(
                      Icons.calendar_today_outlined,
                      color: AppColors.gold,
                    ),
                    title: Text(
                      dateLabel,
                      style: const TextStyle(color: AppColors.textPrimary),
                    ),
                    trailing: const Icon(
                      Icons.expand_more,
                      color: AppColors.gold,
                    ),
                    onTap: _loading ? null : _selectDate,
                  ),

                  const SizedBox(height: 18),

                  Text(
                    _tr('Time', 'Uhrzeit', 'الساعة'),
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),

                  const SizedBox(height: 8),

                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      children: [
                        Expanded(
                          child: _timeDropdown(
                            value: _dueAt.hour,
                            count: 24,
                            onChanged: (hour) {
                              if (hour == null) return;

                              setState(() {
                                _dueAt = DateTime(
                                  _dueAt.year,
                                  _dueAt.month,
                                  _dueAt.day,
                                  hour,
                                  _dueAt.minute,
                                );
                              });
                            },
                          ),
                        ),

                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            ':',
                            style: TextStyle(
                              color: AppColors.gold,
                              fontSize: 22,
                            ),
                          ),
                        ),

                        Expanded(
                          child: _timeDropdown(
                            value: _dueAt.minute,
                            count: 60,
                            onChanged: (minute) {
                              if (minute == null) return;

                              setState(() {
                                _dueAt = DateTime(
                                  _dueAt.year,
                                  _dueAt.month,
                                  _dueAt.day,
                                  _dueAt.hour,
                                  minute,
                                );
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.error)),
                ],

                const SizedBox(height: 24),

                GoldButton(
                  text: _tr('Create task', 'Aufgabe erstellen', 'إضافة المهمة'),
                  isLoading: _loading,
                  onPressed: _loading ? null : _createTask,
                ),

                Center(
                  child: TextButton(
                    onPressed: _loading ? null : () => Navigator.pop(context),
                    child: Text(
                      _tr('Cancel', 'Abbrechen', 'إلغاء'),
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
