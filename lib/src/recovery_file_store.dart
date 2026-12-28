import 'recovery.dart';
import 'recovery_file_store_stub.dart'
    if (dart.library.io) 'recovery_file_store_io.dart'
    as platform;

/// Optional metadata-only filesystem store. Use an existing app-private absolute
/// directory, one writer per directory/scope. This is not encrypted storage.
/// Browser apps must supply their own [AttachmentPersistenceStore].
final class FileAttachmentPersistenceStore
    implements AttachmentPersistenceStore {
  FileAttachmentPersistenceStore({
    required String directoryPath,
    String scope = 'default',
    int maxBytes = 2 * 1024 * 1024,
    int maxRecords = 1000,
  }) : _delegate = platform.createStore(
         directoryPath,
         scope,
         maxBytes,
         maxRecords,
       );
  static bool get isSupported => platform.isSupported;
  final AttachmentPersistenceStore _delegate;
  @override
  Future<String?> load() => _delegate.load();
  @override
  Future<void> save(String snapshot) => _delegate.save(snapshot);
  @override
  Future<void> delete() => _delegate.delete();
}
