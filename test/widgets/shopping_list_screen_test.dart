import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/models/family_task.dart';
import '../../lib/models/group_summary.dart';
import '../../lib/screens/groups/group_tasks_screen.dart';
import '../../lib/screens/shopping/shopping_list_screen.dart';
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

  // Server-side copy of the list, changed by the fake endpoints.
  late List<Map<String, dynamic>> items;
  late bool listExists;
  var nextItemId = 500;

  Map<String, dynamic> listJson() => {
    'id': 201,
    'title': 'Weekend shopping',
    'kind': 'SHOPPING_LIST',
    'createdById': '1',
    'createdByName': 'User 1',
    'createdAt': '2026-12-30T10:00:00Z',
    'completed': false,
    'items': items,
    'itemCount': items.length,
    'checkedCount': items.where((i) => i['checked'] == true).length,
  };

  http.Response ok(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'GET' && path == '/api/tasks') {
      return ok(listExists ? [listJson()] : []);
    }
    if (request.method == 'POST' && path == '/api/tasks') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['kind'], 'SHOPPING_LIST');
      listExists = true;
      return ok(listJson());
    }
    if (request.method == 'POST' && path == '/api/tasks/201/items') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      items.add({
        'id': nextItemId++,
        'name': body['name'],
        'quantity': body['quantity'],
        'checked': false,
        'position': items.length,
      });
      return ok(listJson());
    }
    final check = RegExp(
      r'^/api/tasks/201/items/(\d+)/(check|uncheck)$',
    ).firstMatch(path);
    if (request.method == 'PUT' && check != null) {
      final id = int.parse(check.group(1)!);
      final item = items.firstWhere((i) => i['id'] == id);
      final on = check.group(2) == 'check';
      item['checked'] = on;
      item['checkedById'] = on ? 1 : null;
      item['checkedByName'] = on ? 'User 1' : null;
      return ok(listJson());
    }
    final del = RegExp(r'^/api/tasks/201/items/(\d+)$').firstMatch(path);
    if (request.method == 'DELETE' && del != null) {
      items.removeWhere((i) => i['id'] == int.parse(del.group(1)!));
      return ok(listJson());
    }
    return http.Response('not found', 404);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});
    await auth.setUser(
      id: '1',
      email: 'user1@example.invalid',
      name: 'User 1',
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      groups: [
        GroupSummary(id: 10, name: 'Family', code: 'TEST10', role: 'OWNER'),
      ],
    );
    global = GlobalState();
    requests = [];
    listExists = true;
    items = [
      {
        'id': 1,
        'name': 'Milk',
        'quantity': '2 l',
        'checked': false,
        'position': 0,
      },
      {
        'id': 2,
        'name': 'Bread',
        'checked': true,
        'checkedById': 1,
        'checkedByName': 'User 1',
        'position': 1,
      },
      {
        'id': 3,
        'name': 'Eggs',
        'quantity': '10',
        'checked': false,
        'position': 2,
      },
    ];
    client = MockClient((request) {
      requests.add(request);
      return handle(request);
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

  Widget app(Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthState>.value(value: auth),
      ChangeNotifierProvider<TaskState>.value(value: tasks),
      ChangeNotifierProvider<GlobalState>.value(value: global),
      Provider<ApiClient>.value(value: api),
    ],
    child: MaterialApp(home: home),
  );

  test('Old server response without kind is an ordinary task', () {
    final task = FamilyTask.fromJson({
      'id': 1,
      'title': 'Old',
      'createdAt': '2026-12-30T10:00:00Z',
    });
    expect(task.isShoppingList, isFalse);
    expect(task.items, isEmpty);
  });

  test('Shopping list JSON keeps items and counts', () {
    final task = FamilyTask.fromJson(listJson());
    expect(task.isShoppingList, isTrue);
    expect(task.itemCount, 3);
    expect(task.checkedCount, 1);
    expect(task.items.first.quantity, '2 l');
  });

  testWidgets('Group card shows the shopping list counter', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(const Scaffold(body: GroupTasksScreen(groupId: 10))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Weekend shopping'), findsOneWidget);
    expect(find.text('1 of 3'), findsOneWidget);
    expect(find.byKey(const Key('add-shopping-list')), findsOneWidget);
  });

  testWidgets('Creating a list opens it', (tester) async {
    listExists = false;
    items = [];
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(const Scaffold(body: GroupTasksScreen(groupId: 10))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('add-shopping-list')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shopping-list-create')));
    await tester.pumpAndSettle();

    expect(find.byType(ShoppingListScreen), findsOneWidget);
    expect(find.text('0 of 0'), findsOneWidget);
    expect(
      requests.where((r) => r.method == 'POST' && r.url.path == '/api/tasks'),
      hasLength(1),
    );
  });

  testWidgets('Tick, add and remove items', (tester) async {
    await tasks.loadTasks(10);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(const ShoppingListScreen(groupId: 10, taskId: 201)),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 of 3'), findsOneWidget);
    expect(find.text('2 l'), findsOneWidget);

    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(requests.last.url.path, '/api/tasks/201/items/1/check');

    await tester.tap(find.text('Bread'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);
    expect(requests.last.url.path, '/api/tasks/201/items/2/uncheck');

    await tester.enterText(
      find.byKey(const Key('shopping-new-name')),
      'Tomatoes',
    );
    await tester.enterText(
      find.byKey(const Key('shopping-new-quantity')),
      '1 kg',
    );
    await tester.tap(find.byKey(const Key('shopping-add')));
    await tester.pumpAndSettle();
    expect(find.text('Tomatoes'), findsOneWidget);
    expect(find.text('1 kg'), findsOneWidget);
    expect(find.text('1 of 4'), findsOneWidget);
    expect(jsonDecode(requests.last.body), {
      'name': 'Tomatoes',
      'quantity': '1 kg',
    });

    await tester.drag(find.text('Eggs'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Eggs'), findsNothing);
    expect(find.text('1 of 3'), findsOneWidget);
    expect(requests.last.method, 'DELETE');
  });

  testWidgets('Arabic shows the counter in Arabic', (tester) async {
    await tasks.loadTasks(10);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<TaskState>.value(value: tasks),
        ],
        child: const MaterialApp(
          locale: Locale('ar'),
          supportedLocales: [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ShoppingListScreen(groupId: 10, taskId: 201),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 من 3'), findsOneWidget);
  });
}
