import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Central design tokens for Bisho IDE.
class BishoColors {
  const BishoColors._();

  // Softer neutral surfaces reduce glare while keeping clear IDE hierarchy.
  static const Color background = Color(0xFF10141D);
  static const Color surface = Color(0xFF1A202B);
  static const Color surfaceHigh = Color(0xFF222B38);
  static const Color surfaceHighest = Color(0xFF2B3645);
  static const Color outline = Color(0xFF354253);
  static const Color primary = Color(0xFF8B5CF6);
  static const Color secondary = Color(0xFF4AA7D8);
  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);
  static const Color textMuted = Color(0xFFA6B2C2);
}

/// Persisted light/dark/system preference shared by the whole app.
class BishoThemeController {
  BishoThemeController._();

  static const String _key = 'bisho_theme_mode';
  static const String _accentKey = 'bisho_accent_color';
  static const String _densityKey = 'bisho_ui_density';
  static const List<Color> accentPresets = [
    Color(0xFF8B5CF6), Color(0xFF38BDF8), Color(0xFF10B981),
    Color(0xFFF59E0B), Color(0xFFEC4899), Color(0xFFEF4444),
    Color(0xFF14B8A6), Color(0xFF6366F1),
  ];
  static final ValueNotifier<ThemeMode> mode =
      ValueNotifier<ThemeMode>(ThemeMode.dark);
  static final ValueNotifier<Color> accent =
      ValueNotifier<Color>(BishoColors.primary);
  static final ValueNotifier<double> density = ValueNotifier<double>(0);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedAccent = prefs.getString(_accentKey);
      if (storedAccent != null) {
        final parsed = int.tryParse(storedAccent, radix: 16);
        if (parsed != null) accent.value = Color(0xFF000000 | parsed);
      }
      density.value = (prefs.getDouble(_densityKey) ?? 0).clamp(-2.0, 0.0).toDouble();
      switch (prefs.getString(_key)) {
        case 'light':
          mode.value = ThemeMode.light;
        case 'system':
          mode.value = ThemeMode.system;
        default:
          mode.value = ThemeMode.dark;
      }
    } catch (_) {
      mode.value = ThemeMode.dark;
    }
  }

  static Future<void> set(ThemeMode value) async {
    mode.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, value.name);
    } catch (_) {
      // Preference persistence is best-effort.
    }
  }

  static Future<void> setAccent(Color value) async {
    accent.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accentKey, value.value.toRadixString(16).substring(2));
    } catch (_) {
      // Preference persistence is best-effort.
    }
  }

  static Future<void> setDensity(double value) async {
    density.value = value.clamp(-2.0, 0.0).toDouble();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_densityKey, density.value);
    } catch (_) {
      // Preference persistence is best-effort.
    }
  }

  static Future<void> toggle() => set(
        mode.value == ThemeMode.light ? ThemeMode.dark : ThemeMode.light,
      );
}

class BishoTheme {
  const BishoTheme._();

  static ThemeData get darkTheme => dark();
  static ThemeData get lightTheme => light();

  static ThemeData light() {
    final accent = BishoThemeController.accent.value;
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.light,
    ).copyWith(
      primary: accent,
      secondary: BishoColors.secondary,
      error: BishoColors.danger,
      surface: const Color(0xFFFFFFFF),
      surfaceContainerHighest: const Color(0xFFE8EDF3),
      surfaceContainerHigh: const Color(0xFFF0F3F7),
      surfaceContainerLow: const Color(0xFFF7F8FA),
      outline: const Color(0xFFD5DCE5),
      outlineVariant: const Color(0xFFD5DCE5),
    );
    final shape12 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      cardTheme: CardThemeData(
        elevation: 7,
        shadowColor: const Color(0x332B3B55),
        margin: EdgeInsets.zero,
        color: const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: const Color(0xFFFFFFFF),
        selectedItemColor: accent,
        unselectedItemColor: const Color(0xFF64748B),
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      colorScheme: scheme,
      scaffoldBackgroundColor: const Color(0xFFF4F6F9),
      canvasColor: scheme.surface,
      visualDensity: VisualDensity(
        horizontal: BishoThemeController.density.value,
        vertical: BishoThemeController.density.value,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFFFFFFF),
        foregroundColor: Color(0xFF0F172A),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Color(0xFF202938),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: shape12,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFFFFFFF),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(64, 44), shape: shape12),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(minimumSize: const Size(64, 44), shape: shape12),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44), shape: shape12),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFCBD5E1),
        thickness: 1,
        space: 1,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          backgroundColor: const Color(0xFFF1F5F9),
          foregroundColor: accent,
          elevation: 3,
          shadowColor: const Color(0x332B3B55),
          side: const BorderSide(color: Color(0xFFD8E0EA)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: accent,
        shape: shape12,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }

  static ThemeData dark() {
    final accent = BishoThemeController.accent.value;
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    ).copyWith(
      primary: accent,
      onPrimary: Colors.white,
      secondary: BishoColors.secondary,
      error: BishoColors.danger,
      surface: BishoColors.surface,
      surfaceContainerHighest: BishoColors.surfaceHighest,
      surfaceContainerHigh: BishoColors.surfaceHigh,
      outline: BishoColors.outline,
      outlineVariant: BishoColors.outline,
    );

    final shape12 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      cardTheme: CardThemeData(
        elevation: 8,
        shadowColor: const Color(0x66000000),
        margin: EdgeInsets.zero,
        color: BishoColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: BishoColors.outline),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BishoColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: BishoColors.surface,
        selectedItemColor: accent,
        unselectedItemColor: BishoColors.textMuted,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      colorScheme: scheme,
      scaffoldBackgroundColor: BishoColors.background,
      canvasColor: BishoColors.surface,
      visualDensity: VisualDensity(
        horizontal: BishoThemeController.density.value,
        vertical: BishoThemeController.density.value,
      ),
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: const AppBarTheme(
        backgroundColor: BishoColors.background,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: BishoColors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: BishoColors.surfaceHighest,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BishoColors.outline),
        ),
        textStyle: const TextStyle(fontSize: 14, color: Colors.white),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: BishoColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: BishoColors.surfaceHighest,
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: shape12,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BishoColors.surfaceHigh,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BishoColors.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BishoColors.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.6),
        ),
        hintStyle: const TextStyle(color: BishoColors.textMuted),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 44),
          shape: shape12,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(64, 44),
          shape: shape12,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 44),
          shape: shape12,
          side: const BorderSide(color: BishoColors.outline),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: shape12),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          backgroundColor: BishoColors.surfaceHigh,
          foregroundColor: accent,
          elevation: 4,
          shadowColor: const Color(0x88000000),
          side: const BorderSide(color: BishoColors.outline),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: accent,
        shape: shape12,
      ),
      dividerTheme: const DividerThemeData(
        color: BishoColors.outline,
        thickness: 1,
        space: 1,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: BishoColors.surfaceHigh,
        side: const BorderSide(color: BishoColors.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: BishoColors.surfaceHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
    );
  }
}
