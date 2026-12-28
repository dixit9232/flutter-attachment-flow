import 'dart:typed_data';

import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:material_ui/material_ui.dart';

import 'studio_theme.dart';

/// Shared responsive page container for all Studio screens.
class StudioPageShell extends StatelessWidget {
  const StudioPageShell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.badgeLabel,
    this.badgeIcon,
    this.actions,
    this.maxWidth = 960,
  });

  final String title;
  final String subtitle;
  final String? badgeLabel;
  final IconData? badgeIcon;
  final List<Widget>? actions;
  final double maxWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
            if (badgeLabel != null) ...[
              const SizedBox(width: 10),
              StudioPill(
                label: badgeLabel!,
                icon: badgeIcon,
                backgroundColor: theme.colorScheme.primaryContainer,
                foregroundColor: theme.colorScheme.onPrimaryContainer,
              ),
            ],
          ],
        ),
        actions: actions,
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = constraints.maxWidth >= 900
                ? 32.0
                : constraints.maxWidth >= 600
                ? 24.0
                : 16.0;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: horizontal,
                vertical: 20,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: tokens.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                badgeIcon ?? Icons.tune_outlined,
                                size: 20,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                subtitle,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      ...children,
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Clean card grouping related controls, forms, or telemetry.
class StudioSectionCard extends StatelessWidget {
  const StudioSectionCard({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.icon,
    this.trailing,
    this.borderColor,
    this.backgroundColor,
    this.padding = const EdgeInsets.all(16),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final Color? borderColor;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? tokens.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// Compact badge pairing icon and text (never color alone).
class StudioPill extends StatelessWidget {
  const StudioPill({
    super.key,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.icon,
    this.borderColor,
  });

  final String label;
  final IconData? icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(999),
      border: borderColor == null ? null : Border.all(color: borderColor!),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          ExcludeSemantics(child: Icon(icon, size: 14, color: foregroundColor)),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foregroundColor,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );
}

/// Compact metric card using tabular figures to prevent numeric jitter.
class StudioMetricTile extends StatelessWidget {
  const StudioMetricTile({
    super.key,
    required this.text,
    required this.icon,
    this.textKey,
    this.toneColor,
  });

  final String text;
  final IconData icon;
  final Key? textKey;
  final Color? toneColor;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final accent = toneColor ?? theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.cardSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 16, color: accent)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              key: textKey,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stylized attachment workflow container preserving direct [ValueKey] on [AttachmentFlow].
Widget studioFlowWidget(
  String key,
  AttachmentFlowController controller, {
  bool disabled = false,
  AttachmentFlowLayout layout = AttachmentFlowLayout.list,
  String? emptyHint,
}) => _StudioFlowWrapper(
  flowKey: ValueKey(key),
  controller: controller,
  disabled: disabled,
  layout: layout,
  emptyHint: emptyHint,
);

class _StudioFlowWrapper extends StatelessWidget {
  const _StudioFlowWrapper({
    required this.flowKey,
    required this.controller,
    required this.disabled,
    required this.layout,
    this.emptyHint,
  });

  final Key flowKey;
  final AttachmentFlowController controller;
  final bool disabled;
  final AttachmentFlowLayout layout;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    return AttachmentFlow(
      key: flowKey,
      controller: controller,
      readOnly: disabled,
      layout: layout,
      style: AttachmentFlowStyle(
        backgroundColor: tokens.card,
        borderColor: tokens.border,
        borderRadius: 16,
        spacing: 12,
        padding: const EdgeInsets.all(16),
      ),
      emptyBuilder: (context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        decoration: BoxDecoration(
          color: tokens.cardSubtle,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tokens.borderStrong),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.cloud_upload_outlined,
                color: theme.colorScheme.onPrimaryContainer,
                size: 22,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'No attachments yet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            if (emptyHint != null) ...[
              const SizedBox(height: 4),
              Text(
                emptyHint!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.mutedText,
                ),
              ),
            ],
          ],
        ),
      ),
      tileBuilder: (context, item, actions) =>
          _StudioAttachmentTile(item: item, actions: actions),
    );
  }
}

class _StudioAttachmentTile extends StatelessWidget {
  const _StudioAttachmentTile({required this.item, required this.actions});

  final AttachmentItem item;
  final AttachmentTileActions actions;

  ({String label, IconData icon, Color bg, Color fg}) _statusBadge(
    BuildContext context,
  ) {
    final tokens = StudioTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return switch (item.status) {
      AttachmentStatus.selected => (
        label: 'Selected',
        icon: Icons.radio_button_checked_outlined,
        bg: tokens.cardSubtle,
        fg: tokens.mutedText,
      ),
      AttachmentStatus.validating => (
        label: 'Validating',
        icon: Icons.fact_check_outlined,
        bg: tokens.infoContainer,
        fg: tokens.onInfoContainer,
      ),
      AttachmentStatus.invalid => (
        label: 'Invalid',
        icon: Icons.error_outline,
        bg: tokens.dangerContainer,
        fg: tokens.onDangerContainer,
      ),
      AttachmentStatus.compressing => (
        label: 'Compressing',
        icon: Icons.compress_outlined,
        bg: tokens.infoContainer,
        fg: tokens.onInfoContainer,
      ),
      AttachmentStatus.ready => (
        label: 'Ready',
        icon: Icons.check_circle_outline,
        bg: scheme.primaryContainer,
        fg: scheme.onPrimaryContainer,
      ),
      AttachmentStatus.queued => (
        label: 'Queued',
        icon: Icons.schedule_outlined,
        bg: tokens.warningContainer,
        fg: tokens.onWarningContainer,
      ),
      AttachmentStatus.uploading => (
        label: 'Uploading',
        icon: Icons.cloud_upload_outlined,
        bg: tokens.infoContainer,
        fg: tokens.onInfoContainer,
      ),
      AttachmentStatus.uploaded => (
        label: 'Uploaded',
        icon: Icons.cloud_done_outlined,
        bg: tokens.successContainer,
        fg: tokens.onSuccessContainer,
      ),
      AttachmentStatus.failed => (
        label: 'Failed',
        icon: Icons.warning_amber_rounded,
        bg: tokens.dangerContainer,
        fg: tokens.onDangerContainer,
      ),
      AttachmentStatus.cancelled => (
        label: 'Cancelled',
        icon: Icons.cancel_outlined,
        bg: tokens.warningContainer,
        fg: tokens.onWarningContainer,
      ),
      AttachmentStatus.interrupted => (
        label: 'Interrupted',
        icon: Icons.sync_problem_outlined,
        bg: tokens.warningContainer,
        fg: tokens.onWarningContainer,
      ),
    };
  }

  Widget _actionButton(String label, IconData icon, VoidCallback onPressed) =>
      Semantics(
        label: '$label: ${item.name}',
        button: true,
        enabled: true,
        onTap: onPressed,
        excludeSemantics: true,
        child: IconButton(
          tooltip: label,
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final badge = _statusBadge(context);
    final failed =
        item.status == AttachmentStatus.invalid ||
        item.status == AttachmentStatus.failed;
    final pending =
        item.status == AttachmentStatus.validating ||
        item.status == AttachmentStatus.compressing ||
        item.status == AttachmentStatus.uploading ||
        item.status == AttachmentStatus.queued;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.cardSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: failed ? tokens.danger.withValues(alpha: 0.45) : tokens.border,
        ),
      ),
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
                    borderRadius: BorderRadius.circular(10),
                    child: ColoredBox(
                      color: tokens.card,
                      child: _StudioThumbnail(item: item),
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
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _formatBytes(item.size),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.mutedText,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Semantics(
                          liveRegion: pending || failed,
                          child: StudioPill(
                            label: badge.label,
                            icon: badge.icon,
                            backgroundColor: badge.bg,
                            foregroundColor: badge.fg,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (pending && item.status != AttachmentStatus.uploading) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: const LinearProgressIndicator(minHeight: 5),
            ),
          ],
          if (item.status == AttachmentStatus.uploading) ...[
            const SizedBox(height: 10),
            Builder(
              builder: (context) {
                final progress = item.uploadProgress;
                final total = progress?.total;
                final sent = progress?.sent ?? 0;
                final fraction = total == null || total <= 0
                    ? null
                    : (sent / total).clamp(0.0, 1.0).toDouble();
                final label = fraction == 1.0
                    ? 'Awaiting server response'
                    : 'Uploading';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 6,
                        semanticsLabel: label,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      total == null ? label : '$label · $sent/$total B',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.mutedText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (item.issues.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.dangerContainer,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: tokens.danger.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final issue in item.issues)
                          Text(
                            issue.message,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.onDangerContainer,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (actions.upload != null)
                _actionButton(
                  'Upload',
                  Icons.cloud_upload_outlined,
                  actions.upload!,
                ),
              if (actions.retryUpload != null)
                _actionButton(
                  'Retry upload',
                  Icons.refresh,
                  actions.retryUpload!,
                ),
              if (actions.cancelUpload != null)
                _actionButton(
                  'Cancel upload',
                  Icons.cancel_outlined,
                  actions.cancelUpload!,
                ),
              if (actions.preview != null)
                _actionButton(
                  'Preview attachment',
                  Icons.visibility_outlined,
                  actions.preview!,
                ),
              if (actions.replace != null)
                _actionButton(
                  'Replace attachment',
                  Icons.find_replace,
                  actions.replace!,
                ),
              if (actions.moveEarlier != null)
                _actionButton(
                  'Move earlier',
                  Icons.arrow_upward,
                  actions.moveEarlier!,
                ),
              if (actions.moveLater != null)
                _actionButton(
                  'Move later',
                  Icons.arrow_downward,
                  actions.moveLater!,
                ),
              if (actions.remove != null)
                _actionButton(
                  'Remove attachment',
                  Icons.delete_outline,
                  actions.remove!,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StudioThumbnail extends StatefulWidget {
  const _StudioThumbnail({required this.item});
  final AttachmentItem item;

  @override
  State<_StudioThumbnail> createState() => _StudioThumbnailState();
}

class _StudioThumbnailState extends State<_StudioThumbnail> {
  static const int _maxPreviewBytes = 4 * 1024 * 1024;
  Future<Uint8List?>? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _StudioThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item.file, widget.item.file) ||
        oldWidget.item.size != widget.item.size ||
        oldWidget.item.mimeType != widget.item.mimeType ||
        oldWidget.item.status != widget.item.status ||
        oldWidget.item.issues.length != widget.item.issues.length) {
      _load();
    }
  }

  void _load() {
    final item = widget.item;
    final file = item.file;
    final canPreview =
        file != null &&
        item.mimeType?.startsWith('image/') == true &&
        item.size > 0 &&
        item.size <= _maxPreviewBytes &&
        item.issues.isEmpty &&
        (item.status == AttachmentStatus.ready ||
            item.status == AttachmentStatus.uploaded);
    _bytes = canPreview ? _readSafely(file) : null;
  }

  Future<Uint8List?> _readSafely(AttachmentFile file) async {
    try {
      return await file.readBytes(maxBytes: _maxPreviewBytes);
    } catch (_) {
      return null;
    }
  }

  Widget _placeholder(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final mime = widget.item.mimeType ?? '';
    final icon = mime == 'application/pdf'
        ? Icons.picture_as_pdf_outlined
        : mime.startsWith('image/')
        ? Icons.image_outlined
        : Icons.description_outlined;
    return Center(child: Icon(icon, size: 22, color: tokens.mutedText));
  }

  @override
  Widget build(BuildContext context) {
    final future = _bytes;
    if (future == null) return _placeholder(context);
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done || data == null) {
          return _placeholder(context);
        }
        return Image.memory(
          data,
          cacheWidth: 160,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => _placeholder(context),
        );
      },
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
