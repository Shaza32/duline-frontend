import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';
import 'config.dart';

const _testProject = String.fromEnvironment('DULINE_FIREBASE_TEST_PROJECT_ID');

Future<FirebaseApp> initializeDulineFirebase() async {
  final localApi = Uri.parse(apiBaseUrl).scheme == 'http';
  if (!localApi && _testProject.isEmpty) {
    return Firebase.apps.isEmpty
        ? Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          )
        : Firebase.app();
  }

  if (!kDebugMode ||
      kIsWeb ||
      defaultTargetPlatform != TargetPlatform.android ||
      !localApi ||
      !RegExp(r'^duline-e2e-[a-z0-9][a-z0-9-]*$').hasMatch(_testProject)) {
    throw StateError('Invalid Android end-to-end Firebase configuration');
  }

  // Android loads the default app from the variant's generated resources
  // before Dart starts, including when Firebase creates a headless engine.
  final app = Firebase.apps.isEmpty
      ? await Firebase.initializeApp()
      : Firebase.app();
  if (app.options.projectId != _testProject) {
    throw StateError(
      'Android Firebase project does not match the test project',
    );
  }
  return app;
}
