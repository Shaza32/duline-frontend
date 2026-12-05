import '../api_client.dart';

class NotificationRegistrationConflict implements Exception {
  const NotificationRegistrationConflict();
}

class NotificationRegistrationUnauthorized extends StateError {
  final Future<bool> Function() refresh;

  NotificationRegistrationUnauthorized(this.refresh)
    : super('Device registration failed (401)');
}

class NotificationApi {
  final ApiClient api;

  NotificationApi({required this.api});

  Future<void> register({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
  }) async {
    final auth = api.auth;
    final generation = auth.sessionGeneration;
    final rejectedAccessToken = auth.accessToken;

    if (!auth.isCurrentSession(generation)) {
      throw StateError('No active notification session');
    }

    final response = await api.postWithoutAutoLogout(
      '/api/devices/register',
      body: {
        'installationId': installationId,
        'fcmToken': fcmToken,
        'platform': platform,
        'language': language,
      },
    );

    if (!auth.isCurrentSession(generation)) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode == 401) {
      throw NotificationRegistrationUnauthorized(
        () => api.refreshAfterUnauthorized(
          generation: generation,
          rejectedAccessToken: rejectedAccessToken,
        ),
      );
    }

    if (response.statusCode == 409) {
      throw const NotificationRegistrationConflict();
    }

    if (response.statusCode != 204) {
      throw StateError('Device registration failed (${response.statusCode})');
    }
  }

  Future<void> unregister({required String installationId}) async {
    final auth = api.auth;
    final generation = auth.sessionGeneration;

    if (!auth.isCurrentSession(generation)) {
      throw StateError('No active notification session');
    }

    final response = await api.postWithoutAutoLogout(
      '/api/devices/unregister',
      body: {'installationId': installationId},
    );

    if (!auth.isCurrentSession(generation)) {
      throw StateError('Authentication session changed');
    }

    if (response.statusCode != 204) {
      throw StateError('Device unregistration failed (${response.statusCode})');
    }
  }
}
