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
  test('pretty prints JSON and preserves plain text', () {
    expect(ApiRequestUtils.formatBody('{"ok":true}'), contains('\n'));
    expect(ApiRequestUtils.formatBody('plain response'), 'plain response');
  });
}
