import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 12, 26);
AttachmentRecoveryRecord _record(
  String id, {
  AttachmentStatus status = AttachmentStatus.ready,
  DateTime? createdAt,
  int size = 3,
  int attempt = 0,
  AttachmentSource source = AttachmentSource.documents,
  String? operation,
}) => AttachmentRecoveryRecord(
  id: id,
  source: source,
  createdAt: createdAt ?? _now,
  status: status,
  size: size,
  mimeType: 'text/plain',
  uploadOperationId: operation,
  uploadAttempt: attempt,
);
AttachmentFile _file([int size = 3]) => AttachmentFile.fromBytes(
  Uint8List(size),
  name: 'test.txt',
  mimeType: 'text/plain',
);
AttachmentItem _item() => AttachmentItem(
  id: 'test-1',
  name: '/private/invoice.txt',
  safeName: 'invoice.txt',
  extension: 'txt',
  source: AttachmentSource.documents,
  createdAt: _now,
  status: AttachmentStatus.uploading,
  size: 3,
  mimeType: 'text/plain',
  file: _file(),
  fingerprint: 'sensitive-fingerprint',
  remoteId: 'sensitive-id',
  remoteUrl: Uri.parse('https://example.invalid/file?access_token=secret'),
);

class _Store implements AttachmentPersistenceStore {
  String? value;
  bool failLoad = false, failSave = false, failDelete = false;
  Completer<void>? saveGate;
  final calls = <String>[];
  @override
  Future<String?> load() async {
    calls.add('load');
    if (failLoad) {
      throw StateError('storage secret');
    }
    return value;
  }

  @override
  Future<void> save(String snapshot) async {
    calls.add('save');
    if (failSave) {
      throw StateError('storage secret');
    }
    if (saveGate != null) {
      await saveGate!.future;
    }
    value = snapshot;
  }

  @override
  Future<void> delete() async {
    calls.add('delete');
    if (failDelete) {
      throw StateError('storage secret');
    }
    value = null;
  }
}

void main() {
  test(
    'default memory store is ephemeral, independent and clears on demand',
    () async {
      final first = AttachmentRecoveryManager(clock: () => _now);
      final second = AttachmentRecoveryManager(clock: () => _now);
      await first.save([_record('a')]);
      expect(
        (await first.restore()).outcome,
        AttachmentRecoveryOutcome.restored,
      );
      expect(
        (await second.restore()).outcome,
        AttachmentRecoveryOutcome.noSnapshot,
      );
      await first.clear();
      expect(
        (await first.restore()).outcome,
        AttachmentRecoveryOutcome.noSnapshot,
      );
    },
  );
  test('captures only explicit metadata and opaque operation ID, omits private material', () {
    final record = AttachmentRecoveryRecord.fromItem(
      _item(),
      uploadOperationId: 'op-safe',
      uploadAttempt: 2,
    );
    final snapshot = AttachmentRecoverySnapshot(
      savedAt: _now,
      records: [record],
    );
    final json = snapshot.encode();
    for (final omitted in [
      '/private/',
      'invoice.txt',
      'sensitive-fingerprint',
      'sensitive-id',
      'https:',
      'access_token',
      'secret',
      'bytes',
      'file',
    ]) {
      expect(json, isNot(contains(omitted)));
    }
    final restored = AttachmentRecoverySnapshot.decode(json);
    expect(restored.records.single.id, 'test-1');
    expect(restored.records.single.uploadOperationId, 'op-safe');
    expect(restored.records.single.uploadAttempt, 2);
    expect(restored.records.single.displayName, isNull);
    expect(
      AttachmentRecoveryRecord.fromItem(
        _item(),
        includeDisplayName: true,
      ).displayName,
      'invoice.txt',
    );
  });
  test('schema rejects malformed types, invalid IDs, path names, sizes and duplicate IDs', () {
    expect(() => _record('x/y'), throwsFormatException);
    expect(
      () => _record('a', operation: 'https://auth.invalid'),
      throwsFormatException,
    );
    expect(() => _record('a', size: -1), throwsFormatException);
    expect(() => _record('a', attempt: -1), throwsFormatException);
    expect(
      () => AttachmentRecoveryRecord(
        id: 'a',
        source: AttachmentSource.documents,
        createdAt: _now,
        status: AttachmentStatus.ready,
        size: 1,
        displayName: '/private/x',
      ),
      throwsFormatException,
    );
    expect(
      () => AttachmentRecoveryRecord(
        id: 'a',
        source: AttachmentSource.documents,
        createdAt: _now,
        status: AttachmentStatus.ready,
        size: 1,
        mimeType: 'https://secret',
      ),
      throwsFormatException,
    );
    expect(
      () => AttachmentRecoverySnapshot(
        savedAt: _now,
        records: [_record('a'), _record('a')],
      ),
      throwsFormatException,
    );
    expect(
      () => AttachmentRecoverySnapshot.decode('not JSON'),
      throwsFormatException,
    );
    expect(
      () => AttachmentRecoverySnapshot.decode('[]'),
      throwsFormatException,
    );
    final old = jsonDecode(
      AttachmentRecoverySnapshot(
        savedAt: _now,
        records: [_record('a')],
      ).encode(),
    ) as Map<String, dynamic>;
    old['records'][0]['size'] = 'three';
    expect(
      () => AttachmentRecoverySnapshot.decode(jsonEncode(old)),
      throwsFormatException,
    );
  });
  test(
    'schema ignores unknown secret fields instead of roundtripping them',
    () {
      final old = jsonDecode(
        AttachmentRecoverySnapshot(
          savedAt: _now,
          records: [_record('a')],
        ).encode(),
      ) as Map<String, dynamic>;
      old['headers'] = {'Authorization': 'Bearer xyz'};
      old['records'][0]['remoteUrl'] = 'https://secret.invalid';
      final encoded = AttachmentRecoverySnapshot.decode(jsonEncode(old))
          .encode();
      expect(encoded, isNot(contains('Bearer')));
      expect(encoded, isNot(contains('secret.invalid')));
    },
  );
  test('records are immutable, ordered, and snapshot data is copied', () {
    final original = [_record('b'), _record('a')];
    final snapshot = AttachmentRecoverySnapshot(
      savedAt: _now,
      records: original,
    );
    original.clear();
    expect(snapshot.records.map((r) => r.id), ['b', 'a']);
    expect(() => snapshot.records.clear(), throwsUnsupportedError);
    final decoded = AttachmentRecoverySnapshot.decode(snapshot.encode());
    expect(decoded.records.map((r) => r.id), ['b', 'a']);
  });
  test(
    'default restore preserves metadata but does not imply file availability',
    () async {
      final manager = AttachmentRecoveryManager(clock: () => _now);
      await manager.save([
        _record('a'),
        _record(
          'b',
          status: AttachmentStatus.uploaded,
          source: AttachmentSource.remote,
        ),
      ]);
      final result = await manager.restore();
      expect(result.outcome, AttachmentRecoveryOutcome.restored);
      expect(result.records[0].status, AttachmentStatus.interrupted);
      expect(
        result.records[0].availability,
        AttachmentFileAvailability.notRequested,
      );
      expect(result.records[0].hasReadableFile, false);
      expect(result.records[1].status, AttachmentStatus.uploaded);
      expect(result.records[1].requiresReconciliation, false);
      expect(() => result.records.clear(), throwsUnsupportedError);
    },
  );
  test('active states map to interrupted and attempted uploads require reconciliation', () async {
    final manager = AttachmentRecoveryManager(clock: () => _now);
    await manager.save([
      for (final state in AttachmentStatus.values)
        _record(
          state.name,
          status: state,
          attempt: state == AttachmentStatus.uploading ? 1 : 0,
          operation: state == AttachmentStatus.uploading
              ? 'operation-safe'
              : null,
        ),
    ]);
    final calls = <String>[];
    final result = await manager.restore(
      resolver: (record) async {
        calls.add(record.id);
        return _file();
      },
    );
    final map = {for (final r in result.records) r.record.status: r};
    for (final status in [
      AttachmentStatus.selected,
      AttachmentStatus.validating,
      AttachmentStatus.compressing,
      AttachmentStatus.queued,
      AttachmentStatus.uploading,
    ]) {
      expect(map[status]!.status, AttachmentStatus.interrupted);
    }
    expect(map[AttachmentStatus.uploading]!.requiresReconciliation, true);
    expect(
      map[AttachmentStatus.uploading]!.record.uploadOperationId,
      'operation-safe',
    );
    expect(map[AttachmentStatus.failed]!.requiresReconciliation, true);
    expect(map[AttachmentStatus.cancelled]!.requiresReconciliation, true);
    expect(map[AttachmentStatus.ready]!.status, AttachmentStatus.ready);
    expect(map[AttachmentStatus.ready]!.hasReadableFile, true);
    expect(map[AttachmentStatus.invalid]!.status, AttachmentStatus.invalid);
    expect(calls, isNot(contains('invalid')));
    expect(calls, isNot(contains('uploaded')));
  });
  test(
    'file resolver reports missing, changed, MIME mismatch and inaccessible',
    () async {
      final manager = AttachmentRecoveryManager(clock: () => _now);
      await manager.save([
        for (final id in [
          'missing',
          'size',
          'mime',
          'throw',
          'stream',
          'empty',
        ])
          _record(id),
      ]);
      final result = await manager.restore(
        resolver: (record) async => switch (record.id) {
          'missing' => null,
          'size' => _file(2),
          'mime' => AttachmentFile.fromBytes(
            Uint8List(3),
            name: 'file.png',
            mimeType: 'image/png',
          ),
          'throw' => throw StateError('private error'),
          'stream' => AttachmentFile(
            name: 'broken.txt',
            length: () async => 3,
            openRead: (_, _) => Stream.error(StateError('unreadable')),
          ),
          _ => AttachmentFile(
            name: 'empty.txt',
            length: () async => 3,
            openRead: (_, _) => const Stream.empty(),
          ),
        },
      );
      expect(result.records.map((r) => r.availability), [
        AttachmentFileAvailability.missing,
        AttachmentFileAvailability.changed,
        AttachmentFileAvailability.changed,
        AttachmentFileAvailability.inaccessible,
        AttachmentFileAvailability.inaccessible,
        AttachmentFileAvailability.inaccessible,
      ]);
      expect(
        result.records.every(
          (r) => r.status == AttachmentStatus.interrupted && r.file == null,
        ),
        true,
      );
    },
  );
  test('resolver and file probe timeout report inaccessible with no automatic retry', () async {
    final manager = AttachmentRecoveryManager(
      clock: () => _now,
      fileProbeTimeout: const Duration(milliseconds: 20),
    );
    await manager.save([
      _record('resolver'),
      _record('length'),
      _record('read'),
    ]);
    final pending = Completer<AttachmentFile?>();
    final length = Completer<int>();
    final stream = StreamController<List<int>>();
    final result = await manager.restore(
      resolver: (r) async => switch (r.id) {
        'resolver' => pending.future,
        'length' => AttachmentFile(
          name: 'x',
          length: () => length.future,
          openRead: (_, _) => const Stream.empty(),
        ),
        _ => AttachmentFile(
          name: 'x',
          length: () async => 3,
          openRead: (_, _) => stream.stream,
        ),
      },
    );
    expect(
      result.records.every(
        (r) => r.availability == AttachmentFileAvailability.inaccessible,
      ),
      true,
    );
    pending.complete(null);
    length.complete(3);
    await stream.close();
  });
  test(
    'file probe reads one byte only, and does not start an upload',
    () async {
      final manager = AttachmentRecoveryManager(clock: () => _now);
      await manager.save([_record('a')]);
      final reads = <List<int?>>[];
      final resolved = AttachmentFile(
        name: 'file.txt',
        mimeType: 'text/plain',
        length: () async => 3,
        openRead: (a, b) async* {
          reads.add([a, b]);
          yield [1];
        },
      );
      final result = await manager.restore(resolver: (_) async => resolved);
      expect(result.records.single.hasReadableFile, true);
      expect(result.records.single.file, same(resolved));
      expect(reads, [
        [0, 1],
      ]);
    },
  );
  test(
    'corrupt snapshots are discarded by default without resolver call',
    () async {
      final store = _Store()..value = 'broken';
      final manager = AttachmentRecoveryManager(
        store: store,
        clock: () => _now,
      );
      final result = await manager.restore(
        resolver: (_) async => fail('must not resolve malformed state'),
      );
      expect(result.outcome, AttachmentRecoveryOutcome.corrupt);
      expect(store.value, isNull);
      store.value = 'broken';
      final preserving = AttachmentRecoveryManager(
        store: store,
        clock: () => _now,
        discardCorruptSnapshots: false,
      );
      expect(
        (await preserving.restore()).outcome,
        AttachmentRecoveryOutcome.corrupt,
      );
      expect(store.value, 'broken');
    },
  );
  test(
    'unsupported schema preserved; no downgrade or resolver invocation',
    () async {
      final store = _Store()..value = '{"schemaVersion":999}';
      final manager = AttachmentRecoveryManager(
        store: store,
        clock: () => _now,
      );
      final result = await manager.restore(
        resolver: (_) async => fail('must not resolve future schema'),
      );
      expect(result.outcome, AttachmentRecoveryOutcome.unsupportedSchema);
      expect(store.value, isNotNull);
    },
  );
  test('retention expires old entries, keeps order, invokes only host cleanup and persists pruning', () async {
    final store = _Store();
    var time = _now;
    final cleaned = <String>[];
    final manager = AttachmentRecoveryManager(
      store: store,
      clock: () => time,
      retention: const Duration(days: 2),
      cleanup: (r) async {
        cleaned.add(r.id);
      },
    );
    await manager.save([
      _record('old', createdAt: _now.subtract(const Duration(days: 1))),
      _record('new'),
    ]);
    time = time.add(const Duration(days: 1));
    final result = await manager.restore();
    expect(result.expiredRecordCount, 1);
    expect(result.records.single.record.id, 'new');
    expect(cleaned, ['old']);
    expect(
      AttachmentRecoverySnapshot.decode(store.value!).records.single.id,
      'new',
    );
    time = time.add(const Duration(days: 1));
    expect(
      (await manager.restore()).outcome,
      AttachmentRecoveryOutcome.expired,
    );
    expect(store.value, isNull);
    expect(cleaned, ['old', 'new']);
  });
  test('store and cleanup failures are structured and not leaked', () async {
    final store = _Store()..failLoad = true;
    final manager = AttachmentRecoveryManager(
      store: store,
      clock: () => _now,
      retention: const Duration(days: 1),
      cleanup: (_) async => throw StateError('private'),
    );
    expect(
      (await manager.restore()).outcome,
      AttachmentRecoveryOutcome.storeFailure,
    );
    store.failLoad = false;
    store.failDelete = true;
    store.value = 'bad';
    expect((await manager.restore()).storeCleanupFailed, true);
    store.value = AttachmentRecoverySnapshot(
      savedAt: _now.subtract(const Duration(days: 2)),
      records: [
        _record('expired', createdAt: _now.subtract(const Duration(days: 2))),
      ],
    ).encode();
    final result = await manager.restore();
    expect(result.outcome, AttachmentRecoveryOutcome.expired);
    expect(result.cleanupFailures, 1);
    expect(result.storeCleanupFailed, true);
  });
  test(
    'size and count limits fail before persistence, future timestamps rejected',
    () async {
      final store = _Store();
      final manager = AttachmentRecoveryManager(
        store: store,
        clock: () => _now,
        maxRecords: 1,
        maxSnapshotCharacters: 25,
      );
      expect(
        () => manager.save([_record('a'), _record('b')]),
        throwsFormatException,
      );
      await expectLater(manager.save([_record('a')]), throwsFormatException);
      await expectLater(
        manager.save([
          _record('future', createdAt: _now.add(const Duration(seconds: 1))),
        ]),
        throwsFormatException,
      );
      expect(store.calls, isEmpty);
    },
  );
  test(
    'serialized operations cannot resurrect cleared state after slow save',
    () async {
      final store = _Store()..saveGate = Completer<void>();
      final manager = AttachmentRecoveryManager(
        store: store,
        clock: () => _now,
      );
      final save = manager.save([_record('a')]);
      final clear = manager.clear();
      await Future<void>.delayed(Duration.zero);
      expect(store.calls, ['save']);
      store.saveGate!.complete();
      await save;
      await clear;
      expect(store.calls, ['save', 'delete']);
      expect(store.value, isNull);
      store.saveGate = null;
      store.failSave = true;
      await expectLater(manager.save([_record('a')]), throwsStateError);
      store.failSave = false;
      await manager.save([_record('b')]);
      expect((await manager.restore()).records.single.record.id, 'b');
    },
  );
}
