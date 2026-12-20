import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/services/notifications/notification_session.dart';

void main() {
  group('NotificationSession', () {
    test('creates a session for the correct user', () {
      final session = NotificationSession.create(userId: '100', generation: 1);

      expect(session.userId, '100');
      expect(session.generation, 1);
      expect(session.installationId, isNotEmpty);
    });

    test('generates unique installation identifiers', () {
      final first = NotificationSession.create(userId: '100', generation: 1);

      final second = NotificationSession.create(userId: '100', generation: 1);

      expect(first.installationId, isNot(second.installationId));
    });

    test('accepts the current session', () {
      final session = NotificationSession.create(userId: '100', generation: 1);

      expect(session.matches(userId: '100', generation: 1), isTrue);
    });

    test('rejects another account', () {
      final session = NotificationSession.create(userId: '100', generation: 1);

      expect(session.matches(userId: '200', generation: 1), isFalse);
    });

    test('rejects an outdated session generation', () {
      final session = NotificationSession.create(userId: '100', generation: 1);

      expect(session.matches(userId: '100', generation: 2), isFalse);
    });
  });
}
