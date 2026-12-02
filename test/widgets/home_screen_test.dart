import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/models/group_summary.dart';
import '../../lib/screens/home/home_screen.dart';
import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/state/global_state.dart';
import '../../lib/state/task_state.dart';
import '../../lib/widgets/group_progress_card.dart';
import '../../lib/widgets/dashboard_stat_card.dart';

void main() {
  late AuthState auth;
  late TaskState tasks;
  late GlobalState global;
  late ApiClient api;
  late MockClient client;
  late List<http.Request> requests;
  late Future<http.Response> Function(http.Request) handler;

  GroupSummary group({String role = 'OWNER'}) =>
      GroupSummary(id: 10, name: 'Test group', code: 'TEST10', role: role);

  Future<void> login(String id, {bool member = true}) => auth.setUser(
    id: id,
    email: 'user$id@example.invalid',
    name: 'User $id',
    accessToken: 'access-$id',
    refreshToken: 'refresh-$id',
    groups: member && id == '1' ? [group()] : [],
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
        child: MaterialApp(
          home: Scaffold(
            body: HomeScreen(onOpenGroup: (_, __) {}, onAddGroup: () {}),
          ),
        ),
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

  Future<void> refresh(WidgetTester tester, {bool settle = true}) async {
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump();
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> changeGroups(
    WidgetTester tester,
    List<GroupSummary> groups,
  ) async {
    await tester.runAsync(() async {
      await auth.setGroups(groups).timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
  }

  Future<void> openActions(WidgetTester tester) async {
    final card = tester.widget<GroupProgressCard>(
      find.byType(GroupProgressCard),
    );
    card.onMore?.call();
    await tester.pumpAndSettle();
    expect(find.text('Edit group'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
  }

  String total(WidgetTester tester) => tester
      .widgetList<DashboardStatCard>(find.byType(DashboardStatCard))
      .firstWhere((card) => card.title == 'Total tasks')
      .value;

  testWidgets('Dashboard counts current group tasks', (tester) async {
    await open(tester);
    expect(total(tester), '—');
    await refresh(tester);
    expect(total(tester), '1');
    expect(find.text('Test group'), findsOneWidget);
    expect(requests, hasLength(1));
  });

  testWidgets('Account switch clears old dashboard data', (tester) async {
    await open(tester);
    await refresh(tester);
    await switchAccount(tester);
    await tester.pumpAndSettle();
    expect(find.text('User 1'), findsNothing);
    expect(find.text('User 2'), findsOneWidget);
    expect(find.text('Test group'), findsNothing);
    expect(total(tester), '0');
    expect(tasks.allTasks, isEmpty);
  });

  testWidgets('Membership loss excludes cached group totals', (tester) async {
    await open(tester);
    await refresh(tester);
    expect(total(tester), '1');
    await changeGroups(tester, []);
    expect(total(tester), '0');
    expect(find.byType(GroupProgressCard), findsNothing);
  });

  testWidgets('Delayed refresh cannot populate new account', (tester) async {
    final reply = Completer<http.Response>();
    handler = (_) => reply.future;
    await open(tester);
    await refresh(tester, settle: false);
    expect(requests, hasLength(1));
    await switchAccount(tester);
    reply.complete(taskResponse());
    await tester.pumpAndSettle();
    expect(tasks.allTasks, isEmpty);
    expect(total(tester), '0');
    expect(find.text('Test group'), findsNothing);
  });

  testWidgets('Membership loss hides open invitation sheet', (tester) async {
    await open(tester);
    await openActions(tester);
    await changeGroups(tester, []);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text('Edit group'), findsNothing);
    expect(find.text('Delete group'), findsNothing);
    expect(find.text('Test group'), findsNothing);
  });

  testWidgets('Owner role loss removes management actions', (tester) async {
    await open(tester);
    await openActions(tester);
    await changeGroups(tester, [group(role: 'MEMBER')]);
    expect(find.text('Edit group'), findsNothing);
    expect(find.text('Delete group'), findsNothing);
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testWidgets('Account switch hides open invitation sheet', (tester) async {
    await open(tester);
    await openActions(tester);
    await switchAccount(tester);
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text('Test group'), findsNothing);
    expect(find.text('Delete group'), findsNothing);
  });
}
