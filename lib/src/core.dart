import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';

import 'compression.dart';
import 'recovery.dart';
import 'recovery_checkpoint.dart';
import 'upload.dart';

part 'upload_queue.dart';

/// The source from which an attachment was obtained.
enum AttachmentSource { camera, gallery, documents, drop, programmatic, remote }

/// Lifecycle state. Upload-related states are reserved for the upload module.
enum AttachmentStatus {
  selected,
  validating,
  invalid,
  compressing,
  ready,
  queued,
  uploading,
  uploaded,
  failed,
  cancelled,
  interrupted,
}

/// Structured failure categories suitable for localized messages.
enum AttachmentIssueCode {
  fileTooLarge,
  fileTooSmall,
  totalSizeExceeded,
  unsupportedFileType,
  mimeMismatch,
  attachmentLimitReached,
  duplicateAttachment,
  invalidImage,
  permissionDenied,
  sourceUnavailable,
  inaccessibleFile,
  compressionFailed,
  invalidFilename,
}

/// A non-sensitive description of an attachment problem.
@immutable
class AttachmentIssue {
  const AttachmentIssue(this.code, this.message);
  final AttachmentIssueCode code;
  final String message;
}

/// Reopenable cross-platform data source. Opening does not consume the source.
/// The source may become inaccessible between reads (especially on web).
class AttachmentFile {
  AttachmentFile({
    required String name,
    String? mimeType,
    required Future<int> Function() length,
    required Stream<List<int>> Function(int? start, int? end) openRead,
  }) : this._(name, mimeType, length, openRead);

  AttachmentFile._(this.name, this.declaredMimeType, this._length, this._open);

  /// Creates a source with its own copy of [bytes], independent of caller edits.
  factory AttachmentFile.fromBytes(
    Uint8List bytes, {
    required String name,
    String? mimeType,
  }) {
    final owned = Uint8List.fromList(bytes);
    Stream<List<int>> read(int? start, int? end) async* {
      final from = start ?? 0;
      final to = end ?? owned.length;
      RangeError.checkValidRange(from, to, owned.length);
      for (var i = from; i < to; i += 65536) {
        final next = math.min(i + 65536, to);
        yield Uint8List.fromList(Uint8List.sublistView(owned, i, next));
      }
    }

    return AttachmentFile(
      name: name,
      mimeType: mimeType,
      length: () async => owned.length,
      openRead: read,
    );
  }

  /// Wraps an XFile without relying on native filesystem paths.
  factory AttachmentFile.fromXFile(XFile file, {String? mimeType}) {
    Stream<List<int>> read(int? start, int? end) async* {
      final length = await file.length();
      final from = start ?? 0;
      final to = end ?? length;
      RangeError.checkValidRange(from, to, length);
      // Web XFile may materialize the requested Blob slice in memory.
      const chunkLimit = 256 * 1024;
      for (var offset = from; offset < to; offset += chunkLimit) {
        final next = math.min(offset + chunkLimit, to);
        var received = 0;
        await for (final chunk in file.openRead(offset, next)) {
          if (chunk.length > next - offset - received) {
            throw StateError('XFile returned more bytes than requested.');
          }
          received += chunk.length;
          yield chunk;
        }
        if (received != next - offset) {
          throw StateError('XFile changed during a bounded read.');
        }
      }
    }

    return AttachmentFile(
      name: file.name,
      mimeType: mimeType ?? file.mimeType,
      length: file.length,
      openRead: read,
    );
  }

  final String name;
  final String? declaredMimeType;
  final Future<int> Function() _length;
  final Stream<List<int>> Function(int?, int?) _open;
  Future<int> length() => _length();
  Stream<List<int>> openRead([int? start, int? end]) => _open(start, end);

  /// Reads at most [maxBytes]; only use for small previews or processing.
  Future<Uint8List> readBytes({required int maxBytes}) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final expected = await length();
    if (expected < 0 || expected > maxBytes) {
      throw StateError('Attachment exceeds the read limit.');
    }
    final out = BytesBuilder(copy: true);
    await for (final chunk in openRead()) {
      if (chunk.length > maxBytes - out.length) {
        throw StateError('Attachment exceeds the read limit.');
      }
      out.add(chunk);
    }
    if (out.length != expected) {
      throw StateError('Attachment changed while reading.');
    }
    return out.takeBytes();
  }
}

/// A display-only immutable record. No local paths or credentials are serialized.
@immutable
class AttachmentItem {
  AttachmentItem({
    required this.id,
    required this.name,
    required this.safeName,
    required this.extension,
    required this.source,
    required this.createdAt,
    required this.status,
    required this.size,
    this.file,
    this.mimeType,
    this.fingerprint,
    this.remoteId,
    this.remoteUrl,
    this.uploadOperationId,
    this.uploadAttempt = 0,
    this.uploadProgress,
    this.uploadFailure,
    this.originalFile,
    this.originalSize,
    this.originalFingerprint,
    this.compressionResult,
    Iterable<AttachmentIssue> issues = const [],
  }) : issues = List.unmodifiable(issues);
  final String id;
  final String name;
  final String safeName;
  final String extension;
  final AttachmentFile? file;
  final AttachmentSource source;
  final DateTime createdAt;
  final AttachmentStatus status;
  final int size;
  final String? mimeType;
  final String? fingerprint;
  final String? remoteId;
  final Uri? remoteUrl;
  final String? uploadOperationId;
  final int uploadAttempt;
  final UploadProgress? uploadProgress;
  final UploadFailure? uploadFailure;

  /// Original pre-compression source; never overwritten or deleted.
  final AttachmentFile? originalFile;
  final int? originalSize;
  final String? originalFingerprint;

  /// Explicit processing result, including target misses or retained sources.
  final CompressionResult? compressionResult;
  final List<AttachmentIssue> issues;

  /// Copies status and computed data without changing identity or source.
  AttachmentItem copyWith({
    AttachmentStatus? status,
    int? size,
    String? mimeType,
    String? fingerprint,
    String? remoteId,
    Uri? remoteUrl,
    String? uploadOperationId,
    int? uploadAttempt,
    UploadProgress? uploadProgress,
    UploadFailure? uploadFailure,
    bool clearUploadProgress = false,
    bool clearUploadFailure = false,
    Iterable<AttachmentIssue>? issues,
    CompressionResult? compressionResult,
  }) => AttachmentItem(
    id: id,
    name: name,
    safeName: safeName,
    extension: extension,
    source: source,
    createdAt: createdAt,
    status: status ?? this.status,
    size: size ?? this.size,
    file: file,
    mimeType: mimeType ?? this.mimeType,
    fingerprint: fingerprint ?? this.fingerprint,
    remoteId: remoteId ?? this.remoteId,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    uploadOperationId: uploadOperationId ?? this.uploadOperationId,
    uploadAttempt: uploadAttempt ?? this.uploadAttempt,
    uploadProgress: clearUploadProgress
        ? null
        : uploadProgress ?? this.uploadProgress,
    uploadFailure: clearUploadFailure
        ? null
        : uploadFailure ?? this.uploadFailure,
    originalFile: originalFile,
    originalSize: originalSize,
    originalFingerprint: originalFingerprint,
    compressionResult: compressionResult ?? this.compressionResult,
    issues: issues ?? this.issues,
  );
}

/// Validation policy. Null allow-lists permit all types, including unknown MIME.
@immutable
class AttachmentFlowConfig {
  AttachmentFlowConfig({
    this.maxAttachments = 5,
    this.minFileSize = 1,
    this.maxFileSize = 10 * 1024 * 1024,
    this.maxTotalSize,
    Iterable<String>? allowedExtensions,
    Iterable<String>? allowedMimeTypes,
    this.allowDuplicates = false,
  }) : allowedExtensions = allowedExtensions == null
           ? null
           : Set.unmodifiable(
               allowedExtensions.map(
                 (e) =>
                     e.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), ''),
               ),
             ),
       allowedMimeTypes = allowedMimeTypes == null
           ? null
           : Set.unmodifiable(
               allowedMimeTypes.map((e) => e.trim().toLowerCase()),
             ) {
    if (maxAttachments < 1) {
      throw ArgumentError.value(maxAttachments, 'maxAttachments');
    }
    if (maxFileSize < 1) {
      throw ArgumentError.value(maxFileSize, 'maxFileSize');
    }
    if (minFileSize < 1 || minFileSize > maxFileSize) {
      throw ArgumentError.value(minFileSize, 'minFileSize');
    }
  }
  final int maxAttachments;
  final int minFileSize;
  final int maxFileSize;
  final int? maxTotalSize;
  final Set<String>? allowedExtensions;
  final Set<String>? allowedMimeTypes;
  final bool allowDuplicates;
}

/// Injectable selection service. A null or empty result means user cancellation.
abstract interface class AttachmentPicker {
  Set<AttachmentSource> get supportedSources;
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  });
}

class _ValidationFailure implements Exception {
  const _ValidationFailure(this.issue);
  final AttachmentIssue issue;
}

class _Obsolete implements Exception {
  const _Obsolete();
}

// Each generation has an independent cancellation signal. Canceling an iterator
// also cancels its underlying subscription, including a source that never yields.
class _ValidationWork {
  final Completer<void> _cancelled = Completer<void>();
  StreamIterator<List<int>>? iterator;

  Future<T> wait<T>(Future<T> operation) => Future.any<T>([
    operation,
    _cancelled.future.then<T>((_) => throw const _Obsolete()),
  ]);

  void closeStream() {
    final active = iterator;
    iterator = null;
    if (active != null) {
      unawaited(
        active.cancel().then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        ),
      );
    }
  }

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
    closeStream();
  }
}

String _safeName(String name) {
  var safe = name.replaceAll(RegExp(r'[\\/\x00-\x1f\x7f]'), '_').trim();
  // Avoid relative segments, trailing Windows dots/spaces and reserved chars.
  safe = safe
      .replaceAll(RegExp(r'[<>:"|?*]'), '_')
      .replaceFirst(RegExp(r'^\.+'), '_')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (safe.isEmpty) safe = 'attachment';
  if (safe.length > 160) safe = safe.substring(0, 160);
  if (RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
    caseSensitive: false,
  ).hasMatch(safe)) {
    safe = '_$safe';
  }
  return safe;
}

String _extension(String name) {
  final leaf = name.split(RegExp(r'[/\\]')).last;
  final dot = leaf.lastIndexOf('.');
  return dot > 0 && dot < leaf.length - 1
      ? leaf.substring(dot + 1).toLowerCase()
      : '';
}

bool _compatibleContainer(String extension, String? sniffed) {
  if (sniffed == 'application/zip' &&
      {'docx', 'xlsx', 'pptx'}.contains(extension)) {
    return true;
  }
  return {'doc', 'xls', 'ppt'}.contains(extension) &&
      {
        'application/x-ole-storage',
        'application/vnd.ms-office',
        'application/x-cfb',
        'application/msword',
        'application/vnd.ms-excel',
        'application/vnd.ms-powerpoint',
      }.contains(sniffed);
}

const _strictSignatures = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'pdf': 'application/pdf',
  'zip': 'application/zip',
};

/// Owns attachment state and validation. Call [dispose] when no longer needed.
/// Sets and lists exposed publicly are immutable snapshots.
class AttachmentFlowController extends ChangeNotifier {
  AttachmentFlowController({
    AttachmentFlowConfig? config,
    this.picker,
    this.uploadAdapter,
    this.uploadConcurrency = 2,
    this.uploadMaxAttempts = 3,
    this.uploadSnapshotMaxBytes = 16 * 1024 * 1024,
    AttachmentCompressor? compressor,
    CompressionOptions? compressionOptions,
    this.retainOriginalOnCompressionFailure = false,
    AttachmentRecoveryManager? recoveryManager,
  }) : config = config ?? AttachmentFlowConfig(),
       compressor = compressor ?? const DartImageCompressor(),
       compressionOptions = compressionOptions ?? CompressionOptions() {
    RangeError.checkValueInInterval(uploadConcurrency, 1, kIsWeb ? 2 : 4);
    RangeError.checkValueInInterval(
      uploadSnapshotMaxBytes,
      1,
      32 * 1024 * 1024,
    );
    RangeError.checkValueInInterval(uploadMaxAttempts, 1, 5);
    if (recoveryManager != null) {
      _recovery = AttachmentCheckpointCoordinator(
        manager: recoveryManager,
        records: _recoveryRecords,
      );
    }
  }
  AttachmentCheckpointCoordinator? _recovery;

  /// Optional recovery lifecycle. Inspect and explicitly review before uploading.
  AttachmentCheckpointCoordinator? get recovery => _recovery;
  String? _checkpointKey;
  Future<bool>? _checkpointWrite;
  Iterable<AttachmentRecoveryRecord> _recoveryRecords() => _items.map(
    (item) => AttachmentRecoveryRecord.fromItem(
      item,
      uploadOperationId: item.uploadOperationId,
      uploadAttempt: item.uploadAttempt,
    ),
  );
  Future<bool> _persistRecovery({bool force = false}) {
    final coordinator = _recovery;
    if (coordinator == null) {
      return Future<bool>.value(true);
    }
    if (coordinator.state != AttachmentCheckpointState.active) {
      return Future<bool>.value(false);
    }
    try {
      final key = jsonEncode(
        _recoveryRecords()
            .map((record) => record.toJson())
            .toList(growable: false),
      );
      if (!force && key == _checkpointKey && _checkpointWrite != null) {
        return _checkpointWrite!;
      }
      _checkpointKey = key;
      final write = coordinator.checkpoint();
      _checkpointWrite = write;
      unawaited(
        write.then((saved) {
          if (!saved && identical(_checkpointWrite, write)) {
            _checkpointKey = null;
            _checkpointWrite = null;
          }
        }),
      );
      return write;
    } catch (_) {
      return Future<bool>.value(false);
    }
  }

  /// Persist current safe metadata and wait for ordered writes before shutdown.
  Future<bool> flushRecovery() => _persistRecovery(force: true);
  final AttachmentUploadAdapter? uploadAdapter;
  final int uploadConcurrency;
  final int uploadMaxAttempts;

  /// Hard per-active-upload immutable snapshot memory limit.
  final int uploadSnapshotMaxBytes;
  late final _UploadQueue _uploadQueue = _UploadQueue(this);
  Future<AttachmentItem?> upload(String id) => _uploadQueue.enqueue(id);
  Future<AttachmentItem?> retryUpload(String id) =>
      _uploadQueue.enqueue(id, retry: true);
  Future<List<AttachmentItem?>> uploadAll() => Future.wait(
    items
        .where((item) => item.status == AttachmentStatus.ready)
        .map((item) => upload(item.id))
        .toList(),
  );
  void cancelUpload(String id) => _uploadQueue.cancel(id);
  void cancelAllUploads() => _uploadQueue.cancelAll();
  final AttachmentFlowConfig config;
  final AttachmentPicker? picker;
  final AttachmentCompressor compressor;
  final CompressionOptions compressionOptions;

  /// Explicitly permits retaining the original image on processing failure.
  /// No privacy transformation is claimed when a source is retained.
  final bool retainOriginalOnCompressionFailure;
  final List<AttachmentItem> _items = [];
  final Map<String, int> _generations = {};
  final Map<String, _ValidationWork> _activeValidations = {};
  int _sequence = 0;
  int _epoch = 0;
  bool _disposed = false;
  bool _picking = false;
  AttachmentIssue? _lastIssue;
  List<AttachmentItem> get items => List.unmodifiable(_items);
  Set<AttachmentSource> get supportedSources =>
      Set.unmodifiable(picker?.supportedSources ?? const <AttachmentSource>{});
  AttachmentIssue? get lastIssue => _lastIssue;
  int get validCount => _items
      .where(
        (i) =>
            i.status == AttachmentStatus.ready ||
            i.status == AttachmentStatus.uploaded,
      )
      .length;

  /// Includes invalid retained files; aggregate eligibility excludes invalid files.
  int get totalSize => _items.fold(0, (sum, i) => sum + i.size);
  bool get isDisposed => _disposed;
  String _id() => '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
  bool _current(String id, int generation) =>
      !_disposed && _generations[id] == generation;
  int _index(String id) => _items.indexWhere((i) => i.id == id);
  // Only committed eligible files use aggregate budget. Pending files are
  // individually bounded by maxFileSize. A final synchronous check prevents
  // two concurrent validations from both committing beyond the aggregate cap.
  int _otherEligibleSize(String id) => _items
      .where(
        (i) =>
            i.id != id &&
            i.status != AttachmentStatus.invalid &&
            i.status != AttachmentStatus.selected &&
            i.status != AttachmentStatus.validating,
      )
      .fold(0, (sum, i) => sum + i.size);

  void _cancelAllValidation() {
    for (final work in _activeValidations.values) {
      work.cancel();
    }
    _activeValidations.clear();
  }

  void _announce([AttachmentIssue? issue]) {
    if (_disposed) return;
    _lastIssue = issue;
    if (_recovery?.state == AttachmentCheckpointState.active) {
      unawaited(_persistRecovery());
    }
    notifyListeners();
  }

  bool _set(AttachmentItem item, int generation, [AttachmentIssue? issue]) {
    if (!_current(item.id, generation)) return false;
    final index = _index(item.id);
    if (index < 0) return false;
    _items[index] = item;
    _announce(issue);
    return _current(item.id, generation);
  }

  AttachmentItem _newItem(
    String id,
    AttachmentFile file,
    AttachmentSource source,
  ) => AttachmentItem(
    id: id,
    name: file.name,
    safeName: _safeName(file.name),
    extension: _extension(file.name),
    source: source,
    createdAt: DateTime.now().toUtc(),
    file: file,
    status: AttachmentStatus.validating,
    size: 0,
    mimeType: file.declaredMimeType,
  );
  AttachmentIssue? _countIssue() => _items.length >= config.maxAttachments
      ? const AttachmentIssue(
          AttachmentIssueCode.attachmentLimitReached,
          'Attachment limit reached.',
        )
      : null;
  AttachmentIssue? _sizeIssue(int size, String id) {
    if (size < config.minFileSize) {
      return const AttachmentIssue(
        AttachmentIssueCode.fileTooSmall,
        'The file is empty or below the minimum allowed size.',
      );
    }
    if (size > config.maxFileSize) {
      return const AttachmentIssue(
        AttachmentIssueCode.fileTooLarge,
        'The file exceeds the allowed size.',
      );
    }
    final total = config.maxTotalSize;
    if (total != null && size > total - _otherEligibleSize(id)) {
      return const AttachmentIssue(
        AttachmentIssueCode.totalSizeExceeded,
        'The combined attachment size exceeds the allowed limit.',
      );
    }
    return null;
  }

  bool _allowedMime(String? mimeType) {
    final allowed = config.allowedMimeTypes;
    if (allowed == null) return true;
    if (mimeType == null) return false;
    return allowed.contains(mimeType) ||
        allowed.any(
          (m) =>
              m.endsWith('/*') &&
              mimeType.startsWith(m.substring(0, m.length - 1)),
        );
  }

  AttachmentIssue? _extensionIssue(String extension) =>
      config.allowedExtensions != null &&
          !config.allowedExtensions!.contains(extension)
      ? const AttachmentIssue(
          AttachmentIssueCode.unsupportedFileType,
          'This file extension is not allowed.',
        )
      : null;

  /// Adds and validates one item. Returns null if rejected before insertion or
  /// removed/disposed while validation was in flight. Invalid items are retained.
  Future<AttachmentItem?> addAttachment(
    AttachmentFile file, {
    AttachmentSource source = AttachmentSource.programmatic,
  }) async {
    if (_disposed) return null;
    final limit = _countIssue();
    if (limit != null) {
      _announce(limit);
      return null;
    }
    final item = _newItem(_id(), file, source);
    _generations[item.id] = 0;
    _activeValidations[item.id] = _ValidationWork();
    _items.add(item);
    _announce();
    return _prepare(item, 0);
  }

  /// Registers existing remote metadata without fetching a remote URL.
  AttachmentItem? addExistingAttachment({
    required String remoteId,
    required String name,
    required int size,
    Uri? remoteUrl,
    String? mimeType,
  }) {
    if (_disposed) return null;
    final id = _id();
    final ext = _extension(name);
    final normalizedMime =
        mimeType?.trim().toLowerCase() ?? lookupMimeType(name);
    final issue =
        _countIssue() ??
        _sizeIssue(size, id) ??
        _extensionIssue(ext) ??
        (!_allowedMime(normalizedMime)
            ? const AttachmentIssue(
                AttachmentIssueCode.unsupportedFileType,
                'This media type is not allowed.',
              )
            : null);
    if (issue != null) {
      _announce(issue);
      return null;
    }
    if (remoteId.trim().isEmpty ||
        name.trim().isEmpty ||
        (remoteUrl != null &&
            (remoteUrl.scheme != 'https' ||
                !remoteUrl.hasAuthority ||
                remoteUrl.host.isEmpty ||
                remoteUrl.userInfo.isNotEmpty))) {
      _announce(
        const AttachmentIssue(
          AttachmentIssueCode.inaccessibleFile,
          'Invalid remote attachment.',
        ),
      );
      return null;
    }
    if (!config.allowDuplicates && _items.any((i) => i.remoteId == remoteId)) {
      _announce(
        const AttachmentIssue(
          AttachmentIssueCode.duplicateAttachment,
          'This attachment already exists.',
        ),
      );
      return null;
    }
    final item = AttachmentItem(
      id: id,
      name: name,
      safeName: _safeName(name),
      extension: ext,
      source: AttachmentSource.remote,
      createdAt: DateTime.now().toUtc(),
      status: AttachmentStatus.uploaded,
      size: size,
      mimeType: normalizedMime,
      remoteId: remoteId,
      remoteUrl: remoteUrl,
    );
    _items.add(item);
    _generations[id] = 0;
    _announce();
    return item;
  }

  Future<AttachmentItem?> _prepare(
    AttachmentItem initial,
    int generation,
  ) async {
    if (!_current(initial.id, generation)) return null;
    final work = _activeValidations[initial.id];
    if (work == null) return null;
    var item = initial;
    try {
      while (true) {
        final file = item.file!;
        if (item.name.trim().isEmpty) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.invalidFilename,
              'The file name is empty.',
            ),
          );
        }
        final size = await work.wait(file.length());
        if (!_current(item.id, generation)) return null;
        item = item.copyWith(size: math.max(0, size));
        final issue =
            _sizeIssue(size, item.id) ?? _extensionIssue(item.extension);
        if (issue != null) throw _ValidationFailure(issue);
        // Publish known pending size, then check aggregate again at commit.
        if (!_set(item, generation)) return null;
        final head = BytesBuilder(copy: true);
        final outputBytes = item.originalFile == null
            ? null
            : BytesBuilder(copy: true);
        if (outputBytes != null && size > compressionOptions.maxInputBytes) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.compressionFailed,
              'Processed image exceeds the processing byte budget.',
            ),
          );
        }
        var actual = 0;
        Stream<List<int>> bounded() async* {
          if (!_current(item.id, generation)) throw const _Obsolete();
          final iterator = StreamIterator<List<int>>(file.openRead());
          work.iterator = iterator;
          try {
            while (await iterator.moveNext()) {
              if (!_current(item.id, generation)) throw const _Obsolete();
              final chunk = iterator.current;
              if (chunk.length > config.maxFileSize - actual) {
                throw const _ValidationFailure(
                  AttachmentIssue(
                    AttachmentIssueCode.fileTooLarge,
                    'File grew beyond its size limit.',
                  ),
                );
              }
              actual += chunk.length;
              if (actual > size) {
                throw StateError('The file changed during validation.');
              }
              if (head.length < 512) {
                final take = math.min(512 - head.length, chunk.length);
                head.add(chunk.take(take).toList(growable: false));
              }
              outputBytes?.add(chunk);
              yield chunk;
            }
            if (!_current(item.id, generation)) throw const _Obsolete();
            if (actual != size) {
              throw StateError('The file changed during validation.');
            }
          } finally {
            work.closeStream();
          }
        }

        final digest = (await work.wait(sha256.bind(bounded()).first))
            .toString();
        if (!_current(item.id, generation)) return null;
        final header = head.takeBytes();
        final sniffed = lookupMimeType('file', headerBytes: header);
        final expected = _strictSignatures[item.extension];
        final inferred = lookupMimeType(item.name, headerBytes: header);
        final namedType = lookupMimeType(item.name);
        final container = _compatibleContainer(item.extension, sniffed);
        if (sniffed != null &&
            namedType != null &&
            namedType != sniffed &&
            !container) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.mimeMismatch,
              'File contents do not match the extension.',
            ),
          );
        }
        if (expected != null && sniffed != expected) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.mimeMismatch,
              'File contents do not match the extension.',
            ),
          );
        }
        final declared = file.declaredMimeType
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        if (sniffed != null &&
            declared != null &&
            declared.isNotEmpty &&
            declared != 'application/octet-stream' &&
            declared != sniffed &&
            !container) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.mimeMismatch,
              'File contents do not match the declared type.',
            ),
          );
        }
        final mimeType =
            expected ??
            (container
                ? namedType ?? inferred
                : sniffed ?? inferred ?? declared);
        item = item.copyWith(mimeType: mimeType, fingerprint: digest);
        if (!_allowedMime(mimeType)) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.unsupportedFileType,
              'This media type is not allowed.',
            ),
          );
        }
        if (!config.allowDuplicates &&
            _items.any(
              (i) =>
                  i.id != item.id &&
                  i.status != AttachmentStatus.invalid &&
                  (i.fingerprint == digest ||
                      i.originalFingerprint == digest ||
                      (item.originalFingerprint != null &&
                          (i.fingerprint == item.originalFingerprint ||
                              i.originalFingerprint ==
                                  item.originalFingerprint))),
            )) {
          throw const _ValidationFailure(
            AttachmentIssue(
              AttachmentIssueCode.duplicateAttachment,
              'This file is already attached.',
            ),
          );
        }
        if (compressionOptions.enabled &&
            item.compressionResult == null &&
            mimeType != null &&
            mimeType.startsWith('image/')) {
          final original = item;
          item = item.copyWith(status: AttachmentStatus.compressing);
          if (!_set(item, generation)) return null;
          CompressionResult result;
          try {
            result = await work.wait(
              compressor.compress(file, compressionOptions),
            );
          } on _Obsolete {
            rethrow;
          } catch (_) {
            result = CompressionResult(
              file: file,
              outcome: CompressionOutcome.invalid,
              originalSize: size,
              processedSize: size,
              message: 'Image processing failed.',
            );
          }
          if (!_current(item.id, generation)) return null;
          if (result.outcome == CompressionOutcome.compressed ||
              (result.outcome == CompressionOutcome.targetNotMet &&
                  !identical(result.file, file))) {
            if (identical(result.file, file) ||
                (compressionOptions.stripMetadata && !result.metadataRemoved)) {
              result = CompressionResult(
                file: file,
                outcome: CompressionOutcome.invalid,
                originalSize: size,
                processedSize: size,
                message:
                    'Image processing did not deliver the required output.',
              );
            } else {
              final processed = result.file;
              item = AttachmentItem(
                id: original.id,
                name: processed.name,
                safeName: _safeName(processed.name),
                extension: _extension(processed.name),
                file: processed,
                source: original.source,
                createdAt: original.createdAt,
                status: AttachmentStatus.validating,
                size: 0,
                mimeType: processed.declaredMimeType,
                originalFile: file,
                originalSize: size,
                originalFingerprint: digest,
                compressionResult: result,
              );
              if (!_set(item, generation)) return null;
              // Run the same validation again on the actual output, not the
              // compressor's reported metadata or size.
              continue;
            }
          }
          item = original.copyWith(compressionResult: result);
          final unchangedAllowed =
              (result.outcome == CompressionOutcome.unchanged ||
                  result.outcome == CompressionOutcome.targetNotMet) &&
              identical(result.file, file) &&
              !compressionOptions.stripMetadata;
          if (!unchangedAllowed && !retainOriginalOnCompressionFailure) {
            throw const _ValidationFailure(
              AttachmentIssue(
                AttachmentIssueCode.compressionFailed,
                'Image processing was not completed.',
              ),
            );
          }
          // Keep the actual original as the active file on an explicit fallback.
          if (!identical(result.file, file) || result.metadataRemoved) {
            item = original.copyWith(
              compressionResult: CompressionResult(
                file: file,
                outcome: CompressionOutcome.invalid,
                originalSize: size,
                processedSize: size,
                message: 'Original retained after processing failure.',
              ),
            );
          }
        }
        if (outputBytes != null) {
          final result = item.compressionResult!;
          final dimensions = validatedCompressionDimensions(
            outputBytes.takeBytes(),
            compressionOptions,
          );
          if (dimensions == null ||
              mimeType == null ||
              !const {
                'image/jpeg',
                'image/png',
                'image/webp',
              }.contains(mimeType)) {
            throw const _ValidationFailure(
              AttachmentIssue(
                AttachmentIssueCode.compressionFailed,
                'Processed output is not a supported bounded image.',
              ),
            );
          }
          final target = compressionOptions.targetMaxBytes;
          final targetMet = target == null ? null : size <= target;
          item = item.copyWith(
            compressionResult: CompressionResult(
              file: file,
              outcome: targetMet == false
                  ? CompressionOutcome.targetNotMet
                  : CompressionOutcome.compressed,
              originalSize: item.originalSize,
              processedSize: size,
              width: dimensions.$1,
              height: dimensions.$2,
              targetMet: targetMet,
              metadataRemoved: result.metadataRemoved,
              message: targetMet == false
                  ? 'Target size was not met within the processing budget.'
                  : result.message,
              quality: result.quality,
            ),
          );
        }
        final finalSizeIssue = _sizeIssue(size, item.id);
        if (finalSizeIssue != null) throw _ValidationFailure(finalSizeIssue);
        item = item.copyWith(status: AttachmentStatus.ready);
        return _set(item, generation) ? item : null;
      }
    } on _Obsolete {
      return null;
    } on _ValidationFailure catch (e) {
      item = item.copyWith(status: AttachmentStatus.invalid, issues: [e.issue]);
      return _set(item, generation, e.issue) ? item : null;
    } catch (_) {
      const issue = AttachmentIssue(
        AttachmentIssueCode.inaccessibleFile,
        'The file could not be read. Select it again.',
      );
      item = item.copyWith(status: AttachmentStatus.invalid, issues: [issue]);
      return _set(item, generation, issue) ? item : null;
    } finally {
      if (identical(_activeValidations[item.id], work)) {
        _activeValidations.remove(item.id);
      }
      work.cancel();
    }
  }

  /// Replaces one item's generation; stale validation callbacks are ignored.
  Future<AttachmentItem?> replaceAttachment(
    String id,
    AttachmentFile file, {
    AttachmentSource? source,
  }) async {
    if (_disposed) return null;
    final index = _index(id);
    if (index < 0) return null;
    final old = _items[index];
    _uploadQueue.detach(id);
    final generation = (_generations[id] ?? 0) + 1;
    _generations[id] = generation;
    _activeValidations.remove(id)?.cancel();
    _activeValidations[id] = _ValidationWork();
    final item = _newItem(
      id,
      file,
      source ??
          (old.source == AttachmentSource.remote
              ? AttachmentSource.programmatic
              : old.source),
    );
    _items[index] = item;
    _announce();
    return _prepare(item, generation);
  }

  /// Removes the record, never its original data source.
  void removeAttachment(String id) {
    if (_disposed) return;
    final index = _index(id);
    if (index >= 0) {
      _uploadQueue.detach(id);
      _generations.remove(id);
      _activeValidations.remove(id)?.cancel();
      _items.removeAt(index);
      _announce();
    }
  }

  /// Reorders using Flutter ReorderableListView's destination index convention.
  void reorderAttachments(int oldIndex, int newIndex) {
    if (_disposed) return;
    RangeError.checkValidIndex(oldIndex, _items, 'oldIndex');
    RangeError.checkValueInInterval(newIndex, 0, _items.length, 'newIndex');
    if (newIndex > oldIndex) newIndex--;
    if (oldIndex != newIndex) {
      final item = _items.removeAt(oldIndex);
      _items.insert(newIndex, item);
      _announce();
    }
  }

  /// Clears records and cancels in-flight selection results by generation.
  void clearAttachments() {
    if (_disposed) return;
    _epoch++;
    _generations.clear();
    _uploadQueue.detachAll();
    _cancelAllValidation();
    _items.clear();
    _announce();
  }

  /// Invokes a configured picker. A canceled picker leaves attachment state intact.
  Future<List<AttachmentItem>> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) async {
    if (_disposed || _picking) return const [];
    final service = picker;
    if (service == null || !service.supportedSources.contains(source)) {
      _announce(
        const AttachmentIssue(
          AttachmentIssueCode.sourceUnavailable,
          'This attachment source is unavailable.',
        ),
      );
      return const [];
    }
    final limit = _countIssue();
    if (limit != null) {
      _announce(limit);
      return const [];
    }
    final epoch = _epoch;
    _picking = true;
    try {
      final files = await service.pick(source, allowMultiple: allowMultiple);
      if (_disposed || epoch != _epoch || files == null || files.isEmpty) {
        return const [];
      }
      final added = <AttachmentItem>[];
      for (final file in allowMultiple ? files : files.take(1)) {
        if (_disposed || epoch != _epoch) break;
        final result = await addAttachment(file, source: source);
        if (result != null) added.add(result);
        if (_items.length >= config.maxAttachments) break;
      }
      if (_disposed || epoch != _epoch) return const [];
      return List.unmodifiable(
        added.where((item) => _items.any((live) => identical(live, item))),
      );
    } on PlatformException catch (e) {
      if (!_disposed && epoch == _epoch) {
        final code = e.code.toLowerCase();
        if (code.contains('permission') ||
            code.contains('denied') ||
            code.contains('access')) {
          _announce(
            const AttachmentIssue(
              AttachmentIssueCode.permissionDenied,
              'Permission to select files was denied.',
            ),
          );
        } else {
          _announce(
            const AttachmentIssue(
              AttachmentIssueCode.sourceUnavailable,
              'Unable to open the attachment source.',
            ),
          );
        }
      }
      return const [];
    } catch (_) {
      if (!_disposed && epoch == _epoch) {
        _announce(
          const AttachmentIssue(
            AttachmentIssueCode.sourceUnavailable,
            'Unable to open the attachment source.',
          ),
        );
      }
      return const [];
    } finally {
      _picking = false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _recovery?.close();
    _epoch++;
    _generations.clear();
    _uploadQueue.detachAll();
    _cancelAllValidation();
    _items.clear();
    super.dispose();
  }
}
