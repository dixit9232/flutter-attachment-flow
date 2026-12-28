@TestOn('browser')
library;

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web filesystem store is explicitly unavailable', () {
    expect(FileAttachmentPersistenceStore.isSupported, isFalse);
    expect(
      () => FileAttachmentPersistenceStore(directoryPath: '/ignored'),
      throwsUnsupportedError,
    );
  });
}
