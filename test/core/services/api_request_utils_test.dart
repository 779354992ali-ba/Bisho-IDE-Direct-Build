import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/api_request_utils.dart';

void main() {
  group('ApiRequestUtils.parseUri', () {
    test('accepts HTTP and HTTPS URLs', () {
      expect(ApiRequestUtils.parseUri('https://example.com/v1').host, 'example.com');
      expect(ApiRequestUtils.parseUri('http://localhost:8080/test').port, 8080);
    });
    test('rejects unsupported or unsafe URLs', () {
      expect(() => ApiRequestUtils.parseUri('file:///etc/passwd'), throwsFormatException);
      expect(() => ApiRequestUtils.parseUri('https:///missing-host'), throwsFormatException);
      expect(() => ApiRequestUtils.parseUri('https://user:pass@example.com'), throwsFormatException);
    });
  });
  group('ApiRequestUtils.parseHeaders', () {
    test('parses string and scalar header values', () {
      expect(ApiRequestUtils.parseHeaders('{"Accept":"application/json","X-Retry":2}'),
        {'Accept': 'application/json', 'X-Retry': '2'});
    });
    test('rejects arrays and structured values', () {
      expect(() => ApiRequestUtils.parseHeaders('[]'), throwsFormatException);
      expect(() => ApiRequestUtils.parseHeaders('{"X-Data":{"nested":true}}'), throwsFormatException);
      expect(() => ApiRequestUtils.parseHeaders('not-json'), throwsFormatException);
    });
  });
  group('history secret protection', () {
    test('redacts sensitive URL query parameters but preserves ordinary values', () {
      final safe = ApiRequestUtils.sanitizeHistoryUrl(
        'https://example.com/items?api_key=abc&limit=10&access_token=xyz&tag=a&tag=b',
      );
      final uri = Uri.parse(safe);
      expect(uri.queryParameters['api_key'], '[REDACTED]');
      expect(uri.queryParameters['access_token'], '[REDACTED]');
      expect(uri.queryParameters['limit'], '10');
      expect(uri.queryParametersAll['tag'], ['a', 'b']);
      expect(safe, isNot(contains('abc')));
      expect(safe, isNot(contains('xyz')));
    });

    test('redacts nested JSON credentials while retaining useful request data', () {
      final safe = ApiRequestUtils.sanitizeHistoryBody(
        '{"name":"demo","password":"p@ss","nested":{"client_secret":"hidden","enabled":true}}',
      );
      expect(safe, contains('"name": "demo"'));
      expect(safe, contains('"password": "[REDACTED]"'));
      expect(safe, contains('"client_secret": "[REDACTED]"'));
      expect(safe, isNot(contains('p@ss')));
      expect(safe, isNot(contains('hidden')));
    });

    test('omits non-JSON request bodies from persistent history', () {
      expect(
        ApiRequestUtils.sanitizeHistoryBody('password=hunter2'),
        contains('تم حذف جسم غير JSON'),
      );
      expect(ApiRequestUtils.sanitizeHistoryBody('password=hunter2'),
        isNot(contains('hunter2')));
    });
  });

  test('pretty prints JSON and preserves plain text', () {
    expect(ApiRequestUtils.formatBody('{"ok":true}'), contains('\n'));
    expect(ApiRequestUtils.formatBody('plain response'), 'plain response');
  });
}
