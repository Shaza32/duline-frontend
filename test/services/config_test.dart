import 'package:flutter_test/flutter_test.dart';
import 'package:planning_app/services/config.dart';

void main() {
  test('preserves the production HTTPS endpoint by default', () {
    expect(apiBaseUrl, 'https://duline-frankfurt.onrender.com');
  });

  test('USB E2E HTTP requires opt-in and the exact loopback port', () {
    const usb = 'http://127.0.0.1:18080';
    expect(
      resolveApiBaseUrl(usb, allowEmulatorHttp: false, allowUsbHttp: true),
      usb,
    );
    expect(
      () => resolveApiBaseUrl(usb, allowEmulatorHttp: true),
      throwsStateError,
    );
    for (final url in [
      'http://127.0.0.1:18081',
      'http://localhost:18080',
      'http://192.168.1.1:18080',
    ]) {
      expect(
        () => resolveApiBaseUrl(
          url,
          allowEmulatorHttp: false,
          allowUsbHttp: true,
        ),
        throwsStateError,
      );
    }
  });

  test('allows emulator HTTP only when debug Android policy permits it', () {
    const emulator = 'http://10.0.2.2:18080';
    expect(resolveApiBaseUrl('$emulator/', allowEmulatorHttp: true), emulator);
    expect(
      () => resolveApiBaseUrl(emulator, allowEmulatorHttp: false),
      throwsStateError,
    );
    expect(
      () => resolveApiBaseUrl(
        'http://192.168.1.1:18080',
        allowEmulatorHttp: true,
      ),
      throwsStateError,
    );
  });

  test(
    'rejects credentials and request-specific components in API base URLs',
    () {
      for (final url in [
        'https://user:password@example.invalid',
        'https://example.invalid/?access=secret',
        'https://example.invalid/#fragment',
      ]) {
        expect(
          () => resolveApiBaseUrl(url, allowEmulatorHttp: false),
          throwsStateError,
        );
      }
      expect(
        resolveApiBaseUrl(
          'https://staging.example.invalid/',
          allowEmulatorHttp: false,
        ),
        'https://staging.example.invalid',
      );
    },
  );
}
