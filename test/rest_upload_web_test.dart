@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:web/web.dart' as web;

String get _host => web.window.location.hostname;
Uri _uri(String route) =>
    Uri(scheme: 'http', host: _host, port: 18765, path: '/$route');
Future<Map<String, dynamic>> _stats() async {
  final r = await web.window
      .fetch(
        _uri('stats').toString().toJS,
        web.RequestInit(
          credentials: 'omit',
          redirect: 'error',
          cache: 'no-store',
        ),
      )
      .toDart;
  return Map<String, dynamic>.from(
    jsonDecode((await r.text().toDart).toDart) as Map,
  );
}

UploadRequest _req({int? length, Stream<List<int>> Function()? openRead}) {
  final bytes = Uint8List.fromList(utf8.encode('synthetic attachment'));
  return UploadRequest(
    attachmentId: 'fixture',
    operationId: '0123456789abcdef0123456789abcdef',
    filename: 'fixture.txt',
    attempt: 1,
    length: length ?? bytes.length,
    mimeType: 'text/plain',
    openRead: openRead ?? () => Stream.value(bytes),
  );
}

RestAttachmentUploadAdapter _adapter(
  String route, {
  Duration timeout = const Duration(seconds: 5),
}) => RestAttachmentUploadAdapter(
  endpoint: _uri(route),
  headers: {'X-Fixture-Explicit': 'yes'},
  fields: {'tag': 'fixture'},
  fieldName: 'document',
  supportsIdempotency: true,
  allowLoopbackHttp: true,
  maxResponseBytes: 1024,
  timeout: timeout,
);
void main() {
  test('308 redirect never reaches the second origin', () async {
    final before = (await _stats())['/victim'] ?? 0;
    final adapter = _adapter('redirect308');
    addTearDown(adapter.close);
    await expectLater(
      adapter.upload(_req(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (f) => f.outcomeUnknown,
          'outcomeUnknown',
          isTrue,
        ),
      ),
    );
    expect((await _stats())['/victim'] ?? 0, before);
  });
  test('timeout does not claim remote failure or completion', () async {
    final adapter = _adapter(
      'stall',
      timeout: const Duration(milliseconds: 500),
    );
    addTearDown(adapter.close);
    await expectLater(
      adapter.upload(_req(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>()
            .having((f) => f.kind, 'kind', UploadFailureKind.timeout)
            .having((f) => f.outcomeUnknown, 'outcomeUnknown', isTrue),
      ),
    );
  });
  test('browser multipart omits ambient cookie and referrer, never claims progress', () async {
    expect(['127.0.0.1', 'localhost'], contains(_host));
    web.document.cookie = 'attachment_fixture=synthetic; path=/; SameSite=Lax';
    addTearDown(
      () => web.document.cookie = 'attachment_fixture=; path=/; Max-Age=0',
    );
    expect(web.document.cookie, contains('attachment_fixture=synthetic'));
    final adapter = _adapter('success');
    addTearDown(adapter.close);
    final progress = <UploadProgress>[];
    final result = await adapter.upload(
      _req(),
      UploadCancellation(),
      progress.add,
    );
    expect(result.remoteId, 'fixture-ok');
    expect(adapter.supportsProgress, isFalse);
    expect(progress, isEmpty);
  });
  test('redirect rejected without request to victim', () async {
    final before = (await _stats())['/victim'] ?? 0;
    final adapter = _adapter('redirect');
    addTearDown(adapter.close);
    await expectLater(
      adapter.upload(_req(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (f) => f.outcomeUnknown,
          'outcomeUnknown',
          isTrue,
        ),
      ),
    );
    expect((await _stats())['/victim'] ?? 0, before);
  });
  test('CORS failure is conservatively unknown', () async {
    final adapter = _adapter('nocors');
    addTearDown(adapter.close);
    await expectLater(
      adapter.upload(_req(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (f) => f.outcomeUnknown,
          'outcomeUnknown',
          isTrue,
        ),
      ),
    );
  });
  test('chunked oversized response rejected', () async {
    final adapter = _adapter('large');
    addTearDown(adapter.close);
    await expectLater(
      adapter.upload(_req(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (f) => f.outcomeUnknown,
          'outcomeUnknown',
          isTrue,
        ),
      ),
    );
  });
  test('oversize input rejected without open or remote ambiguity', () async {
    final adapter = _adapter('success');
    addTearDown(adapter.close);
    var opened = false;
    await expectLater(
      adapter.upload(
        _req(
          length: 32 * 1024 * 1024 + 1,
          openRead: () {
            opened = true;
            return const Stream.empty();
          },
        ),
        UploadCancellation(),
        (_) {},
      ),
      throwsA(
        isA<UploadFailure>()
            .having((f) => f.kind, 'kind', UploadFailureKind.tooLarge)
            .having((f) => f.outcomeUnknown, 'outcomeUnknown', isFalse),
      ),
    );
    expect(opened, isFalse);
  });
  test('in-flight cancel aborts Fetch promptly', () async {
    final adapter = _adapter('stall', timeout: const Duration(seconds: 15));
    addTearDown(adapter.close);
    final cancellation = UploadCancellation();
    final before = (await _stats())['/stall'] ?? 0;
    final pending = expectLater(
      adapter.upload(_req(), cancellation, (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (f) => f.kind,
          'kind',
          UploadFailureKind.cancelled,
        ),
      ),
    );
    var observed = false;
    for (var i = 0; i < 50; i++) {
      if (((await _stats())['/stall'] ?? 0) != before) {
        observed = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(observed, isTrue);
    cancellation.cancel();
    await pending.timeout(const Duration(seconds: 3));
  });
}
