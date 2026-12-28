import 'dart:async';
import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

import 'core_test.dart' show TestPicker, codes, collect, textFile;

class StalledSource {
  final listening = Completer<void>();
  final cancelled = Completer<void>();
  late final StreamController<List<int>> stream = StreamController<List<int>>(
    onListen: () => listening.complete(),
    onCancel: () => cancelled.complete(),
  );
  late final AttachmentFile attachment = AttachmentFile(
    name: 'stalled.txt',
    mimeType: 'text/plain',
    length: () async => 3,
    openRead: (_, _) => stream.stream,
  );
}

class RecordingXFile extends XFile {
  RecordingXFile(this.bytes)
    : super.fromData(bytes, name: 'recorded.txt', path: 'recorded.txt');
  final Uint8List bytes;
  final List<(int, int)> ranges = [];
  @override
  String get name => 'recorded.txt';
  @override
  Future<int> length() async => bytes.length;
  @override
  Stream<Uint8List> openRead([int? start, int? end]) {
    if (start == null || end == null || end - start > 256 * 1024) {
      throw StateError('Unbounded XFile read: $start to $end');
    }
    ranges.add((start, end));
    return Stream<Uint8List>.value(Uint8List.sublistView(bytes, start, end));
  }
}

const regressionTimeout = Duration(seconds: 2);

void main() {
  group('Validation regression fixes', () {
    test(
      'remove cancels stalled validation stream and settles future',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final source = StalledSource();
        final pending = controller.addAttachment(source.attachment);
        await source.listening.future.timeout(regressionTimeout);
        controller.removeAttachment(controller.items.single.id);
        await source.cancelled.future.timeout(regressionTimeout);
        expect(await pending.timeout(regressionTimeout), isNull);
        expect(controller.items, isEmpty);
        await source.stream.close();
      },
    );

    test(
      'clear cancels stalled validation stream and settles future',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final source = StalledSource();
        final pending = controller.addAttachment(source.attachment);
        await source.listening.future.timeout(regressionTimeout);
        controller.clearAttachments();
        await source.cancelled.future.timeout(regressionTimeout);
        expect(await pending.timeout(regressionTimeout), isNull);
        expect(controller.items, isEmpty);
        await source.stream.close();
      },
    );

    test(
      'replace cancels stalled source and preserves the new generation',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final source = StalledSource();
        final stale = controller.addAttachment(source.attachment);
        await source.listening.future.timeout(regressionTimeout);
        final id = controller.items.single.id;
        final replacement = await controller.replaceAttachment(
          id,
          textFile('new.txt', 'new'),
        );
        await source.cancelled.future.timeout(regressionTimeout);
        expect(await stale.timeout(regressionTimeout), isNull);
        expect(replacement?.status, AttachmentStatus.ready);
        expect(controller.items.single.id, id);
        expect(controller.items.single.name, 'new.txt');
        await source.stream.close();
      },
    );

    test('dispose cancels stalled source and settles future', () async {
      final controller = AttachmentFlowController();
      final source = StalledSource();
      final pending = controller.addAttachment(source.attachment);
      await source.listening.future.timeout(regressionTimeout);
      controller.dispose();
      await source.cancelled.future.timeout(regressionTimeout);
      expect(await pending.timeout(regressionTimeout), isNull);
      await source.stream.close();
    });

    test('clear during picker batch returns no stale attachments', () async {
      final source = StalledSource();
      final picker = TestPicker(
        () async => [textFile('accepted.txt', 'a'), source.attachment],
      );
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      final pending = controller.pick(AttachmentSource.documents);
      await source.listening.future.timeout(regressionTimeout);
      expect(controller.validCount, 1);
      controller.clearAttachments();
      await source.cancelled.future.timeout(regressionTimeout);
      expect(await pending.timeout(regressionTimeout), isEmpty);
      expect(controller.items, isEmpty);
      await source.stream.close();
    });

    test('recognized PDF signature cannot masquerade as allowed TXT', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(allowedExtensions: ['txt']),
      );
      addTearDown(controller.dispose);
      final file = AttachmentFile.fromBytes(
        Uint8List.fromList(utf8.encode('%PDF-1.4\n')),
        name: 'spoof.txt',
      );
      final item = (await controller.addAttachment(file))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(codes(item), contains(AttachmentIssueCode.mimeMismatch));
    });

    test('XFile streams use bounded explicit slices', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(600 * 1024, (i) => i % 251),
      );
      final xfile = RecordingXFile(bytes);
      final file = AttachmentFile.fromXFile(xfile);
      expect(await collect(file.openRead()), bytes);
      expect(xfile.ranges, hasLength(greaterThanOrEqualTo(3)));
      expect(xfile.ranges.first.$1, 0);
      expect(xfile.ranges.last.$2, bytes.length);
      expect(
        xfile.ranges.every((range) => range.$2 - range.$1 <= 256 * 1024),
        isTrue,
      );
      for (var i = 1; i < xfile.ranges.length; i++) {
        expect(xfile.ranges[i].$1, xfile.ranges[i - 1].$2);
      }
      xfile.ranges.clear();
      expect(
        await collect(file.openRead(100, 400000)),
        bytes.sublist(100, 400000),
      );
      expect(xfile.ranges.first.$1, 100);
      expect(xfile.ranges.last.$2, 400000);
    });

    test(
      'invalid slow candidate does not consume aggregate budget permanently',
      () async {
        final controller = AttachmentFlowController(
          config: AttachmentFlowConfig(
            allowedExtensions: ['txt'],
            maxTotalSize: 10,
          ),
        );
        addTearDown(controller.dispose);
        final listening = Completer<void>();
        final stream = StreamController<List<int>>(
          onListen: () => listening.complete(),
        );
        final badBytes = utf8.encode('%PDF-1.4\n');
        final first = controller.addAttachment(
          AttachmentFile(
            name: 'fake.txt',
            length: () async => badBytes.length,
            openRead: (_, _) => stream.stream,
          ),
        );
        await listening.future.timeout(regressionTimeout);
        final second = controller.addAttachment(
          textFile('good.txt', '123456789'),
        );
        await Future<void>.delayed(Duration.zero);
        stream.add(badBytes);
        await stream.close();
        expect(
          (await first.timeout(regressionTimeout))?.status,
          AttachmentStatus.invalid,
        );
        expect(
          (await second.timeout(regressionTimeout))?.status,
          AttachmentStatus.ready,
        );
        expect(controller.validCount, 1);
      },
    );

    test(
      'removal settles pending length lookup before source completes',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final lengthGate = Completer<int>();
        final file = AttachmentFile(
          name: 'pending.txt',
          length: () => lengthGate.future,
          openRead: (_, _) => throw StateError('must not read'),
        );
        final pending = controller.addAttachment(file);
        controller.removeAttachment(controller.items.single.id);
        expect(await pending.timeout(regressionTimeout), isNull);
        lengthGate.complete(3);
      },
    );
  });
  group('Security and error branches', () {
    test(
      'safe file name strips separators and reserved path characters',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        const deceptive = '../../nested\\CON?:.txt';
        final item = (await controller.addAttachment(
          textFile(deceptive, 'ok'),
        ))!;
        expect(item.name, deceptive);
        expect(item.safeName, isNotEmpty);
        expect(
          item.safeName,
          isNot(contains(RegExp(r'[\\/<>:"|?*\x00-\x1f\x7f]'))),
        );
        expect(item.safeName.startsWith('.'), isFalse);
        final reserved = (await controller.addAttachment(
          textFile('CON.txt', 'different'),
        ))!;
        expect(
          RegExp(
            r'^CON(?:\.|$)',
            caseSensitive: false,
          ).hasMatch(reserved.safeName),
          isFalse,
        );
      },
    );

    test(
      'long filename has bounded safe name and blank filename rejects',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final longName = '${List.filled(300, 'x').join()}.txt';
        final long = (await controller.addAttachment(
          textFile(longName, 'abc'),
        ))!;
        expect(long.name, longName);
        expect(long.safeName.length, lessThanOrEqualTo(160));
        final blank = (await controller.addAttachment(textFile('   ', 'def')))!;
        expect(blank.status, AttachmentStatus.invalid);
        expect(codes(blank), contains(AttachmentIssueCode.invalidFilename));
      },
    );

    test(
      'exact maximum size allowed, combined size beyond max rejected',
      () async {
        final controller = AttachmentFlowController(
          config: AttachmentFlowConfig(maxFileSize: 3, maxTotalSize: 4),
        );
        addTearDown(controller.dispose);
        expect(
          (await controller.addAttachment(textFile('a.txt', '123')))?.status,
          AttachmentStatus.ready,
        );
        expect(
          (await controller.addAttachment(textFile('b.txt', '4')))?.status,
          AttachmentStatus.ready,
        );
        final item = (await controller.addAttachment(textFile('c.txt', '5')))!;
        expect(item.status, AttachmentStatus.invalid);
        expect(codes(item), contains(AttachmentIssueCode.totalSizeExceeded));
        expect(controller.validCount, 2);
      },
    );

    test(
      'MIME wildcard accepts application/pdf but rejects plain text',
      () async {
        final controller = AttachmentFlowController(
          config: AttachmentFlowConfig(allowedMimeTypes: [' Application/* ']),
        );
        addTearDown(controller.dispose);
        final pdf = AttachmentFile.fromBytes(
          Uint8List.fromList(utf8.encode('%PDF-1.4\n')),
          name: 'document.pdf',
        );
        expect(
          (await controller.addAttachment(pdf))?.status,
          AttachmentStatus.ready,
        );
        final text = (await controller.addAttachment(
          textFile('plain.txt', 'plain'),
        ))!;
        expect(text.status, AttachmentStatus.invalid);
        expect(codes(text), contains(AttachmentIssueCode.unsupportedFileType));
      },
    );

    test(
      'remote URL validation rejects HTTP, user-info, and blank identity',
      () {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        for (final url in [
          Uri.parse('http://example.invalid/a'),
          Uri.parse('https://demo:sample@example.invalid/a'),
          Uri.parse('https:///missing-host'),
        ]) {
          expect(
            controller.addExistingAttachment(
              remoteId: 'asset',
              name: 'a.pdf',
              size: 5,
              remoteUrl: url,
            ),
            isNull,
          );
          expect(
            controller.lastIssue?.code,
            AttachmentIssueCode.inaccessibleFile,
          );
        }
        expect(
          controller.addExistingAttachment(
            remoteId: ' ',
            name: 'a.pdf',
            size: 5,
          ),
          isNull,
        );
        expect(controller.items, isEmpty);
      },
    );

    test('duplicate remote identifiers rejected; distinct IDs accepted', () {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      expect(
        controller.addExistingAttachment(
          remoteId: 'one',
          name: 'a.pdf',
          size: 5,
        ),
        isNotNull,
      );
      expect(
        controller.addExistingAttachment(
          remoteId: 'one',
          name: 'b.pdf',
          size: 5,
        ),
        isNull,
      );
      expect(
        controller.lastIssue?.code,
        AttachmentIssueCode.duplicateAttachment,
      );
      expect(
        controller.addExistingAttachment(
          remoteId: 'two',
          name: 'a.pdf',
          size: 5,
        ),
        isNotNull,
      );
      expect(controller.validCount, 2);
    });

    test('picker PlatformException distinguishes denied permission', () async {
      final picker = TestPicker(
        () async => throw PlatformException(
          code: 'photo_access_denied',
          message: 'Test-only detail',
        ),
      );
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      expect(await controller.pick(AttachmentSource.documents), isEmpty);
      expect(controller.items, isEmpty);
      expect(controller.lastIssue?.code, AttachmentIssueCode.permissionDenied);
      expect(
        controller.lastIssue?.message,
        isNot(contains('Test-only detail')),
      );
    });

    test(
      'unexpected picker exception is structured and excludes exception string',
      () async {
        final picker = TestPicker(
          () async => throw StateError('private implementation detail'),
        );
        final controller = AttachmentFlowController(picker: picker);
        addTearDown(controller.dispose);
        expect(await controller.pick(AttachmentSource.documents), isEmpty);
        expect(
          controller.lastIssue?.code,
          AttachmentIssueCode.sourceUnavailable,
        );
        expect(
          controller.lastIssue?.message,
          isNot(contains('private implementation detail')),
        );
      },
    );

    test('concurrent picker calls invoke native source only once', () async {
      final gate = Completer<List<AttachmentFile>?>();
      final picker = TestPicker(() => gate.future);
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      final first = controller.pick(AttachmentSource.documents);
      expect(await controller.pick(AttachmentSource.documents), isEmpty);
      expect(picker.calls, hasLength(1));
      gate.complete(null);
      expect(await first, isEmpty);
    });

    test(
      'single selection accepts at most one even if custom picker returns more',
      () async {
        final picker = TestPicker(
          () async => [textFile('a.txt', 'a'), textFile('b.txt', 'b')],
        );
        final controller = AttachmentFlowController(picker: picker);
        addTearDown(controller.dispose);
        expect(
          await controller.pick(
            AttachmentSource.documents,
            allowMultiple: false,
          ),
          hasLength(1),
        );
        expect(controller.items, hasLength(1));
      },
    );

    test('file shrinking or growing after size read rejects rather than trusting metadata', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      for (final bytes in [
        [1, 2],
        [1, 2, 3, 4],
      ]) {
        final file = AttachmentFile(
          name: 'changed.txt',
          mimeType: 'text/plain',
          length: () async => 3,
          openRead: (_, _) => Stream<List<int>>.value(bytes),
        );
        final item = (await controller.addAttachment(file))!;
        expect(item.status, AttachmentStatus.invalid);
        expect(codes(item), contains(AttachmentIssueCode.inaccessibleFile));
      }
    });

    test('file that grows beyond hard byte limit rejects too-large', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(maxFileSize: 4),
      );
      addTearDown(controller.dispose);
      final file = AttachmentFile(
        name: 'growing.txt',
        length: () async => 3,
        openRead: (_, _) => Stream<List<int>>.value([1, 2, 3, 4, 5]),
      );
      final item = (await controller.addAttachment(file))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(codes(item), contains(AttachmentIssueCode.fileTooLarge));
    });

    test(
      'stream access failure is structured and original file remains',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final file = AttachmentFile(
          name: 'access-lost.txt',
          length: () async => 3,
          openRead: (_, _) =>
              Stream<List<int>>.error(StateError('hidden error')),
        );
        final item = (await controller.addAttachment(file))!;
        expect(item.status, AttachmentStatus.invalid);
        expect(codes(item), contains(AttachmentIssueCode.inaccessibleFile));
        expect(item.issues.single.message, isNot(contains('hidden error')));
      },
    );

    test('bad reorder indices fail without mutation', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final a = (await controller.addAttachment(textFile('a.txt', 'a')))!;
      expect(() => controller.reorderAttachments(-1, 0), throwsRangeError);
      expect(() => controller.reorderAttachments(0, 2), throwsRangeError);
      expect(controller.items.single.id, a.id);
    });
  });
  group('Immutable state and bounded reads', () {
    test(
      'fromBytes snapshots input and readBytes honors explicit limits',
      () async {
        final source = Uint8List.fromList([1, 2, 3]);
        final file = AttachmentFile.fromBytes(source, name: 'sample.bin');
        source[0] = 9;
        expect(await file.readBytes(maxBytes: 3), [1, 2, 3]);
        await expectLater(file.readBytes(maxBytes: 2), throwsStateError);
      },
    );

    test('readBytes rejects source length mismatch', () async {
      final file = AttachmentFile(
        name: 'short.bin',
        length: () async => 3,
        openRead: (_, _) => Stream<List<int>>.value([1, 2]),
      );
      await expectLater(file.readBytes(maxBytes: 5), throwsStateError);
      final grow = AttachmentFile(
        name: 'long.bin',
        length: () async => 2,
        openRead: (_, _) => Stream<List<int>>.value([1, 2, 3, 4]),
      );
      await expectLater(grow.readBytes(maxBytes: 3), throwsStateError);
    });

    test('copyWith changes metadata without mutating original or caller issue list', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final original = (await controller.addAttachment(
        textFile('a.txt', 'abc'),
      ))!;
      final inputIssues = <AttachmentIssue>[
        AttachmentIssue(AttachmentIssueCode.invalidFilename, 'example'),
      ];
      final copy = original.copyWith(
        status: AttachmentStatus.invalid,
        size: 7,
        mimeType: 'application/octet-stream',
        fingerprint: 'replacement-hash',
        issues: inputIssues,
      );
      inputIssues.clear();
      expect(copy.id, original.id);
      expect(copy.name, original.name);
      expect(copy.status, AttachmentStatus.invalid);
      expect(copy.size, 7);
      expect(copy.mimeType, 'application/octet-stream');
      expect(copy.fingerprint, 'replacement-hash');
      expect(copy.issues, hasLength(1));
      expect(original.status, AttachmentStatus.ready);
      expect(original.size, 3);
      expect(original.mimeType, 'text/plain');
      expect(original.issues, isEmpty);
      expect(controller.items.single, original);
    });

    test('configurable minimum size rejects below threshold and permits exact boundary', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(minFileSize: 3, maxFileSize: 5),
      );
      addTearDown(controller.dispose);
      final small = (await controller.addAttachment(textFile('a.txt', '12')))!;
      expect(small.status, AttachmentStatus.invalid);
      expect(codes(small), contains(AttachmentIssueCode.fileTooSmall));
      final boundary = (await controller.addAttachment(
        textFile('b.txt', '123'),
      ))!;
      expect(boundary.status, AttachmentStatus.ready);
    });
  });
}
