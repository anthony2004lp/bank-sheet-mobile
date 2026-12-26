import 'package:material_ui/material_ui.dart';

/// Paleta semántica fintech (Azul y Rojo) calibrada para modos claro y oscuro.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.primaryAccent,
    required this.income,
    required this.incomeContainer,
    required this.onIncomeContainer,
    required this.expense,
    required this.expenseContainer,
    required this.onExpenseContainer,
    required this.surfaceCard,
    required this.surfaceSubtle,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.heroGradientStart,
    required this.heroGradientMid,
    required this.heroGradientEnd,
    required this.heroAccentRed,
    required this.heroShadow,
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
  });

  final Color primaryAccent;
  final Color income;
  final Color incomeContainer;
  final Color onIncomeContainer;
  final Color expense;
  final Color expenseContainer;
  final Color onExpenseContainer;
  final Color surfaceCard;
  final Color surfaceSubtle;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color heroGradientStart;
  final Color heroGradientMid;
  final Color heroGradientEnd;
  final Color heroAccentRed;
  final Color heroShadow;
  final Color warning;
  final Color warningContainer;
  final Color onWarningContainer;

  static const light = AppPalette(
    primaryAccent: Color(0xFF1565C0),
    income: Color(0xFF1565C0),
    incomeContainer: Color(0xFFDBEAFE),
    onIncomeContainer: Color(0xFF0F2C59),
    expense: Color(0xFFC62828),
    expenseContainer: Color(0xFFFEE2E2),
    onExpenseContainer: Color(0xFF991B1B),
    surfaceCard: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFEEF2F6),
    border: Color(0xFFE2E8F0),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF4B5563),
    heroGradientStart: Color(0xFF0B2246),
    heroGradientMid: Color(0xFF0F2C59),
    heroGradientEnd: Color(0xFF1565C0),
    heroAccentRed: Color(0xFFD32F2F),
    heroShadow: Color(0x330F2C59),
    warning: Color(0xFFB45309),
    warningContainer: Color(0xFFFEF3C7),
    onWarningContainer: Color(0xFF78350F),
  );

  static const dark = AppPalette(
    primaryAccent: Color(0xFF60A5FA),
    income: Color(0xFF60A5FA),
    incomeContainer: Color(0xFF132642),
    onIncomeContainer: Color(0xFF93C5FD),
    expense: Color(0xFFEF5350),
    expenseContainer: Color(0xFF3A1A1D),
    onExpenseContainer: Color(0xFFFCA5A5),
    surfaceCard: Color(0xFF131A26),
    surfaceSubtle: Color(0xFF1B2434),
    border: Color(0xFF243044),
    textPrimary: Color(0xFFF9FAFB),
    textSecondary: Color(0xFF9CA3AF),
    heroGradientStart: Color(0xFF0D1F3E),
    heroGradientMid: Color(0xFF123060),
    heroGradientEnd: Color(0xFF1D4ED8),
    heroAccentRed: Color(0xFFEF5350),
    heroShadow: Color(0x66000000),
    warning: Color(0xFFFBBF24),
    warningContainer: Color(0xFF352811),
    onWarningContainer: Color(0xFFFDE68A),
  );

  static AppPalette of(BuildContext context) {
    final extension = Theme.of(context).extension<AppPalette>();
    if (extension != null) return extension;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  AppPalette copyWith({
    Color? primaryAccent,
    Color? income,
    Color? incomeContainer,
    Color? onIncomeContainer,
    Color? expense,
    Color? expenseContainer,
    Color? onExpenseContainer,
    Color? surfaceCard,
    Color? surfaceSubtle,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? heroGradientStart,
    Color? heroGradientMid,
    Color? heroGradientEnd,
    Color? heroAccentRed,
    Color? heroShadow,
    Color? warning,
    Color? warningContainer,
    Color? onWarningContainer,
  }) => AppPalette(
    primaryAccent: primaryAccent ?? this.primaryAccent,
    income: income ?? this.income,
    incomeContainer: incomeContainer ?? this.incomeContainer,
    onIncomeContainer: onIncomeContainer ?? this.onIncomeContainer,
    expense: expense ?? this.expense,
    expenseContainer: expenseContainer ?? this.expenseContainer,
    onExpenseContainer: onExpenseContainer ?? this.onExpenseContainer,
    surfaceCard: surfaceCard ?? this.surfaceCard,
    surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
    border: border ?? this.border,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    heroGradientStart: heroGradientStart ?? this.heroGradientStart,
    heroGradientMid: heroGradientMid ?? this.heroGradientMid,
    heroGradientEnd: heroGradientEnd ?? this.heroGradientEnd,
    heroAccentRed: heroAccentRed ?? this.heroAccentRed,
    heroShadow: heroShadow ?? this.heroShadow,
    warning: warning ?? this.warning,
    warningContainer: warningContainer ?? this.warningContainer,
    onWarningContainer: onWarningContainer ?? this.onWarningContainer,
  );

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      primaryAccent: Color.lerp(primaryAccent, other.primaryAccent, t)!,
      income: Color.lerp(income, other.income, t)!,
      incomeContainer: Color.lerp(incomeContainer, other.incomeContainer, t)!,
      onIncomeContainer: Color.lerp(
        onIncomeContainer,
        other.onIncomeContainer,
        t,
      )!,
      expense: Color.lerp(expense, other.expense, t)!,
      expenseContainer: Color.lerp(
        expenseContainer,
        other.expenseContainer,
        t,
      )!,
      onExpenseContainer: Color.lerp(
        onExpenseContainer,
        other.onExpenseContainer,
        t,
      )!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      heroGradientStart: Color.lerp(
        heroGradientStart,
        other.heroGradientStart,
        t,
      )!,
      heroGradientMid: Color.lerp(heroGradientMid, other.heroGradientMid, t)!,
      heroGradientEnd: Color.lerp(heroGradientEnd, other.heroGradientEnd, t)!,
      heroAccentRed: Color.lerp(heroAccentRed, other.heroAccentRed, t)!,
      heroShadow: Color.lerp(heroShadow, other.heroShadow, t)!,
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
    );
  }
}

/// Tema Material 3 fintech/bancario con azul y rojo como colores principales.
abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scaffoldBg = isDark
        ? const Color(0xFF0B0F17)
        : const Color(0xFFF5F7FA);
    final primary = isDark ? const Color(0xFF3B82F6) : const Color(0xFF0F2C59);
    final onPrimary = isDark ? const Color(0xFF081221) : Colors.white;
    final error = isDark ? const Color(0xFFEF5350) : const Color(0xFFC62828);
    final onError = isDark ? const Color(0xFF1F0A0A) : Colors.white;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: palette.incomeContainer,
      onPrimaryContainer: palette.onIncomeContainer,
      secondary: palette.primaryAccent,
      onSecondary: isDark ? const Color(0xFF081221) : Colors.white,
      secondaryContainer: palette.surfaceSubtle,
      onSecondaryContainer: palette.textPrimary,
      tertiary: error,
      onTertiary: onError,
      tertiaryContainer: palette.expenseContainer,
      onTertiaryContainer: palette.onExpenseContainer,
      error: error,
      onError: onError,
      errorContainer: palette.expenseContainer,
      onErrorContainer: palette.onExpenseContainer,
      surface: scaffoldBg,
      onSurface: palette.textPrimary,
      onSurfaceVariant: palette.textSecondary,
      outline: palette.border,
      outlineVariant: palette.border,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: isDark ? const Color(0xFFF5F7FA) : const Color(0xFF131A26),
      onInverseSurface: isDark ? const Color(0xFF111827) : const Color(0xFFF9FAFB),
      inversePrimary: isDark ? const Color(0xFF0F2C59) : const Color(0xFF60A5FA),
      surfaceContainerLowest: palette.surfaceCard,
      surfaceContainerLow: palette.surfaceCard,
      surfaceContainer: palette.surfaceSubtle,
      surfaceContainerHigh: isDark
          ? const Color(0xFF202A3C)
          : const Color(0xFFE7ECF2),
      surfaceContainerHighest: isDark
          ? const Color(0xFF273247)
          : const Color(0xFFDFE6EE),
    );

    final baseText =
        (isDark
                ? Typography.material2021().white
                : Typography.material2021().black)
            .apply(
              bodyColor: palette.textPrimary,
              displayColor: palette.textPrimary,
            );

    final textTheme = baseText.copyWith(
      headlineLarge: baseText.headlineLarge?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      headlineMedium: baseText.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineSmall: baseText.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleLarge: baseText.titleLarge?.copyWith(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: baseText.titleMedium?.copyWith(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
      titleSmall: baseText.titleSmall?.copyWith(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: baseText.bodyLarge?.copyWith(
        fontSize: 15,
        height: 1.4,
      ),
      bodyMedium: baseText.bodyMedium?.copyWith(
        fontSize: 13.5,
        color: palette.textSecondary,
        height: 1.35,
      ),
      bodySmall: baseText.bodySmall?.copyWith(
        fontSize: 12,
        color: palette.textSecondary,
      ),
      labelLarge: baseText.labelLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      ),
      labelMedium: baseText.labelMedium?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      labelSmall: baseText.labelSmall?.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      ),
    );

    OutlineInputBorder inputBorder(Color color, {double width = 1}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBg,
      canvasColor: scaffoldBg,
      cardColor: palette.surfaceCard,
      textTheme: textTheme,
      extensions: [palette],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: palette.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: palette.textPrimary,
        ),
        iconTheme: IconThemeData(color: palette.textPrimary, size: 22),
      ),
      cardTheme: CardThemeData(
        color: palette.surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceCard,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        labelStyle: TextStyle(color: palette.textSecondary, fontSize: 14),
        floatingLabelStyle: TextStyle(
          color: palette.primaryAccent,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
        hintStyle: TextStyle(color: palette.textSecondary),
        helperStyle: TextStyle(color: palette.textSecondary, fontSize: 12),
        prefixStyle: TextStyle(
          color: palette.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
        border: inputBorder(palette.border),
        enabledBorder: inputBorder(palette.border),
        focusedBorder: inputBorder(palette.primaryAccent, width: 1.7),
        errorBorder: inputBorder(error, width: 1.2),
        focusedErrorBorder: inputBorder(error, width: 1.7),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.textPrimary,
          side: BorderSide(color: palette.border, width: 1.2),
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primaryAccent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        elevation: 3,
        highlightElevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.surfaceCard,
        surfaceTintColor: Colors.transparent,
        indicatorColor: palette.incomeContainer,
        elevation: 0,
        height: 70,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? palette.onIncomeContainer : palette.textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? palette.onIncomeContainer : palette.textSecondary,
          );
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surfaceCard,
        selectedColor: palette.incomeContainer,
        side: BorderSide(color: palette.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: palette.border),
        ),
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontSize: 14.5,
          color: palette.textSecondary,
          height: 1.45,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF1F2937)
            : const Color(0xFF0F2C59),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: palette.textSecondary,
        collapsedIconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        collapsedTextColor: palette.textPrimary,
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return palette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.primaryAccent;
          }
          return palette.surfaceSubtle;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return palette.border;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.primaryAccent,
        linearTrackColor: palette.surfaceSubtle,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: palette.textSecondary,
        titleTextStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
        ),
        subtitleTextStyle: TextStyle(
          fontSize: 13,
          color: palette.textSecondary,
          height: 1.35,
        ),
      ),
    );
  }
}

/// Estilo numérico tabular para alinear correctamente importes monetarios.
TextStyle tabular(TextStyle base) => base.copyWith(
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// Ícono representativo por categoría para reforzar lectura rápida.
IconData categoryIcon(String category, String kind) {
  final name = category.toLowerCase();
  if (name.contains('comida') ||
      name.contains('aliment') ||
      name.contains('restauran') ||
      name.contains('super') ||
      name.contains('mercado') ||
      name.contains('caf')) {
    return Icons.restaurant_rounded;
  }
  if (name.contains('transporte') ||
      name.contains('pasaje') ||
      name.contains('taxi') ||
      name.contains('uber') ||
      name.contains('movilidad') ||
      name.contains('bus') ||
      name.contains('gasolina') ||
      name.contains('combustible')) {
    return Icons.directions_car_rounded;
  }
  if (name.contains('sueldo') ||
      name.contains('salario') ||
      name.contains('nómina') ||
      name.contains('nomina') ||
      name.contains('pago') ||
      name.contains('honorario') ||
      name.contains('ingreso') ||
      name.contains('freelance')) {
    return Icons.account_balance_wallet_rounded;
  }
  if (name.contains('salud') ||
      name.contains('médic') ||
      name.contains('medic') ||
      name.contains('farmacia') ||
      name.contains('clínic') ||
      name.contains('clinic') ||
      name.contains('hospital')) {
    return Icons.medical_services_rounded;
  }
  if (name.contains('casa') ||
      name.contains('alquiler') ||
      name.contains('renta') ||
      name.contains('vivienda') ||
      name.contains('hogar')) {
    return Icons.home_rounded;
  }
  if (name.contains('servicio') ||
      name.contains('luz') ||
      name.contains('agua') ||
      name.contains('internet') ||
      name.contains('teléf') ||
      name.contains('telef') ||
      name.contains('celular') ||
      name.contains('recibo')) {
    return Icons.bolt_rounded;
  }
  if (name.contains('educa') ||
      name.contains('curso') ||
      name.contains('universidad') ||
      name.contains('colegio') ||
      name.contains('libro') ||
      name.contains('estudio')) {
    return Icons.school_rounded;
  }
  if (name.contains('compra') ||
      name.contains('ropa') ||
      name.contains('tienda') ||
      name.contains('shopping')) {
    return Icons.shopping_bag_rounded;
  }
  if (name.contains('entreten') ||
      name.contains('ocio') ||
      name.contains('cine') ||
      name.contains('juego') ||
      name.contains('música') ||
      name.contains('musica') ||
      name.contains('suscrip')) {
    return Icons.movie_rounded;
  }
  if (name.contains('transfer') ||
      name.contains('banco') ||
      name.contains('yape') ||
      name.contains('plin') ||
      name.contains('depósito') ||
      name.contains('deposito')) {
    return Icons.swap_horiz_rounded;
  }
  if (name.contains('ahorro') ||
      name.contains('invers') ||
      name.contains('fondo')) {
    return Icons.savings_rounded;
  }
  if (name.contains('material') ||
      name.contains('oficina') ||
      name.contains('trabajo') ||
      name.contains('equipo') ||
      name.contains('herram')) {
    return Icons.inventory_2_rounded;
  }
  return kind == 'Entrada'
      ? Icons.south_west_rounded
      : Icons.north_east_rounded;
}
