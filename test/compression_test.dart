import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const compressor = DartImageCompressor();
AttachmentFile fixture(
  Uint8List bytes, {
  String name = 'photo.png',
  String? mimeType,
}) => AttachmentFile.fromBytes(bytes, name: name, mimeType: mimeType);
Future<Uint8List> data(AttachmentFile file) =>
    file.readBytes(maxBytes: 32 * 1024 * 1024);
img.Image solid(int width, int height, {bool alpha = false}) {
  final image = img.Image(
    width: width,
    height: height,
    numChannels: alpha ? 4 : 3,
  );
  img.fill(
    image,
    color: alpha
        ? img.ColorRgba8(20, 80, 160, 127)
        : img.ColorRgb8(20, 80, 160),
  );
  return image;
}

AttachmentFile png(int w, int h, {bool alpha = false}) =>
    fixture(img.encodePng(solid(w, h, alpha: alpha)), mimeType: 'image/png');

void main() {
  test('static lossless and lossy WebP input is decoded and resized', () async {
    for (final lossless in [true, false]) {
      final bytes = img.encodeWebP(
        solid(32, 16, alpha: lossless),
        lossless: lossless,
      );
      final source = fixture(
        bytes,
        name: 'source.webp',
        mimeType: 'image/webp',
      );
      final result = await compressor.compress(
        source,
        CompressionOptions(enabled: true, maxWidth: 16),
      );
      expect(result.outcome, CompressionOutcome.compressed);
      expect((result.width, result.height), (16, 8));
      expect(img.decodeWebP(await data(result.file)), isNotNull);
    }
  });
  test('optional same-size PNG recoding retains the original', () async {
    final source = png(1, 1);
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true, stripMetadata: false),
    );
    expect(result.outcome, CompressionOutcome.unchanged);
    expect(result.file, same(source));
    final missed = await compressor.compress(
      source,
      CompressionOptions(
        enabled: true,
        stripMetadata: false,
        targetMaxBytes: 1,
      ),
    );
    expect(missed.outcome, CompressionOutcome.targetNotMet);
    expect(missed.file, same(source));
    expect(missed.targetMet, isFalse);
  });
  test('source length changes during bounded read are rejected', () async {
    final bytes = img.encodePng(solid(8, 8));
    var calls = 0;
    final source = AttachmentFile(
      name: 'changing.png',
      length: () async => calls++ == 0 ? bytes.length - 1 : bytes.length,
      openRead: (start, end) => Stream<List<int>>.value(bytes),
    );
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true),
    );
    expect(result.outcome, CompressionOutcome.invalid);
    expect(result.file, same(source));
  });

  test('declared JPEG cannot masquerade as PNG or arbitrary bytes', () async {
    final source = fixture(
      img.encodePng(solid(10, 10)),
      name: 'fake.jpg',
      mimeType: 'image/jpeg',
    );
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true),
    );
    expect(result.outcome, CompressionOutcome.invalid);
    expect(result.file, same(source));
  });

  test('disabled is opt-in and never accesses source', () async {
    final source = AttachmentFile(
      name: 'unknown.png',
      length: () async => throw StateError('not accessed'),
      openRead: (start, end) => throw StateError('not accessed'),
    );
    final result = await compressor.compress(source, CompressionOptions());
    expect(result.outcome, CompressionOutcome.unchanged);
    expect(identical(result.file, source), isTrue);
    expect(result.metadataRemoved, isFalse);
  });
  test('options reject invalid bounds and iteration budgets', () {
    for (final invalid in <CompressionOptions Function()>[
      () => CompressionOptions(maxInputBytes: 0),
      () => CompressionOptions(maxDecodedPixels: 0),
      () => CompressionOptions(maxWidth: 0),
      () => CompressionOptions(maxHeight: -1),
      () => CompressionOptions(quality: 101),
      () => CompressionOptions(quality: 20, minQuality: 45),
      () => CompressionOptions(quality: 0),
      () => CompressionOptions(minQuality: 0),
      () => CompressionOptions(maxAttempts: 9),
      () => CompressionOptions(maxAttempts: 0),
      () => CompressionOptions(targetMaxBytes: 0),
    ]) {
      expect(invalid, throwsArgumentError);
    }
  });
  test('oversized source rejected before opening stream', () async {
    var opened = false;
    final source = AttachmentFile(
      name: 'big.png',
      length: () async => 1000,
      openRead: (start, end) {
        opened = true;
        return Stream<List<int>>.value([1]);
      },
    );
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true, maxInputBytes: 100),
    );
    expect(result.outcome, CompressionOutcome.limitExceeded);
    expect(opened, isFalse);
    expect(result.file, same(source));
    expect(result.originalSize, 1000);
  });
  test('pixel guard checks dimensions before decode', () async {
    final source = png(32, 32);
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true, maxDecodedPixels: 1023),
    );
    expect(result.outcome, CompressionOutcome.limitExceeded);
    expect(result.file, same(source));
    expect(result.metadataRemoved, isFalse);
  });
  test(
    'empty, truncated and source failures have explicit invalid outcomes',
    () async {
      final empty = fixture(Uint8List(0));
      final signature = fixture(
        Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
      );
      final malformed = fixture(Uint8List.fromList([255, 216, 255, 0, 0]));
      final lost = AttachmentFile(
        name: 'lost.jpg',
        length: () async => throw StateError('private details'),
        openRead: (start, end) => throw StateError('private details'),
      );
      for (final source in [empty, signature, malformed, lost]) {
        final result = await compressor.compress(
          source,
          CompressionOptions(enabled: true),
        );
        expect(result.outcome, CompressionOutcome.invalid);
        expect(result.file, same(source));
        expect(result.message, isNot(contains('private details')));
      }
    },
  );
  test(
    'unsupported GIF, HEIC-like and arbitrary bytes retain source',
    () async {
      for (final source in [
        fixture(img.encodeGif(solid(6, 6)), name: 'photo.gif'),
        fixture(
          Uint8List.fromList([
            0,
            0,
            0,
            20,
            102,
            116,
            121,
            112,
            104,
            101,
            105,
            99,
          ]),
          name: 'photo.heic',
        ),
        fixture(Uint8List.fromList([1, 2, 3]), name: 'text.bin'),
      ]) {
        final result = await compressor.compress(
          source,
          CompressionOptions(enabled: true),
        );
        expect(result.outcome, CompressionOutcome.unsupported);
        expect(result.file, same(source));
        expect(result.metadataRemoved, isFalse);
      }
    },
  );
  test('animated PNG and WebP fixtures retain all frames unchanged', () async {
    final animation = solid(8, 8)..addFrame(solid(8, 8));
    for (final bytes in [
      img.encodePng(animation, singleFrame: false),
      img.encodeWebP(animation, singleFrame: false),
    ]) {
      final decoded = img.decodeImage(bytes);
      expect(decoded?.numFrames, greaterThan(1));
      final source = fixture(bytes);
      final result = await compressor.compress(
        source,
        CompressionOptions(enabled: true),
      );
      expect(result.outcome, CompressionOutcome.unsupported);
      expect(result.file, same(source));
      expect(await data(result.file), bytes);
    }
  });
  test('proportional resize respects both axes and retains alpha', () async {
    for (final (w, h, ew, eh) in [(120, 60, 60, 30), (60, 120, 30, 60)]) {
      final source = png(w, h, alpha: true);
      final before = await data(source);
      final result = await compressor.compress(
        source,
        CompressionOptions(enabled: true, maxWidth: 60, maxHeight: 60),
      );
      expect(result.outcome, CompressionOutcome.compressed);
      expect((result.width, result.height), (ew, eh));
      final output = img.decodePng(await data(result.file))!;
      expect((output.width, output.height), (ew, eh));
      expect(output.getPixel(0, 0).a, 127);
      expect(await data(source), before);
      expect(result.originalSize, before.length);
      expect(result.processedSize, await result.file.length());
      expect(result.metadataRemoved, isTrue);
    }
  });
  test('upscale opt-in, aspect preserved, output pixels bounded', () async {
    final source = png(20, 10);
    final standard = await compressor.compress(
      source,
      CompressionOptions(enabled: true, maxWidth: 100, maxHeight: 100),
    );
    expect((standard.width, standard.height), (20, 10));
    final larger = await compressor.compress(
      source,
      CompressionOptions(
        enabled: true,
        maxWidth: 100,
        maxHeight: 100,
        allowUpscale: true,
        maxDecodedPixels: 800,
      ),
    );
    expect((larger.width, larger.height), (40, 20));
  });
  test(
    'explicit JPEG transparency policy refuses or intentionally flattens white',
    () async {
      final transparent = solid(32, 16, alpha: true);
      img.fill(transparent, color: img.ColorRgba8(0, 0, 0, 0));
      final source = fixture(img.encodePng(transparent));
      final refusal = await compressor.compress(
        source,
        CompressionOptions(enabled: true, outputFormat: CompressionFormat.jpeg),
      );
      expect(refusal.outcome, CompressionOutcome.unsupported);
      expect(refusal.file, same(source));
      final flattened = await compressor.compress(
        source,
        CompressionOptions(
          enabled: true,
          outputFormat: CompressionFormat.jpeg,
          preserveTransparency: false,
        ),
      );
      expect(flattened.outcome, CompressionOutcome.compressed);
      expect(flattened.file.name, 'photo.jpg');
      expect(flattened.file.declaredMimeType, 'image/jpeg');
      final output = img.decodeJpg(await data(flattened.file))!;
      expect(output.getPixel(2, 2).r, greaterThan(245));
      expect(output.getPixel(2, 2).g, greaterThan(245));
      expect(output.getPixel(2, 2).b, greaterThan(245));
    },
  );
  test(
    'explicit WebP preserves alpha and labels correct MIME and extension',
    () async {
      final source = png(20, 10, alpha: true);
      final result = await compressor.compress(
        source,
        CompressionOptions(enabled: true, outputFormat: CompressionFormat.webp),
      );
      expect(result.outcome, CompressionOutcome.compressed);
      expect(result.file.name, 'photo.webp');
      expect(result.file.declaredMimeType, 'image/webp');
      final output = img.decodeWebP(await data(result.file))!;
      expect(output.getPixel(0, 0).a, 127);
    },
  );
  test(
    'orientation physically baked and private metadata stripped even if larger',
    () async {
      final original = img.Image(width: 20, height: 10);
      for (final pixel in original) {
        pixel
          ..r = (pixel.x < 10 ? 255 : 0)
          ..g = 0
          ..b = (pixel.x < 10 ? 0 : 255);
      }
      original.exif.imageIfd.orientation = 6;
      original.exif.imageIfd.imageDescription = 'synthetic-private-marker';
      original.exif.gpsIfd.setGpsLocation(latitude: 12.34, longitude: 56.78);
      final bytes = img.encodeJpg(original, quality: 100);
      final encoded = img.decodeJpg(bytes)!;
      // The upstream JPEG decoder bakes orientation and clears its EXIF field.
      expect((encoded.width, encoded.height), (10, 20));
      expect(encoded.exif.imageIfd.orientation, isNull);
      expect(String.fromCharCodes(bytes), contains('synthetic-private-marker'));
      expect(
        encoded.exif.imageIfd.imageDescription,
        'synthetic-private-marker',
      );
      final source = fixture(
        bytes,
        name: 'source.jpeg',
        mimeType: 'image/jpeg',
      );
      final result = await compressor.compress(
        source,
        CompressionOptions(enabled: true, quality: 100),
      );
      expect(result.outcome, CompressionOutcome.compressed);
      expect((result.width, result.height), (10, 20));
      expect(result.metadataRemoved, isTrue);
      final output = img.decodeJpg(await data(result.file))!;
      expect((output.width, output.height), (10, 20));
      expect(output.getPixel(5, 2).r, greaterThan(200));
      expect(output.getPixel(5, 17).b, greaterThan(200));
      expect(
        output.exif.imageIfd.imageDescription,
        isNot('synthetic-private-marker'),
      );
      expect(output.exif.imageIfd.orientation, anyOf(isNull, 1));
      expect(await data(source), bytes);
    },
  );
  test('PNG text metadata removed only by opted-in transformation', () async {
    final image = solid(30, 20)..textData = {'Author': 'private-marker'};
    final b = img.encodePng(image);
    expect(img.decodePng(b)?.textData?['Author'], 'private-marker');
    final source = fixture(b);
    final result = await compressor.compress(
      source,
      CompressionOptions(enabled: true),
    );
    expect(result.metadataRemoved, isTrue);
    expect(img.decodePng(await data(result.file))?.textData?['Author'], isNull);
    expect(await data(source), b);
  });
  test('target best effort reports true iff byte size meets bound', () async {
    final source = png(120, 80);
    final attainable = await compressor.compress(
      source,
      CompressionOptions(
        enabled: true,
        targetMaxBytes: 400,
        maxWidth: 40,
        maxHeight: 40,
      ),
    );
    expect(attainable.targetMet, isTrue);
    expect(attainable.processedSize, lessThanOrEqualTo(400));
    final impossible = await compressor.compress(
      source,
      CompressionOptions(enabled: true, targetMaxBytes: 1, maxAttempts: 3),
    );
    expect(impossible.outcome, CompressionOutcome.targetNotMet);
    expect(impossible.targetMet, isFalse);
    expect(impossible.processedSize, greaterThan(1));
    expect(img.decodePng(await data(impossible.file)), isNotNull);
  });
  test(
    'target already met with no required transformation retains original',
    () async {
      final source = png(20, 10);
      final result = await compressor.compress(
        source,
        CompressionOptions(
          enabled: true,
          stripMetadata: false,
          targetMaxBytes: 100000,
        ),
      );
      expect(result.outcome, CompressionOutcome.unchanged);
      expect(result.file, same(source));
      expect(result.targetMet, isTrue);
      expect(result.metadataRemoved, isFalse);
    },
  );
  test(
    'bounded JPEG encoding quality and target attempts produce valid output',
    () async {
      final raster = img.Image(width: 96, height: 64);
      for (final p in raster) {
        p
          ..r = (p.x * 13 + p.y * 77) % 256
          ..g = (p.x * 37 + p.y * 17) % 256
          ..b = (p.x * 17 + p.y * 51) % 256;
      }
      final source = fixture(
        img.encodeJpg(raster, quality: 100),
        name: 'noise.jpg',
      );
      final result = await compressor.compress(
        source,
        CompressionOptions(
          enabled: true,
          quality: 80,
          minQuality: 40,
          targetMaxBytes: 2500,
          maxAttempts: 5,
        ),
      );
      final output = img.decodeJpg(await data(result.file));
      expect(output, isNotNull);
      expect(result.targetMet, result.processedSize! <= 2500);
      expect(result.quality, inInclusiveRange(40, 80));
    },
  );
}
