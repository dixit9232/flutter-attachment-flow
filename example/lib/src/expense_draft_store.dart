import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:path_provider/path_provider.dart';

/// Use one app-scoped store for Expense Tracker, including when its route is
/// closed and reopened. The browser uses the in-memory example store.
class ExpenseDraftStore implements AttachmentPersistenceStore {
  late final Future<AttachmentPersistenceStore> _store = _open();

  Future<AttachmentPersistenceStore> _open() async {
    if (!FileAttachmentPersistenceStore.isSupported) {
      return MemoryAttachmentPersistenceStore();
    }
    final directory = await getApplicationSupportDirectory();
    return FileAttachmentPersistenceStore(
      directoryPath: directory.path,
      scope: 'expense-draft',
      maxRecords: 5,
    );
  }

  @override
  Future<String?> load() async => (await _store).load();

  @override
  Future<void> save(String snapshot) async => (await _store).save(snapshot);

  @override
  Future<void> delete() async => (await _store).delete();
}
