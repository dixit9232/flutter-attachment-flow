import 'package:attachment_flow_example/main.dart';
import 'package:attachment_flow_example/src/testing/workflow_tests.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  registerWorkflowTests();

  testWidgets(
    'studio dashboard and workflow pass accessibility and contrast guidelines in light and dark modes',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(const AttachmentDemo());
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await tester.tap(find.byTooltip('Toggle theme'));
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        final chatCard = find.byKey(const ValueKey<String>('case.chat'));
        await tester.ensureVisible(chatCard);
        await tester.tap(chatCard);
        await tester.pumpAndSettle();

        final docBtn = find.byKey(
          const ValueKey<String>('chat.sample.document'),
        );
        await tester.ensureVisible(docBtn);
        await tester.tap(docBtn);
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'studio workflows fit landscape and RTL text direction without overflow',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(844, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const AttachmentDemo(textDirection: TextDirection.rtl),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        Directionality.of(tester.element(find.text('One flow. Every file.'))),
        TextDirection.rtl,
      );

      for (final page in [
        'job',
        'shop',
        'chat',
        'expense',
        'lab',
        'backends',
      ]) {
        final card = find.byKey(ValueKey<String>('case.$page'));
        await tester.ensureVisible(card);
        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'overflow on $page');
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    },
  );
}
