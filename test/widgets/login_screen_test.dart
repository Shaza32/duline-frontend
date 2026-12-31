import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:planning_app/localization/password_strings.dart';
import 'package:planning_app/main.dart';
import 'package:planning_app/screens/auth/login_screen.dart';
import 'package:planning_app/screens/main_shell.dart';
import 'package:planning_app/services/api_client.dart';
import 'package:planning_app/services/auth_api.dart';
import 'package:planning_app/services/config.dart';
import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/state/global_state.dart';
import 'package:planning_app/state/task_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BrokenBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream<List<int>>.error(
          http.ClientException('Connection closed private-value'),
        ),
        200,
      );
}

void main() {
  const unexpected = 'Could not sign in. Please try again.';
  const invalid = 'Invalid email or password';

  Future<String> captureLogs(Future<void> Function() action) async {
    final previous = debugPrint;
    final messages = <String>[];
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };
    try {
      await action();
    } finally {
      debugPrint = previous;
    }
    return messages.join('\n');
  }

  Future<void> submit(
    WidgetTester tester,
    MockClientHandler handler, {
    bool failSession = false,
    bool fillForm = true,
    String email = ' tester@example.invalid ',
    String password = 'mock-password-ü',
    bool revealPassword = false,
    bool manageSessionRoutes = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final auth = AuthState();
    final global = GlobalState();
    if (failSession) {
      auth.configureNotificationAuthorization(
        revoke: () async => throw StateError('Storage unavailable'),
        authorize: (_, _, _) async {},
      );
    }
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => auth),
            ChangeNotifierProvider(create: (_) => global),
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
              : const MaterialApp(home: LoginScreen()),
        ),
      );
      final fields = find.byType(TextFormField);
      if (fillForm) {
        await tester.enterText(fields.at(0), email);
        await tester.enterText(fields.at(1), password);
        if (revealPassword) {
          final toggle = find.byIcon(Icons.visibility_off_outlined);
          await tester.ensureVisible(toggle);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
        }
      }
      final button = find.text(global.strings.signInBtn);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }, () => MockClient(handler));
  }

  testWidgets('empty form shows validation errors without an HTTP request', (
    tester,
  ) async {
    var requests = 0;
    await submit(tester, (_) async {
      requests++;
      return http.Response('', 500);
    }, fillForm: false);
    final strings = tester
        .element(find.byType(LoginScreen))
        .read<GlobalState>()
        .strings;
    expect(requests, 0);
    expect(find.text(strings.emailInvalid), findsOneWidget);
    expect(find.text(strings.requiredField), findsOneWidget);
  });

  testWidgets('preserves the exact password even after changing visibility', (
    tester,
  ) async {
    const email = 'Tester@Example.invalid';
    const password = ' \u00a0sample-ü \u2003';
    var requests = 0;
    await submit(
      tester,
      (request) async {
        requests++;
        final payload = jsonDecode(utf8.decode(request.bodyBytes));
        if (payload['email'] != email || payload['password'] != password) {
          return http.Response('', 401);
        }
        return http.Response('', 503);
      },
      email: ' $email ',
      password: password,
      revealPassword: true,
    );
    expect(requests, 1);
    expect(find.text(invalid), findsNothing);
    expect(find.text(unexpected), findsOneWidget);
    for (final field in tester.widgetList<EditableText>(
      find.byType(EditableText),
    )) {
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
    }
  });

  testWidgets('401 displays invalid credentials and sends UTF-8 login JSON', (
    tester,
  ) async {
    var requests = 0;
    await submit(tester, (request) async {
      requests++;
      expect(request.url, Uri.parse('$apiBaseUrl/api/auth/login'));
      expect(request.method, 'POST');
      expect(
        request.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(jsonDecode(utf8.decode(request.bodyBytes)), {
        'email': 'tester@example.invalid',
        'password': 'mock-password-ü',
      });
      return http.Response('private response body', 401);
    });
    expect(requests, 1);
    expect(find.text(invalid), findsOneWidget);
    expect(find.text('private response body'), findsNothing);
  });

  testWidgets('429 tells the user to wait after too many attempts', (
    tester,
  ) async {
    await submit(tester, (_) async => http.Response('', 429));
    expect(find.text(PasswordStrings.en.tooManyAttempts), findsOneWidget);
    expect(find.text(invalid), findsNothing);
  });

  testWidgets('HTTP failure displays a generic sign-in error', (tester) async {
    await submit(tester, (_) async => http.Response('unavailable', 503));
    expect(find.text(unexpected), findsOneWidget);
    expect(find.text(invalid), findsNothing);
  });

  testWidgets('transport failure displays a generic sign-in error', (
    tester,
  ) async {
    final logs = await captureLogs(
      () => submit(
        tester,
        (_) async => throw http.ClientException(
          'Connection refused (errno = 111) private-value',
        ),
      ),
    );
    expect(logs, isNot(contains('private-value')));
    expect(find.text(unexpected), findsOneWidget);
    expect(find.text(invalid), findsNothing);
  });

  testWidgets(
    'malformed response shows a generic error without leaking its body',
    (tester) async {
      final logs = await captureLogs(
        () => submit(tester, (_) async => http.Response('private-body', 200)),
      );
      expect(logs, isNot(contains('private-body')));
      expect(find.text('private-body'), findsNothing);
      expect(find.text(unexpected), findsOneWidget);
      expect(find.text(invalid), findsNothing);
    },
  );

  test(
    'propagates a response body transport failure without logging it',
    () async {
      final logs = await captureLogs(
        () => http.runWithClient(
          () async => expectLater(
            AuthApi.login(
              email: 'tester@example.invalid',
              password: 'placeholder',
            ),
            throwsA(isA<http.ClientException>()),
          ),
          _BrokenBodyClient.new,
        ),
      );
      expect(logs, isNot(contains('private-value')));
    },
  );

  testWidgets('Successful sign-in replaces the anonymous route stack', (
    tester,
  ) async {
    await submit(
      tester,
      (_) async => http.Response(
        '{"id":1,"email":"tester@example.invalid","name":"Tester",'
        '"accessToken":"mock-access","refreshToken":"mock-refresh","groups":[]}',
        200,
      ),
      manageSessionRoutes: true,
    );
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(await navigator.maybePop(), isFalse);
  });

  testWidgets(
    'local session failure after HTTP 200 is not invalid credentials',
    (tester) async {
      final logs = await captureLogs(
        () => submit(
          tester,
          (_) async => http.Response(
            '{"id":1,"email":"tester@example.invalid","name":"Tester",'
            '"accessToken":"mock","refreshToken":"mock","groups":[]}',
            200,
          ),
          failSession: true,
        ),
      );
      final auth = tester.element(find.byType(LoginScreen)).read<AuthState>();
      expect(auth.isLoggedIn, isFalse);
      expect(find.byType(MainShell), findsNothing);
      expect(logs, isNot(contains('Storage unavailable')));
      expect(find.text(unexpected), findsOneWidget);
      expect(find.text(invalid), findsNothing);
    },
  );
}
