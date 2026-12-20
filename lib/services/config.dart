import 'package:flutter/foundation.dart';

const _productionApiBaseUrl = 'https://duline-frankfurt.onrender.com';
const _configuredApiBaseUrl = String.fromEnvironment(
  'DULINE_API_BASE_URL',
  defaultValue: _productionApiBaseUrl,
);

// Enable only after migration 007 and the managed backend are available.
const managedNotificationAuthorizations = bool.fromEnvironment(
  'DULINE_MANAGED_NOTIFICATION_AUTHORIZATIONS',
);

const _usbE2e = bool.fromEnvironment('DULINE_ANDROID_USB_E2E');
final bool _debugAndroid =
    kDebugMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final String apiBaseUrl = resolveApiBaseUrl(
  _configuredApiBaseUrl,
  allowEmulatorHttp: _debugAndroid,
  allowUsbHttp: _debugAndroid && _usbE2e,
);

String resolveApiBaseUrl(
  String value, {
  required bool allowEmulatorHttp,
  bool allowUsbHttp = false,
}) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw StateError('Invalid Duline API base URL');
  }
  final emulatorHttp = allowEmulatorHttp && uri.host == '10.0.2.2';
  final usbHttp = allowUsbHttp && uri.host == '127.0.0.1' && uri.port == 18080;
  if (uri.scheme != 'https' &&
      !(uri.scheme == 'http' && (emulatorHttp || usbHttp))) {
    throw StateError('Duline API requires HTTPS');
  }
  return value.replaceFirst(RegExp(r'/+$'), '');
}
