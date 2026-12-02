import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/models/group_summary.dart';
import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/state/task_state.dart';
import '../../lib/widgets/task_creation_dialog.dart';
import '../../lib/widgets/gold_button.dart';

void main() {
  late AuthState auth;
  late TaskState tasks;
  late MockClient client;
  late ApiClient api;
  late int posts;
  late Future<http.Response> Function(http.Request) handler;

  GroupSummary group() =>
      GroupSummary(id: 10, name: 'Test group', code: 'TEST10', role: 'MEMBER');

  Future<void> login(String id) => auth.setUser(
    id: id,
    email: 'user$id@example.invalid',
    name: 'User $id',
    accessToken: 'access-$id',
    refreshToken: 'refresh-$id',
    groups: [group()],
  );

  Map<String, dynamic> taskJson() => {
    'id': 101,
    'title': 'Private task',
    'createdById': '1',
    'createdByName': 'User 1',
    'createdAt': '2026-11-30T10:00:00Z',
    'completed': false,
  };

  http.Response created() => http.Response(jsonEncode(taskJson()), 201);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});
    await login('1');
    posts = 0;
    handler = (request) async => request.method == 'POST'
        ? created()
        : http.Response(jsonEncode([taskJson()]), 200);
    client = MockClient((request) {
      if (request.method == 'POST') posts++;
      return handler(request);
    });
    api = ApiClient(auth: auth, client: client);
    tasks = TaskState(apiClient: api);
  });

  tearDown(() {
    tasks.dispose();
    api.dispose();
    client.close();
    auth.dispose();
  });

  Future<void> open(WidgetTester tester, {bool allowed = true}) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<TaskState>.value(value: tasks),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => TaskCreationDialog.show(context, 10),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    if (!allowed) return;
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Private task');
    await tester.pumpAndSettle();
  }

  Finder createButton() => find.byType(GoldButton);
  bool enabled(WidgetTester tester) =>
      tester.widget<GoldButton>(createButton()).onPressed != null;

  testWidgets('Successful creation closes dialog', (tester) async {
    await open(tester);
    await tester.tap(createButton());
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(find.byType(TaskCreationDialog), findsNothing);
    expect(tasks.allTasks.single.title, 'Private task');
  });

  testWidgets('Account switch clears and disables open dialog', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      await login('2').timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
    expect(field.enabled, isFalse);
    expect(enabled(tester), isFalse);
    expect(find.text('Session expired. Close this dialog.'), findsOneWidget);
    expect(posts, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskCreationDialog), findsNothing);
  });

  testWidgets('Delayed creation cannot affect new session', (tester) async {
    final reply = Completer<http.Response>();
    handler = (_) => reply.future;
    await open(tester);
    await tester.tap(createButton());
    await tester.pump();
    expect(posts, 1);
    await tester.runAsync(() async {
      await login('2').timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    reply.complete(created());
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(tasks.allTasks, isEmpty);
    expect(find.byType(TaskCreationDialog), findsOneWidget);
    expect(enabled(tester), isFalse);
  });

  testWidgets('Pending submission disables duplicate creation', (tester) async {
    final reply = Completer<http.Response>();
    handler = (request) async => request.method == 'POST'
        ? await reply.future
        : http.Response(jsonEncode([taskJson()]), 200);
    await open(tester);
    await tester.tap(createButton());
    await tester.pump();
    expect(enabled(tester), isFalse);
    expect(posts, 1);
    reply.complete(created());
    await tester.pumpAndSettle();
    expect(posts, 1);
  });

  testWidgets('Unconfirmed creation disables retry', (tester) async {
    handler = (_) async => http.Response('{}', 500);
    await open(tester);
    await tester.tap(createButton());
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(enabled(tester), isFalse);
    expect(
      find.textContaining('Could not confirm task creation'),
      findsOneWidget,
    );
    expect(find.byType(TaskCreationDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskCreationDialog), findsNothing);
  });
  testWidgets('Non-member cannot open creation dialog', (tester) async {
    await tester.runAsync(() async {
      await auth.setGroups([]);
    });
    await open(tester, allowed: false);
    expect(find.byType(TaskCreationDialog), findsNothing);
    expect(posts, 0);
  });

  testWidgets('Membership loss permanently disables open dialog', (
    tester,
  ) async {
    await open(tester);
    await tester.runAsync(() async {
      await auth.setGroups([]);
    });
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(enabled(tester), isFalse);
    expect(
      find.text('Group access expired. Close this dialog.'),
      findsOneWidget,
    );
    await tester.runAsync(() async {
      await auth.setGroups([group()]);
    });
    await tester.pumpAndSettle();
    expect(enabled(tester), isFalse);
    expect(posts, 0);
  });

  testWidgets('Membership loss during creation keeps dialog disabled', (
    tester,
  ) async {
    final reply = Completer<http.Response>();
    handler = (request) async => request.method == 'POST'
        ? await reply.future
        : http.Response(jsonEncode([taskJson()]), 200);
    await open(tester);
    await tester.tap(createButton());
    await tester.pump();
    expect(posts, 1);
    await tester.runAsync(() async {
      await auth.setGroups([]);
    });
    await tester.pumpAndSettle();
    reply.complete(created());
    await tester.pumpAndSettle();
    expect(find.byType(TaskCreationDialog), findsOneWidget);
    expect(enabled(tester), isFalse);
    expect(posts, 1);
  });
}
