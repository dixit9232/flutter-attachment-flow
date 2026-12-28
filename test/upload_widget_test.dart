import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

class _Adapter implements AttachmentUploadAdapter {
  _Adapter({this.supportsCancellation = true, this.supportsProgress = true});
  @override
  final bool supportsCancellation;
  @override
  final bool supportsProgress;
  @override
  final bool supportsIdempotency = false;
  final calls = <_Call>[];
  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) {
    final c = _Call(cancellation, onProgress);
    calls.add(c);
    return c.result.future;
  }
}

class _Call {
  _Call(this.cancellation, this.progress);
  final UploadCancellation cancellation;
  final void Function(UploadProgress) progress;
  final result = Completer<UploadResult>();
  void succeed() => result.complete(UploadResult(remoteId: 'mock-receipt'));
}

Widget _page(AttachmentFlowController c, {bool readOnly = false}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AttachmentFlow(controller: c, readOnly: readOnly),
        ),
      ),
    );
Finder _button(String tooltip) =>
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tooltip);
Future<void> _add(WidgetTester t, AttachmentFlowController c) async {
  await t.runAsync(() async {
    await c.addAttachment(
      AttachmentFile.fromBytes(
        Uint8List.fromList([1, 2, 3]),
        name: 'sample.txt',
        mimeType: 'text/plain',
      ),
    );
  });
}

Future<void> _start(
  WidgetTester t,
  _Adapter a,
  AttachmentFlowController c,
) async {
  await _add(t, c);
  expect(c.items.single.status, AttachmentStatus.ready);
  await t.pumpWidget(_page(c));
  expect(_button('Upload'), findsOneWidget);
  await t.tap(_button('Upload'));
  await t.runAsync(() async {
    for (var i = 0; i < 100 && a.calls.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await t.pump();
  expect(a.calls, hasLength(1));
}

Iterable<LinearProgressIndicator> _bars(WidgetTester t) =>
    t.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
void main() {
  testWidgets('batch upload and queued cancellation remain available', (
    t,
  ) async {
    final a = _Adapter(supportsCancellation: false);
    final c = AttachmentFlowController(
      uploadAdapter: a,
      uploadConcurrency: 1,
      uploadMaxAttempts: 1,
    );
    addTearDown(c.dispose);
    await _add(t, c);
    await t.runAsync(() async {
      await c.addAttachment(
        AttachmentFile.fromBytes(
          Uint8List.fromList([4, 5, 6]),
          name: 'second.txt',
          mimeType: 'text/plain',
        ),
      );
    });
    await t.pumpWidget(_page(c));
    expect(find.text('Upload all'), findsOneWidget);
    await t.tap(find.text('Upload all'));
    await t.pump();
    expect(
      c.items.where((i) => i.status == AttachmentStatus.queued),
      hasLength(1),
    );
    expect(find.text('Cancel uploads'), findsOneWidget);
    await t.tap(find.text('Cancel uploads'));
    await t.pump();
    expect(
      c.items.where((i) => i.status == AttachmentStatus.cancelled),
      hasLength(1),
    );
    expect(a.calls, hasLength(1));
    a.calls.single.succeed();
    await t.pump();
    await t.pump();
    expect(
      c.items.where((i) => i.status == AttachmentStatus.uploaded),
      hasLength(1),
    );
  });
  testWidgets('byte progress and 100 percent awaiting response', (t) async {
    final a = _Adapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadMaxAttempts: 1);
    addTearDown(c.dispose);
    await _start(t, a, c);
    final call = a.calls.single;
    call.progress(const UploadProgress(sent: 1, total: 3));
    await t.pump();
    expect(_bars(t).any((b) => b.value == 1 / 3), isTrue);
    call.progress(const UploadProgress(sent: 3, total: 3));
    await t.pump();
    expect(
      find.textContaining('Awaiting server response'),
      findsAtLeastNWidgets(1),
    );
    expect(c.items.single.status, AttachmentStatus.uploading);
    call.succeed();
    await t.pump();
    await t.pump();
    expect(c.items.single.status, AttachmentStatus.uploaded);
    expect(_button('Cancel upload'), findsNothing);
  });
  testWidgets('unknown progress and unsupported cancellation', (t) async {
    final a = _Adapter(supportsProgress: false, supportsCancellation: false);
    final c = AttachmentFlowController(uploadAdapter: a, uploadMaxAttempts: 1);
    addTearDown(c.dispose);
    await _start(t, a, c);
    expect(_bars(t).any((b) => b.value == null), isTrue);
    expect(_button('Cancel upload'), findsNothing);
    a.calls.single.succeed();
    await t.pump();
    await t.pump();
    expect(c.items.single.status, AttachmentStatus.uploaded);
  });
  testWidgets('supported cancellation guards late result', (t) async {
    final a = _Adapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadMaxAttempts: 1);
    addTearDown(c.dispose);
    await _start(t, a, c);
    final call = a.calls.single;
    await t.tap(_button('Cancel upload'));
    await t.pump();
    expect(call.cancellation.isCancelled, isTrue);
    call.succeed();
    await t.pump();
    await t.pump();
    expect(c.items.single.status, AttachmentStatus.cancelled);
  });
  for (final unknown in [false, true]) {
    testWidgets('retry action depends on certainty ($unknown)', (t) async {
      final a = _Adapter();
      final c = AttachmentFlowController(
        uploadAdapter: a,
        uploadMaxAttempts: 1,
      );
      addTearDown(c.dispose);
      await _start(t, a, c);
      a.calls.single.result.completeError(
        UploadFailure(
          kind: UploadFailureKind.network,
          message: 'Simulated interruption',
          retryable: true,
          outcomeUnknown: unknown,
        ),
      );
      await t.pump();
      await t.pump();
      expect(c.items.single.status, AttachmentStatus.failed);
      expect(_button('Retry upload'), unknown ? findsNothing : findsOneWidget);
    });
  }
  testWidgets('read-only revokes captured upload action', (t) async {
    final a = _Adapter();
    final c = AttachmentFlowController(uploadAdapter: a, uploadMaxAttempts: 1);
    addTearDown(c.dispose);
    await _add(t, c);
    expect(c.items.single.status, AttachmentStatus.ready);
    await t.pumpWidget(_page(c));
    final stale = t.widget<IconButton>(_button('Upload')).onPressed!;
    await t.pumpWidget(_page(c, readOnly: true));
    expect(_button('Upload'), findsNothing);
    stale();
    await t.pump();
    expect(a.calls, isEmpty);
    expect(c.items.single.status, AttachmentStatus.ready);
  });
}
