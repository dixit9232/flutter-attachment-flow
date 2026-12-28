import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_attachment_flow/src/rest_browser_transport_failure.dart';
import 'package:flutter_attachment_flow/src/rest_browser_validation.dart';

void main() {
  void endpoint(
    String uri, {
    bool closed = false,
    bool redirects = false,
    String method = 'POST',
    bool body = true,
    bool loopback = false,
  }) => validateBrowserEndpoint(
    Uri.parse(uri),
    closed: closed,
    followRedirects: redirects,
    method: method,
    hasBody: body,
    allowLoopbackHttp: loopback,
  );
  test('strict endpoint and explicit loopback policy', () {
    endpoint('https://example.invalid/api');
    for (final host in ['localhost', '127.0.0.1', '[::1]']) {
      endpoint('http://$host:18765/test', loopback: true);
    }
    for (final uri in [
      'http://example.invalid/api',
      'http://localhost/api',
      'https://user:pass@example.invalid/api',
      'https://example.invalid/api#fragment',
      'https:///path',
    ]) {
      expect(
        () => endpoint(uri),
        throwsA(BrowserTransportRejection.invalidRequest),
      );
    }
    expect(
      () => endpoint('http://example.invalid/api', loopback: true),
      throwsA(BrowserTransportRejection.invalidRequest),
    );
    expect(
      () => endpoint('https://example.invalid/api', closed: true),
      throwsA(BrowserTransportRejection.invalidRequest),
    );
    expect(
      () => endpoint('https://example.invalid/api', redirects: true),
      throwsA(BrowserTransportRejection.invalidRequest),
    );
    expect(
      () => endpoint('https://example.invalid/api', method: 'GET'),
      throwsA(BrowserTransportRejection.invalidRequest),
    );
    expect(
      () => endpoint('https://example.invalid/api', body: false),
      throwsA(BrowserTransportRejection.invalidRequest),
    );
  });
  test('header validation strips computed length and rejects ambient or unsafe headers', () {
    final input = <String, Object?>{
      'Content-Type': 'multipart/form-data; boundary=synthetic',
      'Idempotency-Key': 'fixture',
      'Authorization': 'Bearer synthetic',
      'Content-Length': browserWireLimit,
    };
    final result = validateBrowserHeaders(input);
    expect(result, hasLength(3));
    expect(result['Authorization'], 'Bearer synthetic');
    for (final name in [
      'Cookie',
      'HOST',
      'Referer',
      'Referrer',
      'Origin',
      'Sec-Fetch-Site',
      'Proxy-Authorization',
      'User-Agent',
      'Connection',
    ]) {
      expect(
        () => validateBrowserHeaders({name: 'x'}),
        throwsA(BrowserTransportRejection.invalidRequest),
      );
    }
    for (final value in [null, 123, 'a\rb', 'a\nb']) {
      expect(
        () => validateBrowserHeaders({'X-Fixture': value}),
        throwsA(BrowserTransportRejection.invalidRequest),
      );
    }
    for (final value in ['invalid', '-1']) {
      expect(
        () => validateBrowserHeaders({'content-length': value}),
        throwsA(BrowserTransportRejection.invalidRequest),
      );
    }
    expect(
      () => validateBrowserHeaders({'content-length': browserWireLimit + 1}),
      throwsA(BrowserTransportRejection.requestTooLarge),
    );
  });
  test('declared response lengths and streamed byte caps', () {
    validateBrowserResponseLength(null, 1024);
    validateBrowserResponseLength('1024', 1024);
    for (final value in ['invalid', '-1']) {
      expect(
        () => validateBrowserResponseLength(value, 1024),
        throwsA(BrowserTransportRejection.invalidResponse),
      );
    }
    expect(
      () => validateBrowserResponseLength('1025', 1024),
      throwsA(BrowserTransportRejection.responseTooLarge),
    );
    validateBrowserChunk(1023, 1, 1024, request: false);
    validateBrowserChunk(
      browserWireLimit - 1,
      1,
      browserWireLimit,
      request: true,
    );
    expect(
      () => validateBrowserChunk(1024, 1, 1024, request: false),
      throwsA(BrowserTransportRejection.responseTooLarge),
    );
    expect(
      () => validateBrowserChunk(
        browserWireLimit,
        1,
        browserWireLimit,
        request: true,
      ),
      throwsA(BrowserTransportRejection.requestTooLarge),
    );
  });
}
