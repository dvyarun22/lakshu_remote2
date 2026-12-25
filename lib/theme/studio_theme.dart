import 'package:flutter/material.dart';

/// Premium dark studio palette: deep black, charcoal surfaces, and warm gold accents.
class StudioColors {
  StudioColors._();

  static const Color bg = Color(0xFF0A0A0C);
  static const Color surface = Color(0xFF141418);
  static const Color surfaceElevated = Color(0xFF1E1E24);
  static const Color surfaceHighest = Color(0xFF282830);
  static const Color border = Color(0xFF2F2F39);
  static const Color borderGold = Color(0x66D4AF37);

  static const Color gold = Color(0xFFD4AF37);
  static const Color goldBright = Color(0xFFF5C542);
  static const Color goldMuted = Color(0xFF8C7324);
  static const Color goldSoft = Color(0x26D4AF37);

  static const Color textPrimary = Color(0xFFF5F3EE);
  static const Color textSecondary = Color(0xFFA7A4B0);
  static const Color textMuted = Color(0xFF72707B);

  static const Color success = Color(0xFF34D399);
  static const Color successSoft = Color(0x2634D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color warningSoft = Color(0x26FBBF24);
  static const Color danger = Color(0xFFEF4444);
  static const Color dangerSoft = Color(0x26EF4444);
  static const Color info = Color(0xFF60A5FA);
  static const Color infoSoft = Color(0x2660A5FA);
}

class StudioTheme {
  StudioTheme._();

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: StudioColors.gold,
      onPrimary: Color(0xFF12100A),
      secondary: StudioColors.goldBright,
      onSecondary: Color(0xFF12100A),
      surface: StudioColors.surface,
      onSurface: StudioColors.textPrimary,
      error: StudioColors.danger,
      onError: Colors.white,
      outline: StudioColors.border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: StudioColors.bg,
      canvasColor: StudioColors.surface,
      dividerColor: StudioColors.border,
      appBarTheme: const AppBarTheme(
        backgroundColor: StudioColors.bg,
        foregroundColor: StudioColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: StudioColors.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: StudioColors.surface,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: StudioColors.surface,
        selectedItemColor: StudioColors.goldBright,
        unselectedItemColor: StudioColors.textMuted,
        type: BottomNavigationBarType.fixed,
        elevation: 8,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: StudioColors.surfaceElevated,
        labelStyle: const TextStyle(color: StudioColors.textSecondary),
        hintStyle: const TextStyle(color: StudioColors.textMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: StudioColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: StudioColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: StudioColors.gold, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: StudioColors.danger),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: StudioColors.gold,
          foregroundColor: const Color(0xFF110F08),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: StudioColors.goldBright,
          side: const BorderSide(color: StudioColors.borderGold),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: StudioColors.surfaceElevated,
        contentTextStyle: const TextStyle(color: StudioColors.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: StudioColors.borderGold),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
