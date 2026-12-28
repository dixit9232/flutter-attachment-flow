import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

AttachmentFile textFile(String name, String contents) =>
    AttachmentFile.fromBytes(
      Uint8List.fromList(utf8.encode(contents)),
      name: name,
      mimeType: 'text/plain',
    );

Future<List<int>> collect(Stream<List<int>> stream) async {
  final result = <int>[];
  await for (final chunk in stream) {
    result.addAll(chunk);
  }
  return result;
}

class DelayedFile {
  final lengthGate = Completer<int>();
  final List<int> bytes = <int>[97, 98, 99];
  late final AttachmentFile attachment = AttachmentFile(
    name: 'delayed.txt',
    mimeType: 'text/plain',
    length: () => lengthGate.future,
    openRead: (start, end) =>
        Stream<List<int>>.value(bytes.sublist(start ?? 0, end ?? bytes.length)),
  );
  void release() => lengthGate.complete(bytes.length);
}

class TestPicker implements AttachmentPicker {
  TestPicker(this.result);
  final Future<List<AttachmentFile>?> Function() result;
  final List<(AttachmentSource, bool)> calls = [];
  @override
  Set<AttachmentSource> get supportedSources => {AttachmentSource.documents};
  @override
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) {
    calls.add((source, allowMultiple));
    return result();
  }
}

Set<AttachmentIssueCode> codes(AttachmentItem item) =>
    item.issues.map((issue) => issue.code).toSet();

void main() {
  group('AttachmentFile', () {
    test(
      'preserves Unicode name and reopens repeatable ranged streams',
      () async {
        final file = textFile('résumé_测试.TXT', 'abcdef');
        expect(file.name, 'résumé_测试.TXT');
        expect(file.declaredMimeType, 'text/plain');
        expect(await file.length(), 6);
        expect(await collect(file.openRead(1, 3)), [98, 99]);
        expect(await collect(file.openRead()), utf8.encode('abcdef'));
        expect(await collect(file.openRead()), utf8.encode('abcdef'));
      },
    );
  });

  group('AttachmentFlowController validation', () {
    test(
      'valid attachment, normalized extension and immutable snapshots',
      () async {
        final controller = AttachmentFlowController(
          config: AttachmentFlowConfig(allowedExtensions: ['txt']),
        );
        addTearDown(controller.dispose);
        final first = (await controller.addAttachment(
          textFile('résumé_测试.TXT', 'one'),
        ))!;
        expect(first.status, AttachmentStatus.ready);
        expect(first.name, 'résumé_测试.TXT');
        expect(first.extension, 'txt');
        expect(first.source, AttachmentSource.programmatic);
        expect(first.createdAt.isUtc, isTrue);
        expect(first.issues, isEmpty);
        expect(controller.validCount, 1);
        expect(controller.totalSize, 3);
        final snapshot = controller.items;
        expect(() => snapshot.clear(), throwsUnsupportedError);
        expect(
          () => first.issues.add(
            AttachmentIssue(AttachmentIssueCode.invalidFilename, 'bad'),
          ),
          throwsUnsupportedError,
        );
        final second = (await controller.addAttachment(
          textFile('other.txt', 'two'),
        ))!;
        expect(second.id, isNot(first.id));
        expect(snapshot.map((item) => item.id), [first.id]);
        expect(controller.items.map((item) => item.id), [first.id, second.id]);
      },
    );

    test('rejects empty files with structured validation issue', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final item = (await controller.addAttachment(textFile('empty.txt', '')))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(codes(item), contains(AttachmentIssueCode.fileTooSmall));
      expect(controller.validCount, 0);
    });

    test('rejects oversize file without opening stream', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(maxFileSize: 8),
      );
      addTearDown(controller.dispose);
      var opened = false;
      final file = AttachmentFile(
        name: 'huge.txt',
        mimeType: 'text/plain',
        length: () async => 1024 * 1024 * 1024,
        openRead: (_, _) {
          opened = true;
          return Stream<List<int>>.error(
            StateError('oversized bytes accessed'),
          );
        },
      );
      final item = (await controller.addAttachment(file))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(codes(item), contains(AttachmentIssueCode.fileTooLarge));
      expect(opened, isFalse);
    });

    test('rejects extension outside allowlist', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(allowedExtensions: ['pdf']),
      );
      addTearDown(controller.dispose);
      final item = (await controller.addAttachment(
        textFile('unwanted.txt', 'abc'),
      ))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(codes(item), contains(AttachmentIssueCode.unsupportedFileType));
    });

    test('rejects MIME spoofing regardless of filename extension', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(
          allowedExtensions: ['jpg'],
          allowedMimeTypes: ['image/jpeg'],
        ),
      );
      addTearDown(controller.dispose);
      final file = AttachmentFile.fromBytes(
        Uint8List.fromList(utf8.encode('%PDF-1.4\nFake attachment\n')),
        name: 'pretend.jpg',
        mimeType: 'image/jpeg',
      );
      final item = (await controller.addAttachment(file))!;
      expect(item.status, AttachmentStatus.invalid);
      expect(
        codes(item),
        anyOf(
          contains(AttachmentIssueCode.mimeMismatch),
          contains(AttachmentIssueCode.unsupportedFileType),
          contains(AttachmentIssueCode.invalidImage),
        ),
      );
    });

    test('detects same content with distinct names', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final first = (await controller.addAttachment(
        textFile('a.txt', 'identical'),
      ))!;
      final duplicate = (await controller.addAttachment(
        textFile('b.txt', 'identical'),
      ))!;
      expect(first.status, AttachmentStatus.ready);
      expect(duplicate.status, AttachmentStatus.invalid);
      expect(
        codes(duplicate),
        contains(AttachmentIssueCode.duplicateAttachment),
      );
      expect(controller.validCount, 1);
    });

    test('same filename does not imply same content', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      expect(
        (await controller.addAttachment(textFile('a.txt', 'first')))?.status,
        AttachmentStatus.ready,
      );
      expect(
        (await controller.addAttachment(textFile('a.txt', 'second')))?.status,
        AttachmentStatus.ready,
      );
      expect(controller.validCount, 2);
    });

    test('explicit allowDuplicates permits matching content', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(allowDuplicates: true),
      );
      addTearDown(controller.dispose);
      expect(
        (await controller.addAttachment(textFile('a.txt', 'same')))?.status,
        AttachmentStatus.ready,
      );
      expect(
        (await controller.addAttachment(textFile('b.txt', 'same')))?.status,
        AttachmentStatus.ready,
      );
      expect(controller.validCount, 2);
    });

    test('aggregate limit applies only to eligible attachments', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(maxTotalSize: 5),
      );
      addTearDown(controller.dispose);
      final first = (await controller.addAttachment(
        textFile('a.txt', '1234'),
      ))!;
      final rejected = (await controller.addAttachment(
        textFile('b.txt', '12'),
      ))!;
      expect(first.status, AttachmentStatus.ready);
      expect(rejected.status, AttachmentStatus.invalid);
      expect(codes(rejected), contains(AttachmentIssueCode.totalSizeExceeded));
      final fits = (await controller.addAttachment(textFile('c.txt', 'x')))!;
      expect(fits.status, AttachmentStatus.ready);
      expect(controller.validCount, 2);
    });

    test('retained invalid attachments count toward count limit', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(maxAttachments: 1),
      );
      addTearDown(controller.dispose);
      expect(
        (await controller.addAttachment(textFile('empty.txt', '')))?.status,
        AttachmentStatus.invalid,
      );
      expect(await controller.addAttachment(textFile('new.txt', 'ok')), isNull);
      expect(
        controller.lastIssue?.code,
        AttachmentIssueCode.attachmentLimitReached,
      );
      expect(controller.items, hasLength(1));
      controller.clearAttachments();
      expect(
        await controller.addAttachment(textFile('new.txt', 'ok')),
        isNotNull,
      );
    });

    test(
      'reports inaccessible file rather than throwing asynchronous errors',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final file = AttachmentFile(
          name: 'missing.txt',
          length: () async => throw StateError('unreadable'),
          openRead: (_, _) => Stream<List<int>>.error(StateError('unreadable')),
        );
        final item = (await controller.addAttachment(file))!;
        expect(item.status, AttachmentStatus.invalid);
        expect(codes(item), contains(AttachmentIssueCode.inaccessibleFile));
        expect(controller.validCount, 0);
      },
    );
  });

  group('Attachment management', () {
    test(
      'reorders using Flutter list semantics and removes individual items',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final a = (await controller.addAttachment(textFile('a.txt', 'a')))!;
        final b = (await controller.addAttachment(textFile('b.txt', 'b')))!;
        final c = (await controller.addAttachment(textFile('c.txt', 'c')))!;
        final before = controller.items;
        controller.reorderAttachments(0, 3);
        expect(controller.items.map((item) => item.id), [b.id, c.id, a.id]);
        expect(before.map((item) => item.id), [a.id, b.id, c.id]);
        controller.removeAttachment(b.id);
        expect(controller.items.map((item) => item.id), [c.id, a.id]);
        expect(controller.validCount, 2);
        controller.clearAttachments();
        expect(controller.items, isEmpty);
        expect(controller.totalSize, 0);
      },
    );

    test('replaces within same slot and validates new source', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(allowedExtensions: ['txt']),
      );
      addTearDown(controller.dispose);
      final before = (await controller.addAttachment(
        textFile('a.txt', 'old'),
      ))!;
      final valid = (await controller.replaceAttachment(
        before.id,
        textFile('b.txt', 'new'),
      ))!;
      expect(valid.id, before.id);
      expect(valid.name, 'b.txt');
      expect(valid.status, AttachmentStatus.ready);
      expect(before.name, 'a.txt');
      final invalid = (await controller.replaceAttachment(
        valid.id,
        textFile('bad.pdf', 'bad'),
      ))!;
      expect(invalid.id, before.id);
      expect(invalid.status, AttachmentStatus.invalid);
      expect(controller.items, hasLength(1));
      expect(controller.validCount, 0);
    });

    test('existing remote attachments need no local bytes', () {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final remote = controller.addExistingAttachment(
        remoteId: 'existing-asset-42',
        name: 'invoice.pdf',
        size: 123,
        mimeType: 'application/pdf',
        remoteUrl: Uri.parse('https://example.invalid/invoice.pdf'),
      )!;
      expect(remote.status, AttachmentStatus.uploaded);
      expect(remote.source, AttachmentSource.remote);
      expect(remote.file, isNull);
      expect(remote.remoteId, 'existing-asset-42');
      expect(controller.validCount, 1);
      expect(controller.totalSize, 123);
    });
  });

  group('Picker outcomes', () {
    test('cancelling native picker is not a validation failure', () async {
      final picker = TestPicker(() async => null);
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      final picked = await controller.pick(
        AttachmentSource.documents,
        allowMultiple: false,
      );
      expect(picked, isEmpty);
      expect(controller.items, isEmpty);
      expect(controller.lastIssue, isNull);
      expect(picker.calls, [(AttachmentSource.documents, false)]);
    });

    test('multiple picker results are added with correct source', () async {
      final picker = TestPicker(
        () async => [textFile('a.txt', 'a'), textFile('b.txt', 'b')],
      );
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      final picked = await controller.pick(AttachmentSource.documents);
      expect(picked, hasLength(2));
      expect(controller.items, hasLength(2));
      expect(
        controller.items.every(
          (item) => item.source == AttachmentSource.documents,
        ),
        isTrue,
      );
    });

    test('unsupported picker source does not invoke platform picker', () async {
      final picker = TestPicker(
        () async => throw StateError('unexpected pick'),
      );
      final controller = AttachmentFlowController(picker: picker);
      addTearDown(controller.dispose);
      expect(await controller.pick(AttachmentSource.camera), isEmpty);
      expect(picker.calls, isEmpty);
      expect(controller.lastIssue?.code, AttachmentIssueCode.sourceUnavailable);
    });
  });

  group('Asynchronous race safety', () {
    test('parallel additions reserve count before length resolves', () async {
      final controller = AttachmentFlowController(
        config: AttachmentFlowConfig(maxAttachments: 1),
      );
      addTearDown(controller.dispose);
      final slow = DelayedFile();
      final pending = controller.addAttachment(slow.attachment);
      final other = controller.addAttachment(textFile('a.txt', 'other'));
      slow.release();
      final results = await Future.wait([pending, other]);
      expect(results.whereType<AttachmentItem>(), hasLength(1));
      expect(controller.items, hasLength(1));
      expect(controller.validCount, 1);
    });

    test('clear prevents delayed validation from resurrecting item', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final slow = DelayedFile();
      final pending = controller.addAttachment(slow.attachment);
      await Future<void>.delayed(Duration.zero);
      controller.clearAttachments();
      slow.release();
      expect(await pending, isNull);
      expect(controller.items, isEmpty);
      expect(controller.validCount, 0);
    });

    test(
      'remove while replacement pending invalidates stale generation',
      () async {
        final controller = AttachmentFlowController();
        addTearDown(controller.dispose);
        final old = (await controller.addAttachment(textFile('a.txt', 'old')))!;
        final slow = DelayedFile();
        final pending = controller.replaceAttachment(old.id, slow.attachment);
        await Future<void>.delayed(Duration.zero);
        controller.removeAttachment(old.id);
        slow.release();
        expect(await pending, isNull);
        expect(controller.items, isEmpty);
      },
    );

    test('dispose stops delayed validation and notifications', () async {
      final controller = AttachmentFlowController();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final slow = DelayedFile();
      final pending = controller.addAttachment(slow.attachment);
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
      final before = notifications;
      slow.release();
      expect(await pending, isNull);
      expect(notifications, before);
    });

    test('late picker completion after disposal is ignored', () async {
      final gate = Completer<List<AttachmentFile>?>();
      final picker = TestPicker(() => gate.future);
      final controller = AttachmentFlowController(picker: picker);
      var notifications = 0;
      controller.addListener(() => notifications++);
      final pending = controller.pick(AttachmentSource.documents);
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
      final before = notifications;
      gate.complete([textFile('late.txt', 'late')]);
      expect(await pending, isEmpty);
      expect(notifications, before);
    });

    test('concurrent duplicate hashes cannot both commit', () async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      final results = await Future.wait([
        controller.addAttachment(textFile('a.txt', 'same')),
        controller.addAttachment(textFile('b.txt', 'same')),
      ]);
      expect(controller.validCount, 1);
      expect(
        results.where((item) => item?.status == AttachmentStatus.invalid),
        hasLength(1),
      );
    });

    test(
      'concurrent aggregate validation cannot exceed configured budget',
      () async {
        final controller = AttachmentFlowController(
          config: AttachmentFlowConfig(maxTotalSize: 5),
        );
        addTearDown(controller.dispose);
        final results = await Future.wait([
          controller.addAttachment(textFile('a.txt', '1234')),
          controller.addAttachment(textFile('b.txt', '5678')),
        ]);
        expect(controller.validCount, 1);
        expect(
          results.where((item) => item?.status == AttachmentStatus.invalid),
          hasLength(1),
        );
      },
    );
  });
}
