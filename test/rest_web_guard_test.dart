@TestOn('browser')
library;

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('closed browser REST adapter rejects before stream opens', () async {
    final adapter = RestAttachmentUploadAdapter(
      endpoint: Uri.parse('https://example.invalid/upload'),
    );
    addTearDown(adapter.close);
    adapter.close();
    var opened = false;
    final request = UploadRequest(
      attachmentId: 'a',
      operationId: 'abc',
      filename: 'a.txt',
      attempt: 1,
      length: 1,
      openRead: () {
        opened = true;
        return Stream.value([65]);
      },
    );
    await expectLater(
      adapter.upload(request, UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (x) => x.kind,
          'kind',
          UploadFailureKind.unsupported,
        ),
      ),
    );
    expect(opened, isFalse);
  });
}
