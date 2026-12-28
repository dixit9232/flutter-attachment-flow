import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

AttachmentFile _file(String name, [int seed = 1]) => AttachmentFile.fromBytes(
  Uint8List.fromList([seed, seed + 1, seed + 2]),
  name: name,
  mimeType: 'text/plain',
);

class _Picker implements AttachmentPicker {
  _Picker(this.files);
  final List<AttachmentFile>? files;
  int calls = 0;
  bool? lastAllowMultiple;
  @override
  Set<AttachmentSource> get supportedSources => {AttachmentSource.documents};
  @override
  Future<List<AttachmentFile>?> pick(
    AttachmentSource source, {
    bool allowMultiple = true,
  }) async {
    calls++;
    lastAllowMultiple = allowMultiple;
    return files;
  }
}

Widget _page(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  testWidgets('empty state and source menu respect configured sources', (
    tester,
  ) async {
    final picker = _Picker([_file('invoice.txt')]);
    final controller = AttachmentFlowController(picker: picker);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _page(AttachmentFlow(controller: controller, allowMultiple: false)),
    );
    expect(find.text('No attachments yet'), findsOneWidget);
    await tester.tap(find.text('Add attachment'));
    await tester.pumpAndSettle();
    expect(find.text('Browse documents'), findsOneWidget);
    expect(find.text('Take photo'), findsNothing);
    await tester.tap(find.text('Browse documents'));
    await tester.pumpAndSettle();
    expect(find.text('invoice.txt'), findsOneWidget);
    expect(picker.lastAllowMultiple, false);
    expect(picker.calls, 1);
  });
  testWidgets('picker cancellation is not an attachment error', (tester) async {
    final controller = AttachmentFlowController(picker: _Picker(null));
    addTearDown(controller.dispose);
    await tester.pumpWidget(_page(AttachmentFlow(controller: controller)));
    await tester.tap(find.text('Add attachment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browse documents'));
    await tester.pumpAndSettle();
    expect(controller.items, isEmpty);
    expect(find.text('No attachments yet'), findsOneWidget);
    expect(find.text('Could not select attachment. Try again.'), findsNothing);
  });
  testWidgets('move, preview, remove and clear work through the controller', (
    tester,
  ) async {
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    await controller.addAttachment(_file('first.txt', 1));
    await controller.addAttachment(_file('second.txt', 12));
    await tester.pumpWidget(_page(AttachmentFlow(controller: controller)));
    await tester.tap(find.byTooltip('Move later').first);
    await tester.pumpAndSettle();
    expect(controller.items.first.name, 'second.txt');
    await tester.tap(find.byTooltip('Preview attachment').first);
    await tester.pumpAndSettle();
    expect(find.text('Preview unavailable'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove attachment').first);
    await tester.pumpAndSettle();
    expect(controller.items.single.name, 'first.txt');
    await tester.tap(find.text('Clear attachments'));
    await tester.pumpAndSettle();
    expect(controller.items, isEmpty);
  });
  testWidgets('read-only mode allows preview but prevents mutation', (
    tester,
  ) async {
    final controller = AttachmentFlowController(
      picker: _Picker([_file('new.txt')]),
    );
    addTearDown(controller.dispose);
    await controller.addAttachment(_file('existing.txt'));
    await tester.pumpWidget(
      _page(AttachmentFlow(controller: controller, readOnly: true)),
    );
    expect(find.byTooltip('Preview attachment'), findsOneWidget);
    expect(find.byTooltip('Remove attachment'), findsNothing);
    expect(find.text('Clear attachments'), findsNothing);
    expect(find.text('Add attachment'), findsNothing);
    expect(controller.items.single.name, 'existing.txt');
  });
  testWidgets('disabled mode prevents mutation actions', (tester) async {
    final picker = _Picker([_file('new.txt')]);
    final controller = AttachmentFlowController(picker: picker);
    addTearDown(controller.dispose);
    await controller.addAttachment(_file('existing.txt'));
    await tester.pumpWidget(
      _page(AttachmentFlow(controller: controller, enabled: false)),
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Add attachment'),
          )
          .onPressed,
      isNull,
    );
    expect(find.byTooltip('Remove attachment'), findsNothing);
    expect(find.byTooltip('Preview attachment'), findsNothing);
    expect(picker.calls, 0);
  });
  testWidgets('configured replacement replaces instead of appending', (
    tester,
  ) async {
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    await controller.addAttachment(_file('old.txt'));
    await tester.pumpWidget(
      _page(
        AttachmentFlow(
          controller: controller,
          replacementPicker: (_, _) async => _file('new.txt', 21),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Replace attachment'));
    await tester.pumpAndSettle();
    expect(controller.items.length, 1);
    expect(controller.items.single.name, 'new.txt');
  });
  testWidgets('custom builders and localized labels render', (tester) async {
    final controller = AttachmentFlowController(picker: _Picker(null));
    addTearDown(controller.dispose);
    await controller.addAttachment(_file('report.txt'));
    await tester.pumpWidget(
      _page(
        AttachmentFlow(
          controller: controller,
          labels: const AttachmentFlowLabels(add: 'Attach now'),
          tileBuilder: (_, item, actions) => Text('Custom ${item.name}'),
        ),
      ),
    );
    expect(find.text('Attach now'), findsOneWidget);
    expect(find.text('Custom report.txt'), findsOneWidget);
  });
  testWidgets('narrow responsive layouts remain usable', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 768);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    await controller.addAttachment(
      _file('long-unicode-document-filename-Δ.txt', 1),
    );
    await controller.addAttachment(_file('second.txt', 8));
    for (final layout in AttachmentFlowLayout.values) {
      await tester.pumpWidget(
        _page(AttachmentFlow(controller: controller, layout: layout)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('long-unicode-document-filename-Δ.txt'), findsOneWidget);
    }
  });
  testWidgets('form observes programmatic changes and reset', (tester) async {
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    final key = GlobalKey<FormState>();
    await tester.pumpWidget(
      _page(
        Form(
          key: key,
          child: AttachmentFlowFormField(
            controller: controller,
            minAttachments: 1,
          ),
        ),
      ),
    );
    expect(key.currentState!.validate(), false);
    await tester.pumpAndSettle();
    expect(find.text('Add the required attachments.'), findsOneWidget);
    await controller.addAttachment(_file('resume.txt'));
    await tester.pumpAndSettle();
    expect(key.currentState!.validate(), true);
    await tester.pumpAndSettle();
    expect(find.text('Add the required attachments.'), findsNothing);
    key.currentState!.reset();
    await tester.pumpAndSettle();
    expect(controller.items, isEmpty);
  });
  test('native picker advertises mobile camera only', () {
    final picker = NativeAttachmentPicker();
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(picker.supportedSources, isNot(contains(AttachmentSource.camera)));
      expect(picker.supportedSources, contains(AttachmentSource.documents));
      if (!kIsWeb) {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        expect(picker.supportedSources, contains(AttachmentSource.camera));
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
