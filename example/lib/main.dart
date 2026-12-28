import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_attachment_flow/flutter_attachment_flow.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_workflows.dart';
import 'src/expense_draft_store.dart';
import 'src/picker_recovery.dart';
import 'src/studio_components.dart';
import 'src/studio_theme.dart';

void main() => runApp(
  AttachmentDemo(
    expenseStore: ExpenseDraftStore(),
    pickerRecovery: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? DemoPickerRecovery()
        : null,
  ),
);

class AttachmentDemo extends StatefulWidget {
  const AttachmentDemo({
    super.key,
    this.textDirection,
    this.expenseStore,
    this.pickerRecovery,
  });

  final TextDirection? textDirection;
  final AttachmentPersistenceStore? expenseStore;
  final DemoPickerRecovery? pickerRecovery;

  @override
  State<AttachmentDemo> createState() => _AttachmentDemoState();
}

class _AttachmentDemoState extends State<AttachmentDemo> {
  bool dark = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Attachment Flow Studio',
    debugShowCheckedModeBanner: false,
    theme: buildStudioTheme(Brightness.light),
    darkTheme: buildStudioTheme(Brightness.dark),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: widget.textDirection == null
        ? null
        : (_, child) => Directionality(
            textDirection: widget.textDirection!,
            child: child!,
          ),
    home: DemoDashboard(
      dark: dark,
      onTheme: () => setState(() => dark = !dark),
      expenseStore: widget.expenseStore,
      pickerRecovery: widget.pickerRecovery,
    ),
  );
}

class _WorkflowEntry {
  const _WorkflowEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tag,
    required this.spec,
    required this.icon,
    required this.builder,
  });

  final String id;
  final String title;
  final String subtitle;
  final String tag;
  final String spec;
  final IconData icon;
  final WidgetBuilder builder;
}

class DemoDashboard extends StatefulWidget {
  const DemoDashboard({
    super.key,
    required this.dark,
    required this.onTheme,
    this.expenseStore,
    this.pickerRecovery,
  });

  final bool dark;
  final VoidCallback onTheme;
  final AttachmentPersistenceStore? expenseStore;
  final DemoPickerRecovery? pickerRecovery;

  @override
  State<DemoDashboard> createState() => _DemoDashboardState();
}

class _DemoDashboardState extends State<DemoDashboard> {
  late bool _checkingPicker = widget.pickerRecovery != null;
  AppLifecycleListener? _lifecycle;
  bool _startedPickerRecovery = false;

  List<_WorkflowEntry> get _entries => [
    _WorkflowEntry(
      id: 'job',
      title: 'Job application',
      subtitle: 'Required PDF documents and profile photo',
      tag: 'Validation',
      spec: '3 required slots · MIME & magic-byte checks',
      icon: Icons.work_outline,
      builder: (_) => JobDemo(pickerRecovery: widget.pickerRecovery),
    ),
    _WorkflowEntry(
      id: 'shop',
      title: 'Ecommerce product',
      subtitle: 'Compress, order and upload product photos',
      tag: 'Compression',
      spec: '640px PNG -> 256px JPEG · Reorder & replace',
      icon: Icons.storefront_outlined,
      builder: (_) => ShopDemo(pickerRecovery: widget.pickerRecovery),
    ),
    _WorkflowEntry(
      id: 'chat',
      title: 'Chat attachments',
      subtitle: 'Camera, gallery, documents and retry',
      tag: 'Resilience',
      spec: 'Multi-source picker · Safe retry & cancel',
      icon: Icons.chat_bubble_outline,
      builder: (_) =>
          TransferDemo(lab: false, pickerRecovery: widget.pickerRecovery),
    ),
    _WorkflowEntry(
      id: 'expense',
      title: 'Expense tracker',
      subtitle: 'Receipt, invoice and recovery review',
      tag: 'Recovery',
      spec: '128 KiB limit · Metadata-only draft review',
      icon: Icons.receipt_long_outlined,
      builder: (_) => ExpenseDemo(
        store: widget.expenseStore,
        pickerRecovery: widget.pickerRecovery,
      ),
    ),
    _WorkflowEntry(
      id: 'lab',
      title: 'Upload laboratory',
      subtitle: 'Explore queue, progress, cancel and errors',
      tag: 'Concurrency',
      spec: 'Max 2 active · Byte progress & failure modes',
      icon: Icons.science_outlined,
      builder: (_) =>
          TransferDemo(lab: true, pickerRecovery: widget.pickerRecovery),
    ),
    _WorkflowEntry(
      id: 'backends',
      title: 'Backend configuration',
      subtitle: 'REST, Firebase and Supabase integration guidance',
      tag: 'Adapters',
      spec: 'Security defaults & capability matrix',
      icon: Icons.settings_outlined,
      builder: (_) => const BackendDemo(),
    ),
  ];

  @override
  void initState() {
    super.initState();
    if (widget.pickerRecovery != null) {
      _lifecycle = AppLifecycleListener(onResume: _recoverWhenFocused);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _recoverWhenFocused(),
      );
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _recoverWhenFocused() {
    // Android may recreate this activity behind the still-open Photo Picker.
    // Wait for focus before looking for an activity result.
    if (!mounted ||
        _startedPickerRecovery ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _startedPickerRecovery = true;
    unawaited(_recoverPicker(widget.pickerRecovery!));
  }

  Future<void> _recoverPicker(DemoPickerRecovery recovery) async {
    try {
      final target = await recovery.recoverAtStartup();
      if (target != null && mounted) {
        _open(_entries.singleWhere((entry) => entry.id == target.workflow));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not recover the previous image selection.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingPicker = false);
    }
  }

  void _open(_WorkflowEntry entry) {
    unawaited(
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: entry.builder)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.attach_file_rounded,
                size: 18,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'Attachment Flow Studio',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
        actions: [
          if (MediaQuery.sizeOf(context).width >= 520)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: StudioPill(
                label: 'Local Sandbox',
                icon: Icons.shield_outlined,
                backgroundColor: tokens.successContainer,
                foregroundColor: tokens.onSuccessContainer,
              ),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: IconButton(
              tooltip: 'Toggle theme',
              onPressed: widget.onTheme,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                widget.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, limits) {
            final horizontal = limits.maxWidth >= 900
                ? 32.0
                : limits.maxWidth >= 600
                ? 24.0
                : 16.0;
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: horizontal,
                vertical: 20,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1020),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.topStart,
                            end: AlignmentDirectional.bottomEnd,
                            colors: [tokens.heroStart, tokens.heroEnd],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                StudioPill(
                                  label: 'Backend-independent SDK',
                                  icon: Icons.verified_user_outlined,
                                  backgroundColor: scheme.primaryContainer,
                                  foregroundColor: scheme.onPrimaryContainer,
                                ),
                                StudioPill(
                                  label: 'Mock backend · No credentials',
                                  icon: Icons.memory_outlined,
                                  backgroundColor: tokens.cardSubtle,
                                  foregroundColor: tokens.mutedText,
                                  borderColor: tokens.border,
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'One flow. Every file.',
                              style: theme.textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 700),
                              child: Text(
                                'Five interactive workflows. Synthetic sample files and a deterministic mock upload backend; no account, credentials or network required.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                StudioPill(
                                  label: 'MIME & size guards',
                                  icon: Icons.fact_check_outlined,
                                  backgroundColor: tokens.card,
                                  foregroundColor: scheme.onSurface,
                                  borderColor: tokens.border,
                                ),
                                StudioPill(
                                  label: 'Bounded compression',
                                  icon: Icons.photo_size_select_large_outlined,
                                  backgroundColor: tokens.card,
                                  foregroundColor: scheme.onSurface,
                                  borderColor: tokens.border,
                                ),
                                StudioPill(
                                  label: 'Queue & safe retry',
                                  icon: Icons.cloud_upload_outlined,
                                  backgroundColor: tokens.card,
                                  foregroundColor: scheme.onSurface,
                                  borderColor: tokens.border,
                                ),
                                StudioPill(
                                  label: 'Draft checkpoint review',
                                  icon: Icons.restore_page_outlined,
                                  backgroundColor: tokens.card,
                                  foregroundColor: scheme.onSurface,
                                  borderColor: tokens.border,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Interactive workflows',
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          StudioPill(
                            label: '5 flows + architecture',
                            backgroundColor: tokens.cardSubtle,
                            foregroundColor: tokens.mutedText,
                            borderColor: tokens.border,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_checkingPicker) const LinearProgressIndicator(),
                      LayoutBuilder(
                        builder: (context, gridLimits) {
                          final twoCols = gridLimits.maxWidth >= 680;
                          final cardWidth = twoCols
                              ? (gridLimits.maxWidth - 16) / 2
                              : gridLimits.maxWidth;
                          return Wrap(
                            spacing: 16,
                            runSpacing: 16,
                            children: [
                              for (final entry in _entries)
                                SizedBox(
                                  width: cardWidth,
                                  child: _WorkflowCard(
                                    entry: entry,
                                    onOpen: _checkingPicker
                                        ? null
                                        : () => _open(entry),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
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

class _WorkflowCard extends StatefulWidget {
  const _WorkflowCard({required this.entry, required this.onOpen});

  final _WorkflowEntry entry;
  final VoidCallback? onOpen;

  @override
  State<_WorkflowCard> createState() => _WorkflowCardState();
}

class _WorkflowCardState extends State<_WorkflowCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entry = widget.entry;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return AnimatedContainer(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _hovered ? scheme.primary : tokens.border,
          width: _hovered ? 1.5 : 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: ValueKey('case.${entry.id}'),
          borderRadius: BorderRadius.circular(16),
          onHover: (hovering) => setState(() => _hovered = hovering),
          onTap: widget.onOpen,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ExcludeSemantics(
                        child: Icon(
                          entry.icon,
                          size: 22,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.title,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              const SizedBox(width: 8),
                              StudioPill(
                                label: entry.tag,
                                backgroundColor: tokens.cardSubtle,
                                foregroundColor: tokens.mutedText,
                                borderColor: tokens.border,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            entry.subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Divider(height: 1, color: tokens.border),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.spec,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.mutedText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ExcludeSemantics(
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: _hovered ? scheme.primary : tokens.mutedText,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
