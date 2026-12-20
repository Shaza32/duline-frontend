import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/services/notifications/notification_authorization_secret.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = 'duline/notification_secret';
  const codec = StandardMethodCodec();
  const scope = 'http://127.0.0.1:18080';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final store = NotificationSessionStore(
    secretVault: const NotificationSecretVault(scope: scope),
  );
  final valid = Uint8List.fromList(List.generate(32, (i) => i));
  final id = NotificationAuthorizationSecret.installationId(valid);
  final ciphertext = Uint8List(60);

  void replyWith(Uint8List bytes) {
    messenger.setMockMessageHandler(channel, (message) async {
      final call = codec.decodeMethodCall(message);
      expect(call.method, 'openAuthorizationSecret');
      expect(call.arguments['scope'], scope);
      // The Android engine exposes incoming platform message bytes read-only.
      // StandardMethodCodec returns a Uint8List view of that reply envelope.
      return codec.encodeSuccessEnvelope(bytes).asUnmodifiableView();
    });
  }

  tearDown(() => messenger.setMockMessageHandler(channel, null));

  test('validates and encodes an unmodifiable Android channel reply', () async {
    replyWith(valid);
    final secret = await store.openRevocationSecret(id, ciphertext);
    expect(secret == NotificationAuthorizationSecret.hex(valid), isTrue);
    expect(secret.length, 64);
  });

  test(
    'preserves hash mismatch rejection with an unmodifiable reply',
    () async {
      replyWith(Uint8List(32));
      await expectLater(
        store.openRevocationSecret(id, ciphertext),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Authorization secret mismatch',
          ),
        ),
      );
    },
  );

  test('preserves length rejection with an unmodifiable reply', () async {
    replyWith(Uint8List(31));
    await expectLater(
      store.openRevocationSecret(id, ciphertext),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Invalid authorization secret',
        ),
      ),
    );
  });
}
