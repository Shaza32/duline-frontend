// lib/services/task_api.dart
import 'dart:convert';

import '../models/checklist_item.dart';
import '../models/family_task.dart';
import '../models/task_deadline.dart';
import 'api_client.dart';

class TaskApi {
  final ApiClient client;
  TaskApi({required this.client});

  /// GET /api/tasks?groupId=...
  Future<List<FamilyTask>> getTasks(int groupId) async {
    final res = await client.get('/api/tasks?groupId=$groupId');

    if (res.statusCode == 200) {
      final list = jsonDecode(res.body) as List<dynamic>;
      return list
          .map((e) => FamilyTask.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception('Failed to load tasks: ${res.statusCode}');
  }

  /// POST /api/tasks?groupId=...
  Future<FamilyTask> createTask({
    required int groupId,
    required String title,
    DateTime? dueDate,
  }) async {
    final res = await client.post(
      '/api/tasks?groupId=$groupId',
      body: {'title': title, ...deadlineApiFields(dueDate)},
    );

    if (res.statusCode == 200 || res.statusCode == 201) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Create task failed: ${res.statusCode}');
  }

  Future<FamilyTask> updateTask({
    required int groupId,
    required int taskId,
    required String title,
    required bool changeDeadline,
    DateTime? dueDate,
  }) async {
    final res = await client.put(
      '/api/tasks/$taskId?groupId=$groupId',
      body: {'title': title, if (changeDeadline) ...deadlineApiFields(dueDate)},
    );
    if (res.statusCode == 200) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Update task failed: ${res.statusCode}');
  }

  /// PUT /api/tasks/{id}/take?groupId=...
  Future<FamilyTask> takeTask({
    required int groupId,
    required int taskId,
  }) async {
    final res = await client.put('/api/tasks/$taskId/take?groupId=$groupId');

    if (res.statusCode == 200) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Take task failed: ${res.statusCode}');
  }

  /// PUT /api/tasks/{id}/release?groupId=...
  Future<FamilyTask> releaseTask({
    required int groupId,
    required int taskId,
  }) async {
    final res = await client.put('/api/tasks/$taskId/release?groupId=$groupId');

    if (res.statusCode == 200) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Release task failed: ${res.statusCode}');
  }

  /// PUT /api/tasks/{id}/done?groupId=...
  Future<FamilyTask> markDone({
    required int groupId,
    required int taskId,
  }) async {
    final res = await client.put('/api/tasks/$taskId/done?groupId=$groupId');

    if (res.statusCode == 200) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Done failed: ${res.statusCode}');
  }

  /// PUT /api/tasks/{id}/undo?groupId=...
  Future<FamilyTask> undoDone({
    required int groupId,
    required int taskId,
  }) async {
    final res = await client.put('/api/tasks/$taskId/undo?groupId=$groupId');

    if (res.statusCode == 200) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('Undo failed: ${res.statusCode}');
  }

  /// DELETE /api/tasks/{id}?groupId=...
  Future<void> deleteTask({required int groupId, required int taskId}) async {
    final res = await client.delete('/api/tasks/$taskId?groupId=$groupId');

    if (res.statusCode != 200 && res.statusCode != 204) {
      throw Exception('Delete task failed: ${res.statusCode}');
    }
  }

  // ========= Shopping lists =========

  FamilyTask _taskOrThrow(dynamic res, String what) {
    if (res.statusCode == 200 || res.statusCode == 201) {
      return FamilyTask.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    }
    throw Exception('$what failed: ${res.statusCode}');
  }

  /// POST /api/tasks?groupId=... with kind SHOPPING_LIST.
  Future<FamilyTask> createShoppingList({
    required int groupId,
    required String title,
    List<ChecklistItemDraft> items = const [],
    DateTime? dueDate,
  }) async {
    final res = await client.post(
      '/api/tasks?groupId=$groupId',
      body: {
        'title': title,
        'kind': kTaskKindShoppingList,
        'items': items.map((e) => e.toJson()).toList(),
        ...deadlineApiFields(dueDate),
      },
    );
    return _taskOrThrow(res, 'Create shopping list');
  }

  /// POST /api/tasks/{id}/items?groupId=...
  Future<FamilyTask> addItem({
    required int groupId,
    required int taskId,
    required ChecklistItemDraft item,
  }) async {
    final res = await client.post(
      '/api/tasks/$taskId/items?groupId=$groupId',
      body: item.toJson(),
    );
    return _taskOrThrow(res, 'Add item');
  }

  /// PUT /api/tasks/{id}/items/{itemId}?groupId=...
  Future<FamilyTask> updateItem({
    required int groupId,
    required int taskId,
    required int itemId,
    required ChecklistItemDraft item,
  }) async {
    final res = await client.put(
      '/api/tasks/$taskId/items/$itemId?groupId=$groupId',
      body: {'name': item.name.trim(), 'quantity': item.quantity?.trim()},
    );
    return _taskOrThrow(res, 'Update item');
  }

  /// PUT /api/tasks/{id}/items/{itemId}/check or /uncheck
  Future<FamilyTask> setItemChecked({
    required int groupId,
    required int taskId,
    required int itemId,
    required bool checked,
  }) async {
    final action = checked ? 'check' : 'uncheck';
    final res = await client.put(
      '/api/tasks/$taskId/items/$itemId/$action?groupId=$groupId',
    );
    return _taskOrThrow(res, 'Check item');
  }

  /// DELETE /api/tasks/{id}/items/{itemId}?groupId=...
  Future<FamilyTask> deleteItem({
    required int groupId,
    required int taskId,
    required int itemId,
  }) async {
    final res = await client.delete(
      '/api/tasks/$taskId/items/$itemId?groupId=$groupId',
    );
    return _taskOrThrow(res, 'Delete item');
  }
}
