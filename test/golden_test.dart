import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

const _runGoldens = bool.fromEnvironment('RUN_GOLDENS');
const _boundary = ValueKey('attachment-golden');

class _GoldenPicker implements AttachmentPicker {
  @override
  Set<AttachmentSource> get supportedSources => {
    AttachmentSource.documents,
    AttachmentSource.gallery,
  };
  @override
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) async => null;
}

AttachmentFile _fixture(int number) => AttachmentFile.fromBytes(
  Uint8List.fromList(utf8.encode('Synthetic attachment $number')),
  name: 'file-$number.txt',
  mimeType: 'text/plain',
);
Future<AttachmentFlowController> _controller(int count) async {
  final value = AttachmentFlowController(picker: _GoldenPicker());
  addTearDown(value.dispose);
  for (var i = 1; i <= count; i++) {
    await value.addAttachment(_fixture(i));
  }
  expect(
    value.items.every((item) => item.status == AttachmentStatus.ready),
    isTrue,
  );
  return value;
}

Future<void> _render(
  WidgetTester tester,
  Widget widget, {
  required Size size,
  Brightness brightness = Brightness.light,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en', 'US'),
      theme: ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorSchemeSeed: const Color(0xff176c68),
        fontFamily: 'Ahem',
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: _boundary,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Directionality(
              textDirection: direction,
              child: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  devicePixelRatio: 1,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: widget,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _golden(String name) =>
    expectLater(find.byKey(_boundary), matchesGoldenFile('goldens/$name.png'));

class _GoldenUpload implements AttachmentUploadAdapter {
  final started = Completer<void>();
  final done = Completer<UploadResult>();
  late void Function(UploadProgress) report;
  late int length;
  @override
  bool get supportsCancellation => true;
  @override
  bool get supportsProgress => true;
  @override
  bool get supportsIdempotency => false;
  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) {
    length = request.length;
    report = onProgress;
    started.complete();
    return done.future;
  }
}

void main() {
  testWidgets('upload progress and receipt goldens', (tester) async {
    final a = _GoldenUpload();
    final c = AttachmentFlowController(uploadAdapter: a, uploadMaxAttempts: 1);
    addTearDown(c.dispose);
    await tester.runAsync(() => c.addAttachment(_fixture(21)));
    await _render(
      tester,
      AttachmentFlow(controller: c),
      size: const Size(440, 900),
    );
    final pending = c.upload(c.items.first.id);
    await tester.pump();
    if (!a.started.isCompleted) {
      await tester.runAsync(
        () => a.started.future.timeout(const Duration(seconds: 3)),
      );
    }
    a.report(UploadProgress(sent: a.length ~/ 2, total: a.length));
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.items.first.status, AttachmentStatus.uploading);
    await _golden('upload_progress');
    a.done.complete(UploadResult(remoteId: 'golden-receipt'));
    await pending;
    await tester.pumpAndSettle();
    expect(c.items.first.status, AttachmentStatus.uploaded);
    await _golden('upload_success');
  }, skip: !_runGoldens);

  testWidgets('empty light mobile', (tester) async {
    final c = await _controller(0);
    await _render(
      tester,
      AttachmentFlow(controller: c),
      size: const Size(390, 600),
    );
    await _golden('empty_light_mobile');
  }, skip: !_runGoldens);
  testWidgets('populated light list', (tester) async {
    final c = await _controller(2);
    await _render(
      tester,
      AttachmentFlow(controller: c),
      size: const Size(440, 900),
    );
    await _golden('list_light_mobile');
  }, skip: !_runGoldens);
  testWidgets('dark populated grid', (tester) async {
    final c = await _controller(3);
    await _render(
      tester,
      AttachmentFlow(controller: c, layout: AttachmentFlowLayout.grid),
      size: const Size(780, 850),
      brightness: Brightness.dark,
    );
    await _golden('grid_dark');
  }, skip: !_runGoldens);
  testWidgets('narrow RTL enlarged text', (tester) async {
    final c = await _controller(1);
    await _render(
      tester,
      AttachmentFlow(controller: c),
      size: const Size(320, 960),
      textScale: 1.4,
      direction: TextDirection.rtl,
    );
    await _golden('narrow_rtl_large_font');
  }, skip: !_runGoldens);
  testWidgets('wide desktop grid', (tester) async {
    final c = await _controller(4);
    await _render(
      tester,
      AttachmentFlow(controller: c, layout: AttachmentFlowLayout.grid),
      size: const Size(1100, 760),
    );
    await _golden('grid_desktop');
  }, skip: !_runGoldens);
  testWidgets('horizontal populated layout', (tester) async {
    final c = await _controller(3);
    await _render(
      tester,
      AttachmentFlow(controller: c, layout: AttachmentFlowLayout.horizontal),
      size: const Size(760, 620),
    );
    await _golden('horizontal');
  }, skip: !_runGoldens);
  testWidgets('invalid state and form error', (tester) async {
    final c = AttachmentFlowController(
      config: AttachmentFlowConfig(maxFileSize: 1),
    );
    addTearDown(c.dispose);
    await c.addAttachment(_fixture(14));
    final key = GlobalKey<FormState>();
    await _render(
      tester,
      Form(
        key: key,
        child: AttachmentFlowFormField(controller: c, minAttachments: 1),
      ),
      size: const Size(440, 850),
    );
    expect(key.currentState!.validate(), false);
    await tester.pumpAndSettle();
    await _golden('invalid_form_error');
  }, skip: !_runGoldens);
}
