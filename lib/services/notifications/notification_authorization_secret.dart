import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

class NotificationAuthorizationSecret {
  static const prefix = 'auth-v1:';

  static Uint8List generate() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  }

  static String installationId(Uint8List secret) {
    if (secret.length != 32) throw StateError('Invalid authorization secret');
    return '$prefix${sha256.convert(secret)}';
  }

  static String hex(Uint8List secret) =>
      secret.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  static bool isManaged(String id) => id.startsWith(prefix);
}

class NotificationSecretVault {
  static const _channel = MethodChannel('duline/notification_secret');
  static const _timeout = Duration(seconds: 5);

  final String scope;

  const NotificationSecretVault({required this.scope});

  Future<Uint8List> seal(String id, Uint8List secret) =>
      _transform('sealAuthorizationSecret', id, secret);

  Future<Uint8List> open(String id, Uint8List sealed) =>
      _transform('openAuthorizationSecret', id, sealed);

  Future<Uint8List> _transform(
    String method,
    String id,
    Uint8List value,
  ) async {
    final result = await _channel
        .invokeMethod<Uint8List>(method, {
          'installationId': id,
          'scope': scope,
          'value': value,
        })
        .timeout(_timeout);
    if (result == null) throw StateError('Authorization secret unavailable');
    return result;
  }
}
