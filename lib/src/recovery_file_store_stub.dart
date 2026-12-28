import 'recovery.dart';

const isSupported = false;
AttachmentPersistenceStore createStore(
  String directoryPath,
  String scope,
  int maxBytes,
  int maxRecords,
) => throw UnsupportedError(
  'File persistence is unavailable on this platform. Supply an AttachmentPersistenceStore instead.',
);
