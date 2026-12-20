import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../lib/main.dart';
import '../../lib/screens/auth/login_screen.dart';
import '../../lib/screens/profile_screen.dart';
import '../../lib/services/api_client.dart';
import '../../lib/state/auth_state.dart';
import '../../lib/state/global_state.dart';
import '../../lib/state/task_state.dart';

void main() {
  late AuthState auth;
  late GlobalState global;

  Future<void> login(String id) => auth.setUser(
    id: id,
    email: 'user$id@example.invalid',
    name: 'User $id',
    accessToken: 'access-$id',
    refreshToken: 'refresh-$id',
    groups: [],
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthState();
    global = GlobalState();
    auth.configureFirebaseSignOut(() async {});
    await login('1');
  });

  tearDown(() {
    global.dispose();
    auth.dispose();
  });

  Finder confirmButton() => find
      .descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton),
      )
      .last;

  Future<void> open(
    WidgetTester tester, {
    bool manageSessionRoutes = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<GlobalState>.value(value: global),
          Provider<ApiClient>(
            create: (_) => ApiClient(auth: auth),
            dispose: (_, api) => api.dispose(),
          ),
          ChangeNotifierProvider<TaskState>(
            create: (context) =>
                TaskState(apiClient: context.read<ApiClient>()),
          ),
        ],
        child: manageSessionRoutes
            ? const FamilyApp()
            : const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
    if (manageSessionRoutes) {
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.pushNamed<void>('/profile'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byIcon(Icons.logout).last);
    await tester.tap(find.byIcon(Icons.logout).last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  // Drive both the widget clock and asynchronous work outside FakeAsync.
  Future<void> waitUntil(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (condition()) return;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
    }
    expect(
      condition(),
      isTrue,
      reason: 'Asynchronous operation did not finish',
    );
  }

  testWidgets('Confirmed logout clears session and navigates to login', (
    tester,
  ) async {
    await open(tester, manageSessionRoutes: true);
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    await waitUntil(
      tester,
      () => find.byType(LoginScreen).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(auth.isLoggedIn, isFalse);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('Cancelled logout preserves session', (tester) async {
    await open(tester);
    final generation = auth.sessionGeneration;
    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextButton),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(auth.userId, '1');
    expect(auth.isLoggedIn, isTrue);
    expect(auth.sessionGeneration, generation);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('Account switch disables old logout confirmation', (
    tester,
  ) async {
    await open(tester);
    final oldConfirm = tester.widget<TextButton>(confirmButton()).onPressed!;
    await tester.runAsync(() async {
      await login('2').timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(confirmButton()).onPressed, isNull);
    expect(find.text('Session expired. Close this dialog.'), findsOneWidget);
    // Even a previously captured callback must not log out the new account.
    oldConfirm();
    await tester.pumpAndSettle();
    expect(auth.userId, '2');
    expect(auth.isLoggedIn, isTrue);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('New login during logout cleanup prevents stale redirect', (
    tester,
  ) async {
    await open(tester);
    final cleanup = Completer<void>();
    final started = Completer<void>();
    var calls = 0;
    auth.configureFirebaseSignOut(() async {
      if (++calls == 1) {
        started.complete();
        await cleanup.future;
      }
    });
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    await waitUntil(tester, () => started.isCompleted);
    expect(started.isCompleted, isTrue);
    expect(auth.isLoggedIn, isFalse);
    var loginFinished = false;
    final nextLogin = login('2').then((_) {
      loginFinished = true;
    });
    cleanup.complete();
    await waitUntil(tester, () => loginFinished);
    await nextLogin;
    await tester.pumpAndSettle();
    expect(auth.userId, '2');
    expect(auth.isLoggedIn, isTrue);
    expect(find.byType(LoginScreen), findsNothing);
  });
}
