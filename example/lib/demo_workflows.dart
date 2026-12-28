import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'src/picker_recovery.dart';
import 'src/studio_components.dart';
import 'src/studio_theme.dart';

enum DemoMode { success, slow, failOnce, networkInterrupted }

/// No network, credentials or real files are accessed. Bytes consumed are the
/// bytes reported as progress; a separate step simulates server acceptance.
class DemoUploadAdapter implements AttachmentUploadAdapter {
  DemoMode mode = DemoMode.success;
  final Set<String> receipts = {};
  int active = 0, peak = 0;

  @override
  bool get supportsCancellation => true;

  @override
  bool get supportsProgress => true;

  @override
  bool get supportsIdempotency => false;

  Future<void> _pause(
    UploadCancellation cancellation,
    Duration duration,
  ) async {
    final gate = Completer<void>();
    final timer = Timer(duration, () {
      if (!gate.isCompleted) {
        gate.complete();
      }
    });
    unawaited(
      cancellation.whenCancelled.then((_) {
        if (!gate.isCompleted) {
          gate.complete();
        }
      }),
    );
    try {
      await gate.future;
      cancellation.throwIfCancelled();
    } finally {
      timer.cancel();
    }
  }

  @override
  Future<UploadResult> upload(
    UploadRequest request,
    UploadCancellation cancellation,
    void Function(UploadProgress) onProgress,
  ) async {
    final selected = mode;
    if (selected == DemoMode.failOnce) {
      mode = DemoMode.success;
    }
    active++;
    peak = math.max(peak, active);
    final interval = Duration(
      milliseconds: selected == DemoMode.slow ? 180 : 12,
    );
    var consumed = 0;
    try {
      await for (final chunk in request.openRead()) {
        for (var offset = 0; offset < chunk.length;) {
          cancellation.throwIfCancelled();
          final count = math.min(
            chunk.length - offset,
            math.max(1, (request.length / 4).ceil()),
          );
          await _pause(cancellation, interval);
          offset += count;
          consumed += count;
          onProgress(UploadProgress(sent: consumed, total: request.length));
          if (selected == DemoMode.failOnce) {
            throw const UploadFailure(
              kind: UploadFailureKind.network,
              message: 'Mock connection failed before acceptance.',
              retryable: true,
            );
          }
          if (selected == DemoMode.networkInterrupted) {
            throw const UploadFailure(
              kind: UploadFailureKind.network,
              message: 'Mock server outcome unknown. Review before retry.',
              outcomeUnknown: true,
            );
          }
        }
      }
      await _pause(cancellation, interval);
      if (consumed != request.length) {
        throw const UploadFailure(
          kind: UploadFailureKind.validation,
          message: 'The supplied bytes changed.',
        );
      }
      receipts.add(request.operationId);
      return UploadResult(remoteId: 'demo-${request.operationId}');
    } finally {
      active--;
    }
  }
}

AttachmentFile sampleText(String name, {int bytes = 64}) =>
    AttachmentFile.fromBytes(
      Uint8List.fromList(
        List<int>.generate(bytes, (i) => (i + name.hashCode) & 255),
      ),
      name: name,
      mimeType: 'text/plain',
    );

AttachmentFile samplePdf(String name) {
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  final content = 'BT /F1 16 Tf 20 100 Td (Synthetic example: $name) Tj ET';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 140] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  buffer.write('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
  );
  return AttachmentFile.fromBytes(
    Uint8List.fromList(utf8.encode(buffer.toString())),
    name: name,
    mimeType: 'application/pdf',
  );
}

AttachmentFile samplePhoto(String name, int seed, {int size = 640}) {
  final image = img.Image(width: size, height: size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final grid = ((x ~/ 30 + y ~/ 30 + seed) % 2) * 28;
      image.setPixelRgb(
        x,
        y,
        (x + seed * 33 + grid) % 256,
        (y + seed * 71) % 256,
        (x + y + seed * 19) % 256,
      );
    }
  }
  return AttachmentFile.fromBytes(
    img.encodePng(image),
    name: name,
    mimeType: 'image/png',
  );
}

AttachmentFlowController makeController(
  DemoUploadAdapter adapter, {
  AttachmentFlowConfig? config,
  CompressionOptions? compression,
  AttachmentRecoveryManager? recovery,
  DemoPickerBinding? picker,
}) {
  final controller = AttachmentFlowController(
    picker: picker ?? NativeAttachmentPicker(),
    config: config,
    compressor: const DartImageCompressor(),
    compressionOptions: compression,
    uploadAdapter: adapter,
    uploadMaxAttempts: 1,
    uploadConcurrency: 2,
    recoveryManager: recovery,
  );
  if (recovery == null) unawaited(picker?.restoreInto(controller));
  return controller;
}

Widget control(
  String key,
  String label,
  VoidCallback? action, {
  IconData? icon,
}) => icon == null
    ? OutlinedButton(key: ValueKey(key), onPressed: action, child: Text(label))
    : OutlinedButton.icon(
        key: ValueKey(key),
        onPressed: action,
        icon: Icon(icon, size: 18),
        label: Text(label),
      );

Widget primaryControl(
  String key,
  String label,
  VoidCallback? action, {
  IconData? icon,
}) => icon == null
    ? FilledButton(key: ValueKey(key), onPressed: action, child: Text(label))
    : FilledButton.icon(
        key: ValueKey(key),
        onPressed: action,
        icon: Icon(icon, size: 18),
        label: Text(label),
      );

Widget modeControl(
  BuildContext context, {
  required String id,
  required DemoMode current,
  required DemoMode target,
  required String label,
  required VoidCallback onSelect,
}) {
  final selected = current == target;
  final scheme = Theme.of(context).colorScheme;
  return OutlinedButton.icon(
    key: ValueKey('$id.mode.${target.name}'),
    onPressed: onSelect,
    style: selected
        ? OutlinedButton.styleFrom(
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            side: BorderSide(color: scheme.primary, width: 1.5),
          )
        : null,
    icon: Icon(
      selected ? Icons.check_circle_outline : Icons.circle_outlined,
      size: 16,
    ),
    label: Text(label),
  );
}

Widget wrapControls(List<Widget> children) =>
    Wrap(spacing: 8, runSpacing: 8, children: children);

Widget flowWidget(
  String key,
  AttachmentFlowController c, {
  bool disabled = false,
  AttachmentFlowLayout layout = AttachmentFlowLayout.list,
  String? emptyHint,
}) => studioFlowWidget(
  key,
  c,
  disabled: disabled,
  layout: layout,
  emptyHint: emptyHint,
);

Future<void> addOne(
  AttachmentFlowController c,
  AttachmentFile file, {
  AttachmentSource source = AttachmentSource.programmatic,
}) async {
  c.clearAttachments();
  await c.addAttachment(file, source: source);
}

bool ready(AttachmentItem item) =>
    item.status == AttachmentStatus.ready ||
    item.status == AttachmentStatus.uploaded;

Future<void> retryAll(AttachmentFlowController c) async {
  for (final item in c.items) {
    if (item.status == AttachmentStatus.failed &&
        item.uploadFailure?.retryable == true &&
        item.uploadFailure?.outcomeUnknown != true) {
      await c.retryUpload(item.id);
    }
  }
}

class JobDemo extends StatefulWidget {
  const JobDemo({super.key, this.pickerRecovery});

  final DemoPickerRecovery? pickerRecovery;

  @override
  State<JobDemo> createState() => _JobDemoState();
}

class _JobDemoState extends State<JobDemo> {
  final adapter = DemoUploadAdapter();
  final form = GlobalKey<FormState>();
  late final resume = makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(DemoPickerTarget.jobResume),
    config: AttachmentFlowConfig(
      maxAttachments: 1,
      allowedExtensions: ['pdf'],
      allowedMimeTypes: ['application/pdf'],
    ),
  );
  late final cover = makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(DemoPickerTarget.jobCover),
    config: AttachmentFlowConfig(
      maxAttachments: 1,
      allowedExtensions: ['pdf'],
      allowedMimeTypes: ['application/pdf'],
    ),
  );
  late final photo = makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(DemoPickerTarget.jobPhoto),
    config: AttachmentFlowConfig(
      maxAttachments: 1,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
      allowedMimeTypes: ['image/png', 'image/jpeg'],
    ),
  );
  String status = 'Attach required documents to submit.';
  bool busy = false;
  bool? lastSubmitSucceeded;

  @override
  void dispose() {
    resume.dispose();
    cover.dispose();
    photo.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    if (!(form.currentState?.validate() ?? false)) {
      setState(() {
        lastSubmitSucceeded = false;
        status = 'Required PDF documents and photo are missing or invalid.';
      });
      return;
    }
    setState(() {
      busy = true;
      lastSubmitSucceeded = null;
      status = 'Uploading required attachments…';
    });
    try {
      await Future.wait([
        resume.uploadAll(),
        cover.uploadAll(),
        photo.uploadAll(),
      ]);
      if (mounted) {
        final ok = [resume, cover, photo].every(
          (c) =>
              c.items.isNotEmpty &&
              c.items.every((i) => i.status == AttachmentStatus.uploaded),
        );
        setState(() {
          lastSubmitSucceeded = ok;
          status = ok
              ? 'Mock application accepted. All required files uploaded.'
              : 'Upload incomplete. Review attachment status.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Widget _slotChip(
    BuildContext context,
    String label,
    AttachmentFlowController c,
  ) {
    final tokens = StudioTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final uploaded =
        c.items.length == 1 &&
        c.items.first.status == AttachmentStatus.uploaded;
    final isReady = c.items.length == 1 && c.items.every(ready);
    final hasInvalid = c.items.any((i) => i.status == AttachmentStatus.invalid);
    if (uploaded) {
      return StudioPill(
        label: '$label: Uploaded',
        icon: Icons.cloud_done_outlined,
        backgroundColor: tokens.successContainer,
        foregroundColor: tokens.onSuccessContainer,
      );
    }
    if (isReady) {
      return StudioPill(
        label: '$label: Ready',
        icon: Icons.check_circle_outline,
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
      );
    }
    if (hasInvalid) {
      return StudioPill(
        label: '$label: Fix file',
        icon: Icons.error_outline,
        backgroundColor: tokens.dangerContainer,
        foregroundColor: tokens.onDangerContainer,
      );
    }
    return StudioPill(
      label: '$label: Required',
      icon: Icons.radio_button_unchecked,
      backgroundColor: tokens.cardSubtle,
      foregroundColor: tokens.mutedText,
      borderColor: tokens.border,
    );
  }

  Widget field(
    String title,
    String subtitle,
    String id,
    AttachmentFlowController c,
    List<Widget> buttons,
  ) {
    final tokens = StudioTokens.of(context);
    return FormField<bool>(
      validator: (_) => c.items.length == 1 && c.items.every(ready)
          ? null
          : 'Required valid attachment',
      builder: (state) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: StudioSectionCard(
          title: title,
          subtitle: subtitle,
          icon: id == 'photo'
              ? Icons.portrait_outlined
              : Icons.description_outlined,
          trailing: ListenableBuilder(
            listenable: c,
            builder: (context, _) => _slotChip(context, 'Slot', c),
          ),
          borderColor: state.hasError ? tokens.danger : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              wrapControls(buttons),
              const SizedBox(height: 12),
              flowWidget(
                'job.flow.$id',
                c,
                disabled: busy,
                emptyHint: subtitle,
              ),
              if (state.hasError) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.dangerContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.error_outline,
                          size: 16,
                          color: tokens.onDangerContainer,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.errorText!,
                          style: TextStyle(
                            color: tokens.onDangerContainer,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final statusBg = lastSubmitSucceeded == true
        ? tokens.successContainer
        : lastSubmitSucceeded == false
        ? tokens.dangerContainer
        : tokens.cardSubtle;
    final statusFg = lastSubmitSucceeded == true
        ? tokens.onSuccessContainer
        : lastSubmitSucceeded == false
        ? tokens.onDangerContainer
        : tokens.mutedText;
    final statusIcon = lastSubmitSucceeded == true
        ? Icons.check_circle_outline
        : lastSubmitSucceeded == false
        ? Icons.error_outline
        : Icons.info_outline;

    return StudioPageShell(
      title: 'Job application',
      badgeLabel: 'Form Validation',
      badgeIcon: Icons.work_outline,
      subtitle: 'Résumé and cover letter: PDF only. Profile photo: PNG or JPEG. Submission uses the mock backend.',
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([resume, cover, photo]),
          builder: (context, _) => StudioSectionCard(
            title: 'Application checklist',
            subtitle: 'All 3 attachments must pass validation before upload.',
            icon: Icons.checklist_outlined,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _slotChip(context, 'Résumé', resume),
                _slotChip(context, 'Cover letter', cover),
                _slotChip(context, 'Profile photo', photo),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field(
                'Résumé (required)',
                'PDF document only (max 1 file)',
                'resume',
                resume,
                [
                  control(
                    'job.resume.valid',
                    'Use sample PDF',
                    busy
                        ? null
                        : () => unawaited(
                            addOne(resume, samplePdf('resume.pdf')),
                          ),
                    icon: Icons.picture_as_pdf_outlined,
                  ),
                  control(
                    'job.resume.invalid',
                    'Use invalid file',
                    busy
                        ? null
                        : () => unawaited(
                            addOne(resume, sampleText('resume.txt')),
                          ),
                    icon: Icons.block_outlined,
                  ),
                ],
              ),
              field(
                'Cover letter (required)',
                'PDF document only (max 1 file)',
                'cover',
                cover,
                [
                  control(
                    'job.cover.valid',
                    'Use cover PDF',
                    busy
                        ? null
                        : () =>
                              unawaited(addOne(cover, samplePdf('cover.pdf'))),
                    icon: Icons.picture_as_pdf_outlined,
                  ),
                ],
              ),
              field(
                'Profile photo (required)',
                'PNG or JPEG image (max 1 file)',
                'photo',
                photo,
                [
                  control(
                    'job.photo.valid',
                    'Use sample photo',
                    busy
                        ? null
                        : () => unawaited(
                            addOne(
                              photo,
                              samplePhoto('profile.png', 1, size: 128),
                            ),
                          ),
                    icon: Icons.image_outlined,
                  ),
                ],
              ),
              StudioSectionCard(
                title: 'Submit application',
                subtitle: 'Validates all slots and uploads via mock transport.',
                icon: Icons.send_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('job.submit'),
                      onPressed: busy ? null : submit,
                      icon: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_outlined, size: 18),
                      label: const Text('Submit application'),
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: statusBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: Icon(
                                statusIcon,
                                size: 18,
                                color: statusFg,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                status,
                                key: const ValueKey('job.status'),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: statusFg,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ShopDemo extends StatefulWidget {
  const ShopDemo({super.key, this.pickerRecovery});

  final DemoPickerRecovery? pickerRecovery;

  @override
  State<ShopDemo> createState() => _ShopDemoState();
}

class _ShopDemoState extends State<ShopDemo> {
  final adapter = DemoUploadAdapter();
  late final c = makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(DemoPickerTarget.shop),
    config: AttachmentFlowConfig(
      maxAttachments: 6,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
      allowedMimeTypes: ['image/png', 'image/jpeg'],
    ),
    compression: CompressionOptions(
      enabled: true,
      maxWidth: 256,
      maxHeight: 256,
      outputFormat: CompressionFormat.jpeg,
      preserveTransparency: false,
      skipIfLarger: false,
    ),
  );

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    return StudioPageShell(
      title: 'Ecommerce product',
      badgeLabel: '256px JPEG',
      badgeIcon: Icons.storefront_outlined,
      subtitle: 'Original sample images are 640 × 640; compression is performed by the core image compressor. Try reorder, replace, remove and upload.',
      children: [
        StudioSectionCard(
          title: 'Product media controls',
          subtitle:
              'Inject sample photos, adjust gallery order, or batch upload.',
          icon: Icons.photo_library_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              wrapControls([
                control(
                  'shop.add.front',
                  'Add front image',
                  () => unawaited(c.addAttachment(samplePhoto('front.png', 2))),
                  icon: Icons.add_photo_alternate_outlined,
                ),
                control(
                  'shop.add.back',
                  'Add back image',
                  () => unawaited(c.addAttachment(samplePhoto('back.png', 3))),
                  icon: Icons.add_photo_alternate_outlined,
                ),
                control('shop.move.second.first', 'Move second first', () {
                  if (c.items.length > 1) {
                    c.reorderAttachments(1, 0);
                  }
                }, icon: Icons.swap_vert),
                control('shop.replace.first', 'Replace first', () {
                  if (c.items.isNotEmpty) {
                    unawaited(
                      c.replaceAttachment(
                        c.items.first.id,
                        samplePhoto('replacement.png', 4),
                      ),
                    );
                  }
                }, icon: Icons.find_replace),
                control('shop.remove.last', 'Remove last', () {
                  if (c.items.isNotEmpty) {
                    c.removeAttachment(c.items.last.id);
                  }
                }, icon: Icons.delete_outline),
              ]),
              const SizedBox(height: 12),
              primaryControl(
                'shop.upload',
                'Upload product images',
                () => unawaited(c.uploadAll()),
                icon: Icons.cloud_upload_outlined,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        flowWidget(
          'shop.flow',
          c,
          emptyHint: 'PNG/JPEG images are resized and stripped of metadata.',
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: c,
          builder: (context, _) => StudioSectionCard(
            title: 'Compression & gallery order',
            subtitle: 'Live output metadata from DartImageCompressor.',
            icon: Icons.analytics_outlined,
            trailing: StudioMetricTile(
              text:
                  'Uploaded ${c.items.where((i) => i.status == AttachmentStatus.uploaded).length}',
              textKey: const ValueKey('shop.status'),
              icon: Icons.cloud_done_outlined,
              toneColor: tokens.success,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.cardSubtle,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Text(
                    c.items.isEmpty
                        ? 'No items in sequence'
                        : c.items.map((i) => i.safeName).join(' → '),
                    key: const ValueKey('shop.order'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (c.items.any((i) => i.compressionResult != null)) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in c.items)
                        if (item.compressionResult != null)
                          StudioPill(
                            label:
                                'Processed file: ${item.size} bytes • ${item.safeName}',
                            icon: Icons.compress_outlined,
                            backgroundColor: theme.colorScheme.primaryContainer,
                            foregroundColor:
                                theme.colorScheme.onPrimaryContainer,
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class TransferDemo extends StatefulWidget {
  const TransferDemo({super.key, required this.lab, this.pickerRecovery});

  final bool lab;
  final DemoPickerRecovery? pickerRecovery;

  @override
  State<TransferDemo> createState() => _TransferDemoState();
}

class _TransferDemoState extends State<TransferDemo> {
  final adapter = DemoUploadAdapter();
  final store = MemoryAttachmentPersistenceStore();
  late AttachmentFlowController c = _newController();
  int sequence = 0;
  bool recovering = false, busy = false;
  String message = 'Ready to select attachments.';

  String get id => widget.lab ? 'lab' : 'chat';

  AttachmentFlowController _newController() => makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(
      widget.lab ? DemoPickerTarget.lab : DemoPickerTarget.chat,
    ),
    config: widget.lab
        ? AttachmentFlowConfig(maxAttachments: 12, maxFileSize: 512 * 1024)
        : AttachmentFlowConfig(maxAttachments: 12),
    recovery: widget.lab
        ? AttachmentRecoveryManager(
            store: store,
            discardCorruptSnapshots: false,
          )
        : null,
  );

  @override
  void initState() {
    super.initState();
    if (widget.lab) {
      unawaited(_inspectEmpty());
    }
  }

  Future<void> _inspectEmpty() async {
    final r = c.recovery!;
    final result = await r.inspect();
    if (!mounted) return;
    if (result.records.isEmpty) {
      r.activate();
      setState(() => recovering = false);
      await widget.pickerRecovery?.restoreInto(DemoPickerTarget.lab, c);
    } else {
      setState(() => recovering = true);
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void mode(DemoMode m) => setState(() => adapter.mode = m);

  void addLab() {
    final n = sequence++;
    unawaited(c.addAttachment(sampleText('sample_$n.txt', bytes: 128 * 1024)));
  }

  Future<void> preview() async {
    final items = c.items.where((i) => i.file != null && ready(i)).toList();
    if (items.isEmpty) return;
    final item = items.first;
    final file = item.file!;
    final imagePreview = (item.mimeType ?? '').startsWith('image/')
        ? _boundedPreview(file)
        : null;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final tokens = StudioTokens.of(ctx);
        return AlertDialog(
          key: const ValueKey('chat.preview.open'),
          title: Text(item.safeName),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudioPill(
                  label:
                      '${item.mimeType ?? 'Unknown type'} • ${item.size} bytes',
                  icon: Icons.info_outline,
                  backgroundColor: tokens.cardSubtle,
                  foregroundColor: tokens.mutedText,
                  borderColor: tokens.border,
                ),
                const SizedBox(height: 12),
                if (imagePreview != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 240),
                      color: tokens.cardSubtle,
                      child: FutureBuilder<Uint8List>(
                        future: imagePreview,
                        builder: (context, snapshot) => snapshot.hasData
                            ? Image.memory(
                                snapshot.data!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text('Preview unavailable'),
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  snapshot.hasError
                                      ? 'Preview unavailable'
                                      : 'Loading preview…',
                                ),
                              ),
                      ),
                    ),
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: tokens.cardSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: tokens.border),
                    ),
                    child: const Text(
                      'Document preview shows safe metadata; no executable content is opened.',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Future<Uint8List> _boundedPreview(AttachmentFile file) async {
    final result = BytesBuilder(copy: true);
    await for (final chunk in file.openRead()) {
      if (result.length + chunk.length > 1024 * 1024) {
        throw StateError('Preview too large');
      }
      result.add(chunk);
    }
    return result.takeBytes();
  }

  Future<void> interrupt() async {
    if (!widget.lab || busy) {
      return;
    }
    setState(() => busy = true);
    try {
      if (!await c.flushRecovery()) {
        if (mounted) {
          setState(() => message = 'Metadata save failed; restart blocked.');
        }
        return;
      }
      if (!mounted) return;
      final old = c;
      setState(() {
        c = _newController();
        recovering = true;
        message = 'Simulated restart; inspect saved metadata before review.';
      });
      old.dispose();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = c;
    final tokens = StudioTokens.of(context);
    return StudioPageShell(
      title: widget.lab ? 'Upload laboratory' : 'Chat attachments',
      badgeLabel: widget.lab ? 'Max 2 Active' : 'Multi-source',
      badgeIcon: widget.lab
          ? Icons.science_outlined
          : Icons.chat_bubble_outline,
      subtitle: widget.lab
          ? 'Real controller queue (maximum two active), mock byte consumption, deliberate failure modes and metadata-only restart.'
          : 'Pick or capture attachments up to 10 MiB per file. The default backend is a credential-free mock.',
      children: [
        if (recovering && current.recovery != null) ...[
          RecoveryPanel(
            prefix: id,
            controller: current,
            onChanged: () => setState(
              () => recovering =
                  current.recovery!.state != AttachmentCheckpointState.active,
            ),
          ),
          const SizedBox(height: 16),
        ],
        StudioSectionCard(
          title: widget.lab
              ? 'Synthetic fixtures & checkpoint'
              : 'Sample sources & preview',
          subtitle: widget.lab
              ? 'Inject 128 KiB files or simulate an interrupted restart.'
              : 'Simulate camera, gallery, documents, or preview the first item.',
          icon: widget.lab ? Icons.tune_outlined : Icons.attach_file_outlined,
          child: wrapControls([
            if (widget.lab) ...[
              control(
                'lab.add',
                'Inject sample file',
                recovering ? null : addLab,
                icon: Icons.note_add_outlined,
              ),
              control(
                'lab.invalid',
                'Add invalid empty file',
                recovering
                    ? null
                    : () => unawaited(
                        current.addAttachment(
                          AttachmentFile.fromBytes(
                            Uint8List(0),
                            name: 'empty.txt',
                            mimeType: 'text/plain',
                          ),
                        ),
                      ),
                icon: Icons.block_outlined,
              ),
              control(
                'lab.save',
                'Save metadata',
                recovering
                    ? null
                    : () async {
                        final ok = await current.flushRecovery();
                        if (mounted) {
                          setState(
                            () => message = ok
                                ? 'Metadata saved.'
                                : 'Save failed.',
                          );
                        }
                      },
                icon: Icons.save_outlined,
              ),
              control(
                'lab.simulateRestart',
                'Simulate restart',
                busy || recovering ? null : interrupt,
                icon: Icons.restart_alt,
              ),
            ] else ...[
              control(
                'chat.sample.camera',
                'Sample camera',
                () => unawaited(
                  current.addAttachment(
                    samplePhoto('camera.png', 5, size: 128),
                    source: AttachmentSource.camera,
                  ),
                ),
                icon: Icons.photo_camera_outlined,
              ),
              control(
                'chat.sample.gallery',
                'Sample gallery',
                () => unawaited(
                  current.addAttachment(
                    samplePhoto('gallery.png', 6, size: 128),
                    source: AttachmentSource.gallery,
                  ),
                ),
                icon: Icons.photo_library_outlined,
              ),
              control(
                'chat.sample.document',
                'Sample document',
                () => unawaited(
                  current.addAttachment(
                    samplePdf('chat-document.pdf'),
                    source: AttachmentSource.documents,
                  ),
                ),
                icon: Icons.picture_as_pdf_outlined,
              ),
              control(
                'chat.preview',
                'Preview first attachment',
                preview,
                icon: Icons.visibility_outlined,
              ),
            ],
          ]),
        ),
        const SizedBox(height: 16),
        StudioSectionCard(
          title: 'Mock transport & queue controls',
          subtitle: 'Select simulated network outcome and trigger transfers.',
          icon: Icons.cloud_sync_outlined,
          trailing: StudioPill(
            label: 'Mock mode: ${adapter.mode.name}',
            backgroundColor: tokens.infoContainer,
            foregroundColor: tokens.onInfoContainer,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              wrapControls([
                modeControl(
                  context,
                  id: id,
                  current: adapter.mode,
                  target: DemoMode.success,
                  label: 'Success',
                  onSelect: () => mode(DemoMode.success),
                ),
                modeControl(
                  context,
                  id: id,
                  current: adapter.mode,
                  target: DemoMode.slow,
                  label: 'Slow',
                  onSelect: () => mode(DemoMode.slow),
                ),
                modeControl(
                  context,
                  id: id,
                  current: adapter.mode,
                  target: DemoMode.failOnce,
                  label: 'Fail once',
                  onSelect: () => mode(DemoMode.failOnce),
                ),
                modeControl(
                  context,
                  id: id,
                  current: adapter.mode,
                  target: DemoMode.networkInterrupted,
                  label: 'Network interruption',
                  onSelect: () => mode(DemoMode.networkInterrupted),
                ),
              ]),
              const SizedBox(height: 12),
              wrapControls([
                primaryControl(
                  widget.lab ? 'lab.upload' : 'chat.send',
                  widget.lab ? 'Upload batch' : 'Send mock attachments',
                  recovering ? null : () => unawaited(current.uploadAll()),
                  icon: Icons.cloud_upload_outlined,
                ),
                control(
                  '$id.retry',
                  'Retry safe failures',
                  recovering ? null : () => unawaited(retryAll(current)),
                  icon: Icons.refresh,
                ),
                control(
                  '$id.cancel',
                  'Cancel uploads',
                  current.cancelAllUploads,
                  icon: Icons.cancel_outlined,
                ),
              ]),
              const SizedBox(height: 10),
              Text(
                message,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.mutedText),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        flowWidget(
          '$id.flow',
          current,
          disabled: recovering,
          emptyHint: widget.lab
              ? 'Inject samples or pick files (up to 512 KiB each).'
              : 'Add camera, gallery, or document attachments.',
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: current,
          builder: (context, _) => StudioSectionCard(
            title: 'Live queue telemetry',
            subtitle: 'Observed active concurrency and upload completion.',
            icon: Icons.speed_outlined,
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                StudioMetricTile(
                  text: 'Active transfers: ${adapter.active}',
                  textKey: ValueKey('$id.active'),
                  icon: Icons.sync_outlined,
                  toneColor: tokens.info,
                ),
                StudioMetricTile(
                  text: 'Peak active: ${adapter.peak}',
                  textKey: ValueKey('$id.peak'),
                  icon: Icons.stacked_line_chart_outlined,
                ),
                StudioMetricTile(
                  text:
                      'Uploads: ${current.items.where((i) => i.status == AttachmentStatus.uploaded).length} / ${current.items.length}',
                  textKey: ValueKey('$id.status'),
                  icon: Icons.cloud_done_outlined,
                  toneColor: tokens.success,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ExpenseDemo extends StatefulWidget {
  const ExpenseDemo({super.key, this.store, this.pickerRecovery});

  final AttachmentPersistenceStore? store;
  final DemoPickerRecovery? pickerRecovery;

  @override
  State<ExpenseDemo> createState() => _ExpenseDemoState();
}

class _ExpenseDemoState extends State<ExpenseDemo> {
  late final store = widget.store ?? MemoryAttachmentPersistenceStore();
  final adapter = DemoUploadAdapter();
  late AttachmentFlowController c = _newController();
  bool reviewing = false, busy = true;
  String status = 'Checking for saved draft metadata.';

  AttachmentFlowController _newController() => makeController(
    adapter,
    picker: widget.pickerRecovery?.forTarget(DemoPickerTarget.expense),
    config: AttachmentFlowConfig(
      maxAttachments: 5,
      maxFileSize: 128 * 1024,
      allowedExtensions: ['pdf', 'txt', 'png'],
      allowedMimeTypes: ['application/pdf', 'text/plain', 'image/png'],
    ),
    recovery: AttachmentRecoveryManager(
      store: store,
      discardCorruptSnapshots: false,
    ),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final r = c.recovery!;
    try {
      await r.inspect();
      if (!mounted) return;
      if (r.state == AttachmentCheckpointState.reviewed &&
          r.unresolvedIndices.isEmpty) {
        r.activate();
      }
    } catch (_) {
      if (!mounted) return;
    }
    setState(() {
      busy = false;
      reviewing = r.state != AttachmentCheckpointState.active;
      status = switch (r.state) {
        AttachmentCheckpointState.active => 'Ready to save draft metadata.',
        AttachmentCheckpointState.reviewed =>
          'Saved draft found. Review its attachments.',
        _ => 'Saved draft could not be opened. Check the recovery review.',
      };
    });
    if (!reviewing) {
      await widget.pickerRecovery?.restoreInto(DemoPickerTarget.expense, c);
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final ok = await c.flushRecovery();
    if (mounted) {
      setState(
        () => status = ok
            ? 'Metadata saved; original files are not stored.'
            : 'Save failed. Retry while current files are available.',
      );
    }
  }

  Future<void> restart() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (!await c.flushRecovery()) {
        if (mounted) {
          setState(
            () => status =
                'Cannot simulate restart because metadata save failed.',
          );
        }
        return;
      }
      if (!mounted) return;
      final previous = c;
      setState(() {
        c = _newController();
        reviewing = true;
        status = 'Simulated restart: metadata only. Inspect and review.';
      });
      previous.dispose();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = c;
    final tokens = StudioTokens.of(context);
    return StudioPageShell(
      title: 'Expense tracker',
      badgeLabel: '128 KiB Cap',
      badgeIcon: Icons.receipt_long_outlined,
      subtitle: 'Choose receipts, invoices and supporting documents up to 128 KiB each. Save draft metadata and reselect files during recovery.',
      children: [
        StudioSectionCard(
          title: 'Expense fixtures & draft actions',
          subtitle:
              'Test size limits, save metadata, or simulate an app restart.',
          icon: Icons.folder_copy_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              wrapControls([
                control(
                  'expense.sample.receipt',
                  'Sample receipt',
                  reviewing || busy
                      ? null
                      : () => unawaited(
                          current.addAttachment(
                            samplePdf('receipt.pdf'),
                            source: AttachmentSource.camera,
                          ),
                        ),
                  icon: Icons.receipt_outlined,
                ),
                control(
                  'expense.sample.invoice',
                  'Sample invoice',
                  reviewing || busy
                      ? null
                      : () => unawaited(
                          current.addAttachment(
                            samplePdf('invoice.pdf'),
                            source: AttachmentSource.documents,
                          ),
                        ),
                  icon: Icons.description_outlined,
                ),
                control(
                  'expense.sample.supporting',
                  'Supporting document',
                  reviewing || busy
                      ? null
                      : () => unawaited(
                          current.addAttachment(sampleText('supporting.txt')),
                        ),
                  icon: Icons.note_add_outlined,
                ),
                control(
                  'expense.sample.oversized',
                  'Oversized attachment',
                  reviewing || busy
                      ? null
                      : () => unawaited(
                          current.addAttachment(
                            sampleText('oversized.txt', bytes: 129 * 1024),
                          ),
                        ),
                  icon: Icons.warning_amber_outlined,
                ),
              ]),
              const SizedBox(height: 12),
              wrapControls([
                control(
                  'expense.save',
                  'Save metadata',
                  reviewing || busy ? null : save,
                  icon: Icons.save_outlined,
                ),
                primaryControl(
                  'expense.simulateRestart',
                  'Simulate restart',
                  reviewing || busy ? null : restart,
                  icon: Icons.restart_alt,
                ),
              ]),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.cardSubtle,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.info_outline,
                        size: 18,
                        color: tokens.mutedText,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status,
                        key: const ValueKey('expense.status'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (reviewing) ...[
          const SizedBox(height: 16),
          RecoveryPanel(
            prefix: 'expense',
            controller: current,
            allowDocumentReselection: true,
            onChanged: () => _reviewChanged(current),
          ),
        ],
        const SizedBox(height: 16),
        flowWidget(
          'expense.flow',
          current,
          disabled: reviewing || busy,
          emptyHint: 'Allowed: PDF, TXT, PNG up to 128 KiB per file.',
        ),
      ],
    );
  }

  void _reviewChanged(AttachmentFlowController current) {
    if (current.recovery!.state != AttachmentCheckpointState.active) return;
    setState(() {
      reviewing = false;
      status = 'Draft review complete.';
    });
    unawaited(
      widget.pickerRecovery?.restoreInto(DemoPickerTarget.expense, current),
    );
  }
}

/// Explicit metadata-only review. Selecting a fresh file revalidates it without
/// inferring its identity or a previous upload's outcome.
class RecoveryPanel extends StatefulWidget {
  const RecoveryPanel({
    super.key,
    required this.prefix,
    required this.controller,
    required this.onChanged,
    this.allowDocumentReselection = false,
  });

  final String prefix;
  final AttachmentFlowController controller;
  final VoidCallback onChanged;
  final bool allowDocumentReselection;

  @override
  State<RecoveryPanel> createState() => _RecoveryPanelState();
}

class _RecoveryPanelState extends State<RecoveryPanel> {
  bool busy = false;
  String note = 'Review every record before activating.';

  AttachmentCheckpointCoordinator get coordinator =>
      widget.controller.recovery!;

  String tag(String name) => '${widget.prefix}.$name';

  Future<void> run(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (_) {
      if (mounted) {
        setState(
          () => note =
              'Review could not complete. Check the recovery state and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirmDiscard(int index) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard saved attachment metadata?'),
        content: const Text(
          'The original file or server object is not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted) {
      setState(() => coordinator.discardRecord(index));
    }
  }

  Future<void> rebind(int index, {bool useDocumentPicker = false}) async {
    await run(() async {
      final accepted = await coordinator.resolveRecord(index, (record) async {
        if (record.requiresReconciliation) {
          if (mounted) {
            setState(
              () => note = 'Verify the backend receipt before reselecting this attachment.',
            );
          }
          return false;
        }
        final AttachmentFile file;
        if (useDocumentPicker) {
          final files = await widget.controller.picker!.pick(
            AttachmentSource.documents,
            allowMultiple: false,
          );
          if (!mounted || files == null || files.isEmpty) return false;
          file = files.first;
        } else {
          final mime = record.record.mimeType;
          file = mime == 'application/pdf'
              ? samplePdf('reselected_$index.pdf')
              : mime == 'image/png'
              ? samplePhoto('reselected_$index.png', index + 1, size: 128)
              : sampleText('reselected_$index.txt');
        }
        final item = await widget.controller.addAttachment(
          file,
          source: useDocumentPicker
              ? AttachmentSource.documents
              : AttachmentSource.programmatic,
        );
        if (!mounted) return false;
        if (item?.status == AttachmentStatus.ready) return true;
        if (item != null) widget.controller.removeAttachment(item.id);
        setState(() => note = 'The selected file did not pass validation.');
        return false;
      });
      if (mounted && accepted) {
        setState(() => note = 'Selected file validated.');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final state = coordinator.state;
    final result = coordinator.inspection;
    final unresolved = coordinator.unresolvedIndices.toList()..sort();

    return Container(
      key: ValueKey(tag('recovery.review')),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.warning, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tokens.warningContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.restore_page_outlined,
                  size: 20,
                  color: tokens.onWarningContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Recovery review', style: theme.textTheme.titleMedium),
                    Text(
                      note,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              StudioPill(
                label: state.name,
                backgroundColor: tokens.warningContainer,
                foregroundColor: tokens.onWarningContainer,
              ),
            ],
          ),
          if (busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 12),
          if (state == AttachmentCheckpointState.uninspected ||
              state == AttachmentCheckpointState.blocked)
            wrapControls([
              primaryControl(
                tag('inspect'),
                'Inspect saved metadata',
                busy
                    ? null
                    : () => run(() async {
                        await coordinator.inspect();
                      }),
                icon: Icons.manage_search_outlined,
              ),
              if (state == AttachmentCheckpointState.blocked)
                control(
                  tag('discard.snapshot'),
                  'Discard blocked snapshot',
                  busy
                      ? null
                      : () async {
                          final agree = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Discard snapshot?'),
                              content: const Text(
                                'Saved metadata will be deleted.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Keep'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Discard'),
                                ),
                              ],
                            ),
                          );
                          if (agree == true && mounted) {
                            await run(() async {
                              await coordinator.discardAndActivate();
                              widget.onChanged();
                            });
                          }
                        },
                  icon: Icons.delete_sweep_outlined,
                ),
            ]),
          if (state == AttachmentCheckpointState.reviewed) ...[
            StudioPill(
              label: 'Inspection: ${result?.outcome.name ?? 'ready'}',
              icon: Icons.fact_check_outlined,
              backgroundColor: tokens.infoContainer,
              foregroundColor: tokens.onInfoContainer,
            ),
            const SizedBox(height: 10),
            for (final index in unresolved)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.cardSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: result!.records[index].requiresReconciliation
                        ? tokens.warning
                        : tokens.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Record ${index + 1} • ${result.records[index].record.mimeType ?? 'unknown type'} • ${result.records[index].record.size} bytes',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      result.records[index].requiresReconciliation
                          ? 'Uncertain upload: reconciliation required.'
                          : 'Select a fresh file to continue.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: result.records[index].requiresReconciliation
                            ? tokens.warning
                            : tokens.mutedText,
                        fontWeight: result.records[index].requiresReconciliation
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 10),
                    wrapControls([
                      control(
                        tag(
                          index == unresolved.first
                              ? 'rebind.first'
                              : 'rebind.$index',
                        ),
                        'Reselect and validate sample',
                        busy ? null : () => rebind(index),
                        icon: Icons.file_open_outlined,
                      ),
                      if (widget.allowDocumentReselection)
                        control(
                          tag('rebind.document.$index'),
                          'Reselect file',
                          busy || result.records[index].requiresReconciliation
                              ? null
                              : () => rebind(index, useDocumentPicker: true),
                          icon: Icons.attach_file,
                        ),
                      control(
                        tag(
                          index == unresolved.first
                              ? 'discard.first'
                              : 'discard.$index',
                        ),
                        'Discard record',
                        busy ? null : () => confirmDiscard(index),
                        icon: Icons.delete_outline,
                      ),
                    ]),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            primaryControl(
              tag('continue'),
              'Continue with reviewed attachments',
              busy || unresolved.isNotEmpty
                  ? null
                  : () => run(() async {
                      coordinator.activate();
                      final ok = await widget.controller.flushRecovery();
                      if (!mounted) return;
                      if (ok) {
                        widget.onChanged();
                      } else {
                        setState(
                          () => note =
                              'Metadata save failed. Retry before uploading.',
                        );
                      }
                    }),
              icon: Icons.check_circle_outline,
            ),
          ],
          if (state == AttachmentCheckpointState.active)
            primaryControl(
              tag('retry.save'),
              'Retry metadata save',
              busy
                  ? null
                  : () => run(() async {
                      if (await widget.controller.flushRecovery()) {
                        widget.onChanged();
                      }
                    }),
              icon: Icons.save_outlined,
            ),
        ],
      ),
    );
  }
}

class BackendDemo extends StatelessWidget {
  const BackendDemo({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return StudioPageShell(
      title: 'Backend configuration',
      badgeLabel: 'Architecture',
      badgeIcon: Icons.settings_outlined,
      subtitle: 'Mock is the default on all five screens. No real endpoints, tokens or user data are sent.',
      children: [
        StudioSectionCard(
          title: 'REST',
          subtitle: 'Native Dio multipart & Browser bounded Fetch transport',
          icon: Icons.http_outlined,
          trailing: StudioPill(
            label: 'Core Package',
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Configure your approved HTTPS endpoint and explicitly supply request headers in the host app. The package includes native and browser transport tests against a local loopback server.',
              ),
              const SizedBox(height: 10),
              wrapControls([
                StudioPill(
                  label: 'HTTPS required',
                  icon: Icons.lock_outline,
                  backgroundColor: tokens.successContainer,
                  foregroundColor: tokens.onSuccessContainer,
                ),
                StudioPill(
                  label: 'Native progress & cancel',
                  backgroundColor: tokens.cardSubtle,
                  foregroundColor: tokens.mutedText,
                  borderColor: tokens.border,
                ),
                StudioPill(
                  label: 'Optional Idempotency-Key',
                  backgroundColor: tokens.cardSubtle,
                  foregroundColor: tokens.mutedText,
                  borderColor: tokens.border,
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StudioSectionCard(
          title: 'Firebase Storage',
          subtitle:
              'Isolated companion package: flutter_attachment_flow_firebase',
          icon: Icons.local_fire_department_outlined,
          trailing: StudioPill(
            label: 'Isolated',
            backgroundColor: tokens.infoContainer,
            foregroundColor: tokens.onInfoContainer,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Use the optional adapter with a host-initialized SDK and authenticated create-only storage rules; Linux is not supported.',
              ),
              const SizedBox(height: 10),
              wrapControls([
                StudioPill(
                  label: 'Progress & cancel',
                  backgroundColor: tokens.cardSubtle,
                  foregroundColor: tokens.mutedText,
                  borderColor: tokens.border,
                ),
                StudioPill(
                  label: 'No Linux SDK',
                  icon: Icons.info_outline,
                  backgroundColor: tokens.warningContainer,
                  foregroundColor: tokens.onWarningContainer,
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StudioSectionCard(
          title: 'Supabase Storage',
          subtitle:
              'Isolated companion package: flutter_attachment_flow_supabase',
          icon: Icons.storage_outlined,
          trailing: StudioPill(
            label: 'Isolated',
            backgroundColor: tokens.infoContainer,
            foregroundColor: tokens.onInfoContainer,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Use the optional adapter with a host-initialized SDK and private bucket RLS. No active cancellation or byte progress is claimed.',
              ),
              const SizedBox(height: 10),
              wrapControls([
                StudioPill(
                  label: 'No active cancel / progress',
                  icon: Icons.info_outline,
                  backgroundColor: tokens.warningContainer,
                  foregroundColor: tokens.onWarningContainer,
                ),
                StudioPill(
                  label: 'Private RLS scope',
                  backgroundColor: tokens.cardSubtle,
                  foregroundColor: tokens.mutedText,
                  borderColor: tokens.border,
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StudioSectionCard(
          title: 'Security defaults',
          subtitle: 'Fail-closed safeguards across all adapters',
          icon: Icons.shield_outlined,
          borderColor: tokens.success.withValues(alpha: 0.45),
          child: const Text(
            'No secrets in this demo. Scope object IDs, verify ownership on the server, and reconcile ambiguous upload outcomes before retry.',
          ),
        ),
      ],
    );
  }
}
