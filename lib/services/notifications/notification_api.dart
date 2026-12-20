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
  }) => _register(
    installationId: installationId,
    fcmToken: fcmToken,
    platform: platform,
    language: language,
  );

  Future<void> registerManaged({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
    required int revision,
  }) => _register(
    installationId: installationId,
    fcmToken: fcmToken,
    platform: platform,
    language: language,
    revision: revision,
  );

  Future<void> reserveAuthorization({
    required String installationId,
    required String revocationSecret,
  }) => _sendRegistrationRequest('/api/devices/authorizations/reserve', {
    'installationId': installationId,
    'revocationSecret': revocationSecret,
  }, registration: false);

  Future<void> _register({
    required String installationId,
    required String fcmToken,
    required String platform,
    required String language,
    int? revision,
  }) => _sendRegistrationRequest('/api/devices/register', {
    'installationId': installationId,
    'fcmToken': fcmToken,
    'platform': platform,
    'language': language,
    if (revision != null) 'revision': revision,
  });

  Future<void> _sendRegistrationRequest(
    String path,
    Map<String, Object> body, {
    bool registration = true,
  }) async {
    final auth = api.auth;
    final generation = auth.sessionGeneration;
    final rejectedAccessToken = auth.accessToken;

    if (!auth.isCurrentSession(generation)) {
      throw StateError('No active notification session');
    }

    final response = await api.postWithoutAutoLogout(path, body: body);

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

    if (registration && response.statusCode == 409) {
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
