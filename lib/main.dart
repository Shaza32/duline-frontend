import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'firebase_options.dart';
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
import 'services/notifications/notification_cleanup_api.dart';
import 'services/notifications/notification_session_store.dart';
import 'services/notifications/notification_registration_service.dart';
import 'services/notifications/local_notification_service.dart';
import 'services/notifications/firebase_notification_handler.dart';
import 'services/notifications/notification_lifecycle_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Shared authentication and API services.
  final auth = AuthState();
  final globalState = GlobalState();

  final apiClient = ApiClient(auth: auth);

  final firebaseAuthService = FirebaseAuthService(api: apiClient);

  auth.configureFirebaseSignOut(firebaseAuthService.signOut);

  // Notification services.
  final notificationApi = NotificationApi(api: apiClient);

  final notificationTokens = FcmTokenService();

  final notificationStore = NotificationSessionStore();

  final notificationCleanupApi = NotificationCleanupApi();

  final localNotifications = LocalNotificationService();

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
    try {
      await localNotifications.cancelAll();
    } catch (_) {
      debugPrint('Local notification cleanup failed');
    }

    try {
      await notificationRegistration.cleanupPreviousSession(
        userId: userId,
        accessToken: accessToken,
        cleanupApi: notificationCleanupApi,
      );
    } finally {
      try {
        await localNotifications.cancelAll();
      } catch (_) {
        debugPrint('Final local notification cleanup failed');
      }
    }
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
}

class FamilyApp extends StatelessWidget {
  const FamilyApp({super.key});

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
    return Consumer<GlobalState>(
      builder: (_, gs, __) {
        final locale = _localeFrom(gs.currentLang);

        return MaterialApp(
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
            '/': (context) {
              final auth = context.read<AuthState>();

              return auth.isLoggedIn ? const MainShell() : const LoginScreen();
            },

            '/login': (_) => const LoginScreen(),
            '/register': (_) => const RegisterScreen(),
            '/setup': (_) => const MainShell(),
            '/home': (_) => const MainShell(),
            '/profile': (_) => const ProfileScreen(),
          },
        );
      },
    );
  }
}
