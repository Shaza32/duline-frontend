import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:planning_app/services/notifications/local_notification_service.dart';
import 'package:planning_app/services/notifications/notification_authorization_secret.dart';
import 'package:planning_app/services/notifications/notification_cleanup_api.dart';
import 'package:planning_app/services/notifications/notification_revocation_service.dart';
import 'package:planning_app/services/notifications/notification_session_store.dart';

class _Store extends Fake implements NotificationSessionStore {
  final entries = <PendingNotificationRevocation>[];

  @override
  Future<List<PendingNotificationRevocation>> pendingRevocations() async => [
    ...entries,
  ];

  @override
  Future<String> openRevocationSecret(String id, Uint8List? sealed) async =>
      '00' * 32;

  @override
  Future<void> acknowledgeRevocation(
    PendingNotificationRevocation pending,
  ) async {
    entries.remove(pending);
  }
}

class _Local extends Fake implements LocalNotificationService {
  final cancelled = <(String, String)>[];
  bool fail = false;

  @override
  Future<void> cancelRevokedNotifications({
    required String userId,
    required String installationId,
  }) async {
    if (fail) throw StateError('Cancellation unavailable');
    cancelled.add((userId, installationId));
  }
}

class _CleanupApi extends Fake implements NotificationCleanupApi {
  final requests = <(String, String)>[];

  @override
  Future<bool> revokeAuthorization({
    required String installationId,
    required String revocationSecret,
  }) async {
    requests.add((installationId, revocationSecret));
    return requests.length > 1;
  }
}

void main() {
  final id = NotificationAuthorizationSecret.installationId(Uint8List(32));

  test('matches the backend SHA-256 vector for decoded bytes', () {
    expect(
      id,
      'auth-v1:66687aadf862bd776c8fc18b8e9f8e20089714856ee233b3902a591d0d5f2925',
    );
    final first = NotificationAuthorizationSecret.generate();
    final second = NotificationAuthorizationSecret.generate();
    expect(
      NotificationAuthorizationSecret.hex(first),
      matches(r'^[0-9a-f]{64}$'),
    );
    expect(first, isNot(second));
  });

  testWidgets('retries offline revocation while active using proof only', (
    tester,
  ) async {
    final store = _Store();
    final local = _Local();
    store.entries.add(
      PendingNotificationRevocation(
        userId: '100',
        installationId: id,
        sealedSecret: Uint8List(60),
      ),
    );
    final api = _CleanupApi();
    final service = NotificationRevocationService(
      store: store,
      api: api,
      localNotifications: local,
    );
    addTearDown(service.pause);
    service.resume();
    await tester.pump();
    expect(store.entries, hasLength(1));
    expect(api.requests, [(id, '00' * 32)]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(api.requests, [(id, '00' * 32), (id, '00' * 32)]);
    expect(store.entries, isEmpty);
    expect(local.cancelled, everyElement(('100', id)));
    service.pause();
  });

  test(
    'revocation request sends scoped proof without JWT or redirects',
    () async {
      http.Request? captured;
      var status = 429;
      final api = NotificationCleanupApi(
        client: MockClient((request) async {
          captured = request;
          return http.Response('', status);
        }),
      );
      Future<bool> revoke() => api.revokeAuthorization(
        installationId: id,
        revocationSecret: '00' * 32,
      );
      expect(await revoke(), isFalse);
      status = 204;
      expect(await revoke(), isTrue);
      final request = captured!;
      expect(request.url.path, '/api/devices/authorizations/revoke');
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(request.followRedirects, isFalse);
      expect(jsonDecode(request.body), {
        'installationId': id,
        'revocationSecret': '00' * 32,
      });
    },
  );

  testWidgets(
    'resumes pending native cleanup and leaves legacy rows local-only',
    (tester) async {
      final store = _Store();
      final local = _Local()..fail = true;
      store.entries.add(
        const PendingNotificationRevocation(
          userId: '200',
          installationId: 'legacy-id',
          sealedSecret: null,
        ),
      );
      final api = NotificationCleanupApi(
        client: MockClient((_) async => fail('Unexpected HTTP request')),
      );
      final service = NotificationRevocationService(
        store: store,
        api: api,
        localNotifications: local,
      );
      addTearDown(service.pause);
      service.resume();
      await tester.pump();
      expect(store.entries, hasLength(1));
      service.pause();
      local.fail = false;
      service.resume();
      await tester.pump();
      expect(local.cancelled, [('200', 'legacy-id')]);
      expect(store.entries, isEmpty);
      service.pause();
    },
  );
}
