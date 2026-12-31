import 'package:planning_app/screens/first_video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:planning_app/screens/duline_tour.dart';
import 'package:planning_app/screens/main_shell.dart';
import 'package:planning_app/services/api_client.dart';
import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/state/global_state.dart';
import 'package:planning_app/state/task_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    testInstallation = DateTime(2026);
    addTearDown(() { testInstallation = null; });
  });

  test('Existing installs skip the video on upgrade', () {
    expect(freshInstall(DateTime(2025), DateTime(2026)), isFalse);
    expect(freshInstall(null, null), isFalse);
  });

  Future<void> start(WidgetTester tester, String uid) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final auth = AuthState()
      ..userId = uid
      ..name = 'Sample'
      ..accessToken = 'test'
      ..refreshToken = 'test';
    final http = MockClient((_) async => throw StateError('Unexpected HTTP'));
    addTearDown(http.close);
    final api = ApiClient(auth: auth, client: http);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthState>(create: (_) => auth),
        ChangeNotifierProvider<GlobalState>(create: (_) => GlobalState()),
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<TaskState>(create: (_) => TaskState(apiClient: api)),
      ],
      child: const MaterialApp(home: MainShell()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Skip persists across accounts and profile allows replay', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(tester, '1001');
    expect(find.byType(FirstVideo), findsOneWidget);
    await press(tester, find.text('Skip'));
    expect(await DulineTour.shouldShow('1001'), isFalse);
    await start(tester, '1001');
    expect(find.byType(DulineTour), findsNothing);
    await press(tester, find.byIcon(Icons.person_outline));
    expect(find.text('How to use Duline'), findsOneWidget);
    await press(tester, find.text('Replay welcome tour'));
    expect(find.byType(DulineTour), findsOneWidget);
    await press(tester, find.text('Skip'));
    await start(tester, '1002');
    expect(find.byType(FirstVideo), findsNothing);
    expect(find.byType(DulineTour), findsNothing);
  });

  testWidgets('Finishing opens the real group dialog without submitting', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(tester, '1003');
    await press(tester, find.text('Take a tour'));
    for (var i = 0; i < 7; i++) {
      await press(tester, find.descendant(
        of: find.byType(DulineTour),
        matching: find.byType(FilledButton),
      ));
    }
    expect(find.byType(DulineTour), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(await DulineTour.shouldShow('1003'), isFalse);
  });
}
