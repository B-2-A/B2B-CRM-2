import 'package:field_crm/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppConfig.resolve', () {
    test('debug with no define falls back to the emulator host', () {
      final c = AppConfig.resolve(url: '', isRelease: false);
      expect(c.apiBaseUrl, 'http://10.0.2.2:3001');
      expect(c.apiRoot, 'http://10.0.2.2:3001/v1');
    });

    test('debug accepts http and strips a trailing slash', () {
      final c = AppConfig.resolve(url: 'http://192.168.1.5:3001/', isRelease: false);
      expect(c.apiBaseUrl, 'http://192.168.1.5:3001');
    });

    test('release with no define fails (no silent default)', () {
      expect(() => AppConfig.resolve(url: '', isRelease: true), throwsStateError);
    });

    test('release rejects cleartext http', () {
      expect(
        () => AppConfig.resolve(url: 'http://api.example.com', isRelease: true),
        throwsStateError,
      );
    });

    test('release accepts https', () {
      final c = AppConfig.resolve(url: 'https://api.example.com', isRelease: true);
      expect(c.apiRoot, 'https://api.example.com/v1');
    });

    test('rejects non-http schemes, relative URLs, credentials and queries', () {
      for (final bad in [
        'ftp://example.com',
        '/just/a/path',
        'not a url',
        'https://user:pw@example.com',
        'https://example.com?x=1',
      ]) {
        expect(() => AppConfig.resolve(url: bad, isRelease: false), throwsStateError,
            reason: bad);
      }
    });
  });
}
