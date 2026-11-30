import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/localization/app_strings.dart';
import '../../lib/models/group_summary.dart';
import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/state/task_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthState auth;

  List<GroupSummary> groups(List<int> ids) => ids
      .map(
        (id) => GroupSummary(
          id: id,
          name: 'Group $id',
          code: 'code$id',
          role: 'MEMBER',
        ),
      )
      .toList();

  Future<void> login({String id = '1'}) {
    return auth.setUser(
      id: id,
      email: 'user$id@example.invalid',
      name: 'User $id',
      accessToken: 'access-$id',
      refreshToken: 'refresh-$id',
      groups: groups(id == '1' ? [10, 20, 30] : [20]),
    );
  }

  Map<String, dynamic> taskJson({
    int id = 101,
    String title = 'Test task',
    String userId = '1',
  }) {
    return {
      'id': id,
      'title': title,
      'createdById': userId,
      'createdByName': 'User $userId',
      'takenById': userId,
      'createdAt': '2026-11-30T10:00:00Z',
      'completed': false,
    };
  }

  http.Response taskResponse({
    int id = 101,
    String title = 'Test task',
    String userId = '1',
  }) {
    return http.Response(
      jsonEncode([taskJson(id: id, title: title, userId: userId)]),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  TaskState createState(Future<http.Response> Function(http.Request) handler) {
    final client = MockClient(handler);
    final api = ApiClient(auth: auth, client: client);
    final state = TaskState(apiClient: api);

    addTearDown(() {
      state.dispose();
      client.close();
    });

    return state;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});

    await login();
  });

  tearDown(() => auth.dispose());

  // ========= Cache isolation =========

  test('Task cache is cleared immediately on logout', () async {
    final state = createState((_) async => taskResponse());

    await state.loadTasks(10);

    expect(state.tasks, hasLength(1));
    expect(state.tasksByGroup, contains(10));
    expect(state.allTasks, hasLength(1));

    final logout = auth.logout();

    expect(state.tasks, isEmpty);
    expect(state.tasksByGroup, isEmpty);
    expect(state.allTasks, isEmpty);
    expect(state.loadingTasks, isFalse);
    expect(state.error, isNull);

    await logout;
  });

  test('Switching accounts clears previous task data', () async {
    final state = createState((request) async {
      final token = request.headers['authorization'];

      if (token == 'Bearer access-2') {
        return taskResponse(id: 202, title: 'Account B task', userId: '2');
      }

      return taskResponse(title: 'Account A task');
    });

    await state.loadTasks(10);

    expect(state.allTasks.single.title, 'Account A task');

    await login(id: '2');

    expect(state.allTasks, isEmpty);
    expect(state.tasksByGroup, isEmpty);

    await state.loadTasks(20);

    expect(state.allTasks.single.title, 'Account B task');
    expect(state.tasksByGroup.containsKey(10), isFalse);
    expect(state.tasksByGroup.containsKey(20), isTrue);
  });

  test('Same account login clears previous cache', () async {
    final state = createState((_) async => taskResponse());

    await state.loadTasks(10);

    final oldGeneration = auth.sessionGeneration;

    await login();

    expect(auth.sessionGeneration, isNot(oldGeneration));
    expect(state.tasksByGroup, isEmpty);
    expect(state.allTasks, isEmpty);
  });

  // ========= Delayed responses =========

  test('Delayed response cannot restore tasks after logout', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    final state = createState((_) {
      started.complete();
      return reply.future;
    });

    final pending = state.loadTasks(10);

    await started.future;
    await auth.logout();

    reply.complete(taskResponse());

    await pending;

    expect(state.tasksByGroup, isEmpty);
    expect(state.allTasks, isEmpty);
    expect(state.loadingTasks, isFalse);
    expect(state.error, isNull);
  });

  test('Old response cannot overwrite new account data', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    final state = createState((request) async {
      if (request.headers['authorization'] == 'Bearer access-1') {
        started.complete();
        return reply.future;
      }

      return taskResponse(id: 202, title: 'New account task', userId: '2');
    });

    final oldRequest = state.loadTasks(10);

    await started.future;
    await login(id: '2');

    await state.loadTasks(20);

    reply.complete(taskResponse(title: 'Old account task'));

    await oldRequest;

    expect(state.allTasks, hasLength(1));
    expect(state.allTasks.single.title, 'New account task');
    expect(state.tasksByGroup.containsKey(10), isFalse);
    expect(state.loadingTasks, isFalse);
    expect(state.error, isNull);
  });

  test('Old failure cannot set error in new session', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    final state = createState((_) {
      started.complete();
      return reply.future;
    });

    final pending = state.loadTasks(10);

    await started.future;
    await login(id: '2');

    reply.complete(http.Response('{}', 500));

    await pending;

    expect(state.error, isNull);
    expect(state.loadingTasks, isFalse);
    expect(state.allTasks, isEmpty);
  });

  // ========= Multiple groups =========

  test('Loading multiple groups stops after logout', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    var requests = 0;

    final state = createState((_) {
      requests++;
      started.complete();
      return reply.future;
    });

    final pending = state.loadAllTasksFromGroups([10, 20, 30]);

    await started.future;
    await auth.logout();

    reply.complete(taskResponse());

    await pending;

    expect(requests, 1);
    expect(state.tasksByGroup, isEmpty);
    expect(state.loadingTasks, isFalse);
  });

  test('Failed multi-group load preserves existing cache', () async {
    final state = createState((request) async {
      final groupId = request.url.queryParameters['groupId'];

      if (groupId == '30') {
        return http.Response('{}', 500);
      }

      return taskResponse();
    });

    await state.loadTasks(10);

    await state.loadAllTasksFromGroups([20, 30]);

    expect(state.tasksByGroup.containsKey(10), isTrue);
    expect(state.tasksByGroup.containsKey(20), isFalse);
    expect(state.error, isNotNull);
    expect(state.loadingTasks, isFalse);
  });

  // ========= Mutation protection =========

  test('Old task mutation cannot reload after account switch', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    var requests = 0;

    final state = createState((_) {
      requests++;
      started.complete();
      return reply.future;
    });

    final pending = state.addTask(groupId: 10, title: 'Old account task');

    await started.future;
    await login(id: '2');

    reply.complete(http.Response(jsonEncode(taskJson()), 201));

    await pending;

    expect(requests, 1);
    expect(state.allTasks, isEmpty);
    expect(state.error, isNull);
    expect(state.loadingTasks, isFalse);
  });

  test('Removed group cannot be restored by pending load', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    final state = createState((_) {
      started.complete();
      return reply.future;
    });

    final pending = state.loadTasks(10);

    await started.future;

    state.removeGroupTasks(10);

    reply.complete(taskResponse());

    await pending;

    expect(state.tasksByGroup.containsKey(10), isFalse);
    expect(state.loadingTasks, isFalse);
    expect(state.error, isNull);
  });

  // ========= Concurrent operations =========

  test('Overlapping operations do not start extra requests', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    var requests = 0;

    final state = createState((_) {
      requests++;
      started.complete();
      return reply.future;
    });

    final first = state.loadTasks(10);

    await started.future;

    await state.loadTasks(20);

    expect(requests, 1);
    expect(state.loadingTasks, isTrue);

    reply.complete(taskResponse());

    await first;

    expect(state.loadingTasks, isFalse);
    expect(state.tasksByGroup.containsKey(10), isTrue);
    expect(state.tasksByGroup.containsKey(20), isFalse);
  });

  test('Logged out user cannot start task requests', () async {
    var requests = 0;

    final state = createState((_) async {
      requests++;
      return taskResponse();
    });

    await auth.logout();

    await state.loadTasks(10);
    await state.loadAllTasksFromGroups([10, 20]);
    await state.addTask(groupId: 10, title: 'Blocked task');
    await state.deleteTask(101, groupId: 10);

    expect(requests, 0);
    expect(state.allTasks, isEmpty);
    expect(state.loadingTasks, isFalse);
  });

  // ========= Language and cache protection =========

  test('Selected language survives session changes', () async {
    final state = createState((_) async => taskResponse());

    state.switchLang(AppLang.de);

    await auth.logout();
    await login(id: '2');

    expect(state.currentLang, AppLang.de);
  });

  test('External code cannot modify cache collections', () async {
    final state = createState((_) async => taskResponse());

    await state.loadTasks(10);

    expect(() => state.tasksByGroup.clear(), throwsUnsupportedError);

    expect(() => state.tasksByGroup[10]!.clear(), throwsUnsupportedError);

    expect(() => state.allTasks.clear(), throwsUnsupportedError);

    expect(state.allTasks, hasLength(1));
  });

  test('Token refresh does not clear current task cache', () async {
    final state = createState((_) async => taskResponse());

    await state.loadTasks(10);

    final generation = auth.sessionGeneration;

    await auth.setAccessToken('updated-access');

    expect(auth.sessionGeneration, generation);
    expect(state.allTasks, hasLength(1));
    expect(state.tasksByGroup.containsKey(10), isTrue);
  });

  // ========= Resource lifecycle =========

  test('Pending response is safe after TaskState disposal', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();

    final client = MockClient((_) {
      started.complete();
      return reply.future;
    });

    addTearDown(client.close);

    final state = TaskState(
      apiClient: ApiClient(auth: auth, client: client),
    );

    final pending = state.loadTasks(10);

    await started.future;

    state.dispose();

    reply.complete(taskResponse());

    await pending;

    await auth.logout();

    expect(state.allTasks, isEmpty);
  });

  // ========= Explicit task creation results =========

  test('Task creation returns success after cache reload', () async {
    final methods = <String>[];
    final state = createState((request) async {
      methods.add(request.method);
      if (request.method == 'POST') {
        return http.Response(
          jsonEncode(taskJson()),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return taskResponse();
    });

    final result = await state.addTask(groupId: 10, title: 'Test task');

    expect(result, TaskOperationResult.success);
    expect(methods, ['POST', 'GET']);
    expect(state.tasksByGroup[10], hasLength(1));
    expect(state.error, isNull);
    expect(state.loadingTasks, isFalse);
  });

  test('Task creation returns busy without sending another request', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    var requests = 0;
    final state = createState((_) {
      requests++;
      if (!started.isCompleted) started.complete();
      return reply.future;
    });
    final pending = state.loadTasks(10);
    await started.future;
    final result = await state.addTask(groupId: 10, title: 'Blocked task');
    reply.complete(taskResponse());
    await pending;

    expect(result, TaskOperationResult.busy);
    expect(requests, 1);
    expect(state.loadingTasks, isFalse);
  });

  test('Task creation returns cancelled after account switch', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    var requests = 0;
    final state = createState((_) {
      requests++;
      if (!started.isCompleted) started.complete();
      return reply.future;
    });
    final pending = state.addTask(groupId: 10, title: 'Old task');
    await started.future;
    await login(id: '2');
    reply.complete(
      http.Response(
        jsonEncode(taskJson()),
        201,
        headers: {'content-type': 'application/json'},
      ),
    );

    expect(await pending, TaskOperationResult.cancelled);
    expect(requests, 1);
    expect(state.allTasks, isEmpty);
    expect(state.error, isNull);
    expect(state.loadingTasks, isFalse);
  });

  test('Task creation returns failed on server error', () async {
    var requests = 0;
    final state = createState((_) async {
      requests++;
      return http.Response('{}', 500);
    });
    final result = await state.addTask(groupId: 10, title: 'Test task');

    expect(result, TaskOperationResult.failed);
    expect(requests, 1);
    expect(state.error, isNotNull);
    expect(state.loadingTasks, isFalse);
    expect(state.allTasks, isEmpty);
  });

  test('Non-member cannot send any task requests', () async {
    var requests = 0;
    final state = createState((_) async {
      requests++;
      return taskResponse();
    });
    await state.loadTasks(99);
    await state.loadAllTasksFromGroups([10, 99]);
    expect(
      await state.addTask(groupId: 99, title: 'Blocked'),
      TaskOperationResult.cancelled,
    );
    await state.toggleTake(101, groupId: 99, currentUserId: '1');
    await state.toggleDone(101, groupId: 99);
    await state.deleteTask(101, groupId: 99);
    expect(requests, 0);
    expect(state.allTasks, isEmpty);
  });

  test('Membership loss removes only revoked group cache', () async {
    final state = createState((_) async => taskResponse());
    await state.loadTasks(20);
    await state.loadTasks(10);
    await auth.setGroups(groups([20]));
    expect(state.tasksByGroup.keys, [20]);
    expect(state.tasks, isEmpty);
    expect(state.allTasks, hasLength(1));
  });

  test(
    'Revoked and restored membership cannot restore pending response',
    () async {
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final state = createState((_) {
        started.complete();
        return reply.future;
      });
      final pending = state.loadTasks(10);
      await started.future;
      await auth.setGroups(groups([20]));
      await auth.setGroups(groups([10, 20]));
      reply.complete(taskResponse());
      await pending;
      expect(state.tasksByGroup, isEmpty);
      expect(state.loadingTasks, isFalse);
    },
  );

  test('Membership loss cancels creation without reloading', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    var requests = 0;
    final state = createState((_) {
      requests++;
      if (!started.isCompleted) started.complete();
      return reply.future;
    });
    final pending = state.addTask(groupId: 10, title: 'Pending');
    await started.future;
    await auth.setGroups(groups([20]));
    reply.complete(http.Response(jsonEncode(taskJson()), 201));
    expect(await pending, TaskOperationResult.cancelled);
    expect(requests, 1);
    expect(state.allTasks, isEmpty);
  });

  test('Membership loss stops multi-group loading', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    var requests = 0;
    final state = createState((_) {
      requests++;
      if (!started.isCompleted) started.complete();
      return reply.future;
    });
    final pending = state.loadAllTasksFromGroups([10, 20]);
    await started.future;
    await auth.setGroups(groups([10]));
    reply.complete(taskResponse());
    await pending;
    expect(requests, 1);
    expect(state.allTasks, isEmpty);
  });
}
