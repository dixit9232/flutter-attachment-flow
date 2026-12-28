import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

class _CaptureAdapter implements AttachmentUploadAdapter {
  @override
  bool get supportsCancellation => true;
  @override
  bool get supportsProgress => true;
  @override
  bool get supportsIdempotency => true;
  UploadRequest? seen;
  Uint8List? payload;
  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) async {
    seen = request;
    final out = BytesBuilder(copy: true);
    await for (final bytes in request.openRead()) {
      cancellation.throwIfCancelled();
      out.add(bytes);
      onProgress(UploadProgress(sent: out.length, total: request.length));
    }
    payload = out.takeBytes();
    return UploadResult(remoteId: 'fixture-compressed');
  }
}

void main() {
  test(
    'upload sends validated processed bytes and preserves original provenance',
    () async {
      final adapter = _CaptureAdapter();
      final controller = AttachmentFlowController(
        uploadAdapter: adapter,
        compressionOptions: CompressionOptions(
          enabled: true,
          maxWidth: 16,
          maxHeight: 16,
          outputFormat: CompressionFormat.jpeg,
        ),
      );
      addTearDown(controller.dispose);
      final canvas = image.Image(width: 48, height: 32);
      image.fill(canvas, color: image.ColorRgb8(30, 60, 90));
      final original = Uint8List.fromList(image.encodePng(canvas));
      final source = AttachmentFile.fromBytes(
        original,
        name: 'synthetic.png',
        mimeType: 'image/png',
      );
      final item = (await controller.addAttachment(source))!;
      expect(item.status, AttachmentStatus.ready);
      expect(item.originalFile, same(source));
      expect(item.originalSize, original.length);
      expect(item.mimeType, 'image/jpeg');
      final processed = await item.file!.readBytes(maxBytes: 100000);
      final uploaded = (await controller.upload(item.id))!;
      expect(uploaded.status, AttachmentStatus.uploaded);
      expect(uploaded.remoteId, 'fixture-compressed');
      expect(uploaded.originalFile, same(source));
      expect(uploaded.compressionResult, same(item.compressionResult));
      expect(uploaded.originalFingerprint, item.originalFingerprint);
      expect(adapter.seen!.length, processed.length);
      expect(adapter.seen!.mimeType, 'image/jpeg');
      expect(adapter.payload, processed);
      expect(await source.readBytes(maxBytes: 100000), original);
    },
  );
}
