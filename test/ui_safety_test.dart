import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:flutter_test/flutter_test.dart';

AttachmentFile _text(String name, int seed) => AttachmentFile.fromBytes(
  Uint8List.fromList([seed, seed + 1, seed + 2]),
  name: name,
  mimeType: 'text/plain',
);
Widget _page(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

// Tiny synthetic 1x1 PNG; source is generated for the test, not remote content.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  testWidgets(
    'a retained reorder callback resolves the current attachment id',
    (tester) async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      await controller.addAttachment(_text('a.txt', 1));
      await controller.addAttachment(_text('b.txt', 5));
      await controller.addAttachment(_text('c.txt', 9));
      final captured = <String, AttachmentTileActions>{};
      await tester.pumpWidget(
        _page(
          AttachmentFlow(
            controller: controller,
            tileBuilder: (_, item, actions) {
              captured[item.name] = actions;
              return Text(item.name);
            },
          ),
        ),
      );
      final stale = captured['b.txt']!.moveEarlier!;
      controller.reorderAttachments(2, 0);
      stale();
      await tester.pumpAndSettle();
      expect(controller.items.map((item) => item.name).toList(), [
        'c.txt',
        'b.txt',
        'a.txt',
      ]);
    },
  );
  testWidgets('old mutation callbacks cannot act after edit mode flips', (
    tester,
  ) async {
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    await controller.addAttachment(_text('item.txt', 1));
    AttachmentTileActions? captured;
    Widget view(bool readOnly) => _page(
      AttachmentFlow(
        controller: controller,
        readOnly: readOnly,
        tileBuilder: (_, item, actions) {
          captured = actions;
          return Text(item.name);
        },
      ),
    );
    await tester.pumpWidget(view(false));
    final stale = captured!.remove!;
    await tester.pumpWidget(view(true));
    stale();
    expect(controller.items.length, 1);
    await tester.pumpWidget(view(false));
    stale();
    expect(controller.items.length, 1);
    captured!.remove!();
    await tester.pumpAndSettle();
    expect(controller.items, isEmpty);
  });
  testWidgets(
    'delayed replacement cannot mutate after A-B-A controller switch',
    (tester) async {
      final first = AttachmentFlowController(),
          second = AttachmentFlowController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await first.addAttachment(_text('original.txt', 1));
      await second.addAttachment(_text('other.txt', 8));
      final pending = Completer<AttachmentFile?>();
      Widget view(AttachmentFlowController controller) => _page(
        AttachmentFlow(
          controller: controller,
          replacementPicker: (_, _) => pending.future,
        ),
      );
      await tester.pumpWidget(view(first));
      await tester.tap(find.byTooltip('Replace attachment'));
      await tester.pump();
      await tester.pumpWidget(view(second));
      await tester.pumpWidget(view(first));
      pending.complete(_text('stale.txt', 12));
      await tester.pumpAndSettle();
      expect(first.items.single.name, 'original.txt');
      expect(second.items.single.name, 'other.txt');
    },
  );
  testWidgets(
    'preview never renders the previous image while replacement bytes load',
    (tester) async {
      final controller = AttachmentFlowController();
      addTearDown(controller.dispose);
      await controller.addAttachment(
        AttachmentFile.fromBytes(
          _png,
          name: 'first.png',
          mimeType: 'image/png',
        ),
      );
      await tester.pumpWidget(_page(AttachmentFlow(controller: controller)));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      var delayPreview = false;
      final previewGate = Completer<void>();
      final file = AttachmentFile(
        name: 'next.png',
        mimeType: 'image/png',
        length: () async => _png.length,
        openRead: (start, end) async* {
          if (delayPreview) {
            await previewGate.future;
          }
          yield _png.sublist(start ?? 0, end ?? _png.length);
        },
      );
      await controller.replaceAttachment(controller.items.single.id, file);
      expect(controller.items.single.status, AttachmentStatus.ready);
      delayPreview = true;
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      previewGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
    },
  );
  testWidgets('invalid large image is not decoded for preview', (tester) async {
    final controller = AttachmentFlowController(
      config: AttachmentFlowConfig(maxFileSize: 1),
    );
    addTearDown(controller.dispose);
    await controller.addAttachment(
      AttachmentFile.fromBytes(
        _png,
        name: 'invalid.png',
        mimeType: 'image/png',
      ),
    );
    expect(controller.items.single.status, AttachmentStatus.invalid);
    await tester.pumpWidget(_page(AttachmentFlow(controller: controller)));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
  });
  testWidgets('tile action semantics identify the specific attachment', (
    tester,
  ) async {
    final controller = AttachmentFlowController();
    addTearDown(controller.dispose);
    await controller.addAttachment(_text('invoice.txt', 1));
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(_page(AttachmentFlow(controller: controller)));
      expect(
        find.bySemanticsLabel('Remove attachment: invoice.txt'),
        findsOneWidget,
      );
    } finally {
      handle.dispose();
    }
  });
}
