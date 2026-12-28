import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'core.dart';

/// Arrangement of attachment tiles.
enum AttachmentFlowLayout { list, grid, horizontal }

/// Localizable text for attachment controls and validation messages.
class AttachmentFlowLabels {
  /// Creates labels with English defaults.
  const AttachmentFlowLabels({
    this.add = 'Add attachment',
    this.sourceTitle = 'Choose an attachment source',
    this.empty = 'No attachments yet',
    this.camera = 'Take photo',
    this.gallery = 'Choose from gallery',
    this.documents = 'Browse documents',
    this.drop = 'Drop files',
    this.programmatic = 'Add file',
    this.remote = 'Add existing attachment',
    this.preview = 'Preview attachment',
    this.remove = 'Remove attachment',
    this.replace = 'Replace attachment',
    this.clear = 'Clear attachments',
    this.moveEarlier = 'Move earlier',
    this.moveLater = 'Move later',
    this.close = 'Close',
    this.selectionFailed = 'Could not select attachment. Try again.',
    this.required = 'Add the required attachments.',
    this.invalid = 'Resolve invalid attachments before continuing.',
    this.pending = 'Wait for the attachments to finish processing.',
    this.notUploaded = 'Finish uploading the attachments before continuing.',
    this.previewUnavailable = 'Preview unavailable',
    this.upload = 'Upload',
    this.retryUpload = 'Retry upload',
    this.cancelUpload = 'Cancel upload',
    this.uploadAll = 'Upload all',
    this.cancelAllUploads = 'Cancel uploads',
    this.uploading = 'Uploading',
    this.awaitingResponse = 'Awaiting server response',
    this.statuses = const {},
  });
  final String add,
      sourceTitle,
      empty,
      camera,
      gallery,
      documents,
      drop,
      programmatic,
      remote,
      preview,
      remove,
      replace,
      clear,
      moveEarlier,
      moveLater,
      close,
      selectionFailed,
      required,
      invalid,
      pending,
      notUploaded,
      previewUnavailable;
  final String upload,
      retryUpload,
      cancelUpload,
      uploadAll,
      cancelAllUploads,
      uploading,
      awaitingResponse;

  /// Override text for any attachment status.
  final Map<AttachmentStatus, String> statuses;

  /// User-facing source label.
  String source(AttachmentSource source) => switch (source) {
    AttachmentSource.camera => camera,
    AttachmentSource.gallery => gallery,
    AttachmentSource.documents => documents,
    AttachmentSource.drop => drop,
    AttachmentSource.programmatic => programmatic,
    AttachmentSource.remote => remote,
  };

  /// User-facing status label.
  String status(AttachmentStatus status) =>
      statuses[status] ??
      switch (status) {
        AttachmentStatus.selected => 'Selected',
        AttachmentStatus.validating => 'Validating',
        AttachmentStatus.invalid => 'Invalid',
        AttachmentStatus.compressing => 'Compressing',
        AttachmentStatus.ready => 'Ready',
        AttachmentStatus.queued => 'Queued',
        AttachmentStatus.uploading => 'Uploading',
        AttachmentStatus.uploaded => 'Uploaded',
        AttachmentStatus.failed => 'Failed',
        AttachmentStatus.cancelled => 'Cancelled',
        AttachmentStatus.interrupted => 'Interrupted',
      };
}

/// Visual overrides; by default uses the host Material theme.
class AttachmentFlowStyle {
  /// Creates visual overrides.
  const AttachmentFlowStyle({
    this.backgroundColor,
    this.borderColor,
    this.borderRadius = 16,
    this.spacing = 12,
    this.padding = const EdgeInsets.all(12),
  }) : assert(borderRadius >= 0),
       assert(spacing >= 0);
  final Color? backgroundColor, borderColor;
  final double borderRadius, spacing;
  final EdgeInsetsGeometry padding;
}

/// Actions for a custom tile. Null means the action is unavailable.
class AttachmentTileActions {
  const AttachmentTileActions({
    this.preview,
    this.remove,
    this.replace,
    this.moveEarlier,
    this.moveLater,
    this.upload,
    this.retryUpload,
    this.cancelUpload,
  });
  final VoidCallback? preview,
      remove,
      replace,
      moveEarlier,
      moveLater,
      upload,
      retryUpload,
      cancelUpload;
}

/// Custom tile retaining controller actions.
typedef AttachmentTileBuilder = Widget Function(
  BuildContext,
  AttachmentItem,
  AttachmentTileActions,
);

/// Custom preview. No automatic remote URL fetch occurs in the default preview.
typedef AttachmentPreviewBuilder = Widget Function(
  BuildContext,
  AttachmentItem,
);

/// Application-provided replacement picker.
typedef AttachmentReplacementPicker = Future<AttachmentFile?> Function(
  BuildContext,
  AttachmentItem,
);

/// Custom source selector; callback ignores unavailable/disabled sources.
typedef AttachmentSourceMenuBuilder = Widget Function(
  BuildContext,
  Set<AttachmentSource>,
  ValueChanged<AttachmentSource>,
  bool,
);

/// Accessible attachment collection. Controller is owned by the caller.
/// Disabled or read-only mode blocks new UI actions; an already-running native
/// picker can still complete through the controller (no OS cancellation claim).
class AttachmentFlow extends StatefulWidget {
  /// Attaches the controller with optional customization.
  const AttachmentFlow({
    super.key,
    required this.controller,
    this.layout = AttachmentFlowLayout.list,
    this.enabled = true,
    this.readOnly = false,
    this.allowMultiple = true,
    this.maxPreviewBytes = 4 * 1024 * 1024,
    this.labels = const AttachmentFlowLabels(),
    this.style = const AttachmentFlowStyle(),
    this.tileBuilder,
    this.previewBuilder,
    this.emptyBuilder,
    this.sourceMenuBuilder,
    this.replacementPicker,
    this.onChanged,
  }) : assert(maxPreviewBytes > 0);
  final AttachmentFlowController controller;
  final AttachmentFlowLayout layout;
  final bool enabled, readOnly, allowMultiple;

  /// Maximum input bytes read for each default local preview.
  final int maxPreviewBytes;
  final AttachmentFlowLabels labels;
  final AttachmentFlowStyle style;
  final AttachmentTileBuilder? tileBuilder;
  final AttachmentPreviewBuilder? previewBuilder;
  final WidgetBuilder? emptyBuilder;
  final AttachmentSourceMenuBuilder? sourceMenuBuilder;
  final AttachmentReplacementPicker? replacementPicker;
  final ValueChanged<List<AttachmentItem>>? onChanged;
  @override
  State<AttachmentFlow> createState() => _AttachmentFlowState();
}

class _AttachmentFlowState extends State<AttachmentFlow> {
  bool _busy = false, _choosing = false;
  String? _selectionError;
  int _generation = 0;
  Object? _activeOperation;
  bool get _canEdit => widget.enabled && !widget.readOnly;
  bool _same(AttachmentFlowController controller, int generation) =>
      mounted &&
      generation == _generation &&
      identical(widget.controller, controller) &&
      !controller.isDisposed;
  bool _canAct(AttachmentFlowController controller, int generation) =>
      _same(controller, generation) && _canEdit && !_busy && !_choosing;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant AttachmentFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedController = !identical(
      widget.controller,
      oldWidget.controller,
    );
    if (changedController ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.readOnly != widget.readOnly) {
      _generation++;
    }
    if (changedController) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _busy = false;
      _choosing = false;
      _activeOperation = null;
      _selectionError = null;
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call(widget.controller.items);
  }

  @override
  void dispose() {
    _generation++;
    _activeOperation = null;
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  Future<void> _chooseSource() async {
    final controller = widget.controller;
    final generation = _generation;
    if (!_canAct(controller, generation) ||
        controller.supportedSources.isEmpty) {
      return;
    }
    final sources = controller.supportedSources;
    final labels = widget.labels;
    final operation = Object();
    setState(() {
      _choosing = true;
      _activeOperation = operation;
    });
    AttachmentSource? source;
    try {
      source = await showModalBottomSheet<AttachmentSource>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    labels.sourceTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                for (final value in sources)
                  ListTile(
                    leading: Icon(_sourceIcon(value)),
                    title: Text(labels.source(value)),
                    onTap: () => Navigator.of(context).pop(value),
                  ),
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted && identical(_activeOperation, operation)) {
        setState(() {
          _choosing = false;
          _activeOperation = null;
        });
      }
    }
    if (source != null && _canAct(controller, generation)) await _pick(source);
  }

  Future<void> _pick(AttachmentSource source) async {
    final controller = widget.controller;
    final generation = _generation;
    if (!_canAct(controller, generation) ||
        !controller.supportedSources.contains(source)) {
      return;
    }
    final operation = Object();
    setState(() {
      _busy = true;
      _activeOperation = operation;
      _selectionError = null;
    });
    try {
      await controller.pick(source, allowMultiple: widget.allowMultiple);
    } catch (_) {
      if (_same(controller, generation)) {
        setState(() => _selectionError = widget.labels.selectionFailed);
      }
    } finally {
      if (mounted && identical(_activeOperation, operation)) {
        setState(() {
          _busy = false;
          _activeOperation = null;
        });
      }
    }
  }

  Future<void> _replace(AttachmentItem item) async {
    final picker = widget.replacementPicker;
    final controller = widget.controller;
    final generation = _generation;
    if (!_canAct(controller, generation) || picker == null) return;
    final operation = Object();
    setState(() {
      _busy = true;
      _activeOperation = operation;
      _selectionError = null;
    });
    try {
      final file = await picker(context, item);
      if (file != null &&
          _same(controller, generation) &&
          _canEdit &&
          identical(_activeOperation, operation) &&
          controller.items.any((current) => identical(current, item))) {
        await controller.replaceAttachment(item.id, file);
      }
    } catch (_) {
      if (_same(controller, generation)) {
        setState(() => _selectionError = widget.labels.selectionFailed);
      }
    } finally {
      if (mounted && identical(_activeOperation, operation)) {
        setState(() {
          _busy = false;
          _activeOperation = null;
        });
      }
    }
  }

  void _preview(AttachmentItem item) {
    if (!widget.enabled) return;
    final labels = widget.labels;
    final custom = widget.previewBuilder;
    final limit = widget.maxPreviewBytes;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 480,
          child:
              custom?.call(context, item) ??
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 200,
                    width: double.infinity,
                    child: _LocalPreview(
                      item: item,
                      limit: limit,
                      fit: BoxFit.contain,
                      cacheWidth: 1200,
                      fallback: labels.previewUnavailable,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(_fileSize(item.size)),
                ],
              ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(labels.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final generation = _generation;
    final items = widget.controller.items;
    final sources = widget.controller.supportedSources;
    final labels = widget.labels;
    final style = widget.style;
    final colors = Theme.of(context).colorScheme;
    final issue = _selectionError ?? widget.controller.lastIssue?.message;
    final canPick = _canEdit && !_busy && !_choosing && sources.isNotEmpty;
    final tiles = <Widget>[
      for (var index = 0; index < items.length; index++)
        _tile(context, items, index),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.backgroundColor ?? colors.surface,
        border: Border.all(color: style.borderColor ?? colors.outlineVariant),
        borderRadius: BorderRadius.circular(style.borderRadius),
      ),
      child: Padding(
        padding: style.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: style.spacing,
              runSpacing: style.spacing,
              children: [
                Text(
                  '${items.length} · ${_fileSize(widget.controller.totalSize)}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                if (!widget.readOnly && sources.isNotEmpty)
                  widget.sourceMenuBuilder?.call(context, sources, (source) {
                        if (_canAct(controller, generation)) {
                          _pick(source);
                        }
                      }, canPick) ??
                      FilledButton.icon(
                        onPressed: canPick
                            ? () {
                                if (_canAct(controller, generation)) {
                                  _chooseSource();
                                }
                              }
                            : null,
                        icon: const Icon(Icons.add),
                        label: Text(labels.add),
                      ),
                if (_canEdit && !_busy && !_choosing && items.isNotEmpty)
                  TextButton.icon(
                    onPressed: () {
                      if (_canAct(controller, generation)) {
                        controller.clearAttachments();
                      }
                    },
                    icon: const Icon(Icons.clear_all),
                    label: Text(labels.clear),
                  ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            if (issue != null)
              Padding(
                padding: EdgeInsets.only(top: style.spacing),
                child: Semantics(
                  liveRegion: true,
                  child: Text(issue, style: TextStyle(color: colors.error)),
                ),
              ),
            SizedBox(height: style.spacing),
            if (items.isEmpty)
              widget.emptyBuilder?.call(context) ??
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.attach_file,
                            color: colors.outline,
                            size: 32,
                          ),
                          const SizedBox(height: 8),
                          Text(labels.empty, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  )
            else if (controller.uploadAdapter == null)
              _arrange(tiles, style.spacing)
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _uploadToolbar(controller, generation),
                  SizedBox(height: style.spacing),
                  _arrange(tiles, style.spacing),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _uploadToolbar(AttachmentFlowController controller, int generation) {
    final items = controller.items;
    final labels = widget.labels;
    final editable = _canAct(controller, generation);
    final active = items
        .where((i) => i.status == AttachmentStatus.uploading)
        .toList();
    final queued = items
        .where((i) => i.status == AttachmentStatus.queued)
        .length;
    final ready = items.any(_canUpload);
    final done = items
        .where((i) => i.status == AttachmentStatus.uploaded)
        .length;
    final canCancel = items.any(_canCancelUpload);
    int sent = 0, total = 0;
    bool known = true;
    for (final item in active) {
      final p = item.uploadProgress;
      if (p == null || p.total == null || p.total! <= 0) {
        known = false;
      } else {
        sent += p.sent;
        total += p.total!;
      }
    }
    final fraction = !known || total == 0
        ? null
        : (sent / total).clamp(0.0, 1.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (active.isNotEmpty)
          LinearProgressIndicator(
            value: fraction,
            semanticsLabel: fraction == 1.0
                ? labels.awaitingResponse
                : labels.uploading,
          ),
        if (active.isNotEmpty || queued > 0 || done > 0)
          Text('$done/${items.length}'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (editable && ready)
              OutlinedButton.icon(
                onPressed: () async {
                  if (!_canAct(controller, generation)) return;
                  await controller.uploadAll();
                },
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(labels.uploadAll),
              ),
            if (editable && canCancel)
              OutlinedButton.icon(
                onPressed: () {
                  if (!_canAct(controller, generation)) return;
                  controller.cancelAllUploads();
                },
                icon: const Icon(Icons.cancel_outlined),
                label: Text(labels.cancelAllUploads),
              ),
          ],
        ),
      ],
    );
  }

  bool _canUpload(AttachmentItem item) =>
      widget.controller.uploadAdapter != null &&
      item.status == AttachmentStatus.ready;
  bool _canRetryUpload(AttachmentItem item) {
    final adapter = widget.controller.uploadAdapter;
    final failure = item.uploadFailure;
    return adapter != null &&
        const {
          AttachmentStatus.failed,
          AttachmentStatus.cancelled,
        }.contains(item.status) &&
        (item.status == AttachmentStatus.cancelled ||
            failure?.retryable == true) &&
        (!(failure?.outcomeUnknown ?? true) || adapter.supportsIdempotency);
  }

  bool _canCancelUpload(AttachmentItem item) {
    final adapter = widget.controller.uploadAdapter;
    return adapter != null &&
        (item.status == AttachmentStatus.queued ||
            (item.status == AttachmentStatus.uploading &&
                adapter.supportsCancellation));
  }

  Widget _arrange(List<Widget> tiles, double spacing) =>
      switch (widget.layout) {
        AttachmentFlowLayout.list => Column(
          children: [
            for (var index = 0; index < tiles.length; index++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: index + 1 == tiles.length ? 0 : spacing,
                ),
                child: tiles[index],
              ),
          ],
        ),
        AttachmentFlowLayout.horizontal => LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.hasBoundedWidth
                ? constraints.maxWidth.clamp(160.0, 300.0).toDouble()
                : 280.0;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var index = 0; index < tiles.length; index++)
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        end: index + 1 == tiles.length ? 0 : spacing,
                      ),
                      child: SizedBox(width: width, child: tiles[index]),
                    ),
                ],
              ),
            );
          },
        ),
        AttachmentFlowLayout.grid => LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : 320.0;
            final columns = ((width + spacing) / (230 + spacing)).floor().clamp(
              1,
              4,
            );
            final tileWidth = (width - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final tile in tiles)
                  SizedBox(width: tileWidth, child: tile),
              ],
            );
          },
        ),
      };
  Widget _tile(BuildContext context, List<AttachmentItem> items, int index) {
    final item = items[index];
    final controller = widget.controller;
    final generation = _generation;
    final editable = _canAct(controller, generation);
    AttachmentItem? current() {
      if (!_same(controller, generation)) return null;
      for (final candidate in controller.items) {
        if (candidate.id == item.id) return candidate;
      }
      return null;
    }

    void move(int delta) {
      if (!_canAct(controller, generation)) return;
      final all = controller.items;
      final actual = all.indexWhere((candidate) => candidate.id == item.id);
      if (actual < 0 || actual + delta < 0 || actual + delta >= all.length) {
        return;
      }
      controller.reorderAttachments(
        actual,
        delta < 0 ? actual - 1 : actual + 2,
      );
    }

    final actions = AttachmentTileActions(
      preview: widget.enabled
          ? () {
              final active = current();
              if (widget.enabled && active != null) _preview(active);
            }
          : null,
      remove: editable
          ? () {
              if (_canAct(controller, generation) && current() != null) {
                controller.removeAttachment(item.id);
              }
            }
          : null,
      replace: editable && widget.replacementPicker != null
          ? () {
              final active = current();
              if (active != null && _canAct(controller, generation)) {
                _replace(active);
              }
            }
          : null,
      moveEarlier: editable && index > 0 ? () => move(-1) : null,
      moveLater: editable && index + 1 < items.length ? () => move(1) : null,
      upload: editable && _canUpload(item)
          ? () async {
              if (!_canAct(controller, generation)) return;
              final live = current();
              if (live != null && _canUpload(live)) {
                await controller.upload(live.id);
              }
            }
          : null,
      retryUpload: editable && _canRetryUpload(item)
          ? () async {
              if (!_canAct(controller, generation)) return;
              final live = current();
              if (live != null && _canRetryUpload(live)) {
                await controller.retryUpload(live.id);
              }
            }
          : null,
      cancelUpload: editable && _canCancelUpload(item)
          ? () {
              if (!_canAct(controller, generation)) return;
              final live = current();
              if (live != null && _canCancelUpload(live)) {
                controller.cancelUpload(live.id);
              }
            }
          : null,
    );
    return KeyedSubtree(
      key: ValueKey(item.id),
      child:
          widget.tileBuilder?.call(context, item, actions) ??
          _DefaultAttachmentTile(
            item: item,
            actions: actions,
            labels: widget.labels,
            maxPreviewBytes: widget.maxPreviewBytes,
          ),
    );
  }
}

IconData _sourceIcon(AttachmentSource source) => switch (source) {
  AttachmentSource.camera => Icons.photo_camera_outlined,
  AttachmentSource.gallery => Icons.photo_library_outlined,
  AttachmentSource.documents => Icons.folder_open_outlined,
  AttachmentSource.drop => Icons.file_upload_outlined,
  AttachmentSource.programmatic => Icons.add,
  AttachmentSource.remote => Icons.link,
};
String _fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

bool _isLocalImage(AttachmentItem item) =>
    item.file != null &&
    item.mimeType?.startsWith('image/') == true &&
    item.size > 0 &&
    item.issues.isEmpty &&
    (item.status == AttachmentStatus.ready ||
        item.status == AttachmentStatus.uploaded);

class _LocalPreview extends StatefulWidget {
  const _LocalPreview({
    required this.item,
    required this.limit,
    required this.fit,
    required this.cacheWidth,
    this.fallback,
  });
  final AttachmentItem item;
  final int limit, cacheWidth;
  final BoxFit fit;
  final String? fallback;
  @override
  State<_LocalPreview> createState() => _LocalPreviewState();
}

class _LocalPreviewState extends State<_LocalPreview> {
  Future<Uint8List?>? _bytes;
  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant _LocalPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item.file, widget.item.file) ||
        oldWidget.item.size != widget.item.size ||
        oldWidget.item.mimeType != widget.item.mimeType ||
        oldWidget.item.status != widget.item.status ||
        oldWidget.item.issues.length != widget.item.issues.length ||
        oldWidget.limit != widget.limit) {
      _start();
    }
  }

  void _start() {
    final file = widget.item.file;
    _bytes =
        _isLocalImage(widget.item) &&
            widget.item.size <= widget.limit &&
            file != null
        ? _read(file, widget.limit)
        : null;
  }

  Future<Uint8List?> _read(AttachmentFile file, int limit) async {
    try {
      return await file.readBytes(maxBytes: limit);
    } catch (_) {
      return null;
    }
  }

  Widget _placeholder() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          widget.item.mimeType == 'application/pdf'
              ? Icons.picture_as_pdf_outlined
              : Icons.insert_drive_file_outlined,
        ),
        if (widget.fallback != null)
          Text(widget.fallback!, textAlign: TextAlign.center),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => _bytes == null
      ? _placeholder()
      : FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (snapshot.connectionState != ConnectionState.done ||
                data == null) {
              return _placeholder();
            }
            return Image.memory(
              data,
              cacheWidth: widget.cacheWidth,
              fit: widget.fit,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => _placeholder(),
            );
          },
        );
}

class _DefaultAttachmentTile extends StatelessWidget {
  const _DefaultAttachmentTile({
    required this.item,
    required this.actions,
    required this.labels,
    required this.maxPreviewBytes,
  });
  final AttachmentItem item;
  final AttachmentTileActions actions;
  final AttachmentFlowLabels labels;
  final int maxPreviewBytes;
  Widget _action(String label, IconData icon, VoidCallback action) => Semantics(
    label: '$label: ${item.name}',
    button: true,
    enabled: true,
    onTap: action,
    excludeSemantics: true,
    child: IconButton(tooltip: label, onPressed: action, icon: Icon(icon)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final failed =
        item.status == AttachmentStatus.invalid ||
        item.status == AttachmentStatus.failed;
    final pending =
        item.status == AttachmentStatus.validating ||
        item.status == AttachmentStatus.compressing ||
        item.status == AttachmentStatus.uploading ||
        item.status == AttachmentStatus.queued;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  excludeSemantics: true,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: ColoredBox(
                        color: colors.surfaceContainerHighest,
                        child: _LocalPreview(
                          item: item,
                          limit: maxPreviewBytes,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(_fileSize(item.size)),
                      Semantics(
                        liveRegion: pending || failed,
                        child: Text(
                          labels.status(item.status),
                          style: TextStyle(
                            color: failed
                                ? colors.error
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (pending && item.status != AttachmentStatus.uploading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
            if (item.status == AttachmentStatus.uploading)
              Builder(
                builder: (context) {
                  final p = item.uploadProgress;
                  final total = p?.total;
                  final sent = p?.sent ?? 0;
                  final fraction = total == null || total <= 0
                      ? null
                      : (sent / total).clamp(0.0, 1.0).toDouble();
                  final message = fraction == 1.0
                      ? labels.awaitingResponse
                      : labels.uploading;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: fraction,
                        semanticsLabel: message,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        total == null ? message : '$message · $sent/$total B',
                      ),
                    ],
                  );
                },
              ),
            for (final issue in item.issues)
              Text(issue.message, style: TextStyle(color: colors.error)),
            Wrap(
              spacing: 2,
              children: [
                if (actions.upload != null)
                  IconButton(
                    tooltip: labels.upload,
                    onPressed: actions.upload,
                    icon: const Icon(Icons.cloud_upload_outlined),
                  ),
                if (actions.retryUpload != null)
                  IconButton(
                    tooltip: labels.retryUpload,
                    onPressed: actions.retryUpload,
                    icon: const Icon(Icons.refresh),
                  ),
                if (actions.cancelUpload != null)
                  IconButton(
                    tooltip: labels.cancelUpload,
                    onPressed: actions.cancelUpload,
                    icon: const Icon(Icons.cancel_outlined),
                  ),
                if (actions.preview != null)
                  _action(
                    labels.preview,
                    Icons.visibility_outlined,
                    actions.preview!,
                  ),
                if (actions.replace != null)
                  _action(labels.replace, Icons.find_replace, actions.replace!),
                if (actions.moveEarlier != null)
                  _action(
                    labels.moveEarlier,
                    Icons.arrow_upward,
                    actions.moveEarlier!,
                  ),
                if (actions.moveLater != null)
                  _action(
                    labels.moveLater,
                    Icons.arrow_downward,
                    actions.moveLater!,
                  ),
                if (actions.remove != null)
                  _action(labels.remove, Icons.delete_outline, actions.remove!),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Form-compatible field. Reset clears the attached controller's list.
class AttachmentFlowFormField extends FormField<List<AttachmentItem>> {
  /// Rejects pending/invalid items; optionally requires count and uploads.
  AttachmentFlowFormField({
    super.key,
    required this.controller,
    this.layout = AttachmentFlowLayout.list,
    super.enabled,
    this.readOnly = false,
    this.labels = const AttachmentFlowLabels(),
    this.style = const AttachmentFlowStyle(),
    this.minAttachments = 0,
    this.requireUploaded = false,
    this.tileBuilder,
    this.previewBuilder,
    this.replacementPicker,
    FormFieldValidator<List<AttachmentItem>>? validator,
    super.onSaved,
    super.autovalidateMode,
  }) : assert(minAttachments >= 0),
       super(
         initialValue: const <AttachmentItem>[],
         validator: (value) {
           final items = value ?? const <AttachmentItem>[];
           if (items.any((item) => item.status == AttachmentStatus.invalid)) {
             return labels.invalid;
           }
           if (items.any(
             (item) =>
                 item.status == AttachmentStatus.selected ||
                 item.status == AttachmentStatus.validating ||
                 item.status == AttachmentStatus.compressing,
           )) {
             return labels.pending;
           }
           final valid = items
               .where(
                 (item) =>
                     item.status == AttachmentStatus.ready ||
                     item.status == AttachmentStatus.uploaded,
               )
               .length;
           if (valid < minAttachments) return labels.required;
           if (requireUploaded &&
               items.any((item) => item.status != AttachmentStatus.uploaded)) {
             return labels.notUploaded;
           }
           return validator?.call(value);
         },
         builder: (state) => (state as _AttachmentFlowFormFieldState).content(),
       );
  final AttachmentFlowController controller;
  final AttachmentFlowLayout layout;
  final bool readOnly, requireUploaded;
  final AttachmentFlowLabels labels;
  final AttachmentFlowStyle style;
  final int minAttachments;
  final AttachmentTileBuilder? tileBuilder;
  final AttachmentPreviewBuilder? previewBuilder;
  final AttachmentReplacementPicker? replacementPicker;
  @override
  FormFieldState<List<AttachmentItem>> createState() =>
      _AttachmentFlowFormFieldState();
}

class _AttachmentFlowFormFieldState
    extends FormFieldState<List<AttachmentItem>> {
  @override
  AttachmentFlowFormField get widget => super.widget as AttachmentFlowFormField;
  bool _resetting = false;
  @override
  void initState() {
    super.initState();
    setValue(widget.controller.items);
    widget.controller.addListener(_sync);
  }

  void _sync() {
    if (mounted && !_resetting) didChange(widget.controller.items);
  }

  @override
  void didUpdateWidget(covariant AttachmentFlowFormField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
      setValue(widget.controller.items);
    }
  }

  @override
  void reset() {
    _resetting = true;
    try {
      widget.controller.clearAttachments();
      super.reset();
    } finally {
      _resetting = false;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    super.dispose();
  }

  Widget content() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AttachmentFlow(
        controller: widget.controller,
        enabled: widget.enabled,
        readOnly: widget.readOnly,
        layout: widget.layout,
        labels: widget.labels,
        style: widget.style,
        tileBuilder: widget.tileBuilder,
        previewBuilder: widget.previewBuilder,
        replacementPicker: widget.replacementPicker,
      ),
      if (errorText != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              errorText!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
    ],
  );
}
