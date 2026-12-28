import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';

final class _Store implements AttachmentPersistenceStore {
  String? value;
  bool failNext = false;
  bool failUploading = false;
  bool failLoad = false;
  Completer<void>? hold;
  Completer<void>? uploadingStarted;
  Completer<void>? holdUploading;
  int writes = 0;
  @override
  Future<String?> load() async {
    if (failLoad) {
      throw StateError("load failed");
    }
    return value;
  }

  @override
  Future<void> save(String snapshot) async {
    writes++;
    if (snapshot.contains('uploading') && holdUploading != null) {
      final gate = holdUploading!;
      holdUploading = null;
      uploadingStarted?.complete();
      await gate.future;
    }
    final pending = hold;
    hold = null;
    if (pending != null) await pending.future;
    if (failNext || (failUploading && snapshot.contains("uploading"))) {
      failNext = false;
      throw StateError('failure');
    }
    value = snapshot;
  }

  @override
  Future<void> delete() async {
    value = null;
  }
}

AttachmentRecoveryRecord _record() => AttachmentRecoveryRecord(
  id: 'record-1',
  source: AttachmentSource.documents,
  createdAt: DateTime.now().toUtc(),
  status: AttachmentStatus.ready,
  size: 3,
  mimeType: 'text/plain',
);

final class _UploadAdapter implements AttachmentUploadAdapter {
  _UploadAdapter(this.store);
  final _Store store;
  int calls = 0;
  String? persisted;
  @override
  bool get supportsCancellation => true;
  @override
  bool get supportsIdempotency => false;
  @override
  bool get supportsProgress => false;
  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) async {
    calls++;
    persisted = store.value;
    return UploadResult(remoteId: 'receipt');
  }
}

AttachmentFile _file() => AttachmentFile.fromBytes(
  Uint8List.fromList([1, 2, 3]),
  name: 'test.txt',
  mimeType: 'text/plain',
);
void main() {
  for (final dispose in [false, true]) {
    test(
      'pending durable write cannot dispatch after remove or dispose ($dispose)',
      () async {
        final store = _Store();
        final manager = AttachmentRecoveryManager(
          store: store,
          discardCorruptSnapshots: false,
        );
        final adapter = _UploadAdapter(store);
        final c = AttachmentFlowController(
          uploadAdapter: adapter,
          recoveryManager: manager,
          uploadMaxAttempts: 1,
        );
        if (!dispose) {
          addTearDown(c.dispose);
        }
        await c.recovery!.inspect();
        c.recovery!.activate();
        final item = (await c.addAttachment(_file()))!;
        await c.flushRecovery();
        final gate = Completer<void>();
        store.holdUploading = gate;
        store.uploadingStarted = Completer<void>();
        final future = c.upload(item.id);
        await store.uploadingStarted!.future;
        if (dispose) {
          c.dispose();
        } else {
          c.removeAttachment(item.id);
        }
        gate.complete();
        await future;
        await c.recovery!.flush();
        expect(adapter.calls, 0);
        if (!dispose) {
          expect(store.value, isNull);
        } else {
          final restored = await manager.restore();
          expect(restored.records.single.requiresReconciliation, isTrue);
        }
      },
    );
  }
  test('retry after durable storage recovery dispatches only once', () async {
    final store = _Store();
    final manager = AttachmentRecoveryManager(
      store: store,
      discardCorruptSnapshots: false,
    );
    final adapter = _UploadAdapter(store);
    final c = AttachmentFlowController(
      uploadAdapter: adapter,
      recoveryManager: manager,
      uploadMaxAttempts: 1,
    );
    addTearDown(c.dispose);
    await c.recovery!.inspect();
    c.recovery!.activate();
    final item = (await c.addAttachment(_file()))!;
    await c.flushRecovery();
    store.failUploading = true;
    await c.upload(item.id);
    expect(adapter.calls, 0);
    store.failUploading = false;
    await c.retryUpload(item.id);
    expect(adapter.calls, 1);
    expect(c.items.single.status, AttachmentStatus.uploaded);
    expect(await c.flushRecovery(), isTrue);
  });
  test('failed pre-dispatch durable write never contacts adapter', () async {
    final store = _Store();
    final manager = AttachmentRecoveryManager(
      store: store,
      discardCorruptSnapshots: false,
    );
    final adapter = _UploadAdapter(store);
    final c = AttachmentFlowController(
      uploadAdapter: adapter,
      recoveryManager: manager,
      uploadMaxAttempts: 1,
    );
    addTearDown(c.dispose);
    await c.recovery!.inspect();
    c.recovery!.activate();
    final item = (await c.addAttachment(_file()))!;
    expect(await c.flushRecovery(), isTrue);
    store.failUploading = true;
    await c.upload(item.id);
    expect(adapter.calls, 0);
    expect(c.items.single.status, AttachmentStatus.failed);
    expect(c.items.single.uploadFailure?.outcomeUnknown, isFalse);
  });
  test(
    'store failure blocks startup and later inspection can recover',
    () async {
      final store = _Store()..failLoad = true;
      final manager = AttachmentRecoveryManager(
        store: store,
        discardCorruptSnapshots: false,
      );
      final c = AttachmentCheckpointCoordinator(
        manager: manager,
        records: () => [],
      );
      expect(
        (await c.inspect()).outcome,
        AttachmentRecoveryOutcome.storeFailure,
      );
      expect(c.storageFailed, isTrue);
      expect(c.activate, throwsStateError);
      store.failLoad = false;
      expect((await c.inspect()).outcome, AttachmentRecoveryOutcome.noSnapshot);
      expect(c.storageFailed, isFalse);
      expect(() => c.discardRecord(99), throwsRangeError);
      c.activate();
      await expectLater(c.inspect(), throwsStateError);
    },
  );
  test('metadata supplier failure is observable and recoverable', () async {
    final store = _Store();
    var fail = true;
    final c = AttachmentCheckpointCoordinator(
      manager: AttachmentRecoveryManager(
        store: store,
        discardCorruptSnapshots: false,
      ),
      records: () {
        if (fail) {
          throw StateError('supplier failed');
        }
        return [_record()];
      },
    );
    await c.inspect();
    c.activate();
    expect(await c.checkpoint(), isFalse);
    expect(await c.flush(), isFalse);
    fail = false;
    expect(await c.checkpoint(), isTrue);
    expect(await c.flush(), isTrue);
  });
  test(
    'controller opt-in requires explicit activation and saves before dispatch',
    () async {
      final store = _Store();
      final manager = AttachmentRecoveryManager(
        store: store,
        discardCorruptSnapshots: false,
      );
      final adapter = _UploadAdapter(store);
      final controller = AttachmentFlowController(
        uploadAdapter: adapter,
        recoveryManager: manager,
        uploadMaxAttempts: 1,
      );
      addTearDown(controller.dispose);
      final item = (await controller.addAttachment(_file()))!;
      expect(store.value, isNull);
      expect(adapter.calls, 0);
      await controller.recovery!.inspect();
      controller.recovery!.activate();
      await controller.upload(item.id);
      expect(adapter.calls, 1);
      expect(adapter.persisted, contains('uploading'));
      expect(adapter.persisted, contains('uploadOperationId'));
      expect(await controller.flushRecovery(), isTrue);
      expect(store.value, contains('uploaded'));
      controller.clearAttachments();
      expect(await controller.flushRecovery(), isTrue);
      expect(store.value, isNull);
    },
  );
  test('controller refuses network while recovery unreviewed', () async {
    final store = _Store();
    final manager = AttachmentRecoveryManager(
      store: store,
      discardCorruptSnapshots: false,
    );
    await manager.save([_record()]);
    final original = store.value;
    final adapter = _UploadAdapter(store);
    final controller = AttachmentFlowController(
      uploadAdapter: adapter,
      recoveryManager: manager,
      uploadMaxAttempts: 1,
    );
    addTearDown(controller.dispose);
    final item = (await controller.addAttachment(_file()))!;
    await controller.upload(item.id);
    expect(adapter.calls, 0);
    expect(store.value, original);
    expect(controller.items.single.status, AttachmentStatus.failed);
  });
  late _Store store;
  late AttachmentRecoveryManager manager;
  late List<AttachmentRecoveryRecord> records;
  late AttachmentCheckpointCoordinator checkpoint;
  setUp(() {
    store = _Store();
    manager = AttachmentRecoveryManager(
      store: store,
      discardCorruptSnapshots: false,
    );
    records = [];
    checkpoint = AttachmentCheckpointCoordinator(
      manager: manager,
      records: () => records,
    );
  });
  test('startup never overwrites unresolved recovery', () async {
    final record = _record();
    await manager.save([record]);
    final original = store.value;
    expect(await checkpoint.checkpoint(), isFalse);
    expect(store.value, original);
    expect(
      (await checkpoint.inspect()).outcome,
      AttachmentRecoveryOutcome.restored,
    );
    expect(checkpoint.unresolvedIndices, {0});
    expect(checkpoint.activate, throwsStateError);
    expect(await checkpoint.resolveRecord(0, (_) async => false), isFalse);
    expect(checkpoint.activate, throwsStateError);
    expect(await checkpoint.resolveRecord(0, (_) async => true), isTrue);
    records = [record];
    checkpoint.activate();
    expect(store.value, original);
    expect(await checkpoint.checkpoint(), isTrue);
    expect(await checkpoint.flush(), isTrue);
  });
  test('individual discard does not write until active checkpoint', () async {
    await manager.save([_record()]);
    await checkpoint.inspect();
    checkpoint.discardRecord(0);
    checkpoint.activate();
    expect(store.value, isNotNull);
    expect(await checkpoint.checkpoint(), isTrue);
    expect(store.value, isNull);
  });
  test('corrupt store remains unchanged until explicit reset', () async {
    store.value = '{bad';
    expect(
      (await checkpoint.inspect()).outcome,
      AttachmentRecoveryOutcome.corrupt,
    );
    expect(checkpoint.state, AttachmentCheckpointState.blocked);
    expect(checkpoint.activate, throwsStateError);
    expect(await checkpoint.checkpoint(), isFalse);
    expect(store.value, '{bad');
    await checkpoint.discardAndActivate();
    expect(checkpoint.state, AttachmentCheckpointState.active);
    expect(store.value, isNull);
  });
  test('future schema remains unchanged', () async {
    await manager.save([_record()]);
    final data = jsonDecode(store.value!) as Map<String, dynamic>;
    data['schemaVersion'] = 999;
    store.value = jsonEncode(data);
    final original = store.value;
    expect(
      (await checkpoint.inspect()).outcome,
      AttachmentRecoveryOutcome.unsupportedSchema,
    );
    expect(checkpoint.state, AttachmentCheckpointState.blocked);
    expect(await checkpoint.checkpoint(), isFalse);
    expect(store.value, original);
  });
  test('FIFO freezes metadata and clears after write', () async {
    await checkpoint.inspect();
    checkpoint.activate();
    final gate = Completer<void>();
    store.hold = gate;
    records = [_record()];
    final first = checkpoint.checkpoint();
    records = [];
    final second = checkpoint.checkpoint();
    gate.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(await checkpoint.flush(), isTrue);
    expect(store.writes, 1);
    expect(store.value, isNull);
  });
  test('failure does not poison next checkpoint', () async {
    await checkpoint.inspect();
    checkpoint.activate();
    records = [_record()];
    store.failNext = true;
    expect(await checkpoint.checkpoint(), isFalse);
    expect(checkpoint.storageFailed, isTrue);
    expect(await checkpoint.flush(), isFalse);
    expect(await checkpoint.checkpoint(), isTrue);
    expect(checkpoint.storageFailed, isFalse);
  });
  test('close invalidates pending review', () async {
    await manager.save([_record()]);
    await checkpoint.inspect();
    final gate = Completer<bool>();
    final pending = checkpoint.resolveRecord(0, (_) => gate.future);
    checkpoint.close();
    gate.complete(true);
    expect(await pending, isFalse);
    expect(await checkpoint.checkpoint(), isFalse);
    expect(checkpoint.state, AttachmentCheckpointState.closed);
  });
  test('rejects destructive default manager', () {
    expect(
      () => AttachmentCheckpointCoordinator(
        manager: AttachmentRecoveryManager(store: store),
        records: () => records,
      ),
      throwsArgumentError,
    );
  });
}
