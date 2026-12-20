import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/localization/app_strings.dart';
import 'package:planning_app/screens/notification_settings_screen.dart';
import 'package:planning_app/screens/profile_screen.dart';
import 'package:planning_app/services/notifications/fcm_token_service.dart';
import 'package:planning_app/services/notifications/notification_lifecycle_service.dart';
import 'package:planning_app/services/notifications/notification_preferences.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';
import 'package:planning_app/state/auth_state.dart';
import 'package:planning_app/state/global_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store extends Fake implements NotificationSessionStore {
  final values = {
    for (final preference in NotificationPreference.values)
      preference.column: 1,
  };
  final updates = <(String, NotificationPreference, bool)>[];
  Completer<void>? writeGate;

  @override
  Future<NotificationPreferences> readPreferences(String userId) async =>
      NotificationPreferences.fromRow(values);

  @override
  Future<NotificationPreferences?> writePreference({
    required String userId,
    required NotificationPreference preference,
    required bool enabled,
    required bool Function() isCurrent,
  }) async {
    await writeGate?.future;
    if (!isCurrent()) return null;

    updates.add((userId, preference, enabled));
    values[preference.column] = enabled ? 1 : 0;
    return NotificationPreferences.fromRow(values);
  }
}

class _Tokens extends Fake implements FcmTokenService {
  @override
  Future<bool> hasPermission() async => false;
}

class _Lifecycle extends Fake implements NotificationLifecycleService {
  int syncs = 0;

  Completer<void>? cancellationGate;

  @override
  Future<void> masterPreferenceChanged(bool enabled) async {
    syncs++;
    if (!enabled) await cancellationGate?.future;
  }
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  late AuthState auth;
  late GlobalState global;
  late _Store store;
  late _Lifecycle lifecycle;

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
    store = _Store();
    lifecycle = _Lifecycle();
    await login('100');
  });

  tearDown(() {
    global.dispose();
    auth.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    bool profile = false,
    AppLang language = AppLang.en,
  }) async {
    global.setLang(language);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<GlobalState>.value(value: global),
          Provider<NotificationSessionStore>.value(value: store),
          Provider<FcmTokenService>.value(value: _Tokens()),
          Provider<NotificationLifecycleService>.value(value: lifecycle),
        ],
        child: MaterialApp(
          locale: Locale(language.name),
          supportedLocales: const [Locale('en'), Locale('de'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: profile
              ? const ProfileScreen()
              : NotificationSettingsScreen(
                  userId: '100',
                  generation: auth.sessionGeneration,
                  onMasterChanged: lifecycle.masterPreferenceChanged,
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder tile(NotificationPreference preference) =>
      find.byKey(ValueKey(preference));

  Future<void> toggle(
    WidgetTester tester,
    NotificationPreference preference,
  ) async {
    final control = find.descendant(
      of: tile(preference),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    expect(control.hitTestable(), findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'profile opens notification settings and separates app choice from Android permission',
    (tester) async {
      await open(tester, profile: true);
      final entry = find.ancestor(
        of: find.text('Notifications'),
        matching: find.byType(ListTile),
      );
      await tester.scrollUntilVisible(
        entry,
        160,
        scrollable: find.descendant(
          of: find.byType(ProfileScreen),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(entry.hitTestable(), findsOneWidget);
      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(find.byType(NotificationSettingsScreen), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(tile(NotificationPreference.master))
            .value,
        isTrue,
      );
      expect(find.text('Android notification permission'), findsOneWidget);
      expect(find.textContaining('Android is blocking'), findsOneWidget);
    },
    variant: android,
  );

  testWidgets(
    'master setting preserves category values and requests synchronization',
    (tester) async {
      await open(tester);
      await toggle(tester, NotificationPreference.newTasks);
      await toggle(tester, NotificationPreference.master);

      final category = tester.widget<SwitchListTile>(
        tile(NotificationPreference.newTasks),
      );
      expect(category.value, isFalse);
      expect(category.onChanged, isNull);
      expect(lifecycle.syncs, 1);

      await toggle(tester, NotificationPreference.master);
      expect(
        tester
            .widget<SwitchListTile>(tile(NotificationPreference.newTasks))
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<SwitchListTile>(tile(NotificationPreference.newTasks))
            .onChanged,
        isNotNull,
      );
      expect(lifecycle.syncs, 2);
      expect(store.updates, [
        ('100', NotificationPreference.newTasks, false),
        ('100', NotificationPreference.master, false),
        ('100', NotificationPreference.master, true),
      ]);
    },
    variant: android,
  );

  testWidgets(
    'master stays disabled for edits until scoped local cancellation returns',
    (tester) async {
      await open(tester);
      final cancellation = Completer<void>();
      lifecycle.cancellationGate = cancellation;
      await toggle(tester, NotificationPreference.master);

      final saved = tester.widget<SwitchListTile>(
        tile(NotificationPreference.master),
      );
      expect(saved.value, isFalse);
      expect(saved.onChanged, isNull);

      cancellation.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(tile(NotificationPreference.master))
            .onChanged,
        isNotNull,
      );
    },
    variant: android,
  );

  for (final (language, label, direction) in [
    (AppLang.de, 'Neue Aufgaben', TextDirection.ltr),
    (AppLang.ar, 'المهام الجديدة', TextDirection.rtl),
  ]) {
    testWidgets('localizes the settings and layout for ${language.name}', (
      tester,
    ) async {
      await open(tester, language: language);
      expect(find.text(label), findsOneWidget);
      expect(Directionality.of(tester.element(find.text(label))), direction);
    }, variant: android);
  }

  testWidgets(
    'a settings route cannot write or display old account values after switching',
    (tester) async {
      await open(tester);
      final release = Completer<void>();
      store.writeGate = release;
      await toggle(tester, NotificationPreference.master);
      await tester.runAsync(() => login('200'));
      release.complete();
      await tester.pumpAndSettle();

      expect(find.text('This account session has ended.'), findsOneWidget);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(store.updates, isEmpty);
      expect(lifecycle.syncs, 0);
    },
    variant: android,
  );
}
