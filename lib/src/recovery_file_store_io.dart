import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'recovery.dart';

const isSupported = true;
AttachmentPersistenceStore createStore(
  String directoryPath,
  String scope,
  int maxBytes,
  int maxRecords,
) => _FileStore(directoryPath, scope, maxBytes, maxRecords);

final class _FileStore implements AttachmentPersistenceStore {
  _FileStore(
    String directoryPath,
    this._scope,
    this._maxBytes,
    this._maxRecords,
  ) : _directory = Directory(directoryPath) {
    if (directoryPath.isEmpty || !_directory.isAbsolute) {
      throw ArgumentError('Use an absolute app-private directory path.');
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(_scope)) {
      throw ArgumentError('Invalid recovery scope.');
    }
    if (_maxBytes < 1 ||
        _maxBytes > 8 * 1024 * 1024 ||
        _maxRecords < 1 ||
        _maxRecords > 10000) {
      throw ArgumentError('Invalid recovery limits.');
    }
  }
  final Directory _directory;
  final String _scope;
  final int _maxBytes, _maxRecords;
  Future<void> _tail = Future<void>.value();
  File get _file => File(
    [
      _directory.path,
      'flutter-attachment-flow-$_scope.json',
    ].join(Platform.pathSeparator),
  );
  String get _stagePrefix => '.flutter-attachment-flow-$_scope-stage-';
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _checkDirectory() async {
    if (await FileSystemEntity.type(_directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException(
        'Recovery directory must exist and must not be a symbolic link.',
      );
    }
  }

  Future<FileSystemEntityType> _checkFile() async {
    final type = await FileSystemEntity.type(_file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FileSystemException('Recovery target is not a regular file.');
    }
    return type;
  }

  Future<String?> _read() async {
    await _checkDirectory();
    if (await _checkFile() == FileSystemEntityType.notFound) return null;
    final bytes = BytesBuilder(copy: true);
    await for (final chunk in _file.openRead()) {
      if (chunk.length > _maxBytes - bytes.length) {
        throw const FormatException('Recovery snapshot exceeds storage limit.');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: false);
  }

  Future<void> _cleanStages() async {
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    var count = 0;
    await for (final entity in _directory.list(followLinks: false)) {
      if (++count > 256) break;
      if (entity is! Directory ||
          !entity.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .last
              .startsWith(_stagePrefix)) {
        continue;
      }
      try {
        if (!(await entity.stat()).modified.isBefore(cutoff)) continue;
        final child = File(
          [entity.path, 'snapshot'].join(Platform.pathSeparator),
        );
        if (await FileSystemEntity.type(child.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await child.delete();
        }
        await entity.delete(recursive: false);
      } on FileSystemException {
        /* Best effort; never recursively delete unknown contents. */
      }
    }
  }

  @override
  Future<String?> load() => _serial(_read);
  @override
  Future<void> save(String snapshot) => _serial(() async {
    await _checkDirectory();
    await _checkFile();
    if (snapshot.length > _maxBytes) {
      throw const FormatException('Recovery snapshot exceeds storage limit.');
    }
    final normalized = AttachmentRecoverySnapshot.decode(
      snapshot,
      maxCharacters: _maxBytes,
      maxRecords: _maxRecords,
    ).encode();
    final bytes = utf8.encode(normalized);
    if (bytes.length > _maxBytes) {
      throw const FormatException('Recovery snapshot exceeds storage limit.');
    }
    final previous = await _read();
    if (previous != null) {
      // Never silently overwrite unsupported/corrupt persisted metadata.
      AttachmentRecoverySnapshot.decode(
        previous,
        maxCharacters: _maxBytes,
        maxRecords: _maxRecords,
      );
    }
    final stage = await _directory.createTemp(_stagePrefix);
    final stagedFile = File(
      [stage.path, 'snapshot'].join(Platform.pathSeparator),
    );
    try {
      await stagedFile.writeAsBytes(bytes, flush: true);
      await _checkFile();
      await stagedFile.rename(_file.path);
    } finally {
      try {
        if (await stagedFile.exists()) await stagedFile.delete();
        await stage.delete();
      } on FileSystemException {
        /* Best effort. */
      }
    }
    try {
      await _cleanStages();
    } on FileSystemException {
      /* Best effort. */
    }
  });
  @override
  Future<void> delete() => _serial(() async {
    await _checkDirectory();
    if (await _checkFile() == FileSystemEntityType.file) await _file.delete();
    try {
      await _cleanStages();
    } on FileSystemException {
      /* Best effort. */
    }
  });
}
