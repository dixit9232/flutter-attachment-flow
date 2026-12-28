import 'dart:async';

import 'package:flutter/foundation.dart';

/// Safe, portable categories for attachment transfer failures.
enum UploadFailureKind {
  cancelled,
  validation,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  tooLarge,
  unsupportedType,
  rateLimited,
  network,
  timeout,
  certificate,
  server,
  invalidResponse,
  unsupported,
  unknown,
}

/// A transport failure; [outcomeUnknown] means the server may have committed.
@immutable
class UploadFailure implements Exception {
  const UploadFailure({
    required this.kind,
    required this.message,
    this.retryable = false,
    this.outcomeUnknown = false,
    this.retryAfter,
  });
  final UploadFailureKind kind;
  final String message;
  final bool retryable;
  final bool outcomeUnknown;
  final Duration? retryAfter;
  @override
  String toString() => kind.name;
}

/// One immutable upload attempt. Streams must be reopenable and bounded.
@immutable
class UploadRequest {
  const UploadRequest({
    required this.attachmentId,
    required this.operationId,
    required this.filename,
    required this.attempt,
    required this.length,
    this.mimeType,
    required this.openRead,
  });
  final String attachmentId;
  final String operationId;
  final String filename;
  final int attempt;
  final int length;
  final String? mimeType;
  final Stream<List<int>> Function() openRead;
}

/// Request body transfer, not durable server acknowledgement.
@immutable
class UploadProgress {
  const UploadProgress({required this.sent, this.total});
  final int sent;
  final int? total;
  double? get fraction => total != null && total! > 0 ? sent / total! : null;
}

/// A validated remote result. URL is optional, and must not be persisted.
@immutable
class UploadResult {
  const UploadResult({required this.remoteId, this.remoteUrl});
  final String remoteId;
  final Uri? remoteUrl;
}

/// Cooperative single-use cancellation signal.
class UploadCancellation {
  final Completer<void> _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;
  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }

  void throwIfCancelled() {
    if (isCancelled) {
      throw const UploadFailure(
        kind: UploadFailureKind.cancelled,
        message: 'Upload cancelled.',
      );
    }
  }
}

/// Backend-neutral upload contract. Transports must return only a final result.
abstract interface class AttachmentUploadAdapter {
  bool get supportsCancellation;
  bool get supportsProgress;

  /// True only where the backend guarantees stable-key idempotency.
  bool get supportsIdempotency;
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  );
}

/// Confirms the adapter result can be represented safely in controller state.
bool isValidUploadResult(UploadResult result) {
  final id = result.remoteId;
  if (id.trim().isEmpty ||
      id.length > 1024 ||
      id.codeUnits.any((c) => c < 32 || c == 127)) {
    return false;
  }
  final uri = result.remoteUrl;
  return uri == null ||
      (uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasFragment);
}
