import 'rest_browser_transport_failure.dart';

const browserWireLimit = 33 * 1024 * 1024;
void validateBrowserEndpoint(
  Uri uri, {
  required bool closed,
  required bool followRedirects,
  required String method,
  required bool hasBody,
  required bool allowLoopbackHttp,
}) {
  if (closed ||
      followRedirects ||
      method.toUpperCase() != 'POST' ||
      !hasBody ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      !(uri.scheme == 'https' ||
          (allowLoopbackHttp &&
              uri.scheme == 'http' &&
              {'localhost', '127.0.0.1', '::1'}.contains(uri.host)))) {
    throw BrowserTransportRejection.invalidRequest;
  }
}

Map<String, String> validateBrowserHeaders(Map<String, Object?> input) {
  const forbidden = {
    'accept-charset',
    'accept-encoding',
    'access-control-request-headers',
    'access-control-request-method',
    'connection',
    'cookie',
    'cookie2',
    'date',
    'dnt',
    'expect',
    'host',
    'keep-alive',
    'origin',
    'referer',
    'referrer',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'via',
    'user-agent',
  };
  final result = <String, String>{};
  for (final entry in input.entries) {
    final name = entry.key.toLowerCase();
    final value = entry.value;
    if (name == 'content-length') {
      final size = int.tryParse(value.toString());
      if (size == null || size < 0) {
        throw BrowserTransportRejection.invalidRequest;
      }
      if (size > browserWireLimit) {
        throw BrowserTransportRejection.requestTooLarge;
      }
      continue;
    }
    if (forbidden.contains(name) ||
        name.startsWith('sec-') ||
        name.startsWith('proxy-') ||
        value is! String ||
        value.contains('\r') ||
        value.contains('\n')) {
      throw BrowserTransportRejection.invalidRequest;
    }
    result[entry.key] = value;
  }
  return result;
}

void validateBrowserResponseLength(String? declared, int limit) {
  if (declared == null) {
    return;
  }
  final size = int.tryParse(declared);
  if (size == null || size < 0) {
    throw BrowserTransportRejection.invalidResponse;
  }
  if (size > limit) {
    throw BrowserTransportRejection.responseTooLarge;
  }
}

void validateBrowserChunk(
  int current,
  int incoming,
  int limit, {
  required bool request,
}) {
  if (incoming > limit - current) {
    throw request
        ? BrowserTransportRejection.requestTooLarge
        : BrowserTransportRejection.responseTooLarge;
  }
}
