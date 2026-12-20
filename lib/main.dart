import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'services/config.dart';
import 'services/firebase_environment.dart';
import 'localization/app_strings.dart';

import 'screens/auth/login_screen.dart';
import 'screens/auth/register_screen.dart';
import 'screens/main_shell.dart';
import 'screens/profile_screen.dart';

import 'state/auth_state.dart';
import 'state/task_state.dart';
import 'state/global_state.dart';

import 'services/api_client.dart';
import 'services/firebase_auth_service.dart';

import 'services/notifications/fcm_token_service.dart';
import 'services/notifications/notification_api.dart';
import 'services/notifications/notification_authorization_secret.dart';
import 'services/notifications/notification_revocation_service.dart';
import 'services/notifications/notification_cleanup_api.dart';
import 'services/notifications/notification_session_store.dart';
import 'services/notifications/notification_registration_service.dart';
import 'services/notifications/local_notification_service.dart';
import 'services/notifications/firebase_notification_handler.dart';
import 'services/notifications/notification_lifecycle_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await initializeDulineFirebase();

  // Shared authentication and API services.
  final auth = AuthState();
  final globalState = GlobalState();

  final apiClient = ApiClient(auth: auth);

  final firebaseAuthService = FirebaseAuthService(api: apiClient);

  auth.configureFirebaseSignOut(firebaseAuthService.signOut);

  // Notification services.
  final notificationApi = NotificationApi(api: apiClient);

  final notificationTokens = FcmTokenService();

  final notificationStore = NotificationSessionStore(
    createManagedAuthorizations: managedNotificationAuthorizations,
    secretVault: NotificationSecretVault(scope: apiBaseUrl),
  );

  final notificationCleanupApi = NotificationCleanupApi();

  final localNotifications = LocalNotificationService();
  final revocations = NotificationRevocationService(
    store: notificationStore,
    api: notificationCleanupApi,
    localNotifications: localNotifications,
  );

  final notificationRegistration = NotificationRegistrationService(
    auth: auth,
    api: notificationApi,
    tokens: notificationTokens,
    store: notificationStore,
    legacyPreferences: SharedPreferencesAsync(),
  );

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    auth.configureNotificationAuthorization(
      revoke: notificationStore.revoke,
      authorize: (userId, generation, restoring) => notificationStore.authorize(
        userId: userId,
        generation: generation,
        restoring: restoring,
        isCurrent: () => auth.sessionGeneration == generation,
      ),
    );
  }

  // Remove notifications and device registration
  // during logout and account switching.
  auth.configureNotificationCleanup((userId, accessToken) async {
    revocations.kick();
    await notificationRegistration.cleanupPreviousSession(
      userId: userId,
      accessToken: accessToken,
      cleanupApi: notificationCleanupApi,
    );
  });

  // Configure Firebase notification handling.
  final firebaseNotificationHandler = FirebaseNotificationHandler(
    handler: createNotificationHandler(
      auth: auth,
      store: notificationStore,
      tokens: notificationTokens,
      localNotifications: localNotifications,
    ),
  );

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessageHandler);
  }

  // Restore authentication before rendering the app.
  await auth.autoLogin();

  firebaseNotificationHandler.start();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthState>.value(value: auth),

        ChangeNotifierProvider<GlobalState>(
          create: (_) => globalState,
          lazy: false,
        ),

        Provider<NotificationLifecycleService>(
          create: (_) {
            final lifecycle = NotificationLifecycleService(
              auth: auth,
              global: globalState,
              tokens: notificationTokens,
              registration: notificationRegistration,
              store: notificationStore,
              localNotifications: localNotifications,
              revocations: revocations,
            );

            WidgetsBinding.instance.addPostFrameCallback((_) {
              lifecycle.start();
            });

            return lifecycle;
          },
          dispose: (_, lifecycle) => lifecycle.dispose(),
          lazy: false,
        ),

        Provider<ApiClient>(
          create: (_) => apiClient,
          dispose: (_, client) => client.dispose(),
          lazy: false,
        ),

        Provider<FirebaseAuthService>.value(value: firebaseAuthService),

        Provider<NotificationApi>.value(value: notificationApi),

        Provider<FcmTokenService>.value(value: notificationTokens),

        Provider<NotificationSessionStore>.value(value: notificationStore),

        Provider<NotificationCleanupApi>(
          create: (_) => notificationCleanupApi,
          dispose: (_, api) => api.dispose(),
          lazy: false,
        ),

        Provider<NotificationRegistrationService>.value(
          value: notificationRegistration,
        ),

        Provider<LocalNotificationService>.value(value: localNotifications),

        Provider<FirebaseNotificationHandler>(
          create: (_) => firebaseNotificationHandler,
          dispose: (_, handler) {
            handler.dispose();
          },
          lazy: false,
        ),

        ChangeNotifierProvider<TaskState>(
          create: (context) => TaskState(apiClient: context.read<ApiClient>()),
        ),
      ],

      child: const FamilyApp(),
    ),
  );

  // A slow or unreachable backend must not delay the first Flutter frame.
  unawaited(apiClient.validateRestoredSession());
}

class FamilyApp extends StatefulWidget {
  const FamilyApp({super.key});

  @override
  State<FamilyApp> createState() => _FamilyAppState();
}

class _FamilyAppState extends State<FamilyApp> {
  int? _navigatorSession;
  GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  Locale _localeFrom(AppLang lang) {
    switch (lang) {
      case AppLang.de:
        return const Locale('de');

      case AppLang.ar:
        return const Locale('ar');

      case AppLang.en:
      default:
        return const Locale('en');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.select<AuthState, int?>(
      (auth) => auth.isLoggedIn ? auth.sessionGeneration : null,
    );
    if (_navigatorSession != session) {
      // A new session gets a new route stack, including routes above MainShell.
      _navigatorSession = session;
      _navigatorKey = GlobalKey<NavigatorState>();
    }

    return Consumer<GlobalState>(
      builder: (_, gs, __) {
        final locale = _localeFrom(gs.currentLang);

        return MaterialApp(
          navigatorKey: _navigatorKey,
          debugShowCheckedModeBanner: false,
          title: 'DULINE',

          theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),

          locale: locale,

          supportedLocales: const [Locale('en'), Locale('de'), Locale('ar')],

          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],

          initialRoute: '/',

          routes: {
            '/': (_) =>
                session == null ? const LoginScreen() : const MainShell(),
            '/login': (_) =>
                session == null ? const LoginScreen() : const MainShell(),
            '/register': (_) =>
                session == null ? const RegisterScreen() : const MainShell(),
            '/setup': (_) =>
                session == null ? const LoginScreen() : const MainShell(),
            '/home': (_) =>
                session == null ? const LoginScreen() : const MainShell(),
            '/profile': (_) =>
                session == null ? const LoginScreen() : const ProfileScreen(),
          },
        );
      },
    );
  }
}
