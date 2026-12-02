import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';

import 'api_client.dart';

class FirebaseAuthService {
  final ApiClient api;

  FirebaseAuthService({required this.api});

  FirebaseAuth get _firebaseAuth => FirebaseAuth.instance;

  Future<void> _queue = Future<void>.value();

  // Serialize Firebase SDK operations only.
  Future<void> _serialize(Future<void> Function() operation) {
    final next = _queue.then((_) => operation());

    _queue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return next;
  }

  Future<void> ensureAuthenticated() async {
    final auth = api.auth;
    final userId = auth.userId;
    final refreshToken = auth.refreshToken;
    final generation = auth.sessionGeneration;

    bool isSameSession() =>
        auth.isCurrentSession(generation) &&
        auth.userId == userId &&
        auth.refreshToken == refreshToken;

    if (userId == null || userId.isEmpty || !isSameSession()) {
      throw StateError('No valid authentication session');
    }

    // Block Firebase operations after failed session cleanup.
    if (auth.firebaseCleanupPending) {
      throw StateError('Firebase session cleanup pending');
    }

    // Request the token outside the Firebase queue.
    // ApiClient may trigger logout during JWT refresh.
    final response = await api.post('/api/auth/firebase-token');

    if (!isSameSession()) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode != 200) {
      throw StateError(
        'Firebase authentication unavailable '
        '(${response.statusCode})',
      );
    }

    final data = jsonDecode(response.body);

    if (data is! Map<String, dynamic>) {
      throw StateError('Invalid Firebase token response');
    }

    final token = data['firebaseToken'];

    if (token is! String || token.trim().isEmpty) {
      throw StateError('Missing Firebase custom token');
    }

    await _serialize(() async {
      if (!isSameSession() || auth.firebaseCleanupPending) {
        throw StateError('Authentication session changed');
      }

      final currentUser = _firebaseAuth.currentUser;

      if (currentUser != null && currentUser.uid != userId) {
        await _firebaseAuth.signOut();
      }

      if (!isSameSession() || auth.firebaseCleanupPending) {
        throw StateError('Authentication session changed');
      }

      final credential = await _firebaseAuth.signInWithCustomToken(token);

      if (!isSameSession() ||
          auth.firebaseCleanupPending ||
          credential.user?.uid != userId ||
          _firebaseAuth.currentUser?.uid != userId) {
        await _firebaseAuth.signOut();

        throw StateError('Firebase authentication session mismatch');
      }
    });

    if (!isSameSession() || auth.firebaseCleanupPending) {
      throw StateError('Authentication session changed');
    }
  }

  Future<void> signOut() {
    return _serialize(() async {
      await _firebaseAuth.signOut();

      if (_firebaseAuth.currentUser != null) {
        throw StateError('Firebase sign-out incomplete');
      }
    });
  }
}
