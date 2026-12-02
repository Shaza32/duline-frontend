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
import '../../lib/widgets/group_management_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthState auth;
  late TaskState tasks;
  late ApiClient api;
  late MockClient client;
  late int requests;
  late Future<http.Response> Function(http.Request) handler;

  Map<String, dynamic> groupJson({
    String name = 'Private group',
    String role = 'OWNER',
  }) => {
    'id': 10,
    'name': name,
    'code': 'TEST123',
    'inviteCode': 'TEST123',
    'role': role,
  };
  GroupSummary group({String role = 'OWNER'}) =>
      GroupSummary.fromJson(groupJson(role: role));
  Future<void> login(String id) => auth.setUser(
    id: id,
    email: 'user$id@example.invalid',
    name: 'User $id',
    accessToken: 'access-$id',
    refreshToken: 'refresh-$id',
    groups: [group()],
  );
  http.Response updated() =>
      http.Response(jsonEncode(groupJson(name: 'Renamed group')), 200);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    auth.configureFirebaseSignOut(() async {});
    await login('1');
    requests = 0;
    handler = (request) async =>
        request.method == 'DELETE' ? http.Response('', 204) : updated();
    client = MockClient((request) {
      requests++;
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

  Future<void> open(WidgetTester tester, {bool deleting = false}) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<TaskState>.value(value: tasks),
          Provider<ApiClient>.value(value: api),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => GroupManagementDialog.show(
                  context,
                  group(),
                  deleteMode: deleting,
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
  }

  Finder submit() => find.byType(ElevatedButton);
  bool enabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(submit()).onPressed != null;
  Future<void> switchAccount(WidgetTester tester) async {
    await tester.runAsync(() async {
      await login('2').timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('Owner can rename group', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'Renamed group');
    await tester.tap(submit());
    // Persistence may complete outside the widget test clock.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(auth.groups.single.name, 'Renamed group');
    expect(find.byType(GroupManagementDialog), findsNothing);
  });
  testWidgets('Owner can delete group', (tester) async {
    await open(tester, deleting: true);
    await tester.tap(submit());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(auth.groups, isEmpty);
    expect(find.byType(GroupManagementDialog), findsNothing);
  });
  testWidgets('Account switch hides group and disables deletion', (
    tester,
  ) async {
    await open(tester, deleting: true);
    expect(find.text('Private group'), findsOneWidget);
    await switchAccount(tester);
    expect(find.text('Private group'), findsNothing);
    expect(find.text('Access is no longer available.'), findsOneWidget);
    expect(enabled(tester), isFalse);
    expect(requests, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupManagementDialog), findsNothing);
  });
  testWidgets('Loss of owner role invalidates edit dialog', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      await auth
          .setGroups([group(role: 'MEMBER')])
          .timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(enabled(tester), isFalse);
    expect(requests, 0);
  });
  testWidgets('Delayed deletion cannot remove new account group', (
    tester,
  ) async {
    final reply = Completer<http.Response>();
    handler = (_) => reply.future;
    await open(tester, deleting: true);
    await tester.tap(submit());
    await tester.pump();
    expect(requests, 1);
    expect(enabled(tester), isFalse);
    await switchAccount(tester);
    reply.complete(http.Response('', 204));
    await tester.pumpAndSettle();
    expect(auth.userId, '2');
    expect(auth.groups.single.id, 10);
    expect(find.text('Group deleted'), findsNothing);
    expect(enabled(tester), isFalse);
    expect(requests, 1);
  });
  testWidgets('Unconfirmed deletion disables retry', (tester) async {
    handler = (_) async => http.Response('{}', 500);
    await open(tester, deleting: true);
    await tester.tap(submit());
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(enabled(tester), isFalse);
    expect(auth.groups.single.id, 10);
    expect(
      find.textContaining('Operation could not be confirmed'),
      findsOneWidget,
    );
  });
}
