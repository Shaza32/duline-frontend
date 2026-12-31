import 'package:flutter/foundation.dart';

import '../localization/app_strings.dart';
import '../models/checklist_item.dart';
import '../models/family_task.dart';
import '../services/api_client.dart';
import '../services/task_api.dart';
import 'auth_state.dart';

enum TaskOperationResult { success, busy, cancelled, failed }

class TaskState extends ChangeNotifier {
  final ApiClient apiClient;
  late final TaskApi _taskApi;
  late final AuthState _auth;

  late int _sessionGeneration;
  Set<int> _memberGroups = {};

  Set<int> _currentGroups() => _auth.isLoggedIn
      ? _auth.groups.map((group) => group.id).toSet()
      : <int>{};

  bool _hasGroupAccess(int groupId) =>
      !_disposed &&
      _auth.isLoggedIn &&
      _auth.groups.any((group) => group.id == groupId);

  bool _disposed = false;
  int _operationId = 0;
  Set<int> _operationGroups = {};

  TaskState({required this.apiClient}) {
    _auth = apiClient.auth;
    _taskApi = TaskApi(client: apiClient);
    _sessionGeneration = _auth.sessionGeneration;
    _memberGroups = _currentGroups();

    _auth.addListener(_onAuthChanged);
  }

  // ========= Session lifecycle =========

  void _onAuthChanged() {
    if (_disposed) return;

    final nextGroups = _currentGroups();
    final sessionChanged = _sessionGeneration != _auth.sessionGeneration;
    final lostGroups = _memberGroups.difference(nextGroups);
    _memberGroups = nextGroups;
    if (!sessionChanged && lostGroups.isEmpty) return;

    _sessionGeneration = _auth.sessionGeneration;
    _operationId++;
    _itemBusyTasks.clear();
    if (sessionChanged) {
      _tasksByGroup.clear();
    } else {
      _tasksByGroup.removeWhere((id, _) => !nextGroups.contains(id));
    }
    if (sessionChanged || !nextGroups.contains(_activeGroupId)) {
      _activeGroupId = null;
    }
    _loadingTasks = false;
    _error = null;

    notifyListeners();
  }

  bool _isCurrentSession(int generation) {
    return !_disposed && _auth.isCurrentSession(generation);
  }

  bool _isCurrentOperation(int generation, int operation) {
    return _isCurrentSession(generation) &&
        _operationId == operation &&
        _operationGroups.every(_hasGroupAccess);
  }

  @override
  void dispose() {
    _disposed = true;
    _operationId++;

    _auth.removeListener(_onAuthChanged);
    _tasksByGroup.clear();
    _itemBusyTasks.clear();

    super.dispose();
  }

  // ========= Language =========

  AppLang _currentLang = AppLang.en;

  AppLang get currentLang => _currentLang;

  AppStrings get strings => kStrings[_currentLang] ?? kStrings[AppLang.en]!;

  void switchLang(AppLang lang) {
    if (_disposed || _currentLang == lang) return;

    _currentLang = lang;
    notifyListeners();
  }

  // ========= Data =========

  final Map<int, List<FamilyTask>> _tasksByGroup = {};

  int? _activeGroupId;

  bool _loadingTasks = false;
  String? _error;

  bool get loadingTasks => _loadingTasks;

  String? get error => _error;

  Map<int, List<FamilyTask>> get tasksByGroup => Map.unmodifiable(
    Map<int, List<FamilyTask>>.fromEntries(
      _tasksByGroup.entries.where((entry) => _hasGroupAccess(entry.key)),
    ),
  );

  List<FamilyTask> get tasks =>
      tasksByGroup[_activeGroupId] ?? const <FamilyTask>[];

  List<FamilyTask> get allTasks =>
      List.unmodifiable(tasksByGroup.values.expand((items) => items));

  // ========= Helpers =========

  String displayName(String? userId) => userId ?? '-';

  List<FamilyTask> myTasks(String currentUserId, {bool hideCompleted = true}) {
    if (!_auth.isLoggedIn || _auth.userId != currentUserId) {
      return [];
    }

    return allTasks.where((task) {
      if (task.takenById != currentUserId) return false;
      if (hideCompleted && task.completed) return false;

      return true;
    }).toList();
  }

  int? groupIdForTask(int taskId) {
    for (final entry in tasksByGroup.entries) {
      if (entry.value.any((task) => int.tryParse(task.id) == taskId)) {
        return entry.key;
      }
    }

    return null;
  }

  FamilyTask _findTask(int groupId, int taskId) {
    return (_tasksByGroup[groupId] ?? const <FamilyTask>[]).firstWhere(
      (task) => int.tryParse(task.id) == taskId,
    );
  }

  void removeGroupTasks(int groupId) {
    if (_disposed || !_auth.isLoggedIn) return;

    // Invalidate pending operations to prevent cache restoration.
    _operationId++;

    _tasksByGroup.remove(groupId);

    if (_activeGroupId == groupId) {
      _activeGroupId = null;
    }

    _loadingTasks = false;
    _error = null;

    notifyListeners();
  }

  // ========= Operation lifecycle =========

  Future<void> _runOperation(
    Future<void> Function(int generation, int operation) action, {
    required Set<int> groups,
  }) async {
    await _runOperationWithResult(action, groups: groups);
  }

  Future<TaskOperationResult> _runOperationWithResult(
    Future<void> Function(int generation, int operation) action, {
    required Set<int> groups,
  }) async {
    final generation = _auth.sessionGeneration;

    if (!_isCurrentSession(generation) || !groups.every(_hasGroupAccess)) {
      return TaskOperationResult.cancelled;
    }

    if (_loadingTasks) {
      return TaskOperationResult.busy;
    }

    final operation = ++_operationId;
    _operationGroups = Set<int>.of(groups);

    _loadingTasks = true;
    _error = null;

    notifyListeners();

    try {
      if (!_isCurrentOperation(generation, operation)) {
        return TaskOperationResult.cancelled;
      }

      await action(generation, operation);

      if (!_isCurrentOperation(generation, operation)) {
        return TaskOperationResult.cancelled;
      }

      return TaskOperationResult.success;
    } catch (exception) {
      if (!_isCurrentOperation(generation, operation)) {
        return TaskOperationResult.cancelled;
      }

      _error = exception.toString();

      return TaskOperationResult.failed;
    } finally {
      if (_isCurrentSession(generation) && _operationId == operation) {
        _operationGroups = {};
        _loadingTasks = false;
        notifyListeners();
      }
    }
  }

  Future<void> _reloadGroup(int groupId, int generation, int operation) async {
    if (!_isCurrentOperation(generation, operation)) {
      return;
    }

    final result = await _taskApi.getTasks(groupId);

    if (!_isCurrentOperation(generation, operation)) {
      return;
    }

    _tasksByGroup[groupId] = List<FamilyTask>.unmodifiable(result);

    _activeGroupId = groupId;
  }

  // ========= Load tasks =========

  Future<void> loadTasks(int groupId) {
    return _runOperation((generation, operation) async {
      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});
  }

  Future<void> loadAllTasksFromGroups(List<int> groupIds) {
    final requestedGroups = groupIds.toSet().toList();
    // Reject mixed authorized and unauthorized requests as a whole.
    if (!requestedGroups.every(_hasGroupAccess)) return Future<void>.value();

    return _runOperation((generation, operation) async {
      final results = <int, List<FamilyTask>>{};

      for (final groupId in requestedGroups) {
        if (!_isCurrentOperation(generation, operation)) {
          return;
        }

        final result = await _taskApi.getTasks(groupId);

        if (!_isCurrentOperation(generation, operation)) {
          return;
        }

        results[groupId] = List<FamilyTask>.unmodifiable(result);
      }

      if (!_isCurrentOperation(generation, operation)) {
        return;
      }

      // Publish the complete result only after all requests succeed.
      _tasksByGroup
        ..clear()
        ..addAll(results);

      if (!_tasksByGroup.containsKey(_activeGroupId)) {
        _activeGroupId = null;
      }
    }, groups: requestedGroups.toSet());
  }

  // ========= Create task =========

  Future<TaskOperationResult> addTask({
    required int groupId,
    required String title,
    DateTime? dueDate,
  }) async {
    final trimmedTitle = title.trim();

    if (trimmedTitle.isEmpty) {
      return TaskOperationResult.failed;
    }

    return _runOperationWithResult((generation, operation) async {
      await _taskApi.createTask(
        groupId: groupId,
        title: trimmedTitle,
        dueDate: dueDate,
      );

      if (!_isCurrentOperation(generation, operation)) {
        return;
      }

      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});
  }

  Future<TaskOperationResult> updateTask({
    required int groupId,
    required int taskId,
    required String title,
    required bool changeDeadline,
    DateTime? dueDate,
  }) {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) return Future.value(TaskOperationResult.failed);

    return _runOperationWithResult((generation, operation) async {
      await _taskApi.updateTask(
        groupId: groupId,
        taskId: taskId,
        title: trimmedTitle,
        changeDeadline: changeDeadline,
        dueDate: dueDate,
      );
      if (_isCurrentOperation(generation, operation)) {
        await _reloadGroup(groupId, generation, operation);
      }
    }, groups: {groupId});
  }

  // ========= Take / Release =========

  Future<void> toggleTake(
    int taskId, {
    required int groupId,
    required String currentUserId,
  }) {
    if (_auth.userId != currentUserId) {
      return Future<void>.value();
    }

    return _runOperation((generation, operation) async {
      final task = _findTask(groupId, taskId);

      if (task.takenById == null) {
        await _taskApi.takeTask(groupId: groupId, taskId: taskId);
      } else if (task.takenById == currentUserId) {
        await _taskApi.releaseTask(groupId: groupId, taskId: taskId);
      } else {
        return;
      }

      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});
  }

  Future<void> toggleTakeGlobal(
    int taskId, {
    required String currentUserId,
  }) async {
    final groupId = groupIdForTask(taskId);

    if (groupId == null) {
      _reportMissingGroup(taskId);
      return;
    }

    await toggleTake(taskId, groupId: groupId, currentUserId: currentUserId);
  }

  // ========= Done / Undo =========

  Future<void> toggleDone(int taskId, {required int groupId}) {
    return _runOperation((generation, operation) async {
      final task = _findTask(groupId, taskId);

      if (task.completed) {
        await _taskApi.undoDone(groupId: groupId, taskId: taskId);
      } else {
        await _taskApi.markDone(groupId: groupId, taskId: taskId);
      }

      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});
  }

  Future<void> toggleDoneGlobal(int taskId) async {
    final groupId = groupIdForTask(taskId);

    if (groupId == null) {
      _reportMissingGroup(taskId);
      return;
    }

    await toggleDone(taskId, groupId: groupId);
  }

  // ========= Delete task =========

  Future<void> deleteTask(int taskId, {required int groupId}) {
    return _runOperation((generation, operation) async {
      await _taskApi.deleteTask(groupId: groupId, taskId: taskId);

      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});
  }

  Future<void> deleteTaskGlobal(int taskId) async {
    final groupId = groupIdForTask(taskId);

    if (groupId == null) {
      _reportMissingGroup(taskId);
      return;
    }

    await deleteTask(taskId, groupId: groupId);
  }

  void _reportMissingGroup(int taskId) {
    if (_disposed || !_auth.isLoggedIn || _loadingTasks) {
      return;
    }

    _error = 'Group not found for task $taskId';

    notifyListeners();
  }

  // ========= Shopping lists =========

  /// Finds a cached task, or null when it is gone or the group is not visible.
  FamilyTask? findTask(int groupId, int taskId) {
    final list = tasksByGroup[groupId];
    if (list == null) return null;
    for (final task in list) {
      if (int.tryParse(task.id) == taskId) return task;
    }
    return null;
  }

  /// Creates a shopping list and returns it, or null when it failed.
  Future<FamilyTask?> addShoppingList({
    required int groupId,
    required String title,
    List<ChecklistItemDraft> items = const [],
    DateTime? dueDate,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) return null;

    FamilyTask? created;
    final result = await _runOperationWithResult((generation, operation) async {
      created = await _taskApi.createShoppingList(
        groupId: groupId,
        title: trimmedTitle,
        items: items.where((item) => item.name.trim().isNotEmpty).toList(),
        dueDate: dueDate,
      );

      if (!_isCurrentOperation(generation, operation)) {
        return;
      }

      await _reloadGroup(groupId, generation, operation);
    }, groups: {groupId});

    return result == TaskOperationResult.success ? created : null;
  }

  // Item changes run per list, so ticking items does not block the screen.
  final Set<int> _itemBusyTasks = {};

  bool isItemBusy(int taskId) => _itemBusyTasks.contains(taskId);

  Future<TaskOperationResult> addItem({
    required int groupId,
    required int taskId,
    required String name,
    String? quantity,
  }) {
    if (name.trim().isEmpty) return Future.value(TaskOperationResult.failed);
    return _runItemOperation(
      groupId,
      taskId,
      () => _taskApi.addItem(
        groupId: groupId,
        taskId: taskId,
        item: ChecklistItemDraft(name, quantity),
      ),
    );
  }

  Future<TaskOperationResult> updateItem({
    required int groupId,
    required int taskId,
    required int itemId,
    required String name,
    String? quantity,
  }) {
    if (name.trim().isEmpty) return Future.value(TaskOperationResult.failed);
    return _runItemOperation(
      groupId,
      taskId,
      () => _taskApi.updateItem(
        groupId: groupId,
        taskId: taskId,
        itemId: itemId,
        item: ChecklistItemDraft(name, quantity),
      ),
    );
  }

  Future<TaskOperationResult> setItemChecked({
    required int groupId,
    required int taskId,
    required int itemId,
    required bool checked,
  }) {
    return _runItemOperation(
      groupId,
      taskId,
      () => _taskApi.setItemChecked(
        groupId: groupId,
        taskId: taskId,
        itemId: itemId,
        checked: checked,
      ),
    );
  }

  Future<TaskOperationResult> deleteItem({
    required int groupId,
    required int taskId,
    required int itemId,
  }) {
    return _runItemOperation(
      groupId,
      taskId,
      () =>
          _taskApi.deleteItem(groupId: groupId, taskId: taskId, itemId: itemId),
    );
  }

  Future<TaskOperationResult> _runItemOperation(
    int groupId,
    int taskId,
    Future<FamilyTask> Function() request,
  ) async {
    final generation = _auth.sessionGeneration;

    if (!_isCurrentSession(generation) || !_hasGroupAccess(groupId)) {
      return TaskOperationResult.cancelled;
    }
    if (_itemBusyTasks.contains(taskId)) {
      return TaskOperationResult.busy;
    }

    _itemBusyTasks.add(taskId);
    notifyListeners();

    try {
      final updated = await request();

      if (!_isCurrentSession(generation) || !_hasGroupAccess(groupId)) {
        return TaskOperationResult.cancelled;
      }

      final list = _tasksByGroup[groupId];
      if (list != null) {
        _tasksByGroup[groupId] = List<FamilyTask>.unmodifiable(
          list.map((task) => task.id == updated.id ? updated : task),
        );
      }
      return TaskOperationResult.success;
    } catch (_) {
      if (!_isCurrentSession(generation) || !_hasGroupAccess(groupId)) {
        return TaskOperationResult.cancelled;
      }
      return TaskOperationResult.failed;
    } finally {
      if (!_disposed && _itemBusyTasks.remove(taskId)) {
        notifyListeners();
      }
    }
  }
}
