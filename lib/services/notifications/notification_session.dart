import 'package:uuid/uuid.dart';

class NotificationSession {
  final String userId;
  final String installationId;
  final int generation;

  const NotificationSession({
    required this.userId,
    required this.installationId,
    required this.generation,
  });

  factory NotificationSession.create({
    required String userId,
    required int generation,
  }) {
    return NotificationSession(
      userId: userId,
      installationId: const Uuid().v4(),
      generation: generation,
    );
  }

  bool matches({required String userId, required int generation}) {
    return this.userId == userId && this.generation == generation;
  }
}
