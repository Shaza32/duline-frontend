
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase.
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Initialize application authentication state.
  final auth = AuthState();

  // Reuse a single API client.
  final apiClient = ApiClient(auth: auth);

  // Initialize Firebase authentication service.
  final firebaseAuthService = FirebaseAuthService(api: apiClient);

  // Synchronize backend logout with Firebase logout.
  auth.configureFirebaseSignOut(firebaseAuthService.signOut);

  // Restore the backend session before rendering Flutter.
  await auth.autoLogin();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthState>.value(value: auth),

        ChangeNotifierProvider(create: (_) => GlobalState()),

        // Provide the shared API client.
        Provider<ApiClient>(
          create: (_) => apiClient,
          dispose: (_, client) => client.dispose(),
          lazy: false,
        ),

        // Provide the shared Firebase authentication service.
        Provider<FirebaseAuthService>.value(
          value: firebaseAuthService,
        ),

        // Provide session-aware task state.
        ChangeNotifierProvider<TaskState>(
          create: (context) => TaskState(
            apiClient: context.read<ApiClient>(),
          ),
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

          theme: ThemeData(
            useMaterial3: true,
            colorSchemeSeed: Colors.teal,
          ),

          locale: locale,

          supportedLocales: const [
            Locale('en'),
            Locale('de'),
            Locale('ar'),
          ],

          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],

          initialRoute: '/',

          routes: {
            // Navigate directly after native splash.
            '/': (context) {
              final auth = context.read<AuthState>();

              return auth.isLoggedIn
                  ? const MainShell()
                  : const LoginScreen();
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
