import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:planning_app/firebase_options.dart';

const _enabled = bool.fromEnvironment('ALLOW_PRODUCTION_STORAGE_TEST');
const _base = 'https://duline-frankfurt.onrender.com';
const _project = 'nestly-db1cf';
const _bucket = 'gs://nestly-db1cf.firebasestorage.app';
const _timeout = Duration(seconds: 30);
const _maxBytes = 5 * 1024 * 1024;

Future<void> expectDenied(Future<dynamic> Function() operation) async {
  try {
    await operation().timeout(_timeout);
  } on FirebaseException catch (error) {
    expect(error.code, 'unauthorized');
    return;
  }
  fail('Operation unexpectedly allowed');
}

class _Account {
  final String uid;
  final String accessToken;
  const _Account(this.uid, this.accessToken);
}

Future<_Account> _login(
  http.Client client,
  String email,
  String password,
) async {
  final response = await client
      .post(
        Uri.parse('$_base/api/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      )
      .timeout(_timeout);
  expect(response.statusCode, 200, reason: 'Test account login failed');
  final data = jsonDecode(response.body) as Map<String, dynamic>;
  expect(data['email'], email);
  expect(data['id'], isA<int>());
  final id = data['id'] as int;
  expect(id, greaterThan(0));
  final access = data['accessToken'] as String;
  expect(access.isNotEmpty, isTrue);
  return _Account(id.toString(), access);
}

Future<void> _signIn(
  http.Client client,
  FirebaseAuth auth,
  _Account account,
) async {
  await auth.signOut().timeout(_timeout);
  final response = await client
      .post(
        Uri.parse('$_base/api/auth/firebase-token'),
        headers: {'Authorization': 'Bearer ${account.accessToken}'},
      )
      .timeout(_timeout);
  expect(response.statusCode, 200);
  final data = jsonDecode(response.body) as Map<String, dynamic>;
  final token = data['firebaseToken'] as String;
  expect(token.isNotEmpty, isTrue);
  await auth.signInWithCustomToken(token).timeout(_timeout);
  expect(auth.currentUser?.uid, account.uid);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Production Storage rules: dedicated test accounts', (
    tester,
  ) async {
    const emailA = String.fromEnvironment('TEST_EMAIL_A');
    const passwordA = String.fromEnvironment('TEST_PASSWORD_A');
    const emailB = String.fromEnvironment('TEST_EMAIL_B');
    const passwordB = String.fromEnvironment('TEST_PASSWORD_B');
    final testEmail = RegExp(
      r'^firebase-test(?:2)?-[a-f0-9]{32}@example\.com$',
    );
    expect(testEmail.hasMatch(emailA), isTrue);
    expect(testEmail.hasMatch(emailB), isTrue);
    expect(emailA != emailB, isTrue);
    expect(passwordA.isNotEmpty && passwordB.isNotEmpty, isTrue);
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    expect(Firebase.app().options.projectId, _project);
    final auth = FirebaseAuth.instance;
    final storage = FirebaseStorage.instanceFor(bucket: _bucket);
    final client = http.Client();
    try {
      final a = await _login(client, emailA, passwordA);
      final b = await _login(client, emailB, passwordB);
      expect(a.uid != b.uid, isTrue);
      final own = storage.ref('avatars/${a.uid}/avatar.jpg');
      final other = storage.ref('avatars/${b.uid}/avatar.jpg');
      // Verify that both dedicated accounts own existing test images.
      await _signIn(client, auth, b);
      final otherBytes = await other.getData(_maxBytes).timeout(_timeout);
      expect(otherBytes, isNotNull);
      expect(otherBytes!.isNotEmpty, isTrue);
      await _signIn(client, auth, a);
      final bytes = await own.getData(_maxBytes).timeout(_timeout);
      expect(bytes, isNotNull);
      expect(bytes!.isNotEmpty, isTrue);
      // ignore: avoid_print
      print('PASS: own avatar read');
      await expectDenied(() => other.getData(_maxBytes));
      // ignore: avoid_print
      print('PASS: cross-account read denied');
      await expectDenied(() => storage.ref('avatars').listAll());
      // ignore: avoid_print
      print('PASS: root list denied');
      await expectDenied(() => storage.ref('avatars/${a.uid}').listAll());
      // ignore: avoid_print
      print('PASS: own folder list denied');
      // If rules are broken, these operations may modify dedicated test data.
      await expectDenied(
        () => other.putData(
          Uint8List.fromList(bytes),
          SettableMetadata(contentType: 'image/jpeg'),
        ),
      );
      // ignore: avoid_print
      print('PASS: cross-account write denied');
      await expectDenied(() => other.delete());
      // ignore: avoid_print
      print('PASS: cross-account delete denied');
      await auth.signOut().timeout(_timeout);
      await expectDenied(() => own.getData(_maxBytes));
      // ignore: avoid_print
      print('PASS: unauthenticated read denied');
    } finally {
      client.close();
      await auth.signOut().timeout(_timeout);
    }
  }, skip: !_enabled);
}
