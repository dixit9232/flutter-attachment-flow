import 'package:material_ui/material_ui.dart';

/// Semantic design tokens for Attachment Flow Studio across light and dark modes.
@immutable
class StudioTokens extends ThemeExtension<StudioTokens> {
  const StudioTokens({
    required this.canvas,
    required this.card,
    required this.cardSubtle,
    required this.border,
    required this.borderStrong,
    required this.mutedText,
    required this.info,
    required this.infoContainer,
    required this.onInfoContainer,
    required this.success,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.danger,
    required this.dangerContainer,
    required this.onDangerContainer,
    required this.heroStart,
    required this.heroEnd,
  });

  final Color canvas;
  final Color card;
  final Color cardSubtle;
  final Color border;
  final Color borderStrong;
  final Color mutedText;
  final Color info;
  final Color infoContainer;
  final Color onInfoContainer;
  final Color success;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color warning;
  final Color warningContainer;
  final Color onWarningContainer;
  final Color danger;
  final Color dangerContainer;
  final Color onDangerContainer;
  final Color heroStart;
  final Color heroEnd;

  static const light = StudioTokens(
    canvas: Color(0xFFF4F7FA),
    card: Color(0xFFFFFFFF),
    cardSubtle: Color(0xFFF1F5F9),
    border: Color(0xFFE2E8F0),
    borderStrong: Color(0xFFCBD5E1),
    mutedText: Color(0xFF475569),
    info: Color(0xFF1D4ED8),
    infoContainer: Color(0xFFEFF6FF),
    onInfoContainer: Color(0xFF1E3A8A),
    success: Color(0xFF047857),
    successContainer: Color(0xFFECFDF5),
    onSuccessContainer: Color(0xFF065F46),
    warning: Color(0xFFB45309),
    warningContainer: Color(0xFFFFFBEB),
    onWarningContainer: Color(0xFF78350F),
    danger: Color(0xFFDC2626),
    dangerContainer: Color(0xFFFEF2F2),
    onDangerContainer: Color(0xFF991B1B),
    heroStart: Color(0xFFFFFFFF),
    heroEnd: Color(0xFFF0FDFA),
  );

  static const dark = StudioTokens(
    canvas: Color(0xFF090E17),
    card: Color(0xFF111827),
    cardSubtle: Color(0xFF1A2333),
    border: Color(0xFF243044),
    borderStrong: Color(0xFF334155),
    mutedText: Color(0xFF94A3B8),
    info: Color(0xFF60A5FA),
    infoContainer: Color(0xFF172554),
    onInfoContainer: Color(0xFFDBEAFE),
    success: Color(0xFF34D399),
    successContainer: Color(0xFF064E3B),
    onSuccessContainer: Color(0xFFD1FAE5),
    warning: Color(0xFFFBBF24),
    warningContainer: Color(0xFF451A03),
    onWarningContainer: Color(0xFFFEF3C7),
    danger: Color(0xFFF87171),
    dangerContainer: Color(0xFF450A0A),
    onDangerContainer: Color(0xFFFEE2E2),
    heroStart: Color(0xFF111827),
    heroEnd: Color(0xFF0D2429),
  );

  static StudioTokens of(BuildContext context) =>
      Theme.of(context).extension<StudioTokens>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  StudioTokens copyWith({
    Color? canvas,
    Color? card,
    Color? cardSubtle,
    Color? border,
    Color? borderStrong,
    Color? mutedText,
    Color? info,
    Color? infoContainer,
    Color? onInfoContainer,
    Color? success,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? danger,
    Color? dangerContainer,
    Color? onDangerContainer,
    Color? heroStart,
    Color? heroEnd,
  }) => StudioTokens(
    canvas: canvas ?? this.canvas,
    card: card ?? this.card,
    cardSubtle: cardSubtle ?? this.cardSubtle,
    border: border ?? this.border,
    borderStrong: borderStrong ?? this.borderStrong,
    mutedText: mutedText ?? this.mutedText,
    info: info ?? this.info,
    infoContainer: infoContainer ?? this.infoContainer,
    onInfoContainer: onInfoContainer ?? this.onInfoContainer,
    success: success ?? this.success,
    successContainer: successContainer ?? this.successContainer,
    onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
    warning: warning ?? this.warning,
    warningContainer: warningContainer ?? this.warningContainer,
    onWarningContainer: onWarningContainer ?? this.onWarningContainer,
    danger: danger ?? this.danger,
    dangerContainer: dangerContainer ?? this.dangerContainer,
    onDangerContainer: onDangerContainer ?? this.onDangerContainer,
    heroStart: heroStart ?? this.heroStart,
    heroEnd: heroEnd ?? this.heroEnd,
  );

  @override
  StudioTokens lerp(covariant StudioTokens? other, double t) {
    if (other is! StudioTokens) return this;
    return StudioTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      card: Color.lerp(card, other.card, t)!,
      cardSubtle: Color.lerp(cardSubtle, other.cardSubtle, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      info: Color.lerp(info, other.info, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
      onInfoContainer: Color.lerp(onInfoContainer, other.onInfoContainer, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(
        successContainer,
        other.successContainer,
        t,
      )!,
      onSuccessContainer: Color.lerp(
        onSuccessContainer,
        other.onSuccessContainer,
        t,
      )!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      onWarningContainer: Color.lerp(
        onWarningContainer,
        other.onWarningContainer,
        t,
      )!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerContainer: Color.lerp(dangerContainer, other.dangerContainer, t)!,
      onDangerContainer: Color.lerp(
        onDangerContainer,
        other.onDangerContainer,
        t,
      )!,
      heroStart: Color.lerp(heroStart, other.heroStart, t)!,
      heroEnd: Color.lerp(heroEnd, other.heroEnd, t)!,
    );
  }
}

/// Builds an accessible light or dark Material 3 theme for Attachment Flow Studio.
ThemeData buildStudioTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final tokens = isDark ? StudioTokens.dark : StudioTokens.light;
  final scheme = isDark
      ? const ColorScheme(
          brightness: Brightness.dark,
          primary: Color(0xFF2DD4BF),
          onPrimary: Color(0xFF042F2E),
          primaryContainer: Color(0xFF134E4A),
          onPrimaryContainer: Color(0xFFCCFBF1),
          secondary: Color(0xFF38BDF8),
          onSecondary: Color(0xFF082F49),
          secondaryContainer: Color(0xFF1E293B),
          onSecondaryContainer: Color(0xFFE2E8F0),
          tertiary: Color(0xFFFB923C),
          onTertiary: Color(0xFF431407),
          error: Color(0xFFF87171),
          onError: Color(0xFF450A0A),
          errorContainer: Color(0xFF450A0A),
          onErrorContainer: Color(0xFFFEE2E2),
          surface: Color(0xFF111827),
          onSurface: Color(0xFFF8FAFC),
          surfaceContainerLowest: Color(0xFF090E17),
          surfaceContainerLow: Color(0xFF111827),
          surfaceContainer: Color(0xFF1A2333),
          surfaceContainerHigh: Color(0xFF243044),
          surfaceContainerHighest: Color(0xFF2B384F),
          onSurfaceVariant: Color(0xFF94A3B8),
          outline: Color(0xFF475569),
          outlineVariant: Color(0xFF243044),
        )
      : const ColorScheme(
          brightness: Brightness.light,
          primary: Color(0xFF0F766E),
          onPrimary: Color(0xFFFFFFFF),
          primaryContainer: Color(0xFFCCFBF1),
          onPrimaryContainer: Color(0xFF115E59),
          secondary: Color(0xFF1D4ED8),
          onSecondary: Color(0xFFFFFFFF),
          secondaryContainer: Color(0xFFF1F5F9),
          onSecondaryContainer: Color(0xFF0F172A),
          tertiary: Color(0xFFC2410C),
          onTertiary: Color(0xFFFFFFFF),
          error: Color(0xFFDC2626),
          onError: Color(0xFFFFFFFF),
          errorContainer: Color(0xFFFEF2F2),
          onErrorContainer: Color(0xFF991B1B),
          surface: Color(0xFFFFFFFF),
          onSurface: Color(0xFF0F172A),
          surfaceContainerLowest: Color(0xFFFFFFFF),
          surfaceContainerLow: Color(0xFFF8FAFC),
          surfaceContainer: Color(0xFFF1F5F9),
          surfaceContainerHigh: Color(0xFFE2E8F0),
          surfaceContainerHighest: Color(0xFFE2E8F0),
          onSurfaceVariant: Color(0xFF475569),
          outline: Color(0xFF64748B),
          outlineVariant: Color(0xFFE2E8F0),
        );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.canvas,
    extensions: [tokens],
  );

  final textTheme = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
      color: scheme.onSurface,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.25,
      color: scheme.onSurface,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    ),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(
      height: 1.45,
      color: tokens.mutedText,
    ),
    labelLarge: base.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );

  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.card,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: tokens.border)),
    ),
    cardTheme: CardThemeData(
      color: tokens.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.12);
          }
          return scheme.primary;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.50);
          }
          return scheme.onPrimary;
        }),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        foregroundColor: scheme.onSurface,
        backgroundColor: tokens.card,
        side: BorderSide(color: tokens.borderStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        foregroundColor: scheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    dividerTheme: DividerThemeData(color: tokens.border, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.border),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
  );
}
