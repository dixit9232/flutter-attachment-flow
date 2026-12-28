import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

AttachmentFile imageFile(
  String name, {
  int w = 32,
  int h = 16,
  int color = 20,
}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(color, 80, 160));
  return AttachmentFile.fromBytes(
    img.encodePng(image),
    name: name,
    mimeType: 'image/png',
  );
}

AttachmentFile txt(String name) => AttachmentFile.fromBytes(
  Uint8List.fromList([1, 2, 3]),
  name: name,
  mimeType: 'text/plain',
);

class FakeCompressor implements AttachmentCompressor {
  FakeCompressor(this.process);
  final Future<CompressionResult> Function(AttachmentFile) process;
  int calls = 0;
  @override
  Future<CompressionResult> compress(
    AttachmentFile file,
    CompressionOptions options,
  ) {
    calls++;
    return process(file);
  }
}

CompressionResult claimed(AttachmentFile output) => CompressionResult(
  file: output,
  outcome: CompressionOutcome.compressed,
  originalSize: 1,
  processedSize: 1,
  width: 1,
  height: 1,
  metadataRemoved: true,
);
void main() {
  test(
    'default is disabled and non-image files remain ready without compressor',
    () async {
      final fake = FakeCompressor((_) async => throw StateError('not called'));
      final disabled = AttachmentFlowController(compressor: fake);
      addTearDown(disabled.dispose);
      expect(
        (await disabled.addAttachment(imageFile('image.png')))?.status,
        AttachmentStatus.ready,
      );
      final enabled = AttachmentFlowController(
        compressor: fake,
        compressionOptions: CompressionOptions(enabled: true),
      );
      addTearDown(enabled.dispose);
      expect(
        (await enabled.addAttachment(txt('doc.txt')))?.status,
        AttachmentStatus.ready,
      );
      expect(fake.calls, 0);
    },
  );
  test(
    'ready item exposes original and processed immutable provenance',
    () async {
      final controller = AttachmentFlowController(
        compressionOptions: CompressionOptions(
          enabled: true,
          maxWidth: 16,
          maxHeight: 16,
          outputFormat: CompressionFormat.jpeg,
        ),
      );
      addTearDown(controller.dispose);
      final source = imageFile('photo.png');
      final original = await source.readBytes(maxBytes: 100000);
      final observed = <AttachmentStatus>[];
      controller.addListener(() {
        if (controller.items.isNotEmpty) {
          observed.add(controller.items.single.status);
        }
      });
      final item = (await controller.addAttachment(source))!;
      expect(observed, contains(AttachmentStatus.compressing));
      expect(item.status, AttachmentStatus.ready);
      expect(item.originalFile, same(source));
      expect(item.originalSize, original.length);
      expect(item.originalFingerprint, isNotNull);
      expect(item.fingerprint, isNot(item.originalFingerprint));
      expect(item.name, 'photo.jpg');
      expect(item.mimeType, 'image/jpeg');
      expect(item.compressionResult?.metadataRemoved, isTrue);
      expect(item.compressionResult?.processedSize, item.size);
      expect(item.compressionResult?.width, 16);
      expect(item.compressionResult?.height, 8);
      expect(controller.validCount, 1);
      expect(controller.totalSize, item.size);
      expect(await source.readBytes(maxBytes: 100000), original);
    },
  );
  test('original validation rejects before compressor, and transformed type is revalidated', () async {
    final fake = FakeCompressor((_) async => claimed(txt('bad.txt')));
    final controller = AttachmentFlowController(
      config: AttachmentFlowConfig(allowedExtensions: ['png']),
      compressor: fake,
      compressionOptions: CompressionOptions(enabled: true),
    );
    addTearDown(controller.dispose);
    final invalid = await controller.addAttachment(txt('first.txt'));
    expect(invalid?.status, AttachmentStatus.invalid);
    expect(fake.calls, 0);
    final transformed = await controller.addAttachment(imageFile('first.png'));
    expect(transformed?.status, AttachmentStatus.invalid);
    expect(
      transformed?.issues.single.code,
      AttachmentIssueCode.unsupportedFileType,
    );
    expect(fake.calls, 1);
  });
  test('transformed source with unsupported bytes rejected even with open allowlist', () async {
    final fake = FakeCompressor((_) async => claimed(txt('bad.txt')));
    final controller = AttachmentFlowController(
      compressor: fake,
      compressionOptions: CompressionOptions(enabled: true),
    );
    addTearDown(controller.dispose);
    final item = await controller.addAttachment(imageFile('photo.png'));
    expect(item?.status, AttachmentStatus.invalid);
    expect(item?.issues.single.code, AttachmentIssueCode.compressionFailed);
    expect(controller.validCount, 0);
  });
  test(
    'actual transformed image dimensions are bounded and actual metadata wins',
    () async {
      final tooLarge = imageFile('big.png', w: 64, h: 64);
      final small = imageFile('small.png', w: 8, h: 8);
      var output = tooLarge;
      final fake = FakeCompressor((_) async => claimed(output));
      final controller = AttachmentFlowController(
        compressor: fake,
        compressionOptions: CompressionOptions(
          enabled: true,
          maxWidth: 32,
          maxHeight: 32,
          targetMaxBytes: 1,
        ),
      );
      addTearDown(controller.dispose);
      final a = await controller.addAttachment(imageFile('a.png', color: 40));
      expect(a?.status, AttachmentStatus.invalid);
      expect(a?.issues.single.code, AttachmentIssueCode.compressionFailed);
      output = small;
      final b = await controller.addAttachment(imageFile('b.png', color: 80));
      expect(b?.status, AttachmentStatus.ready);
      expect(b?.compressionResult?.outcome, CompressionOutcome.targetNotMet);
      expect(b?.compressionResult?.targetMet, isFalse);
      expect(b?.compressionResult?.processedSize, await small.length());
      expect(b?.compressionResult?.width, 8);
    },
  );
  test(
    'same original and same compressed output cannot be added twice',
    () async {
      final output = imageFile('processed.png', w: 10, h: 5, color: 99);
      final fake = FakeCompressor((_) async => claimed(output));
      final controller = AttachmentFlowController(
        compressor: fake,
        compressionOptions: CompressionOptions(enabled: true),
      );
      addTearDown(controller.dispose);
      expect(
        (await controller.addAttachment(imageFile('a.png')))?.status,
        AttachmentStatus.ready,
      );
      final sameSource = await controller.addAttachment(
        imageFile('another.png'),
      );
      expect(
        sameSource?.issues.single.code,
        AttachmentIssueCode.duplicateAttachment,
      );
      expect(fake.calls, 1);
      final sameOutput = await controller.addAttachment(
        imageFile('b.png', color: 90),
      );
      expect(
        sameOutput?.issues.single.code,
        AttachmentIssueCode.duplicateAttachment,
      );
      expect(controller.validCount, 1);
    },
  );
  test(
    'processing failure is fail closed by default; explicit fallback honest',
    () async {
      final fake = FakeCompressor(
        (source) async => CompressionResult(
          file: source,
          outcome: CompressionOutcome.unsupported,
          originalSize: await source.length(),
          processedSize: await source.length(),
          message: 'unsupported',
        ),
      );
      final source = imageFile('photo.png');
      final strict = AttachmentFlowController(
        compressor: fake,
        compressionOptions: CompressionOptions(enabled: true),
      );
      addTearDown(strict.dispose);
      final invalid = await strict.addAttachment(source);
      expect(invalid?.status, AttachmentStatus.invalid);
      expect(
        invalid?.issues.single.code,
        AttachmentIssueCode.compressionFailed,
      );
      final lenient = AttachmentFlowController(
        compressor: fake,
        compressionOptions: CompressionOptions(enabled: true),
        retainOriginalOnCompressionFailure: true,
      );
      addTearDown(lenient.dispose);
      final ready = await lenient.addAttachment(source);
      expect(ready?.status, AttachmentStatus.ready);
      expect(ready?.file, same(source));
      expect(ready?.compressionResult?.metadataRemoved, isFalse);
      expect(ready?.compressionResult?.outcome, CompressionOutcome.unsupported);
    },
  );
  test('metadata policy cannot be silently ignored by success claim', () async {
    final fake = FakeCompressor(
      (_) async => CompressionResult(
        file: imageFile('output.png'),
        outcome: CompressionOutcome.compressed,
        originalSize: 5,
        processedSize: 5,
      ),
    );
    final controller = AttachmentFlowController(
      compressor: fake,
      compressionOptions: CompressionOptions(enabled: true),
    );
    addTearDown(controller.dispose);
    expect(
      (await controller.addAttachment(imageFile('source.png')))
          ?.issues
          .single
          .code,
      AttachmentIssueCode.compressionFailed,
    );
  });
  for (final action in ['remove', 'clear', 'replace', 'dispose']) {
    test(
      'stale asynchronous compressor cannot resurrect item after $action',
      () async {
        final started = Completer<void>(),
            gate = Completer<CompressionResult>();
        final fake = FakeCompressor((_) {
          started.complete();
          return gate.future;
        });
        final controller = AttachmentFlowController(
          compressor: fake,
          compressionOptions: CompressionOptions(enabled: true),
        );
        if (action != 'dispose') addTearDown(controller.dispose);
        var notified = 0;
        controller.addListener(() => notified++);
        final pending = controller.addAttachment(imageFile('slow.png'));
        await started.future.timeout(const Duration(seconds: 2));
        expect(controller.items.single.status, AttachmentStatus.compressing);
        final id = controller.items.single.id;
        if (action == 'remove') {
          controller.removeAttachment(id);
        }
        if (action == 'clear') {
          controller.clearAttachments();
        }
        if (action == 'replace') {
          expect(
            (await controller.replaceAttachment(
              id,
              txt('replacement.txt'),
            ))?.status,
            AttachmentStatus.ready,
          );
        }
        if (action == 'dispose') {
          controller.dispose();
        }
        expect(await pending.timeout(const Duration(seconds: 2)), isNull);
        final before = notified;
        gate.complete(claimed(imageFile('late.png')));
        await Future<void>.delayed(Duration.zero);
        expect(notified, before);
        if (action == 'replace') {
          expect(controller.items.single.name, 'replacement.txt');
        } else if (action != 'dispose') {
          expect(controller.items, isEmpty);
        }
      },
    );
  }
}
