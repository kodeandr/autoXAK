import 'package:material_ui/material_ui.dart';

/// Shared tokens from static/index.html and static/app.css.
class AppTheme {
  static const Color colorBgRoot = Color(0xFF121417);
  static const Color colorBgCard = Color(0xFF1C1E22);
  static const Color colorBgModal = Color(0xFF22252A);
  static const Color colorBgCell = Color(0xFF2A2D34);
  static const Color colorBgElevated = colorBgModal;
  static const Color colorBgOLED = Color(0xFF000000);

  static const Color colorBorderSubtle = Color.fromRGBO(255, 255, 255, 0.08);
  static const Color colorBorderCard = Color.fromRGBO(255, 255, 255, 0.07);
  static const Color colorBorderInput = Color(0xFF363A3F);

  static const Color colorTextPrimary = Color(0xFFFFFFFF);
  static const Color colorTextSecondary = Color(0xFF8C919B);

  // #D2FA58 is the web primary, not a substitute Material lime.
  static const Color colorAccentLime = Color(0xFFD2FA58);
  static const Color colorAccentLimeDim = Color.fromRGBO(210, 250, 88, 0.15);
  static const Color colorAccentGreen = Color(0xFF4ADE80);
  static const Color colorAccentYellow = Color(0xFFFACC15);
  static const Color colorAccentBlue = Color(0xFF38BDF8);
  static const Color colorAccentRed = Color(0xFFF87171);

  /// `--lime-dim-bg: #262C1A` — the tab pill and segmented-control fill.
  /// Distinct from [colorAccentLimeDim], which is the 15%-alpha tint the web
  /// uses for its `.tab-item.active` pill. The Figma renders show the solid
  /// olive, so the tab bar uses this one.
  static const Color colorLimeDimBg = Color(0xFF262C1A);

  /// The 24%-alpha lime pill the Android bottom bar paints behind the active
  /// tab (Figma `rgba(210,250,88,.145)` on `#121417`).
  static const Color colorTabPillActive = Color(0x24D2FA58);

  /// `--bg-segment-active: #2A2D34` — the selected half of a segmented switch.
  static const Color colorSegmentTrack = Color(0xFF1C1E22);
  static const Color colorSegmentActive = Color(0xFF2A2D34);
  static const Color colorDropdownBg = Color(0xFF202329);
  static const Color colorBorderFocus = Color.fromRGBO(210, 250, 88, 0.45);

  static const double radiusMD = 16;
  static const double radiusLG = 22;
  static const double radiusXL = 26;
  static const double pageMargin = 16;

  /// Height of the tab strip above the system bar (`calc(64px + inset)` on
  /// the web). Every screen that shows [AppBottomNavBar] reserves this.
  static const double bottomNavHeight = 64;

  // Leave the primary family unset so ThemeData selects the native system face
  // (SF on Apple platforms, Roboto on Android). No unbundled font is required.
  static const List<String> fontFamilyFallback = <String>[
    'SF Pro Text',
    'SF Pro Display',
    'Inter',
    'Roboto',
    'Arial',
    'sans-serif',
  ];

  static const TextStyle tripTimerStyle = TextStyle(
    fontSize: 38,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    color: colorTextPrimary,
  );

  static const TextStyle tripSavingsStyle = TextStyle(
    fontSize: 64,
    height: 1,
    fontWeight: FontWeight.w700,
    letterSpacing: -1.5,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    color: colorTextPrimary,
  );

  static const TextStyle tripMetricStyle = TextStyle(
    fontSize: 24,
    height: 1.2,
    fontWeight: FontWeight.w700,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    color: colorTextPrimary,
  );

  static ThemeData buildTheme() {
    final primaryButtonStyle = ElevatedButton.styleFrom(
      backgroundColor: colorAccentLime,
      foregroundColor: colorBgRoot,
      disabledBackgroundColor: colorAccentLime.withValues(alpha: 0.5),
      disabledForegroundColor: colorBgRoot.withValues(alpha: 0.5),
      minimumSize: const Size.fromHeight(52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusMD),
      ),
      textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamilyFallback: fontFamilyFallback,
      scaffoldBackgroundColor: colorBgRoot,
      canvasColor: colorBgRoot,
      cardColor: colorBgCard,
      dividerColor: colorBorderSubtle,
      primaryColor: colorAccentLime,
      applyElevationOverlayColor: false,
      colorScheme: const ColorScheme.dark(
        primary: colorAccentLime,
        onPrimary: colorBgRoot,
        primaryContainer: colorAccentLimeDim,
        onPrimaryContainer: colorAccentLime,
        secondary: colorAccentLime,
        onSecondary: colorBgRoot,
        secondaryContainer: colorBgCell,
        onSecondaryContainer: colorTextPrimary,
        surface: colorBgCard,
        onSurface: colorTextPrimary,
        onSurfaceVariant: colorTextSecondary,
        surfaceDim: colorBgRoot,
        surfaceBright: colorBgModal,
        surfaceContainerLowest: colorBgRoot,
        surfaceContainerLow: colorBgCard,
        surfaceContainer: colorBgCard,
        surfaceContainerHigh: colorBgModal,
        surfaceContainerHighest: colorBgCell,
        surfaceTint: Colors.transparent,
        outline: colorBorderSubtle,
        outlineVariant: colorBorderCard,
        error: colorAccentRed,
        onError: colorBgRoot,
      ),
      textTheme: const TextTheme(
        displayLarge: tripSavingsStyle,
        displayMedium: TextStyle(
          fontSize: 46,
          height: 1.1,
          fontWeight: FontWeight.w700,
          letterSpacing: -1,
          color: colorTextPrimary,
        ),
        displaySmall: tripTimerStyle,
        headlineLarge: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
        ),
        headlineMedium: tripMetricStyle,
        headlineSmall: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: colorTextPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: colorTextPrimary,
        ),
        titleSmall: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
          color: colorTextPrimary,
        ),
        bodyLarge: TextStyle(fontSize: 15, color: colorTextPrimary),
        bodyMedium: TextStyle(fontSize: 14, color: colorTextPrimary),
        bodySmall: TextStyle(
          fontSize: 13,
          height: 1.5,
          color: colorTextSecondary,
        ),
        labelLarge: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: colorTextPrimary,
        ),
        labelMedium: TextStyle(
          fontSize: 12.5,
          height: 1.25,
          color: colorTextPrimary,
        ),
        labelSmall: TextStyle(fontSize: 12, color: colorTextSecondary),
      ),
      cardTheme: CardThemeData(
        color: colorBgCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLG),
          side: const BorderSide(color: colorBorderCard),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(style: primaryButtonStyle),
      filledButtonTheme: FilledButtonThemeData(style: primaryButtonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: colorBgCell,
          foregroundColor: colorTextPrimary,
          disabledBackgroundColor: colorBgCell.withValues(alpha: 0.5),
          disabledForegroundColor: colorTextPrimary.withValues(alpha: 0.5),
          minimumSize: const Size.fromHeight(48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: const BorderSide(color: colorBorderSubtle),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colorAccentLime,
          minimumSize: const Size(44, 44),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorBgModal,
        contentPadding: const EdgeInsets.all(14),
        border: OutlineInputBorder(
          borderSide: const BorderSide(color: colorBorderInput),
          borderRadius: BorderRadius.circular(14),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: colorBorderInput),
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
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
    );
  }
}
