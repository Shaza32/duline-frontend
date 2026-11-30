import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/models/group_summary.dart';
import '../../lib/screens/tasks/my_tasks_screen.dart';
import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/state/global_state.dart';
import '../../lib/state/task_state.dart';

void main() {
  late AuthState auth;
  late TaskState tasks;
  late GlobalState global;
  late ApiClient api;
  late MockClient client;
  late List<http.Request> requests;
  late Future<http.Response> Function(http.Request) handler;

  GroupSummary group() =>
      GroupSummary(id: 10, name: 'Test group', code: 'TEST10', role: 'OWNER');

  Future<void> login(String id, {bool member = true}) => auth.setUser(
    id: id,
    email: 'user$id@example.invalid',
    name: 'User $id',
    accessToken: 'access-$id',
    refreshToken: 'refresh-$id',
    groups: member ? [group()] : [],
  );

  http.Response taskResponse({String assignee = '1'}) => http.Response(
    jsonEncode([
      {
        'id': 101,
        'title': 'Private personal task',
        'createdById': '1',
        'createdByName': 'User 1',
        'takenById': assignee,
        'takenByName': 'User $assignee',
        'createdAt': '2026-11-30T10:00:00Z',
        'completed': false,
      },
    ]),
    200,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});
    await login('1');
    global = GlobalState();
    requests = [];
    handler = (_) async => taskResponse();
    client = MockClient((request) {
      requests.add(request);
      return handler(request);
    });
    api = ApiClient(auth: auth, client: client);
    tasks = TaskState(apiClient: api);
  });

  tearDown(() {
    tasks.dispose();
    api.dispose();
    client.close();
    global.dispose();
    auth.dispose();
  });

  Future<void> open(WidgetTester tester, {bool settle = true}) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<TaskState>.value(value: tasks),
          ChangeNotifierProvider<GlobalState>.value(value: global),
          Provider<ApiClient>.value(value: api),
        ],
        child: const MaterialApp(home: Scaffold(body: MyTasksScreen())),
      ),
    );
    await tester.pump();
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> switchAccount(WidgetTester tester) async {
    await tester.runAsync(() async {
      await login('2').timeout(const Duration(seconds: 10));
    });
    await tester.pump();
    expect(auth.userId, '2');
  }

  testWidgets('Assignee can view personal tasks', (tester) async {
    await open(tester);
    expect(find.text('Private personal task'), findsOneWidget);
    expect(requests, hasLength(1));
    expect(requests.single.method, 'GET');
  });

  testWidgets('No groups means no task requests', (tester) async {
    await tester.runAsync(() async {
      await auth.setGroups([]).timeout(const Duration(seconds: 10));
    });
    expect(auth.groups, isEmpty);
    await open(tester);
    expect(find.text('No tasks in this category'), findsOneWidget);
    expect(find.text('Private personal task'), findsNothing);
    expect(requests, isEmpty);
  });

  testWidgets('Account switch hides old personal tasks', (tester) async {
    await open(tester);
    expect(find.text('Private personal task'), findsOneWidget);
    await switchAccount(tester);
    await tester.pumpAndSettle();
    expect(find.text('Private personal task'), findsNothing);
    expect(tasks.allTasks, isEmpty);
    expect(requests, hasLength(1));
  });

  testWidgets('Membership loss hides personal tasks', (tester) async {
    await open(tester);
    expect(find.text('Private personal task'), findsOneWidget);
    await tester.runAsync(() async {
      await auth.setGroups([]).timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(auth.groups, isEmpty);
    expect(find.text('No tasks in this category'), findsOneWidget);
    expect(find.text('Private personal task'), findsNothing);
    expect(requests, hasLength(1));
  });

  testWidgets('Delayed load cannot populate new account', (tester) async {
    final reply = Completer<http.Response>();
    handler = (_) => reply.future;
    await open(tester, settle: false);
    expect(requests, hasLength(1));
    await switchAccount(tester);
    reply.complete(taskResponse());
    await tester.pumpAndSettle();
    expect(tasks.allTasks, isEmpty);
    expect(find.text('Private personal task'), findsNothing);
    expect(requests, hasLength(1));
  });

  testWidgets('Membership loss invalidates delete confirmation', (
    tester,
  ) async {
    await open(tester);
    await tester.ensureVisible(find.byIcon(Icons.delete_outline));
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Delete task?'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await tester.runAsync(() async {
      await auth.setGroups([]).timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(auth.groups, isEmpty);
    expect(find.text('Private personal task'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets('Tasks assigned to another user are hidden', (tester) async {
    handler = (_) async => taskResponse(assignee: '2');
    await open(tester);
    expect(tasks.allTasks, hasLength(1));
    expect(find.text('Private personal task'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('Reassignment invalidates open delete confirmation', (
    tester,
  ) async {
    await open(tester);
    await tester.ensureVisible(find.byIcon(Icons.delete_outline));
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Delete task?'), findsOneWidget);
    handler = (_) async => taskResponse(assignee: '2');
    await tester.runAsync(() async {
      await tasks.loadTasks(10).timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(tasks.allTasks.single.takenById, '2');
    expect(find.text('Private personal task'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
