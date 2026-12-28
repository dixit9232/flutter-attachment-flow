// Test-only helper: package URI is required by both Flutter web test compilers.
import 'package:flutter/widgets.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
// This unpublished example helper is imported only by test entrypoints.
// ignore: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart';
import 'package:attachment_flow_example/main.dart';

Finder k(String s) => find.byKey(ValueKey<String>(s));
AttachmentFlowController flow(WidgetTester t, String s) =>
    t.widget<AttachmentFlow>(k(s)).controller;
Future<void> tap(WidgetTester t, String s) async {
  final f = k(s);
  expect(f, findsOneWidget, reason: 'Missing demo control $s');
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
}

Future<void> until(WidgetTester t, bool Function() ready, String reason) async {
  for (var i = 0; i < 160; i++) {
    if (ready()) return;
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> open(
  WidgetTester t,
  String page, {
  AttachmentDemo app = const AttachmentDemo(),
}) async {
  await t.pumpWidget(app);
  await t.pumpAndSettle();
  expect(find.text('One flow. Every file.'), findsOneWidget);
  await tap(t, 'case.$page');
  await t.pumpAndSettle();
}

bool has(AttachmentFlowController c, AttachmentStatus s) =>
    c.items.any((i) => i.status == s);
bool all(AttachmentFlowController c, AttachmentStatus s) =>
    c.items.isNotEmpty && c.items.every((i) => i.status == s);
void registerWorkflowTests({bool narrowViewport = true}) {
  testWidgets('lab interrupted recovery never replays an unknown operation', (
    t,
  ) async {
    await open(t, 'lab');
    final before = flow(t, 'lab.flow');
    await tap(t, 'lab.mode.slow');
    await tap(t, 'lab.add');
    await until(t, () => has(before, AttachmentStatus.ready), 'sample ready');
    await tap(t, 'lab.upload');
    await until(
      t,
      () => has(before, AttachmentStatus.uploading),
      'upload started',
    );
    await tap(t, 'lab.simulateRestart');
    await until(
      t,
      () => !identical(flow(t, 'lab.flow'), before),
      'new controller',
    );
    await tap(t, 'lab.inspect');
    final after = flow(t, 'lab.flow');
    await until(t, () => after.recovery!.inspection != null, 'review snapshot');
    expect(after.items, isEmpty);
    expect(
      after.recovery!.inspection!.records.single.requiresReconciliation,
      isTrue,
    );
    await tap(t, 'lab.rebind.first');
    await t.pumpAndSettle();
    expect(after.recovery!.unresolvedIndices, isNotEmpty);
    expect(after.items, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'job requires valid documents and photo; mock submission uploads required files',
    (t) async {
      await open(t, 'job');
      final r = flow(t, 'job.flow.resume'),
          c = flow(t, 'job.flow.cover'),
          p = flow(t, 'job.flow.photo');
      await tap(t, 'job.submit');
      expect(k('job.status'), findsOneWidget);
      expect(has(r, AttachmentStatus.uploaded), isFalse);
      await tap(t, 'job.resume.invalid');
      await until(
        t,
        () => !has(r, AttachmentStatus.validating),
        'invalid PDF checked',
      );
      expect(has(r, AttachmentStatus.ready), isFalse);
      await tap(t, 'job.resume.valid');
      await until(t, () => has(r, AttachmentStatus.ready), 'resume ready');
      await tap(t, 'job.cover.valid');
      await until(t, () => has(c, AttachmentStatus.ready), 'cover ready');
      await tap(t, 'job.photo.valid');
      await until(t, () => has(p, AttachmentStatus.ready), 'photo ready');
      expect(r.items.single.mimeType, 'application/pdf');
      expect(c.items.single.mimeType, 'application/pdf');
      expect(p.items.single.mimeType, startsWith('image/'));
      await tap(t, 'job.submit');
      await until(
        t,
        () =>
            has(r, AttachmentStatus.uploaded) &&
            has(c, AttachmentStatus.uploaded) &&
            has(p, AttachmentStatus.uploaded),
        'mock job receipt',
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'shop compresses, reorders, replaces, removes and batch uploads',
    (t) async {
      await open(t, 'shop');
      final c = flow(t, 'shop.flow');
      await tap(t, 'shop.add.front');
      await until(
        t,
        () => c.items.length == 1 && all(c, AttachmentStatus.ready),
        'first compressed',
      );
      await tap(t, 'shop.add.back');
      await until(
        t,
        () => c.items.length == 2 && all(c, AttachmentStatus.ready),
        'second compressed',
      );
      expect(c.items.every((i) => i.compressionResult != null), isTrue);
      final first = c.items.first.safeName, second = c.items.last.safeName;
      await tap(t, 'shop.move.second.first');
      expect(c.items.map((i) => i.safeName).toList(), [second, first]);
      await tap(t, 'shop.replace.first');
      await until(
        t,
        () =>
            c.items.length == 2 &&
            all(c, AttachmentStatus.ready) &&
            c.items.first.safeName != second,
        'replacement validated',
      );
      await tap(t, 'shop.remove.last');
      expect(c.items, hasLength(1));
      await tap(t, 'shop.upload');
      await until(t, () => all(c, AttachmentStatus.uploaded), 'batch success');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'chat samples preserve camera, gallery, document sources and preview',
    (t) async {
      await open(t, 'chat');
      final c = flow(t, 'chat.flow');
      for (final source in ['camera', 'gallery', 'document']) {
        await tap(t, 'chat.sample.$source');
        await until(t, () => all(c, AttachmentStatus.ready), 'source ready');
      }
      expect(c.items, hasLength(3));
      expect(
        c.items.map((i) => i.source),
        containsAll([
          AttachmentSource.camera,
          AttachmentSource.gallery,
          AttachmentSource.documents,
        ]),
      );
      await tap(t, 'chat.preview');
      expect(k('chat.preview.open'), findsOneWidget);
      await t.tap(find.text("Close"));
      await t.pumpAndSettle();
      expect(k("chat.preview.open"), findsNothing);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('chat failure can retry; slow upload can cancel', (t) async {
    await open(t, 'chat');
    final c = flow(t, 'chat.flow');
    await tap(t, 'chat.sample.document');
    await until(t, () => has(c, AttachmentStatus.ready), 'document ready');
    await tap(t, 'chat.mode.failOnce');
    await tap(t, 'chat.send');
    await until(
      t,
      () => has(c, AttachmentStatus.failed),
      'intentional failure',
    );
    expect(c.items.single.uploadFailure?.retryable, isTrue);
    expect(c.items.single.uploadFailure?.outcomeUnknown, isFalse);
    await tap(t, 'chat.retry');
    await until(t, () => has(c, AttachmentStatus.uploaded), 'retry succeeds');
    await tap(t, 'chat.sample.gallery');
    await until(
      t,
      () => has(c, AttachmentStatus.ready),
      'gallery sample ready',
    );
    await tap(t, 'chat.mode.slow');
    await tap(t, 'chat.send');
    await until(t, () => has(c, AttachmentStatus.uploading), 'active upload');
    await tap(t, 'chat.cancel');
    await until(t, () => has(c, AttachmentStatus.cancelled), 'cancelled');
    await t.pump(const Duration(seconds: 5));
    expect(has(c, AttachmentStatus.cancelled), isTrue);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'expense receipt, invoice and supporting validation includes oversized rejection',
    (t) async {
      await open(t, 'expense');
      final c = flow(t, 'expense.flow');
      for (final s in ['receipt', 'invoice', 'supporting']) {
        await tap(t, 'expense.sample.$s');
        await until(
          t,
          () => all(c, AttachmentStatus.ready),
          'expense item ready',
        );
      }
      expect(c.items, hasLength(3));
      await tap(t, 'expense.sample.oversized');
      await until(
        t,
        () => !has(c, AttachmentStatus.validating),
        'oversize completed',
      );
      expect(
        c.items.where((i) => i.status == AttachmentStatus.ready),
        hasLength(3),
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'expense restart restores only metadata pending explicit rebind',
    (t) async {
      await open(t, 'expense');
      final original = flow(t, 'expense.flow');
      await tap(t, 'expense.sample.receipt');
      await until(
        t,
        () => has(original, AttachmentStatus.ready),
        'receipt ready',
      );
      await tap(t, 'expense.save');
      await tap(t, 'expense.simulateRestart');
      await tap(t, 'expense.inspect');
      final after = flow(t, 'expense.flow');
      expect(identical(after, original), isFalse);
      await until(
        t,
        () => after.recovery!.inspection != null,
        'snapshot inspected',
      );
      expect(after.items, isEmpty);
      expect(after.recovery!.unresolvedIndices, isNotEmpty);
      await tap(t, 'expense.rebind.first');
      await until(
        t,
        () => after.recovery!.unresolvedIndices.isEmpty,
        'record reselected',
      );
      await tap(t, 'expense.continue');
      await until(
        t,
        () => after.recovery!.state == AttachmentCheckpointState.active,
        'review completed',
      );
      expect(has(after, AttachmentStatus.ready), isTrue);
      expect(has(after, AttachmentStatus.uploading), isFalse);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('expense opens a saved draft in review on startup', (t) async {
    final store = MemoryAttachmentPersistenceStore();
    await AttachmentRecoveryManager(store: store).save([
      AttachmentRecoveryRecord(
        id: 'saved-receipt',
        source: AttachmentSource.documents,
        createdAt: DateTime.now(),
        status: AttachmentStatus.ready,
        size: 319,
        mimeType: 'application/pdf',
      ),
    ]);
    await open(t, 'expense', app: AttachmentDemo(expenseStore: store));

    final controller = flow(t, 'expense.flow');
    await until(
      t,
      () => controller.recovery!.state == AttachmentCheckpointState.reviewed,
      'saved draft inspection',
    );
    expect(controller.items, isEmpty);
    expect(controller.recovery!.unresolvedIndices, {0});
    expect(controller.recovery!.inspection!.records.single.record.size, 319);
    expect(t.widget<AttachmentFlow>(k('expense.flow')).readOnly, isTrue);
    expect(await store.load(), isNotNull);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'upload lab real queue, partial bytes, cancellation and uncertain network outcome',
    (t) async {
      await open(t, 'lab');
      final c = flow(t, 'lab.flow');
      await tap(t, 'lab.mode.slow');
      for (var i = 1; i <= 3; i++) {
        await tap(t, 'lab.add');
        await until(
          t,
          () => c.items.length == i && all(c, AttachmentStatus.ready),
          'lab samples ready',
        );
      }
      await tap(t, 'lab.upload');
      await until(
        t,
        () =>
            has(c, AttachmentStatus.uploading) &&
            has(c, AttachmentStatus.queued),
        'queued',
      );
      expect(
        c.items.where((i) => i.status == AttachmentStatus.uploading).length,
        lessThan(3),
      );
      await until(
        t,
        () => c.items.any((i) {
          final p = i.uploadProgress;
          return p != null &&
              p.total != null &&
              p.sent > 0 &&
              p.sent < p.total!;
        }),
        'observed actual partial progress',
      );
      await tap(t, 'lab.cancel');
      await until(t, () => all(c, AttachmentStatus.cancelled), 'cancel all');
      await tap(t, 'lab.mode.networkInterrupted');
      await tap(t, 'lab.add');
      await until(t, () => has(c, AttachmentStatus.ready), 'new sample');
      await tap(t, 'lab.upload');
      await until(
        t,
        () => has(c, AttachmentStatus.failed),
        'unknown network result',
      );
      expect(
        c.items
            .where((i) => i.status == AttachmentStatus.failed)
            .single
            .uploadFailure
            ?.outcomeUnknown,
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );
  if (narrowViewport) {
    testWidgets('dashboard and all workflow pages fit narrow viewport', (
      t,
    ) async {
      await t.binding.setSurfaceSize(const Size(360, 740));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(const AttachmentDemo());
      await t.pumpAndSettle();
      for (final page in ['job', 'shop', 'chat', 'expense', 'lab']) {
        await tap(t, 'case.$page');
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'overflow on $page');
        await t.pageBack();
        await t.pumpAndSettle();
      }
    });
  }
}
