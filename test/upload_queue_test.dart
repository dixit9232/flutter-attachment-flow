import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledAdapter implements AttachmentUploadAdapter {
  _ControlledAdapter({
    this.supportsIdempotency = false,
    this.supportsCancellation = true,
    this.supportsProgress = true,
  });
  @override
  final bool supportsIdempotency;
  @override
  final bool supportsCancellation;
  @override
  final bool supportsProgress;
  final requests = <UploadRequest>[];
  final tokens = <UploadCancellation>[];
  final callbacks = <void Function(UploadProgress)>[];
  final gates = <Completer<UploadResult>>[];
  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) {
    requests.add(request);
    tokens.add(cancellation);
    callbacks.add(onProgress);
    final gate = Completer<UploadResult>();
    gates.add(gate);
    return gate.future;
  }

  void succeed(int index) =>
      gates[index].complete(UploadResult(remoteId: 'remote-$index'));
}

AttachmentFile _file(int index) => AttachmentFile.fromBytes(
  Uint8List.fromList([65 + index]),
  name: 'file-$index.txt',
  mimeType: 'text/plain',
);
Future<String> _add(AttachmentFlowController controller, int index) async =>
    (await controller.addAttachment(_file(index)))!.id;
Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('selection without adapter does not upload', () async {
    final c = AttachmentFlowController();
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    expect(await c.upload(id), isNull);
    expect(c.items.single.status, AttachmentStatus.ready);
  });
  test('queue reserves capacity and coalesces duplicate operations', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadConcurrency: 1);
    addTearDown(c.dispose);
    final x = await _add(c, 0), y = await _add(c, 1), z = await _add(c, 2);
    final first = c.upload(x), duplicate = c.upload(x), rest = c.uploadAll();
    await _tick();
    expect(identical(first, duplicate), isTrue);
    expect(a.requests.map((r) => r.attachmentId), [x]);
    expect(c.items.map((i) => i.status), [
      AttachmentStatus.uploading,
      AttachmentStatus.queued,
      AttachmentStatus.queued,
    ]);
    a.succeed(0);
    await first;
    await _tick();
    expect(a.requests.last.attachmentId, y);
    a.succeed(1);
    await _tick();
    expect(a.requests.last.attachmentId, z);
    a.succeed(2);
    await rest;
    expect(c.items.every((i) => i.status == AttachmentStatus.uploaded), isTrue);
  });
  test(
    'progress is monotonic, indeterminate and does not acknowledge upload',
    () async {
      final a = _ControlledAdapter();
      final c = AttachmentFlowController(uploadAdapter: a);
      addTearDown(c.dispose);
      final id = await _add(c, 0);
      final f = c.upload(id);
      await _tick();
      final p = a.callbacks.single;
      p(const UploadProgress(sent: 4));
      expect(c.items.single.uploadProgress!.fraction, isNull);
      p(const UploadProgress(sent: 10, total: 10));
      p(const UploadProgress(sent: 9, total: 10));
      p(const UploadProgress(sent: 12, total: 10));
      expect(c.items.single.uploadProgress!.fraction, 1);
      expect(c.items.single.status, AttachmentStatus.uploading);
      a.succeed(0);
      await f;
      p(const UploadProgress(sent: 100, total: 100));
      expect(c.items.single.status, AttachmentStatus.uploaded);
      expect(c.items.single.uploadProgress!.sent, 10);
    },
  );
  test('active cancellation retains slot until transport settles', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadConcurrency: 1);
    addTearDown(c.dispose);
    final x = await _add(c, 0), y = await _add(c, 1);
    final f = c.upload(x), second = c.upload(y);
    await _tick();
    c.cancelUpload(x);
    expect(a.tokens.single.isCancelled, isTrue);
    expect(a.requests.length, 1);
    a.succeed(0);
    expect((await f)!.status, AttachmentStatus.cancelled);
    await _tick();
    expect(a.requests.length, 2);
    a.succeed(1);
    expect((await second)!.status, AttachmentStatus.uploaded);
  });
  test('queued cancellation makes no transport request', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadConcurrency: 1);
    addTearDown(c.dispose);
    final x = await _add(c, 0), y = await _add(c, 1);
    final f = c.upload(x), second = c.upload(y);
    await _tick();
    c.cancelUpload(y);
    expect((await second)!.status, AttachmentStatus.cancelled);
    a.succeed(0);
    await f;
    expect(a.requests.length, 1);
  });
  test('non-cancellable transport keeps active request', () async {
    final a = _ControlledAdapter(supportsCancellation: false);
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    final f = c.upload(id);
    await _tick();
    c.cancelUpload(id);
    expect(a.tokens.single.isCancelled, isFalse);
    a.succeed(0);
    expect((await f)!.status, AttachmentStatus.uploaded);
  });
  test(
    'replacement invalidates late result and reserves active slot',
    () async {
      final a = _ControlledAdapter();
      final c = AttachmentFlowController(
        uploadAdapter: a,
        uploadConcurrency: 1,
      );
      addTearDown(c.dispose);
      final id = await _add(c, 0);
      final old = c.upload(id);
      await _tick();
      final key = a.requests.single.operationId;
      await c.replaceAttachment(id, _file(1));
      expect(await old, isNull);
      final fresh = c.upload(id);
      await _tick();
      expect(a.requests.length, 1);
      a.callbacks[0](const UploadProgress(sent: 1, total: 1));
      a.succeed(0);
      await _tick();
      expect(a.requests.length, 2);
      expect(a.requests[1].operationId, isNot(key));
      a.succeed(1);
      expect((await fresh)!.remoteId, 'remote-1');
    },
  );
  test(
    'remove and clear detach jobs, stale callbacks do not recreate items',
    () async {
      final a = _ControlledAdapter();
      final c = AttachmentFlowController(uploadAdapter: a);
      addTearDown(c.dispose);
      final id = await _add(c, 0);
      final f = c.upload(id);
      await _tick();
      c.removeAttachment(id);
      expect(await f, isNull);
      a.succeed(0);
      await _tick();
      expect(c.items, isEmpty);
      final next = await _add(c, 1);
      final g = c.upload(next);
      await _tick();
      c.clearAttachments();
      expect(await g, isNull);
      a.succeed(1);
      await _tick();
      expect(c.items, isEmpty);
    },
  );
  test(
    'idempotent ambiguous failure retries with stable key and attempt',
    () async {
      final a = _ControlledAdapter(supportsIdempotency: true);
      final c = AttachmentFlowController(uploadAdapter: a);
      addTearDown(c.dispose);
      final id = await _add(c, 0);
      final f = c.upload(id);
      await _tick();
      final key = a.requests.single.operationId;
      a.gates[0].completeError(
        const UploadFailure(
          kind: UploadFailureKind.network,
          message: 'Network failed.',
          retryable: true,
          outcomeUnknown: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(a.requests.length, 2);
      expect(a.requests[1].operationId, key);
      expect(a.requests[1].attempt, 2);
      a.callbacks[0](const UploadProgress(sent: 999, total: 999));
      expect(c.items.single.uploadProgress, isNull);
      a.succeed(1);
      expect((await f)!.uploadAttempt, 2);
    },
  );
  test('ambiguous non-idempotent request cannot be replayed', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    final f = c.upload(id);
    await _tick();
    a.gates[0].completeError(
      const UploadFailure(
        kind: UploadFailureKind.network,
        message: 'Network failed.',
        retryable: true,
        outcomeUnknown: true,
      ),
    );
    expect((await f)!.status, AttachmentStatus.failed);
    expect((await c.retryUpload(id))!.status, AttachmentStatus.failed);
    expect(a.requests.length, 1);
  });
  test('invalid adapter result is not uploaded', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    final f = c.upload(id);
    await _tick();
    a.gates.single.complete(const UploadResult(remoteId: ''));
    expect((await f)!.uploadFailure!.kind, UploadFailureKind.invalidResponse);
  });

  test('mutable source rejected before adapter dispatch', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    var bytes = [65, 66, 67];
    final file = AttachmentFile(
      name: 'mutable.txt',
      mimeType: 'text/plain',
      length: () async => bytes.length,
      openRead: (start, end) =>
          Stream.value(bytes.sublist(start ?? 0, end ?? bytes.length)),
    );
    final item = (await c.addAttachment(file))!;
    expect(item.status, AttachmentStatus.ready);
    bytes = [67, 66, 65];
    final result = await c.upload(item.id);
    expect(result!.uploadFailure!.kind, UploadFailureKind.validation);
    expect(a.requests, isEmpty);
  });
  test(
    'adapter receives immutable validated bytes after source mutation',
    () async {
      final a = _ControlledAdapter();
      final c = AttachmentFlowController(uploadAdapter: a);
      addTearDown(c.dispose);
      var bytes = [65, 66, 67];
      final file = AttachmentFile(
        name: 'stable.txt',
        mimeType: 'text/plain',
        length: () async => bytes.length,
        openRead: (start, end) =>
            Stream.value(bytes.sublist(start ?? 0, end ?? bytes.length)),
      );
      final item = (await c.addAttachment(file))!;
      final future = c.upload(item.id);
      await _tick();
      bytes = [67, 66, 65];
      expect(await a.requests.single.openRead().expand((x) => x).toList(), [
        65,
        66,
        67,
      ]);
      expect(await a.requests.single.openRead().expand((x) => x).toList(), [
        65,
        66,
        67,
      ]);
      a.succeed(0);
      expect((await future)!.status, AttachmentStatus.uploaded);
    },
  );
  test('snapshot cap prevents source dispatch', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(
      uploadAdapter: a,
      uploadSnapshotMaxBytes: 1,
    );
    addTearDown(c.dispose);
    final item = (await c.addAttachment(
      AttachmentFile.fromBytes(Uint8List.fromList([65, 66]), name: 'two.txt'),
    ))!;
    expect(
      (await c.upload(item.id))!.uploadFailure!.kind,
      UploadFailureKind.tooLarge,
    );
    expect(a.requests, isEmpty);
  });
  test(
    'Retry-After beyond bounded retry window does not ignore server wait',
    () async {
      final a = _ControlledAdapter(supportsIdempotency: true);
      final c = AttachmentFlowController(uploadAdapter: a);
      addTearDown(c.dispose);
      final id = await _add(c, 0);
      final future = c.upload(id);
      await _tick();
      a.gates.single.completeError(
        const UploadFailure(
          kind: UploadFailureKind.rateLimited,
          message: 'Rate limited.',
          retryable: true,
          outcomeUnknown: true,
          retryAfter: Duration(hours: 1),
        ),
      );
      expect((await future)!.status, AttachmentStatus.failed);
      expect(a.requests.length, 1);
      expect((await c.retryUpload(id))!.status, AttachmentStatus.failed);
      expect(a.requests.length, 1);
    },
  );
  test('cancel backoff releases operation without duplicate attempt', () async {
    final a = _ControlledAdapter(supportsIdempotency: true);
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    final future = c.upload(id);
    await _tick();
    a.gates.single.completeError(
      const UploadFailure(
        kind: UploadFailureKind.rateLimited,
        message: 'Rate limited.',
        retryable: true,
        outcomeUnknown: true,
        retryAfter: Duration(seconds: 1),
      ),
    );
    await _tick();
    expect(c.items.single.status, AttachmentStatus.queued);
    c.cancelUpload(id);
    expect((await future)!.status, AttachmentStatus.cancelled);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(a.requests.length, 1);
  });
  test('synchronous listener removal stops dispatch', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    c.addListener(() {
      if (c.items.isNotEmpty &&
          c.items.single.status == AttachmentStatus.uploading) {
        c.removeAttachment(id);
      }
    });
    expect(await c.upload(id), isNull);
    await _tick();
    expect(a.requests, isEmpty);
    expect(c.items, isEmpty);
  });
  test('dispose detaches active operation and ignores late result', () async {
    final a = _ControlledAdapter();
    final c = AttachmentFlowController(uploadAdapter: a);
    final id = await _add(c, 0);
    final future = c.upload(id);
    await _tick();
    c.dispose();
    expect(await future, isNull);
    a.callbacks.single(const UploadProgress(sent: 1, total: 1));
    a.succeed(0);
    await _tick();
    expect(a.tokens.single.isCancelled, isTrue);
  });

  test('adapter without progress capability never invents progress', () async {
    final a = _ControlledAdapter(supportsProgress: false);
    final c = AttachmentFlowController(uploadAdapter: a);
    addTearDown(c.dispose);
    final id = await _add(c, 0);
    final f = c.upload(id);
    await _tick();
    a.callbacks.single(const UploadProgress(sent: 1, total: 1));
    expect(c.items.single.uploadProgress, isNull);
    a.succeed(0);
    expect((await f)!.uploadProgress, isNull);
  });
}
