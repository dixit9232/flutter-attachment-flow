@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_attachment_flow/src/recovery_file_store_stub.dart'
    as unsupported;

String snapshot(String id) => AttachmentRecoverySnapshot(
  savedAt: DateTime.utc(2026, 12, 26),
  records: [
    AttachmentRecoveryRecord(
      id: id,
      source: AttachmentSource.documents,
      createdAt: DateTime.utc(2026, 12, 26),
      status: AttachmentStatus.ready,
      size: 3,
      mimeType: 'text/plain',
    ),
  ],
).encode();
void main() {
  test('platform fallback declines filesystem access', () {
    expect(unsupported.isSupported, isFalse);
    expect(
      () => unsupported.createStore('/ignored', 'default', 1024, 1),
      throwsUnsupportedError,
    );
  });
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('attachment-recovery-test-');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  File file([String scope = 'default']) => File(
    [
      dir.path,
      'flutter-attachment-flow-$scope.json',
    ].join(Platform.pathSeparator),
  );
  test('fresh store round trip and ordered replacement', () async {
    final s = FileAttachmentPersistenceStore(directoryPath: dir.path);
    expect(await s.load(), isNull);
    await Future.wait([s.save(snapshot('one')), s.save(snapshot('two'))]);
    final fresh = FileAttachmentPersistenceStore(directoryPath: dir.path);
    expect(await fresh.load(), snapshot('two'));
    expect(await dir.list().length, 1);
    await fresh.delete();
    await fresh.delete();
    expect(await s.load(), isNull);
  });
  test('scopes isolate snapshots and deletion', () async {
    final a = FileAttachmentPersistenceStore(
      directoryPath: dir.path,
      scope: 'a',
    );
    final b = FileAttachmentPersistenceStore(
      directoryPath: dir.path,
      scope: 'b',
    );
    await a.save(snapshot('first'));
    await b.save(snapshot('second'));
    await a.delete();
    expect(await a.load(), isNull);
    expect(await b.load(), snapshot('second'));
  });
  test('invalid save leaves old snapshot and future writes work', () async {
    final s = FileAttachmentPersistenceStore(directoryPath: dir.path);
    await s.save(snapshot('one'));
    await expectLater(s.save('{bad'), throwsFormatException);
    expect(await s.load(), snapshot('one'));
    await s.save(snapshot('two'));
    expect(await s.load(), snapshot('two'));
  });
  test('oversized and invalid UTF-8 are not deleted', () async {
    final s = FileAttachmentPersistenceStore(
      directoryPath: dir.path,
      maxBytes: 1024,
    );
    await file().writeAsBytes(List.filled(1025, 120));
    await expectLater(s.load(), throwsFormatException);
    expect(await file().length(), 1025);
    await file().writeAsBytes([0xc3, 0x28]);
    await expectLater(s.load(), throwsFormatException);
    expect(await file().readAsBytes(), [0xc3, 0x28]);
  });
  test('future format remains available for manager detection', () async {
    final s = FileAttachmentPersistenceStore(directoryPath: dir.path);
    const future = '{"schemaVersion":999}';
    await file().writeAsString(future);
    expect(await s.load(), future);
    expect(await file().readAsString(), future);
    await expectLater(
      s.save(snapshot('new')),
      throwsA(isA<UnsupportedRecoverySchema>()),
    );
    expect(await file().readAsString(), future);
  });
  test('scope, directory and bounds validated', () {
    expect(
      () => FileAttachmentPersistenceStore(
        directoryPath: dir.path,
        scope: '../outside',
      ),
      throwsArgumentError,
    );
    expect(
      () => FileAttachmentPersistenceStore(directoryPath: 'relative'),
      throwsArgumentError,
    );
    expect(
      () =>
          FileAttachmentPersistenceStore(directoryPath: dir.path, maxBytes: 0),
      throwsArgumentError,
    );
    expect(
      () => FileAttachmentPersistenceStore(
        directoryPath: dir.path,
        maxBytes: 9 * 1024 * 1024,
      ),
      throwsArgumentError,
    );
  });
  test('target directory is never overwritten or removed', () async {
    final s = FileAttachmentPersistenceStore(directoryPath: dir.path);
    final occupied = Directory(file().path);
    await occupied.create();
    await expectLater(s.load(), throwsA(isA<FileSystemException>()));
    await expectLater(
      s.save(snapshot('one')),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(s.delete(), throwsA(isA<FileSystemException>()));
    expect(await occupied.exists(), isTrue);
  });
}
