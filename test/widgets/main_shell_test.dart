import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/main.dart';
import '../../lib/models/group_summary.dart';
import '../../lib/screens/auth/login_screen.dart';
import '../../lib/screens/splash_screen.dart';
import '../../lib/screens/home/home_screen.dart';
import '../../lib/screens/main_shell.dart';
import '../../lib/screens/groups/group_tasks_screen.dart';
import '../../lib/widgets/duline_bottom_nav.dart';
import '../../lib/widgets/gold_button.dart';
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

  Future<void> open(
    WidgetTester tester, {
    bool settle = true,
    bool manageSessionRoutes = false,
  }) async {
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
        child: manageSessionRoutes
            ? const FamilyApp()
            : const MaterialApp(home: MainShell()),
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

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('Create or join group'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  Finder field(int index) => find
      .descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      )
      .at(index);

  GoldButton submitButton(WidgetTester tester, int index) =>
      tester.widget<GoldButton>(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(GoldButton),
            )
            .at(index),
      );

  int selected(WidgetTester tester) => tester
      .widget<DulineBottomNav>(find.byType(DulineBottomNav))
      .selectedIndex;

  void select(WidgetTester tester, int index) => tester
      .widget<DulineBottomNav>(find.byType(DulineBottomNav))
      .onSelected(index);

  http.Response groupsResponse() => http.Response(
    jsonEncode([
      {'id': 10, 'name': 'Test group', 'code': 'TEST10', 'role': 'OWNER'},
      {'id': 20, 'name': 'New group', 'code': 'NEW20', 'role': 'MEMBER'},
    ]),
    200,
  );

  Future<void> waitUntil(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump();
      if (condition()) return;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
    }
    expect(condition(), isTrue, reason: 'Timed out waiting for logout');
  }

  Future<void> confirmLogout(WidgetTester tester) async {
    select(tester, 2);
    await tester.pumpAndSettle();
    final tile = find.widgetWithIcon(ListTile, Icons.logout);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: dialog, matching: find.byType(TextButton)).last,
    );
    await tester.pump();
  }

  testWidgets('Logout from MainShell navigates after profile disposal', (
    tester,
  ) async {
    final started = Completer<void>();
    final release = Completer<void>();
    auth.configureFirebaseSignOut(() async {
      if (!started.isCompleted) started.complete();
      await release.future;
    });
    await open(tester, manageSessionRoutes: true);
    await confirmLogout(tester);
    try {
      await waitUntil(tester, () => started.isCompleted);
      expect(auth.isLoggedIn, isFalse);
      expect(find.byType(DulineBottomNav), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
    } finally {
      release.complete();
    }
    await waitUntil(
      tester,
      () => find.byType(LoginScreen).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(MainShell, skipOffstage: false), findsNothing);
  });

  testWidgets('New login during MainShell logout prevents stale redirect', (
    tester,
  ) async {
    final started = Completer<void>();
    final release = Completer<void>();
    auth.configureFirebaseSignOut(() async {
      if (!started.isCompleted) started.complete();
      await release.future;
    });
    await open(tester, manageSessionRoutes: true);
    await confirmLogout(tester);
    await waitUntil(tester, () => started.isCompleted);
    var loginFinished = false;
    final nextLogin = login('2').then((_) {
      loginFinished = true;
    });
    release.complete();
    await waitUntil(tester, () => loginFinished);
    await nextLogin;
    await tester.pumpAndSettle();
    expect(auth.userId, '2');
    expect(auth.isLoggedIn, isTrue);
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(DulineBottomNav), findsOneWidget);
  });

  testWidgets(
    'Rejected restored session clears account state and opens login',
    (tester) async {
      late SharedPreferences prefs;
      await tester.runAsync(() async {
        prefs = await SharedPreferences.getInstance();
        await prefs.setString('unrelatedPreference', 'keep');
        await auth.autoLogin();
        await prefs.setString('profileImagePath', 'cached-avatar');
        await prefs.setString(
          'avatarUrl',
          'https://avatar.example.invalid/profile.png',
        );
      });

      final cleanup = <String>[];
      auth.configureNotificationAuthorization(
        revoke: () async => cleanup.add('revoke'),
        authorize: (_, _, _) async {},
      );
      auth.configureNotificationCleanup((user, token) async {
        expect(user, '1');
        expect(token, 'access-1');
        cleanup.add('cleanup');
      });
      late Completer<http.Response> expired;
      late Completer<void> refreshStarted;
      await tester.runAsync(() async {
        expired = Completer<http.Response>();
        refreshStarted = Completer<void>();
      });
      handler = (request) async {
        if (request.url.path == '/api/auth/me') {
          return http.Response('{}', 401);
        }
        if (request.url.path == '/api/auth/refresh') {
          refreshStarted.complete();
          return expired.future;
        }
        return taskResponse();
      };
      await open(tester, manageSessionRoutes: true);
      late Future<void> validation;
      await tester.runAsync(() async {
        validation = api.validateRestoredSession();
        await refreshStarted.future.timeout(const Duration(seconds: 5));
      });
      await tester.pump();
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(SplashScreen), findsNothing);

      await tester.runAsync(() async {
        expired.complete(http.Response('{}', 401));
        await validation.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(MainShell, skipOffstage: false), findsNothing);
      expect(find.text('Please login again'), findsNothing);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.groups, isEmpty);
      expect(tasks.tasksByGroup, isEmpty);
      expect(cleanup, ['revoke', 'cleanup']);
      for (final key in [
        'userId',
        'email',
        'name',
        'accessToken',
        'refreshToken',
        'groupsJson',
        'avatarUrl',
        'profileImagePath',
      ]) {
        expect(prefs.containsKey(key), isFalse, reason: key);
      }
      expect(prefs.getString('unrelatedPreference'), 'keep');
      expect(
        requests.where((r) => r.url.path == '/api/auth/refresh'),
        hasLength(1),
      );
    },
  );

  testWidgets('Active session rejection removes protected routes and dialogs', (
    tester,
  ) async {
    await open(tester, manageSessionRoutes: true);
    final oldNavigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      oldNavigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Protected route')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('Protected route')),
        builder: (_) => const AlertDialog(content: Text('Protected dialog')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Protected dialog'), findsOneWidget);

    handler = (_) async => http.Response('{}', 401);
    final response = await tester.runAsync(() async {
      return api.get('/api/groups/my').timeout(const Duration(seconds: 5));
    });
    expect(response?.statusCode, 401);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Protected route', skipOffstage: false), findsNothing);
    expect(find.text('Protected dialog', skipOffstage: false), findsNothing);
    expect(oldNavigator.mounted, isFalse);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(await navigator.maybePop(), isFalse);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets(
    'Successful startup refresh preserves the navigator and session',
    (tester) async {
      await tester.runAsync(auth.autoLogin);
      handler = (request) async {
        if (request.url.path == '/api/auth/me') {
          return http.Response(
            '{}',
            request.headers['authorization'] == 'Bearer refreshed' ? 200 : 401,
          );
        }
        if (request.url.path == '/api/auth/refresh') {
          return http.Response('{"accessToken":"refreshed"}', 200);
        }
        return taskResponse();
      };
      await open(tester, manageSessionRoutes: true);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final generation = auth.sessionGeneration;
      await tester.runAsync(() async {
        await api.validateRestoredSession().timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();
      expect(auth.accessToken, 'refreshed');
      expect(auth.sessionGeneration, generation);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)),
        same(navigator),
      );
      expect(find.byType(LoginScreen), findsNothing);
      expect(requests.where((r) => r.url.path == '/api/auth/me'), hasLength(2));
      expect(
        requests.where((r) => r.url.path == '/api/auth/refresh'),
        hasLength(1),
      );
    },
  );

  testWidgets('Temporary startup network failure keeps the cached session', (
    tester,
  ) async {
    await tester.runAsync(auth.autoLogin);
    handler = (request) async {
      if (request.url.path == '/api/auth/me') {
        throw http.ClientException('Simulated network failure');
      }
      return taskResponse();
    };
    await open(tester, manageSessionRoutes: true);
    await tester.runAsync(() async {
      await api.validateRestoredSession().timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(auth.isLoggedIn, isTrue);
    expect(auth.accessToken, 'access-1');
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(requests.where((r) => r.url.path == '/api/auth/refresh'), isEmpty);
  });

  testWidgets('Valid restored session opens MainShell without a refresh', (
    tester,
  ) async {
    await tester.runAsync(auth.autoLogin);
    handler = (request) async {
      if (request.url.path == '/api/auth/me') {
        expect(request.headers['authorization'], 'Bearer access-1');
        return http.Response('{}', 200);
      }
      return taskResponse();
    };
    await open(tester, manageSessionRoutes: true);
    await tester.runAsync(() async {
      await api.validateRestoredSession().timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(auth.isLoggedIn, isTrue);
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(requests.where((r) => r.url.path == '/api/auth/me'), hasLength(1));
    expect(requests.where((r) => r.url.path == '/api/auth/refresh'), isEmpty);
  });

  testWidgets('Navigation selects all three tabs', (tester) async {
    await open(tester);
    expect(selected(tester), 0);
    select(tester, 1);
    await tester.pumpAndSettle();
    expect(selected(tester), 1);
    select(tester, 2);
    await tester.pumpAndSettle();
    expect(selected(tester), 2);
    select(tester, 0);
    await tester.pumpAndSettle();
    expect(selected(tester), 0);
  });

  testWidgets('Account switch resets navigation', (tester) async {
    await open(tester);
    select(tester, 2);
    await tester.pumpAndSettle();
    await switchAccount(tester);
    await tester.pumpAndSettle();
    expect(selected(tester), 0);
    expect(find.text('User 2'), findsOneWidget);
    expect(find.text('Test group'), findsNothing);
  });

  testWidgets('Membership loss closes selected group', (tester) async {
    await open(tester);
    tester
        .widget<HomeScreen>(find.byType(HomeScreen))
        .onOpenGroup(10, 'Test group');
    await tester.pumpAndSettle();
    expect(find.byType(GroupTasksScreen), findsOneWidget);
    await tester.runAsync(() async {
      await auth.setGroups([]).timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(find.byType(GroupTasksScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  for (final join in [false, true]) {
    testWidgets(join ? 'Join group succeeds' : 'Create group succeeds', (
      tester,
    ) async {
      handler = (request) async {
        if (request.method == 'POST') return http.Response('{}', 201);
        if (request.url.path == '/api/groups/my') return groupsResponse();
        return taskResponse();
      };
      await open(tester);
      await openDialog(tester);
      await tester.enterText(field(join ? 0 : 1), join ? 'NEW20' : 'New group');
      await tester.runAsync(() async {
        submitButton(tester, join ? 0 : 1).onPressed!.call();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(auth.groups.any((g) => g.id == 20), isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      final post = requests.singleWhere((r) => r.method == 'POST');
      expect(post.url.path, join ? '/api/groups/join' : '/api/groups');
      expect(
        jsonDecode(post.body),
        join ? {'code': 'NEW20'} : {'name': 'New group'},
      );
    });
  }

  testWidgets('Account switch disables open group dialog', (tester) async {
    await open(tester);
    await openDialog(tester);
    await tester.enterText(field(1), 'Private group');
    await switchAccount(tester);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field(1)).controller!.text, isEmpty);
    expect(tester.widget<TextField>(field(1)).enabled, isFalse);
    expect(submitButton(tester, 0).onPressed, isNull);
    expect(submitButton(tester, 1).onPressed, isNull);
  });

  testWidgets('Delayed group creation cannot modify new account', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    handler = (request) => request.method == 'POST'
        ? pending.future
        : Future.value(taskResponse());
    await open(tester);
    await openDialog(tester);
    await tester.enterText(field(1), 'Private group');
    submitButton(tester, 1).onPressed!.call();
    await tester.pump();
    expect(requests.where((r) => r.method == 'POST'), hasLength(1));
    await switchAccount(tester);
    pending.complete(http.Response('{}', 201));
    await tester.pumpAndSettle();
    expect(auth.groups, isEmpty);
    expect(requests.where((r) => r.url.path == '/api/groups/my'), isEmpty);
  });

  testWidgets('Repeated submit sends only one group request', (tester) async {
    final pending = Completer<http.Response>();
    handler = (request) => request.method == 'POST'
        ? pending.future
        : Future.value(taskResponse());
    await open(tester);
    await openDialog(tester);
    await tester.enterText(field(1), 'New group');
    final submit = submitButton(tester, 1).onPressed!;
    submit();
    submit();
    await tester.pump();
    expect(requests.where((r) => r.method == 'POST'), hasLength(1));
    pending.complete(http.Response('{}', 503));
    await tester.pumpAndSettle();
    expect(submitButton(tester, 1).onPressed, isNull);
  });

  for (final join in [false, true]) {
    testWidgets(
      join
          ? 'Delayed join preserves covering route'
          : 'Delayed creation preserves covering route',
      (tester) async {
        final pending = Completer<http.Response>();
        handler = (request) async {
          if (request.method == 'POST') return pending.future;
          if (request.url.path == '/api/groups/my') return groupsResponse();
          return taskResponse();
        };
        await open(tester);
        await openDialog(tester);
        await tester.enterText(
          field(join ? 0 : 1),
          join ? 'NEW20' : 'New group',
        );
        final submit = submitButton(tester, join ? 0 : 1).onPressed!;
        submit();
        await tester.pump();
        expect(requests.where((r) => r.method == 'POST'), hasLength(1));
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Covering route')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          pending.complete(http.Response('{}', 201));
          for (var i = 0; i < 200 && !auth.groups.any((g) => g.id == 20); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(auth.groups.any((g) => g.id == 20), isTrue);
        final coveredButtons = find.descendant(
          of: find.byType(AlertDialog, skipOffstage: false),
          matching: find.byType(GoldButton, skipOffstage: false),
          skipOffstage: false,
        );
        for (var i = 0; i < 200; i++) {
          if (coveredButtons.evaluate().isNotEmpty &&
              !tester
                  .widget<GoldButton>(coveredButtons.at(join ? 0 : 1))
                  .isLoading)
            break;
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          });
          await tester.pump();
        }
        expect(find.text('Covering route'), findsOneWidget);
        expect(
          tester.widget<GoldButton>(coveredButtons.at(join ? 0 : 1)).isLoading,
          isFalse,
        );
        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(submitButton(tester, 0).onPressed, isNull);
        expect(submitButton(tester, 1).onPressed, isNull);
        expect(submitButton(tester, join ? 0 : 1).isLoading, isFalse);
        submit();
        await tester.pumpAndSettle();
        expect(requests.where((r) => r.method == 'POST'), hasLength(1));
      },
    );
  }
}
