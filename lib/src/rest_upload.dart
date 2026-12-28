import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http_parser/http_parser.dart';

import 'upload.dart';
import 'rest_browser_adapter_stub.dart'
    if (dart.library.js_interop) 'rest_browser_adapter_web.dart';
import 'rest_browser_transport_failure.dart';

/// Native multipart REST adapter for a trusted, exact HTTPS endpoint.
/// Browser transport uses bounded Fetch with redirects and ambient credentials disabled.
/// Call [close] after disposing the controller and settling all requests.
class RestAttachmentUploadAdapter implements AttachmentUploadAdapter {
  RestAttachmentUploadAdapter({
    required this.endpoint,
    Map<String, String> headers = const {},
    Map<String, String> fields = const {},
    this.fieldName = 'file',
    this.supportsIdempotency = false,
    this.allowLoopbackHttp = false,
    this.maxResponseBytes = 64 * 1024,
    this.timeout = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : headers = Map.unmodifiable(headers),
       fields = Map.unmodifiable(fields),
       _clock = clock ?? DateTime.now,
       _dio = Dio(
         BaseOptions(
           connectTimeout: timeout,
           sendTimeout: timeout,
           receiveTimeout: timeout,
         ),
       ) {
    final loopback = {'localhost', '127.0.0.1', '::1'}.contains(endpoint.host);
    if (endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasFragment ||
        (endpoint.scheme != 'https' &&
            !(allowLoopbackHttp && loopback && endpoint.scheme == 'http'))) {
      throw ArgumentError('Expected an absolute HTTPS endpoint.');
    }
    if (maxResponseBytes < 1 ||
        maxResponseBytes > 1024 * 1024 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid REST limits.');
    }
    final headerPattern = RegExp(r'^[a-zA-Z0-9!#$%&\x27*+.^_\x60|~-]+$');
    final forbidden = {
      'host',
      'content-length',
      'content-type',
      'transfer-encoding',
      'cookie',
      'connection',
      'idempotency-key',
    };
    if (headers.length > 32) throw ArgumentError('Too many headers.');
    for (final entry in headers.entries) {
      if (!headerPattern.hasMatch(entry.key) ||
          forbidden.contains(entry.key.toLowerCase()) ||
          _badText(entry.value) ||
          entry.value.length > 8192) {
        throw ArgumentError('Invalid REST header.');
      }
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(fieldName) ||
        fields.length > 32) {
      throw ArgumentError('Invalid form fields.');
    }
    for (final entry in fields.entries) {
      if (entry.key == fieldName ||
          !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(entry.key) ||
          entry.value.length > 8192 ||
          _badText(entry.value)) {
        throw ArgumentError('Invalid form field.');
      }
    }
    if (kIsWeb) {
      _dio.httpClientAdapter = createBrowserAdapter(
        maxResponseBytes: maxResponseBytes,
        timeout: timeout,
        allowLoopbackHttp: allowLoopbackHttp,
      );
    }
  }
  final Uri endpoint;
  final Map<String, String> headers;
  final Map<String, String> fields;
  final String fieldName;
  final bool allowLoopbackHttp;
  final int maxResponseBytes;
  final Duration timeout;
  final DateTime Function() _clock;
  final Dio _dio;
  bool _closed = false;
  @override
  final bool supportsIdempotency;
  @override
  bool get supportsCancellation => true;
  @override
  bool get supportsProgress => !kIsWeb;
  void close() {
    if (!_closed) {
      _closed = true;
      _dio.close(force: true);
    }
  }

  static bool _badText(String value) =>
      value.codeUnits.any((c) => c < 32 || c == 127);

  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) async {
    if (kIsWeb && request.length > 32 * 1024 * 1024) {
      throw const UploadFailure(
        kind: UploadFailureKind.tooLarge,
        message: 'Attachment exceeds browser upload limit.',
      );
    }
    if (_closed) {
      throw const UploadFailure(
        kind: UploadFailureKind.unsupported,
        message: 'Upload adapter is closed.',
      );
    }
    cancellation.throwIfCancelled();
    if (request.length < 1 ||
        request.filename.isEmpty ||
        request.filename.length > 255 ||
        request.filename == '.' ||
        request.filename == '..' ||
        request.filename.contains('/') ||
        request.filename.contains('\\') ||
        request.filename.contains('"') ||
        _badText(request.filename) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(request.operationId)) {
      throw const UploadFailure(
        kind: UploadFailureKind.validation,
        message: 'Invalid upload input.',
      );
    }
    MediaType type;
    try {
      type = MediaType.parse(request.mimeType ?? 'application/octet-stream');
    } catch (_) {
      throw const UploadFailure(
        kind: UploadFailureKind.validation,
        message: 'Invalid attachment MIME type.',
      );
    }
    final token = CancelToken();
    unawaited(
      cancellation.whenCancelled.then((_) {
        if (!token.isCancelled) token.cancel('Cancelled');
      }),
    );
    final body = FormData();
    body.fields.addAll(fields.entries);
    body.files.add(
      MapEntry(
        fieldName,
        MultipartFile.fromStream(
          () => _guarded(request.openRead, request.length, cancellation),
          request.length,
          filename: request.filename,
          contentType: type,
        ),
      ),
    );
    final requestHeaders = <String, dynamic>{...headers};
    if (supportsIdempotency) {
      requestHeaders['Idempotency-Key'] = request.operationId;
    }
    try {
      final response = await _dio.post<ResponseBody>(
        endpoint.toString(),
        data: body,
        options: Options(
          headers: requestHeaders,
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (code) => code != null,
        ),
        cancelToken: token,
        onSendProgress: kIsWeb
            ? null
            : (sent, total) {
                if (!cancellation.isCancelled) {
                  onProgress(
                    UploadProgress(sent: sent, total: total > 0 ? total : null),
                  );
                }
              },
      );
      cancellation.throwIfCancelled();
      final status = response.statusCode ?? -1;
      final data = response.data;
      if (status < 200 || status >= 300) {
        if (data != null) await data.stream.listen((_) {}).cancel();
        throw _httpFailure(status, response.headers.value('retry-after'));
      }
      if (status == 202 || data == null) {
        if (data != null) await data.stream.listen((_) {}).cancel();
        throw const UploadFailure(
          kind: UploadFailureKind.invalidResponse,
          message: 'Upload not confirmed by server.',
          outcomeUnknown: true,
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in data.stream.timeout(timeout)) {
        cancellation.throwIfCancelled();
        if (chunk.length > maxResponseBytes - bytes.length) {
          throw const UploadFailure(
            kind: UploadFailureKind.invalidResponse,
            message: 'Upload response exceeds limit.',
            outcomeUnknown: true,
          );
        }
        bytes.add(chunk);
      }
      try {
        final value = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (value is! Map<String, dynamic> ||
            value['id'] is! String ||
            (value['url'] != null && value['url'] is! String)) {
          throw const FormatException();
        }
        final url = value['url'] as String?;
        final result = UploadResult(
          remoteId: value['id'] as String,
          remoteUrl: url == null ? null : Uri.parse(url),
        );
        if (!isValidUploadResult(result)) throw const FormatException();
        return result;
      } catch (_) {
        throw const UploadFailure(
          kind: UploadFailureKind.invalidResponse,
          message: 'Upload result could not be validated.',
          outcomeUnknown: true,
        );
      }
    } on UploadFailure {
      rethrow;
    } on TimeoutException {
      throw const UploadFailure(
        kind: UploadFailureKind.timeout,
        message: 'Upload response timed out.',
        retryable: true,
        outcomeUnknown: true,
      );
    } on DioException catch (error) {
      if (error.error is UploadFailure) throw error.error!;
      switch (error.error) {
        case BrowserTransportRejection.requestTooLarge:
          throw const UploadFailure(
            kind: UploadFailureKind.tooLarge,
            message: 'Attachment exceeds browser upload limit.',
          );
        case BrowserTransportRejection.invalidRequest:
          throw const UploadFailure(
            kind: UploadFailureKind.validation,
            message: 'Invalid browser upload request.',
          );
        case BrowserTransportRejection.responseTooLarge:
        case BrowserTransportRejection.invalidResponse:
          throw const UploadFailure(
            kind: UploadFailureKind.invalidResponse,
            message: 'Invalid browser upload response.',
            outcomeUnknown: true,
          );
        default:
          break;
      }
      switch (error.type) {
        case DioExceptionType.cancel:
          throw const UploadFailure(
            kind: UploadFailureKind.cancelled,
            message: 'Upload cancelled; remote outcome may be unknown.',
            outcomeUnknown: true,
          );
        case DioExceptionType.badCertificate:
          throw const UploadFailure(
            kind: UploadFailureKind.certificate,
            message: 'TLS certificate rejected.',
          );
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.transformTimeout:
          throw const UploadFailure(
            kind: UploadFailureKind.timeout,
            message: 'Upload timed out.',
            retryable: true,
            outcomeUnknown: true,
          );
        case DioExceptionType.connectionError:
          throw const UploadFailure(
            kind: UploadFailureKind.network,
            message: 'Upload connection failed.',
            retryable: true,
            outcomeUnknown: true,
          );
        case DioExceptionType.badResponse:
          throw _httpFailure(
            error.response?.statusCode ?? -1,
            error.response?.headers.value('retry-after'),
          );
        case DioExceptionType.unknown:
          throw const UploadFailure(
            kind: UploadFailureKind.unknown,
            message: 'Upload outcome is unknown.',
            outcomeUnknown: true,
          );
      }
    }
  }

  // Cancellation ends the outbound stream even during web prebuffering or
  // a stalled source. Pause/resume handles downstream backpressure.
  Stream<List<int>> _guarded(
    Stream<List<int>> Function() open,
    int length,
    UploadCancellation cancellation,
  ) {
    late StreamController<List<int>> sink;
    StreamSubscription<List<int>>? subscription;
    Timer? timer;
    var received = 0;
    var finished = false;
    void stop([UploadFailure? error]) {
      if (finished) return;
      finished = true;
      timer?.cancel();
      if (error != null) sink.addError(error);
      unawaited(subscription?.cancel());
      unawaited(sink.close());
    }

    void arm() {
      timer?.cancel();
      timer = Timer(
        timeout,
        () => stop(
          const UploadFailure(
            kind: UploadFailureKind.timeout,
            message: 'Attachment stream stalled.',
            outcomeUnknown: true,
          ),
        ),
      );
    }

    sink = StreamController<List<int>>(
      onListen: () {
        if (cancellation.isCancelled) {
          stop(
            const UploadFailure(
              kind: UploadFailureKind.cancelled,
              message: 'Upload cancelled.',
            ),
          );
          return;
        }
        arm();
        unawaited(
          cancellation.whenCancelled.then(
            (_) => stop(
              const UploadFailure(
                kind: UploadFailureKind.cancelled,
                message: 'Upload cancelled.',
                outcomeUnknown: true,
              ),
            ),
          ),
        );
        try {
          subscription = open().listen(
            (chunk) {
              if (finished) return;
              received += chunk.length;
              if (received > length) {
                stop(
                  const UploadFailure(
                    kind: UploadFailureKind.validation,
                    message: 'Attachment length changed.',
                    outcomeUnknown: true,
                  ),
                );
                return;
              }
              arm();
              sink.add(chunk);
            },
            onError: (Object error, StackTrace stack) => stop(
              const UploadFailure(
                kind: UploadFailureKind.validation,
                message: 'Attachment stream failed.',
                outcomeUnknown: true,
              ),
            ),
            onDone: () {
              if (received != length) {
                stop(
                  const UploadFailure(
                    kind: UploadFailureKind.validation,
                    message: 'Attachment length changed.',
                    outcomeUnknown: true,
                  ),
                );
              } else {
                stop();
              }
            },
          );
        } catch (_) {
          stop(
            const UploadFailure(
              kind: UploadFailureKind.validation,
              message: 'Attachment stream unavailable.',
            ),
          );
        }
      },
      onPause: () {
        subscription?.pause();
        timer?.cancel();
      },
      onResume: () {
        subscription?.resume();
        if (!finished) arm();
      },
      onCancel: () {
        finished = true;
        timer?.cancel();
        return subscription?.cancel();
      },
    );
    return sink.stream;
  }

  UploadFailure _httpFailure(int status, String? retryAfter) {
    final kind = switch (status) {
      400 || 422 => UploadFailureKind.validation,
      401 => UploadFailureKind.unauthorized,
      403 => UploadFailureKind.forbidden,
      404 => UploadFailureKind.notFound,
      409 => UploadFailureKind.conflict,
      413 => UploadFailureKind.tooLarge,
      415 => UploadFailureKind.unsupportedType,
      429 => UploadFailureKind.rateLimited,
      >= 500 && <= 599 => UploadFailureKind.server,
      _ => UploadFailureKind.invalidResponse,
    };
    final retry = [429, 500, 502, 503, 504].contains(status);
    return UploadFailure(
      kind: kind,
      message: 'Upload request rejected.',
      retryable: retry,
      outcomeUnknown:
          status >= 500 ||
          status == 409 ||
          status < 0 ||
          (status >= 300 && status < 400) ||
          status == 429,
      retryAfter: _retryAfter(retryAfter),
    );
  }

  Duration? _retryAfter(String? value) {
    if (value == null || value.length > 128) return null;
    final seconds = int.tryParse(value.trim());
    if (seconds != null) {
      return seconds < 0 ? null : Duration(seconds: seconds.clamp(0, 86400));
    }
    try {
      final delta = parseHttpDate(value).difference(_clock().toUtc());
      return delta.isNegative ? Duration.zero : delta;
    } catch (_) {
      return null;
    }
  }
}
