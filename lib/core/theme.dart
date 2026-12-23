import 'package:flutter/material.dart';

@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.panel,
    required this.panelAlt,
    required this.border,
    required this.muted,
    required this.success,
    required this.warning,
    required this.download,
    required this.upload,
    required this.rowAlternate,
    required this.selection,
    required this.hover,
    required this.danger,
  });

  final Color panel;
  final Color panelAlt;
  final Color border;
  final Color muted;
  final Color success;
  final Color warning;
  final Color download;
  final Color upload;
  final Color rowAlternate;
  final Color selection;
  final Color hover;
  final Color danger;

  @override
  AppPalette copyWith({
    Color? panel,
    Color? panelAlt,
    Color? border,
    Color? muted,
    Color? success,
    Color? warning,
    Color? download,
    Color? upload,
    Color? rowAlternate,
    Color? selection,
    Color? hover,
    Color? danger,
  }) {
    return AppPalette(
      panel: panel ?? this.panel,
      panelAlt: panelAlt ?? this.panelAlt,
      border: border ?? this.border,
      muted: muted ?? this.muted,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      download: download ?? this.download,
      upload: upload ?? this.upload,
      rowAlternate: rowAlternate ?? this.rowAlternate,
      selection: selection ?? this.selection,
      hover: hover ?? this.hover,
      danger: danger ?? this.danger,
    );
  }

  @override
  AppPalette lerp(covariant ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      panel: Color.lerp(panel, other.panel, t)!,
      panelAlt: Color.lerp(panelAlt, other.panelAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      download: Color.lerp(download, other.download, t)!,
      upload: Color.lerp(upload, other.upload, t)!,
      rowAlternate: Color.lerp(rowAlternate, other.rowAlternate, t)!,
      selection: Color.lerp(selection, other.selection, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

class AppTheme {
  static const darkPalette = AppPalette(
    panel: Color(0xFF121923),
    panelAlt: Color(0xFF19222F),
    border: Color(0xFF263243),
    muted: Color(0xFF8E9DB2),
    success: Color(0xFF3DD6A3),
    warning: Color(0xFFF5B65C),
    download: Color(0xFF56A8FF),
    upload: Color(0xFF3DD6A3),
    rowAlternate: Color(0xFF141C27),
    selection: Color(0xFF1F3A5C),
    hover: Color(0xFF1B2635),
    danger: Color(0xFFFF6B6B),
  );

  static const lightPalette = AppPalette(
    panel: Color(0xFFFFFFFF),
    panelAlt: Color(0xFFF1F4F9),
    border: Color(0xFFD9E0EA),
    muted: Color(0xFF627086),
    success: Color(0xFF0E9F72),
    warning: Color(0xFFB7791F),
    download: Color(0xFF1F6FEB),
    upload: Color(0xFF0E9F72),
    rowAlternate: Color(0xFFF8FAFC),
    selection: Color(0xFFDCEBFF),
    hover: Color(0xFFEEF4FC),
    danger: Color(0xFFD64545),
  );

  static ThemeData dark() => _build(Brightness.dark, darkPalette);
  static ThemeData light() => _build(Brightness.light, lightPalette);

  static ThemeData _build(Brightness brightness, AppPalette palette) {
    final isDark = brightness == Brightness.dark;
    final scheme = isDark
        ? const ColorScheme.dark(
            primary: Color(0xFF5AA9FF),
            onPrimary: Color(0xFF04111F),
            primaryContainer: Color(0xFF173A5E),
            onPrimaryContainer: Color(0xFFCFE6FF),
            secondary: Color(0xFF3DD6A3),
            onSecondary: Color(0xFF032018),
            secondaryContainer: Color(0xFF123B31),
            onSecondaryContainer: Color(0xFFC9F5E5),
            tertiary: Color(0xFFF5B65C),
            onTertiary: Color(0xFF261703),
            error: Color(0xFFFF6B6B),
            onError: Color(0xFF2A0505),
            errorContainer: Color(0xFF4A1A1A),
            onErrorContainer: Color(0xFFFFD9D9),
            surface: Color(0xFF0D131C),
            onSurface: Color(0xFFE7EDF5),
            onSurfaceVariant: Color(0xFF9BAABF),
            outline: Color(0xFF344155),
            outlineVariant: Color(0xFF263243),
            surfaceContainerLowest: Color(0xFF080C12),
            surfaceContainerLow: Color(0xFF101720),
            surfaceContainer: Color(0xFF141C27),
            surfaceContainerHigh: Color(0xFF1A2431),
            surfaceContainerHighest: Color(0xFF202C3C),
            inverseSurface: Color(0xFFE7EDF5),
            onInverseSurface: Color(0xFF101720),
            inversePrimary: Color(0xFF1F6FEB),
            shadow: Colors.black,
            scrim: Colors.black,
          )
        : const ColorScheme.light(
            primary: Color(0xFF1F6FEB),
            onPrimary: Colors.white,
            primaryContainer: Color(0xFFDCEBFF),
            onPrimaryContainer: Color(0xFF0A2A52),
            secondary: Color(0xFF0E9F72),
            onSecondary: Colors.white,
            secondaryContainer: Color(0xFFD5F5EA),
            onSecondaryContainer: Color(0xFF03301F),
            tertiary: Color(0xFFB7791F),
            onTertiary: Colors.white,
            error: Color(0xFFD64545),
            onError: Colors.white,
            errorContainer: Color(0xFFFFE3E3),
            onErrorContainer: Color(0xFF4A0D0D),
            surface: Color(0xFFF3F5F9),
            onSurface: Color(0xFF172130),
            onSurfaceVariant: Color(0xFF5D6B80),
            outline: Color(0xFFB9C4D3),
            outlineVariant: Color(0xFFD9E0EA),
            surfaceContainerLowest: Color(0xFFFFFFFF),
            surfaceContainerLow: Color(0xFFF8FAFC),
            surfaceContainer: Color(0xFFFFFFFF),
            surfaceContainerHigh: Color(0xFFF0F3F8),
            surfaceContainerHighest: Color(0xFFE8EDF5),
            inverseSurface: Color(0xFF1A2431),
            onInverseSurface: Color(0xFFF3F5F9),
            inversePrimary: Color(0xFF8CC0FF),
            shadow: Colors.black,
            scrim: Colors.black,
          );

    final baseText = Typography.material2021(platform: TargetPlatform.macOS).englishLike.merge(
          isDark ? Typography.material2021().white : Typography.material2021().black,
        );
    final textTheme = baseText.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface).copyWith(
          headlineSmall: baseText.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
          titleLarge: baseText.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
          titleMedium: baseText.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          titleSmall: baseText.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          bodyMedium: baseText.bodyMedium?.copyWith(height: 1.35),
          bodySmall: baseText.bodySmall?.copyWith(height: 1.3),
          labelLarge: baseText.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        );

    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: palette.border),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      textTheme: textTheme,
      visualDensity: VisualDensity.compact,
      splashFactory: InkSparkle.splashFactory,
      extensions: [palette],
      dividerColor: palette.border,
      dividerTheme: DividerThemeData(color: palette.border, thickness: 1, space: 1),
      cardTheme: CardThemeData(
        color: palette.panel,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: palette.border)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 24,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: palette.border)),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: isDark ? const Color(0xFF0C121A) : Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        hintStyle: TextStyle(color: palette.muted.withValues(alpha: 0.8), fontSize: 13),
        labelStyle: TextStyle(color: palette.muted, fontSize: 13),
        floatingLabelStyle: TextStyle(color: scheme.primary, fontSize: 12),
        helperStyle: TextStyle(color: palette.muted, fontSize: 11.5),
        errorStyle: TextStyle(color: palette.danger, fontSize: 11.5),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(borderSide: BorderSide(color: scheme.primary, width: 1.5)),
        errorBorder: inputBorder.copyWith(borderSide: BorderSide(color: palette.danger)),
        focusedErrorBorder: inputBorder.copyWith(borderSide: BorderSide(color: palette.danger, width: 1.5)),
        disabledBorder: inputBorder.copyWith(borderSide: BorderSide(color: palette.border.withValues(alpha: 0.5))),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          side: BorderSide(color: palette.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          highlightColor: palette.hover,
          hoverColor: palette.hover,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: palette.border)),
        textStyle: textTheme.bodyMedium?.copyWith(fontSize: 13),
        menuPadding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(palette.panel),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(16),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: palette.border))),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(color: isDark ? const Color(0xFF283547) : const Color(0xFF1F2937), borderRadius: BorderRadius.circular(6)),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: const WidgetStatePropertyAll(false),
        thickness: const WidgetStatePropertyAll(8),
        radius: const Radius.circular(4),
        thumbColor: WidgetStatePropertyAll(palette.muted.withValues(alpha: 0.35)),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: BorderSide(color: palette.muted.withValues(alpha: 0.7), width: 1.3),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.onSurface.withValues(alpha: 0.08),
        linearMinHeight: 4,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF223044) : const Color(0xFF1F2937),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        width: 460,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: palette.muted,
        indicatorColor: scheme.primary,
        dividerColor: palette.border,
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

extension AppThemeX on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;
  TextTheme get texts => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

/// Shared interaction overlays for every button, menu trigger, rail item and
/// clickable row.
///
/// Overlays are intentionally limited to neutral gray at low alpha (or white
/// on primary-filled buttons). Nothing is derived from `onSurface` directly,
/// because that colour is nearly black in the light theme and produced ugly
/// dark flashes when combined with splash/focus overlays.
class AppOverlays {
  static Color hover(BuildContext context) => context.palette.hover;

  static Color pressed(BuildContext context) =>
      context.palette.muted.withValues(alpha: context.isDark ? 0.12 : 0.08);

  static Color focus(BuildContext context) =>
      context.palette.muted.withValues(alpha: context.isDark ? 0.10 : 0.06);

  static Color primaryHover(BuildContext context) => Colors.white.withValues(alpha: 0.10);

  static Color primaryPressed(BuildContext context) => Colors.white.withValues(alpha: 0.16);

  static Color primaryFocus(BuildContext context) => Colors.white.withValues(alpha: 0.20);
}
