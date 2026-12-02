import 'package:material_ui/material_ui.dart';

/// Design tokens for autoXAK — FinTech Dark Cockpit color palette
class AppTheme {
  // Root & Surface Colors (from app.css:root + login.html)
  static const Color colorBgRoot = Color(0xFF121417);           // Root bg
  static const Color colorBgCard = Color(0xFF1C1E22);           // Card bg
  static const Color colorBgElevated = Color(0xFF0B0F17);       // Elevated bg
  static const Color colorBgModal = Color(0xFF22252A);          // Modal bg
  static const Color colorBgCell = Color(0xFF2A2D34);           // Cell bg
  static const Color colorBgOLED = Color(0xFF000000);           // OLED safe true black

  // Border Colors
  static const Color colorBorderSubtle = Color.fromARGB(20, 255, 255, 255);     // 8% opacity
  static const Color colorBorderCard = Color.fromARGB(18, 255, 255, 255);       // 7% opacity

  // Text Colors
  static const Color colorTextPrimary = Color(0xFFFFFFFF);      // #FFFFFF
  static const Color colorTextSecondary = Color(0xFF8C919B);    // #8C919B

  // Functional Accent Colors
  static const Color colorAccentLime = Color(0xFFD2FA58);       // Primary CTA
  static const Color colorAccentGreen = Color(0xFF4ADE80);      // Positive
  static const Color colorAccentYellow = Color(0xFFFACC15);     // Warning
  static const Color colorAccentBlue = Color(0xFF38BDF8);       // Info
  static const Color colorAccentRed = Color(0xFFF87171);        // Negative

  // Typography
  static const String fontFamilySans = 'SF Pro Display';
  static const double radiusMD = 16.0;
  static const double radiusLG = 22.0;
  static const double radiusXL = 26.0;

  /// Build a Material theme with FinTech styling
  static ThemeData buildTheme() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: colorBgRoot,
      primaryColor: colorAccentLime,
      colorScheme: ColorScheme.dark(
        primary: colorAccentLime,
        surface: colorBgCard,
        surfaceDim: colorBgElevated,
        error: colorAccentRed,
        onPrimary: colorBgRoot,
        onSurface: colorTextPrimary,
      ),
      textTheme: TextTheme(
        headlineLarge: const TextStyle(
          fontSize: 46,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
          letterSpacing: -0.3,
        ),
        headlineMedium: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
        ),
        headlineSmall: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
        ),
        titleLarge: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: colorTextPrimary,
        ),
        bodyLarge: const TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
          color: colorTextPrimary,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        bodyMedium: const TextStyle(
          fontSize: 14,
          color: colorTextPrimary,
        ),
        bodySmall: const TextStyle(
          fontSize: 13,
          color: colorTextSecondary,
        ),
        labelSmall: const TextStyle(
          fontSize: 12.5,
          color: colorTextSecondary,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colorAccentLime,
          foregroundColor: colorBgRoot,
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMD),
          ),
          textStyle: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorBgCard,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderSide: const BorderSide(color: colorBorderCard),
          borderRadius: BorderRadius.circular(14),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: colorBorderCard),
          borderRadius: BorderRadius.circular(14),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: colorAccentLime, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
        hintStyle: const TextStyle(color: colorTextSecondary),
        labelStyle: const TextStyle(color: colorTextPrimary),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: colorBgRoot,
        foregroundColor: colorTextPrimary,
        elevation: 0,
      ),
    );
  }
}
