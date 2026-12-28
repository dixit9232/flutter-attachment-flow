@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mime/mime.dart';

UploadRequest _request({int length = 3, Stream<List<int>> Function()? open}) =>
    UploadRequest(
      attachmentId: 'a',
      operationId: 'abcd1234',
      filename: 'test.txt',
      attempt: 1,
      length: length,
      mimeType: 'text/plain',
      openRead: open ?? () => Stream.value([65, 66, 67]),
    );

void main() {
  late HttpServer server;
  late Uri endpoint;
  late RestAttachmentUploadAdapter adapter;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    endpoint = Uri.parse('http://127.0.0.1:${server.port}/upload');
    adapter = RestAttachmentUploadAdapter(
      endpoint: endpoint,
      allowLoopbackHttp: true,
      supportsIdempotency: true,
      fields: {'category': 'test'},
    );
  });
  tearDown(() async {
    adapter.close();
    await server.close(force: true);
  });
  test('actual multipart sends bytes and stable idempotency header', () async {
    final seen = Completer<List<String>>();
    server.listen((request) async {
      final boundary = request.headers.contentType!.parameters['boundary']!;
      final parts = <String>[];
      await for (final part in MimeMultipartTransformer(
        boundary,
      ).bind(request)) {
        final value = await utf8.decoder.bind(part).join();
        parts.add(part.headers['content-disposition']!);
        parts.add(value);
      }
      parts.add(request.headers.value('idempotency-key')!);
      seen.complete(parts);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        '{"id":"remote","url":"https://example.test/file"}',
      );
      await request.response.close();
    });
    final result = await adapter.upload(
      _request(),
      UploadCancellation(),
      (_) {},
    );
    expect(result.remoteId, 'remote');
    expect(result.remoteUrl!.scheme, 'https');
    final parts = await seen.future;
    expect(parts, contains('ABC'));
    expect(parts, contains('test'));
    expect(parts, contains('abcd1234'));
    expect(parts.any((v) => v.contains('filename="test.txt"')), isTrue);
  });
  for (final status in [401, 403, 413, 415, 429, 503, 202]) {
    test('maps HTTP $status safely', () async {
      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = status;
        if (status == 429 || status == 503) {
          request.response.headers.set('Retry-After', '7');
        }
        request.response.write('{"secret":"do-not-expose"}');
        await request.response.close();
      });
      final expected = switch (status) {
        401 => UploadFailureKind.unauthorized,
        403 => UploadFailureKind.forbidden,
        413 => UploadFailureKind.tooLarge,
        415 => UploadFailureKind.unsupportedType,
        429 => UploadFailureKind.rateLimited,
        503 => UploadFailureKind.server,
        _ => UploadFailureKind.invalidResponse,
      };
      try {
        await adapter.upload(_request(), UploadCancellation(), (_) {});
        fail('Expected typed upload failure');
      } on UploadFailure catch (error) {
        expect(error.kind, expected);
        expect(error.message, isNot(contains('do-not-expose')));
        if (status == 429 || status == 503) {
          expect(error.retryAfter, const Duration(seconds: 7));
          expect(error.outcomeUnknown, isTrue);
        }
      }
    });
  }
  test('insecure and malformed endpoints rejected', () {
    for (final link in [
      'http://example.test/upload',
      'http://localhost.evil/upload',
      'https://user@example.test/upload',
      'https://example.test/upload#fragment',
    ]) {
      expect(
        () => RestAttachmentUploadAdapter(
          endpoint: Uri.parse(link),
          allowLoopbackHttp: true,
        ),
        throwsArgumentError,
      );
    }
    expect(
      () => RestAttachmentUploadAdapter(endpoint: endpoint),
      throwsArgumentError,
    );
  });
  test('native redirect not followed', () async {
    var hits = 0;
    server.listen((request) async {
      hits++;
      await request.drain<void>();
      request.response.statusCode = 307;
      request.response.headers.set('location', '/unexpected');
      await request.response.close();
    });
    await expectLater(
      adapter.upload(_request(), UploadCancellation(), (_) {}),
      throwsA(isA<UploadFailure>()),
    );
    expect(hits, 1);
  });
  test('cancel before upload does not contact server', () async {
    var hits = 0;
    server.listen((request) {
      hits++;
      unawaited(request.response.close());
    });
    final token = UploadCancellation()..cancel();
    await expectLater(
      adapter.upload(_request(), token, (_) {}),
      throwsA(isA<UploadFailure>()),
    );
    expect(hits, 0);
  });

  test(
    'malformed successful result is rejected without exposing response',
    () async {
      server.listen((request) async {
        await request.drain<void>();
        request.response.write('{"id":"","secret":"hidden"}');
        await request.response.close();
      });
      await expectLater(
        adapter.upload(_request(), UploadCancellation(), (_) {}),
        throwsA(
          isA<UploadFailure>()
              .having((x) => x.kind, 'kind', UploadFailureKind.invalidResponse)
              .having((x) => x.outcomeUnknown, 'unknown', isTrue),
        ),
      );
    },
  );
  test('response size bound rejects oversized success', () async {
    adapter.close();
    adapter = RestAttachmentUploadAdapter(
      endpoint: endpoint,
      allowLoopbackHttp: true,
      maxResponseBytes: 4,
    );
    server.listen((request) async {
      await request.drain<void>();
      request.response.write('{"id":"remote"}');
      await request.response.close();
    });
    await expectLater(
      adapter.upload(_request(), UploadCancellation(), (_) {}),
      throwsA(
        isA<UploadFailure>().having(
          (x) => x.kind,
          'kind',
          UploadFailureKind.invalidResponse,
        ),
      ),
    );
  });
  test(
    'cancel stalled source settles transfer and cancels subscription',
    () async {
      final listening = Completer<void>();
      final stopped = Completer<void>();
      final source = StreamController<List<int>>(
        onListen: () => listening.complete(),
        onCancel: () => stopped.complete(),
      );
      server.listen((request) async {
        try {
          await request.drain<void>();
          await request.response.close();
        } catch (_) {}
      });
      final token = UploadCancellation();
      final future = adapter.upload(
        _request(open: () => source.stream),
        token,
        (_) {},
      );
      final check = expectLater(future, throwsA(isA<UploadFailure>()));
      await listening.future.timeout(const Duration(seconds: 2));
      token.cancel();
      await check.timeout(const Duration(seconds: 2));
      await stopped.future.timeout(const Duration(seconds: 2));
      unawaited(source.close());
    },
  );
}
