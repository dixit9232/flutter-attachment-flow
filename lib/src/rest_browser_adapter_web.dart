import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:web/web.dart' as web;

import 'rest_browser_transport_failure.dart';
import 'rest_browser_validation.dart';

HttpClientAdapter createBrowserAdapter({
  required int maxResponseBytes,
  required Duration timeout,
  required bool allowLoopbackHttp,
}) => _FetchUploadAdapter(maxResponseBytes, timeout, allowLoopbackHttp);

class _FetchUploadAdapter implements HttpClientAdapter {
  _FetchUploadAdapter(
    this.maxResponseBytes,
    this.timeout,
    this.allowLoopbackHttp,
  );
  final int maxResponseBytes;
  final Duration timeout;
  final bool allowLoopbackHttp;
  final _active = <void Function()>{};
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    validateBrowserEndpoint(
      uri,
      closed: _closed,
      followRedirects: options.followRedirects,
      method: options.method,
      hasBody: requestStream != null,
      allowLoopbackHttp: allowLoopbackHttp,
    );
    final headers = web.Headers();
    for (final entry in validateBrowserHeaders(options.headers).entries) {
      headers.append(entry.key, entry.value);
    }
    final abort = web.AbortController();
    final iterator = StreamIterator<Uint8List>(requestStream!);
    var live = true;
    var timedOut = false;
    void stop() {
      if (live) {
        abort.abort();
        unawaited(iterator.cancel());
      }
    }

    _active.add(stop);
    final timer = Timer(timeout, () {
      timedOut = true;
      stop();
    });
    if (cancelFuture != null) {
      unawaited(
        cancelFuture.then((_) => stop(), onError: (Object _) => stop()),
      );
    }
    try {
      final bytes = BytesBuilder(copy: true);
      while (await iterator.moveNext()) {
        if (abort.signal.aborted) throw StateError('Interrupted');
        final chunk = iterator.current;
        validateBrowserChunk(
          bytes.length,
          chunk.length,
          browserWireLimit,
          request: true,
        );
        bytes.add(chunk);
      }
      if (abort.signal.aborted) throw StateError('Interrupted');
      final response = await web.window
          .fetch(
            uri.toString().toJS,
            web.RequestInit(
              method: 'POST',
              headers: headers,
              body: bytes.takeBytes().toJS,
              mode: 'cors',
              credentials: 'omit',
              redirect: 'error',
              referrer: '',
              referrerPolicy: 'no-referrer',
              cache: 'no-store',
              keepalive: false,
              signal: abort.signal,
            ),
          )
          .toDart;
      if (response.redirected ||
          (response.type != 'basic' && response.type != 'cors')) {
        throw BrowserTransportRejection.invalidResponse;
      }
      validateBrowserResponseLength(
        response.headers.get('content-length'),
        maxResponseBytes,
      );
      final output = BytesBuilder(copy: true);
      final body = response.body;
      if (body != null) {
        final reader = web.ReadableStreamDefaultReader(body);
        try {
          for (;;) {
            final chunk = await reader.read().toDart;
            if (chunk.done) break;
            final value = chunk.value;
            if (value == null || !value.isA<JSUint8Array>()) {
              throw BrowserTransportRejection.invalidResponse;
            }
            final data = (value as JSUint8Array).toDart;
            validateBrowserChunk(
              output.length,
              data.length,
              maxResponseBytes,
              request: false,
            );
            output.add(data);
          }
        } finally {
          reader.releaseLock();
        }
      }
      final resultHeaders = <String, List<String>>{};
      for (final name in ['content-type', 'retry-after']) {
        final v = response.headers.get(name);
        if (v != null) resultHeaders[name] = [v];
      }
      return ResponseBody.fromBytes(
        output.takeBytes(),
        response.status,
        headers: resultHeaders,
      );
    } catch (_) {
      if (timedOut) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      rethrow;
    } finally {
      live = false;
      timer.cancel();
      abort.abort();
      await iterator.cancel();
      _active.remove(stop);
    }
  }

  @override
  void close({bool force = false}) {
    _closed = true;
    for (final stop in _active.toList()) {
      stop();
    }
  }
}
