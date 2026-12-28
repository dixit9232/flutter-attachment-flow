import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'core.dart';

/// Output image format. Original retains the detected input format.
enum CompressionFormat { original, jpeg, png, webp }

/// An explicit outcome; retaining a source does not imply successful compression.
enum CompressionOutcome {
  compressed,
  unchanged,
  unsupported,
  invalid,
  limitExceeded,
  targetNotMet,
}

/// Optional processing limits, in bytes and pixels, not device-specific units.
class CompressionOptions {
  CompressionOptions({
    this.enabled = false,
    this.maxInputBytes = 16 * 1024 * 1024,
    this.maxDecodedPixels = 8 * 1024 * 1024,
    this.maxWidth = 2048,
    this.maxHeight = 2048,
    this.targetMaxBytes,
    this.quality = 85,
    this.minQuality = 45,
    this.maxAttempts = 6,
    this.outputFormat = CompressionFormat.original,
    this.stripMetadata = true,
    this.preserveTransparency = true,
    this.allowUpscale = false,
    this.skipIfLarger = true,
  }) {
    if (maxInputBytes < 1 ||
        maxDecodedPixels < 1 ||
        maxWidth < 1 ||
        maxHeight < 1 ||
        (targetMaxBytes != null && targetMaxBytes! < 1)) {
      throw ArgumentError('Byte and pixel limits must be positive.');
    }
    if (quality < 1 ||
        quality > 100 ||
        minQuality < 1 ||
        minQuality > quality ||
        maxAttempts < 1 ||
        maxAttempts > 8) {
      throw ArgumentError('Invalid compression quality or attempt budget.');
    }
  }
  final bool enabled;
  final int maxInputBytes, maxDecodedPixels, maxWidth, maxHeight;
  final int? targetMaxBytes;
  final int quality, minQuality, maxAttempts;
  final CompressionFormat outputFormat;
  final bool stripMetadata, preserveTransparency, allowUpscale, skipIfLarger;
}

/// The original attachment remains untouched. [file] may reference it when
/// processing cannot be performed or an optional optimization has no benefit.
class CompressionResult {
  const CompressionResult({
    required this.file,
    required this.outcome,
    required this.originalSize,
    required this.processedSize,
    this.width,
    this.height,
    this.targetMet,
    this.metadataRemoved = false,
    this.message,
    this.quality,
  });
  final AttachmentFile file;
  final CompressionOutcome outcome;
  final int? originalSize, processedSize, width, height, quality;
  final bool? targetMet;

  /// True only for a fresh image created without copying input metadata.
  final bool metadataRemoved;
  final String? message;
}

/// Injectable image processing boundary; no network transfer is required.
abstract interface class AttachmentCompressor {
  Future<CompressionResult> compress(
    AttachmentFile file,
    CompressionOptions options,
  );
}

/// Bounded JPEG/PNG/WebP re-encoding. GIF and animated inputs are not modified.
/// Native platforms process via a background isolate; web compute runs on the
/// browser event loop. PNG output is lossless, and target size is best effort.
class DartImageCompressor implements AttachmentCompressor {
  const DartImageCompressor();

  @override
  Future<CompressionResult> compress(
    AttachmentFile file,
    CompressionOptions options,
  ) async {
    int? size;
    CompressionResult retained(
      CompressionOutcome outcome,
      String message, {
      int? width,
      int? height,
    }) => CompressionResult(
      file: file,
      outcome: outcome,
      originalSize: size,
      processedSize: size,
      width: width,
      height: height,
      targetMet: options.targetMaxBytes == null || size == null
          ? null
          : size <= options.targetMaxBytes!,
      message: message,
    );
    if (!options.enabled) {
      return retained(
        CompressionOutcome.unchanged,
        'Image processing is disabled.',
      );
    }
    try {
      size = await file.length();
      if (size < 1) {
        return retained(CompressionOutcome.invalid, 'The source is empty.');
      }
      if (size > options.maxInputBytes) {
        return retained(
          CompressionOutcome.limitExceeded,
          'The source exceeds the processing byte limit.',
        );
      }
      final bytes = await file.readBytes(maxBytes: options.maxInputBytes);
      if (bytes.length != size) {
        return retained(
          CompressionOutcome.invalid,
          'The source changed while reading.',
        );
      }
      final declared = file.declaredMimeType
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      final signature = _format(bytes);
      final declaredFormat = switch (declared) {
        'image/jpeg' || 'image/jpg' => CompressionFormat.jpeg,
        'image/png' => CompressionFormat.png,
        'image/webp' => CompressionFormat.webp,
        _ => null,
      };
      if (declaredFormat != null && signature != declaredFormat) {
        return retained(
          CompressionOutcome.invalid,
          'The declared image format does not match its signature.',
        );
      }
      final result = await compute(_processImage, (
        bytes,
        options,
      ), debugLabel: 'attachment-image-processing');
      if (result.bytes == null) {
        return retained(
          result.outcome,
          result.message ?? 'The source was retained.',
          width: result.width,
          height: result.height,
        );
      }
      final ext = switch (result.format!) {
        CompressionFormat.jpeg => 'jpg',
        CompressionFormat.png => 'png',
        CompressionFormat.webp => 'webp',
        CompressionFormat.original => throw StateError('Invalid output format'),
      };
      final mime = switch (result.format!) {
        CompressionFormat.jpeg => 'image/jpeg',
        CompressionFormat.png => 'image/png',
        CompressionFormat.webp => 'image/webp',
        CompressionFormat.original => throw StateError('Invalid output format'),
      };
      final leaf = file.name.split(RegExp(r'[/\\]')).last;
      final dot = leaf.lastIndexOf('.');
      final stem = dot > 0 ? leaf.substring(0, dot) : leaf;
      final output = AttachmentFile.fromBytes(
        result.bytes!,
        name: '${stem.trim().isEmpty ? 'image' : stem}.$ext',
        mimeType: mime,
      );
      return CompressionResult(
        file: output,
        outcome: result.outcome,
        originalSize: size,
        processedSize: result.bytes!.length,
        width: result.width,
        height: result.height,
        targetMet: options.targetMaxBytes == null
            ? null
            : result.bytes!.length <= options.targetMaxBytes!,
        metadataRemoved: options.stripMetadata,
        message: result.message,
        quality: result.quality,
      );
    } catch (_) {
      return retained(
        CompressionOutcome.invalid,
        'Image processing failed or source access was lost.',
      );
    }
  }
}

class _WorkResult {
  const _WorkResult(
    this.outcome, {
    this.bytes,
    this.format,
    this.width,
    this.height,
    this.message,
    this.quality,
  });
  final CompressionOutcome outcome;
  final Uint8List? bytes;
  final CompressionFormat? format;
  final int? width, height, quality;
  final String? message;
}

CompressionFormat? _format(Uint8List b) {
  if (b.length >= 3 && b[0] == 255 && b[1] == 216 && b[2] == 255) {
    return CompressionFormat.jpeg;
  }
  if (b.length >= 8 &&
      listEquals(b.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10])) {
    return CompressionFormat.png;
  }
  if (b.length >= 12 &&
      String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
    return CompressionFormat.webp;
  }
  return null;
}

// Detect animation declarations without handing a frame sequence to a decoder.
// A one-frame animation container is still intentionally unsupported.
bool _animationDeclared(Uint8List bytes, CompressionFormat format) {
  final data = ByteData.sublistView(bytes);
  if (format == CompressionFormat.png) {
    var p = 8;
    while (p + 12 <= bytes.length) {
      final length = data.getUint32(p);
      if (length > bytes.length - p - 12) {
        break;
      }
      final tag = String.fromCharCodes(bytes.sublist(p + 4, p + 8));
      if (tag == 'acTL' || tag == 'fcTL' || tag == 'fdAT') {
        return true;
      }
      p += length + 12;
    }
  } else if (format == CompressionFormat.webp) {
    var p = 12;
    while (p + 8 <= bytes.length) {
      final length = data.getUint32(p + 4, Endian.little);
      if (length > bytes.length - p - 8) {
        break;
      }
      final tag = String.fromCharCodes(bytes.sublist(p, p + 4));
      if (tag == 'ANIM' ||
          tag == 'ANMF' ||
          (tag == 'VP8X' && length >= 10 && (bytes[p + 8] & 2) != 0)) {
        return true;
      }
      p += 8 + length + (length.isOdd ? 1 : 0);
    }
  }
  return false;
}

bool _excessive(int w, int h, int limit) => w < 1 || h < 1 || w > limit ~/ h;

// Header preflight before decoder allocation. The decoder's own maxPixels
// guard is also enabled; neither check substitutes for server-side validation.
(int, int)? _dimensions(Uint8List b, CompressionFormat format) {
  final d = ByteData.sublistView(b);
  if (format == CompressionFormat.png) {
    if (b.length < 24 ||
        d.getUint32(8) != 13 ||
        String.fromCharCodes(b.sublist(12, 16)) != 'IHDR') {
      return null;
    }
    return (d.getUint32(16), d.getUint32(20));
  }
  if (format == CompressionFormat.jpeg) {
    var p = 2;
    const sof = {
      0xc0,
      0xc1,
      0xc2,
      0xc3,
      0xc5,
      0xc6,
      0xc7,
      0xc9,
      0xca,
      0xcb,
      0xcd,
      0xce,
      0xcf,
    };
    while (p < b.length && b[p] == 255) {
      while (p < b.length && b[p] == 255) {
        p++;
      }
      if (p >= b.length) {
        break;
      }
      final m = b[p++];
      if (m == 0xda || m == 0xd9 || p + 2 > b.length) {
        break;
      }
      if (m == 0x01 || (m >= 0xd0 && m <= 0xd7)) {
        continue;
      }
      final n = d.getUint16(p);
      if (n < 2 || p + n > b.length) {
        break;
      }
      if (sof.contains(m) && n >= 8) {
        return (d.getUint16(p + 5), d.getUint16(p + 3));
      }
      p += n;
    }
    return null;
  }
  if (format == CompressionFormat.webp) {
    var p = 12;
    while (p + 8 <= b.length) {
      final tag = String.fromCharCodes(b.sublist(p, p + 4));
      final n = d.getUint32(p + 4, Endian.little);
      final q = p + 8;
      if (q + n > b.length) {
        break;
      }
      if (tag == 'VP8X' && n >= 10) {
        return (
          1 + b[q + 4] + (b[q + 5] << 8) + (b[q + 6] << 16),
          1 + b[q + 7] + (b[q + 8] << 8) + (b[q + 9] << 16),
        );
      }
      if (tag == 'VP8L' && n >= 5 && b[q] == 0x2f) {
        final bits = d.getUint32(q + 1, Endian.little);
        return (1 + (bits & 0x3fff), 1 + ((bits >> 14) & 0x3fff));
      }
      if (tag == 'VP8 ' &&
          n >= 10 &&
          b[q + 3] == 0x9d &&
          b[q + 4] == 1 &&
          b[q + 5] == 0x2a) {
        return (
          d.getUint16(q + 6, Endian.little) & 0x3fff,
          d.getUint16(q + 8, Endian.little) & 0x3fff,
        );
      }
      p = q + n + (n.isOdd ? 1 : 0);
    }
  }
  return null;
}

/// Internal controller validation. Rejects a transformed source which does not
/// have a supported static image signature and bounded dimensions.
(int, int)? validatedCompressionDimensions(
  Uint8List bytes,
  CompressionOptions options,
) {
  final format = _format(bytes);
  if (format == null || _animationDeclared(bytes, format)) return null;
  if (options.outputFormat != CompressionFormat.original &&
      format != options.outputFormat) {
    return null;
  }
  final dimensions = _dimensions(bytes, format);
  if (dimensions == null ||
      _excessive(dimensions.$1, dimensions.$2, options.maxDecodedPixels) ||
      dimensions.$1 > options.maxWidth ||
      dimensions.$2 > options.maxHeight) {
    return null;
  }
  return dimensions;
}

_WorkResult _processImage((Uint8List, CompressionOptions) input) {
  final (bytes, o) = input;
  final sourceFormat = _format(bytes);
  if (sourceFormat == null) {
    return const _WorkResult(
      CompressionOutcome.unsupported,
      message: 'Only static JPEG, PNG and WebP are supported; source retained.',
    );
  }
  final dimensions = _dimensions(bytes, sourceFormat);
  if (dimensions == null || dimensions.$1 < 1 || dimensions.$2 < 1) {
    return const _WorkResult(
      CompressionOutcome.invalid,
      message: 'Invalid image header.',
    );
  }
  if (_excessive(dimensions.$1, dimensions.$2, o.maxDecodedPixels)) {
    return const _WorkResult(
      CompressionOutcome.limitExceeded,
      message: 'Decoded image dimensions exceed the pixel limit.',
    );
  }
  if (_animationDeclared(bytes, sourceFormat)) {
    return const _WorkResult(
      CompressionOutcome.unsupported,
      message: 'Animated input retained without modification.',
    );
  }
  try {
    final decoder = switch (sourceFormat) {
      CompressionFormat.jpeg => img.JpegDecoder(maxPixels: o.maxDecodedPixels),
      CompressionFormat.png => img.PngDecoder(maxPixels: o.maxDecodedPixels),
      CompressionFormat.webp =>
        img.WebPDecoder()..maxPixels = o.maxDecodedPixels,
      CompressionFormat.original => throw StateError('Invalid input format'),
    };
    final info = decoder.startDecode(bytes);
    if (info == null) {
      return const _WorkResult(
        CompressionOutcome.invalid,
        message: 'The image could not be decoded.',
      );
    }
    if (info.numFrames > 1) {
      return const _WorkResult(
        CompressionOutcome.unsupported,
        message: 'Animated input retained without modification.',
      );
    }
    if (_excessive(info.width, info.height, o.maxDecodedPixels)) {
      return const _WorkResult(
        CompressionOutcome.limitExceeded,
        message: 'Decoded image dimensions exceed the pixel limit.',
      );
    }
    final decoded = decoder.decodeFrame(0);
    if (decoded == null) {
      return const _WorkResult(
        CompressionOutcome.invalid,
        message: 'Image data is malformed.',
      );
    }
    if (_excessive(decoded.width, decoded.height, o.maxDecodedPixels)) {
      return const _WorkResult(
        CompressionOutcome.limitExceeded,
        message: 'Decoded image dimensions exceed the pixel limit.',
      );
    }
    if (decoded.numFrames > 1) {
      return const _WorkResult(
        CompressionOutcome.unsupported,
        message: 'Animated input retained without modification.',
      );
    }
    final oriented = img.bakeOrientation(decoded);
    final format = o.outputFormat == CompressionFormat.original
        ? sourceFormat
        : o.outputFormat;
    final transparent =
        oriented.hasAlpha && oriented.any((pixel) => pixel.aNormalized < 1);
    if (format == CompressionFormat.jpeg &&
        transparent &&
        o.preserveTransparency) {
      return const _WorkResult(
        CompressionOutcome.unsupported,
        message: 'JPEG cannot preserve transparency; choose PNG or WebP.',
      );
    }
    var scale = math.min(
      o.maxWidth / oriented.width,
      o.maxHeight / oriented.height,
    );
    if (!o.allowUpscale) {
      scale = math.min(scale, 1.0);
    }
    scale = math.min(
      scale,
      math.sqrt(o.maxDecodedPixels / (oriented.width * oriented.height)),
    );
    var width = math.max(1, (oriented.width * scale).floor());
    var height = math.max(1, (oriented.height * scale).floor());
    if (_excessive(width, height, o.maxDecodedPixels)) {
      if (width >= height) {
        width = math.max(1, o.maxDecodedPixels ~/ height);
      } else {
        height = math.max(1, o.maxDecodedPixels ~/ width);
      }
    }

    final changedDimensions =
        width != oriented.width || height != oriented.height;
    var image = changedDimensions
        ? img.copyResize(
            oriented,
            width: width,
            height: height,
            interpolation: img.Interpolation.average,
          )
        : oriented;
    final flatten = format == CompressionFormat.jpeg && transparent;
    if (flatten) {
      final flat = img.Image(
        width: image.width,
        height: image.height,
        numChannels: 3,
      );
      img.fill(flat, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(flat, image);
      image = flat;
    }
    if (o.stripMetadata) {
      final channels = image.hasAlpha ? 4 : 3;
      final order = image.hasAlpha
          ? img.ChannelOrder.rgba
          : img.ChannelOrder.rgb;
      final converted = image.convert(
        format: img.Format.uint8,
        numChannels: channels,
      );
      final pixels = converted.getBytes(order: order);
      image = img.Image.fromBytes(
        width: image.width,
        height: image.height,
        bytes: pixels.buffer,
        bytesOffset: pixels.offsetInBytes,
        numChannels: channels,
        order: order,
      );
    }
    final requiredChange =
        o.stripMetadata ||
        flatten ||
        format != sourceFormat ||
        changedDimensions ||
        oriented.width != decoded.width ||
        oriented.height != decoded.height ||
        (decoded.exif.imageIfd.orientation ?? 1) != 1;
    if (!requiredChange &&
        o.targetMaxBytes != null &&
        bytes.length <= o.targetMaxBytes!) {
      return _WorkResult(
        CompressionOutcome.unchanged,
        width: image.width,
        height: image.height,
        message: 'Source already meets the target size.',
      );
    }
    Uint8List? best;
    int? bestWidth, bestHeight, bestQuality;
    var quality = o.quality;
    final target = o.targetMaxBytes;
    for (var attempt = 0; attempt < o.maxAttempts; attempt++) {
      final encoded = switch (format) {
        CompressionFormat.jpeg => img.encodeJpg(image, quality: quality),
        CompressionFormat.png => img.encodePng(
          image,
          level: 9,
          singleFrame: true,
        ),
        CompressionFormat.webp => img.encodeWebP(
          image,
          lossless: false,
          quality: quality,
          method: 2,
          singleFrame: true,
        ),
        CompressionFormat.original => throw StateError('Invalid output format'),
      };
      if (best == null || encoded.length < best.length) {
        best = encoded;
        bestWidth = image.width;
        bestHeight = image.height;
        bestQuality = format == CompressionFormat.png ? null : quality;
      }
      if (target == null || encoded.length <= target) {
        break;
      }
      if (format != CompressionFormat.png &&
          quality > o.minQuality &&
          attempt < o.maxAttempts - 2) {
        quality = math.max(o.minQuality, quality - 15);
      } else {
        final ratio = (math.sqrt(target / encoded.length) * 0.9).clamp(
          0.5,
          0.9,
        );
        final w = math.max(1, (image.width * ratio).floor()),
            h = math.max(1, (image.height * ratio).floor());
        if (w == image.width && h == image.height) {
          break;
        }
        image = img.copyResize(
          image,
          width: w,
          height: h,
          interpolation: img.Interpolation.average,
        );
      }
    }
    if (best == null) {
      return const _WorkResult(
        CompressionOutcome.invalid,
        message: 'Image encoding produced no output.',
      );
    }
    if (o.skipIfLarger && !requiredChange && best.length >= bytes.length) {
      return _WorkResult(
        target != null && bytes.length > target
            ? CompressionOutcome.targetNotMet
            : CompressionOutcome.unchanged,
        width: oriented.width,
        height: oriented.height,
        message: 'Re-encoding would not reduce size; source retained.',
      );
    }
    final met = target == null || best.length <= target;
    return _WorkResult(
      met ? CompressionOutcome.compressed : CompressionOutcome.targetNotMet,
      bytes: best,
      format: format,
      width: bestWidth,
      height: bestHeight,
      quality: bestQuality,
      message: !met
          ? 'Target size was not met within the attempt budget.'
          : best.length > bytes.length
          ? 'Required processing produced a larger image.'
          : null,
    );
  } catch (_) {
    return const _WorkResult(
      CompressionOutcome.invalid,
      message: 'The image could not be safely decoded or encoded.',
    );
  }
}
