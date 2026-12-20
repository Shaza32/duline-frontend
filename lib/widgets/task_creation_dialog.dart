import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/family_task.dart';
import '../models/task_deadline.dart';
import '../state/auth_state.dart';
import '../state/task_state.dart';
import '../theme/app_colors.dart';
import '../widgets/gold_button.dart';

class TaskCreationDialog extends StatefulWidget {
  final int groupId;

  final int? sessionGeneration;
  final FamilyTask? task;

  const TaskCreationDialog({
    super.key,
    required this.groupId,
    this.sessionGeneration,
    this.task,
  });

  static Future<void> show(
    BuildContext context,
    int groupId, {
    FamilyTask? task,
  }) async {
    final auth = context.read<AuthState>();
    if (!auth.isLoggedIn || !auth.groups.any((g) => g.id == groupId)) return;
    final generation = auth.sessionGeneration;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TaskCreationDialog(
        groupId: groupId,
        sessionGeneration: generation,
        task: task,
      ),
    );
  }

  @override
  State<TaskCreationDialog> createState() => _TaskCreationDialogState();
}

class _TaskCreationDialogState extends State<TaskCreationDialog> {
  final _titleController = TextEditingController();

  late DateTime _dueAt;
  DateTime? _initialWall;
  bool _laterOccurrence = false;
  bool _initialLaterOccurrence = false;

  DateTime _wall(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day, date.hour, date.minute);

  bool get _editing => widget.task != null;
  bool get _changeDeadline =>
      !_editing ||
      (_hasDeadline
          ? _initialWall != _dueAt ||
                _laterOccurrence != _initialLaterOccurrence
          : _initialWall != null);

  bool _hasDeadline = true;
  bool _loading = false;
  String? _error;
  late final AuthState _auth;
  late final int _sessionGeneration;

  bool _creationUnconfirmed = false;
  bool _membershipInvalidated = false;

  bool get _isCurrentSession =>
      mounted && _auth.isCurrentSession(_sessionGeneration);

  bool get _hasGroupAccess =>
      _isCurrentSession &&
      !_membershipInvalidated &&
      _auth.groups.any((g) => g.id == widget.groupId);

  @override
  void initState() {
    super.initState();

    final task = widget.task;
    _titleController.text = task?.title ?? '';
    final initial = task?.dueDate;
    _initialWall = initial == null ? null : _wall(initial);
    _hasDeadline = task == null || initial != null;
    _dueAt =
        _initialWall ?? _wall(DateTime.now().add(const Duration(hours: 1)));
    if (initial != null) {
      final choices = resolveLocalDeadline(_dueAt);
      _initialLaterOccurrence =
          choices.length > 1 &&
          choices.last.toLocal().timeZoneOffset == initial.timeZoneOffset;
      _laterOccurrence = _initialLaterOccurrence;
    }

    _auth = context.read<AuthState>();
    _sessionGeneration = widget.sessionGeneration ?? _auth.sessionGeneration;

    _membershipInvalidated = !_hasGroupAccess;
    _auth.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (!mounted || _hasGroupAccess) return;

    // Never reactivate a dialog after access has been lost.
    _membershipInvalidated = true;

    _titleController.clear();
    setState(() {
      _loading = false;
      _error = null;
    });
  }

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
    _auth.removeListener(_onSessionChanged);
    _titleController.dispose();

    super.dispose();
  }

  void _setWallTime(DateTime wall) {
    if (wall == _dueAt) return;
    setState(() {
      _dueAt = wall;
      _laterOccurrence = wall == _initialWall && _initialLaterOccurrence;
      _error = null;
    });
  }

  Future<void> _selectDate() async {
    if (_inputsDisabled) return;
    final now = DateTime.now();

    final limit = _wall(now.add(const Duration(days: 365)));
    final date = await showDatePicker(
      context: context,
      initialDate: _dueAt.isBefore(_wall(now)) ? now : _dueAt,
      firstDate: DateUtils.dateOnly(now),
      lastDate: _dueAt.isAfter(limit) ? _dueAt : limit,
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

    if (date == null || _inputsDisabled) return;

    _setWallTime(
      DateTime.utc(date.year, date.month, date.day, _dueAt.hour, _dueAt.minute),
    );
  }

  Future<void> _createTask() async {
    if (_inputsDisabled) return;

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

    final choices = _hasDeadline && _changeDeadline
        ? resolveLocalDeadline(_dueAt)
        : const <DateTime>[];
    if (_hasDeadline && _changeDeadline && choices.isEmpty) {
      setState(() {
        _error = _tr(
          'This time does not exist on this date. Choose a different time.',
          'Diese Uhrzeit gibt es an diesem Datum nicht. Wähle eine andere Uhrzeit.',
          'هذا الوقت غير موجود في هذا التاريخ. اختر وقتًا آخر.',
        );
      });
      return;
    }
    final deadline = choices.isEmpty
        ? null
        : (_laterOccurrence ? choices.last : choices.first);
    if (deadline != null && !deadline.isAfter(DateTime.now())) {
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
      final result = _editing
          ? await tasks.updateTask(
              groupId: widget.groupId,
              taskId: int.parse(widget.task!.id),
              title: title,
              changeDeadline: _changeDeadline,
              dueDate: deadline,
            )
          : await tasks.addTask(
              groupId: widget.groupId,
              title: title,
              dueDate: deadline,
            );

      if (!_hasGroupAccess) return;

      switch (result) {
        case TaskOperationResult.success:
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.of(context).pop();
          } else {
            _showUnconfirmedCreation();
          }
          return;
        case TaskOperationResult.busy:
          setState(() {
            _error = _tr(
              'Another operation is running. Please wait.',
              'Ein anderer Vorgang läuft. Bitte warten.',
              'هناك عملية أخرى قيد التنفيذ. يرجى الانتظار.',
            );
          });
          break;
        case TaskOperationResult.cancelled:
        case TaskOperationResult.failed:
          _showUnconfirmedCreation();
          break;
      }
    } catch (_) {
      if (_hasGroupAccess) _showUnconfirmedCreation();
    } finally {
      if (_hasGroupAccess) {
        setState(() => _loading = false);
      }
    }
  }

  void _showUnconfirmedCreation() {
    if (!_hasGroupAccess) return;
    setState(() {
      _creationUnconfirmed = true;
      _error = _editing
          ? _tr(
              'Could not confirm the update. Close this dialog and refresh the task list.',
              'Änderung konnte nicht bestätigt werden. Bitte Fenster schließen und Aufgabenliste aktualisieren.',
              'تعذّر تأكيد التعديل. أغلق النافذة وحدّث قائمة المهام.',
            )
          : _tr(
              'Could not confirm task creation. Close this dialog and refresh the task list before retrying.',
              'Aufgabe konnte nicht bestätigt werden. Bitte Fenster schließen und Aufgabenliste aktualisieren.',
              'تعذر تأكيد إضافة المهمة. أغلق النافذة وحدّث قائمة المهام قبل المحاولة مجدداً.',
            );
    });
  }

  bool get _inputsDisabled =>
      _loading || !_hasGroupAccess || _creationUnconfirmed;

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
          onChanged: _inputsDisabled ? null : onChanged,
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
          _editing
              ? _tr('Edit task', 'Aufgabe bearbeiten', 'تعديل المهمة')
              : _tr('New task', 'Neue Aufgabe', 'مهمة جديدة'),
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
                  enabled: !_inputsDisabled,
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
                  onChanged: _inputsDisabled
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
                    onTap: _inputsDisabled ? null : _selectDate,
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
                              if (hour == null || _inputsDisabled) return;
                              _setWallTime(
                                DateTime.utc(
                                  _dueAt.year,
                                  _dueAt.month,
                                  _dueAt.day,
                                  hour,
                                  _dueAt.minute,
                                ),
                              );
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
                              if (minute == null || _inputsDisabled) return;
                              _setWallTime(
                                DateTime.utc(
                                  _dueAt.year,
                                  _dueAt.month,
                                  _dueAt.day,
                                  _dueAt.hour,
                                  minute,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_hasDeadline && resolveLocalDeadline(_dueAt).length > 1)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _tr(
                        'Use the second occurrence',
                        'Zweites Vorkommen verwenden',
                        'استخدم التوقيت الثاني',
                      ),
                      style: const TextStyle(color: AppColors.textPrimary),
                    ),
                    subtitle: Text(
                      _tr(
                        'The clock repeats this time on this date.',
                        'Die Uhrzeit kommt an diesem Datum zweimal vor.',
                        'تتكرر هذه الساعة في هذا التاريخ.',
                      ),
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    value: _laterOccurrence,
                    activeThumbColor: AppColors.gold,
                    onChanged: _inputsDisabled
                        ? null
                        : (value) => setState(() => _laterOccurrence = value),
                  ),

                if (!_isCurrentSession) ...[
                  const SizedBox(height: 12),
                  Text(
                    _tr(
                      'Session expired. Close this dialog.',
                      'Sitzung abgelaufen. Bitte Fenster schließen.',
                      'انتهت الجلسة. أغلق هذه النافذة.',
                    ),
                    style: const TextStyle(color: AppColors.error),
                  ),
                ] else if (!_hasGroupAccess) ...[
                  const SizedBox(height: 12),
                  Text(
                    _tr(
                      'Group access expired. Close this dialog.',
                      'Gruppenzugriff abgelaufen. Bitte Fenster schließen.',
                      'انتهت صلاحية الوصول للمجموعة. أغلق هذه النافذة.',
                    ),
                    style: const TextStyle(color: AppColors.error),
                  ),
                ] else if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.error)),
                ],

                const SizedBox(height: 24),

                GoldButton(
                  text: _editing
                      ? _tr('Save task', 'Aufgabe speichern', 'حفظ المهمة')
                      : _tr('Create task', 'Aufgabe erstellen', 'إضافة المهمة'),
                  isLoading: _loading,
                  onPressed: _inputsDisabled ? null : _createTask,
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
