import 'package:flutter/material.dart';

/// Design tokens and Material 3 theme definition for ABU Ride.
/// Uses the approved ABU Ride brand palette (#006B3F Forest Green & #D4AF37 Academic Gold)
/// with full Light and Dark theme specifications adhering to WCAG 2.1 contrast standards.
class AppTheme {
  AppTheme._();

  // Approved ABU Ride Brand Palette Colors (Light Mode)
  static const Color abuGreen =
      Color(0xFF006B3F); // Primary action & brand green (6.61:1 on white)
  static const Color abuGreenDark =
      Color(0xFF004D2C); // High-contrast headings (10.01:1 on white)
  static const Color abuGreenLight = Color(0xFF2E8540);
  static const Color abuGold = Color(0xFFD4AF37); // Approved brand accent gold
  static const Color abuGoldLight = Color(0xFFE5C158);
  static const Color abuGoldDark =
      Color(0xFFB8860B); // High-contrast gold text/accent

  // Status & Utility Colors (Light Mode)
  static const Color statusActive = Color(0xFF2E7D32);
  static const Color statusSuccess = Color(0xFF15803D);
  static const Color statusWarning = Color(0xFFD97706); // Amber warning accent
  static const Color statusWarningText =
      Color(0xFFB45309); // Dark amber for text contrast (4.51:1 on #FEF3C7)
  static const Color statusError =
      Color(0xFFDC2626); // Error border / icon / filled button
  static const Color statusErrorText = Color(
      0xFFB91C1C); // Dark red for text contrast (5.30:1 on #FEE2E2, 6.47:1 on #FFFFFF)
  static const Color statusInfo = Color(0xFF0369A1);

  // Background & Neutral Surfaces (Light Mode)
  static const Color neutralBackground = Color(0xFFF8FAFC);
  static const Color neutralSurface = Color(0xFFFFFFFF);
  static const Color neutralSurfaceVariant = Color(0xFFF1F5F9);
  static const Color neutralBorder = Color(0xFFE2E8F0);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF64748B);

  // Dark Mode Design Tokens (Approved Palette Adaptation)
  static const Color darkBackground = Color(0xFF0F172A); // Slate 900 canvas
  static const Color darkSurface =
      Color(0xFF1E293B); // Slate 800 elevated surface
  static const Color darkSurfaceVariant =
      Color(0xFF334155); // Slate 700 container
  static const Color darkBorder =
      Color(0xFF334155); // Slate 700 structural 1dp border
  static const Color darkBorderSubtle = Color(0xFF475569); // Slate 600 divider
  static const Color darkPrimary =
      Color(0xFF10B981); // Emerald vibrant brand green (5.77:1 on darkSurface)
  static const Color darkPrimaryDark = Color(0xFF059669);
  static const Color darkPrimaryContainer =
      Color(0xFF064E3B); // Deep emerald container
  static const Color darkOnPrimaryContainer =
      Color(0xFF6EE7B7); // Bright emerald text on container
  static const Color darkSecondary = Color(0xFFE5C158); // Gold accent on dark
  static const Color darkSecondaryContainer =
      Color(0xFF422006); // Dark gold container
  static const Color darkOnSecondaryContainer =
      Color(0xFFFDE68A); // Gold text on container
  static const Color darkTextPrimary =
      Color(0xFFF8FAFC); // Slate 50 (13.98:1 on darkSurface)
  static const Color darkTextSecondary =
      Color(0xFF94A3B8); // Slate 400 (5.71:1 on darkSurface)

  // Status & Utility Colors (Dark Mode)
  static const Color darkStatusSuccess =
      Color(0xFF34D399); // Emerald 400 (7.88:1 on container)
  static const Color darkStatusSuccessContainer = Color(0xFF022C22);
  static const Color darkStatusWarning =
      Color(0xFFFBBF24); // Amber 400 (8.97:1 on container)
  static const Color darkStatusWarningContainer = Color(0xFF451A03);
  static const Color darkStatusError =
      Color(0xFFF87171); // Red 400 (5.84:1 on container)
  static const Color darkStatusErrorContainer = Color(0xFF450A0A);
  static const Color darkStatusErrorText = Color(0xFFF87171);
  static const Color darkStatusInfo =
      Color(0xFF38BDF8); // Sky 400 (6.48:1 on container)
  static const Color darkStatusInfoContainer = Color(0xFF082F49);

  // Spacing Tokens (4dp base)
  static const double space4 = 4.0;
  static const double space8 = 8.0;
  static const double space12 = 12.0;
  static const double space16 = 16.0;
  static const double space20 = 20.0;
  static const double space24 = 24.0;
  static const double space32 = 32.0;

  // Radius Tokens
  static const double radiusSm = 6.0;
  static const double radiusMd = 10.0;
  static const double radiusLg = 14.0;
  static const double radiusXl = 20.0;
  static const double radiusFull = 999.0;

  /// Material 3 light text theme using system Roboto with calculated unitless height multipliers.
  static const TextTheme _lightTextTheme = TextTheme(
    displaySmall: TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 32 / 24, // 1.33
      color: textPrimary,
      letterSpacing: -0.2,
    ),
    headlineMedium: TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 26 / 20, // 1.30
      color: textPrimary,
      letterSpacing: -0.1,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 22 / 16, // 1.375
      color: textPrimary,
    ),
    bodyLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 22 / 15, // 1.467
      color: textPrimary,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 20 / 14, // 1.43
      color: textPrimary,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 16 / 12, // 1.33
      color: textSecondary,
    ),
    labelLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 20 / 15, // 1.33
      color: Colors.white,
      letterSpacing: 0.1,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 16 / 12, // 1.33
      color: textPrimary,
    ),
  );

  /// Material 3 dark text theme with high contrast against dark surfaces.
  static const TextTheme _darkTextTheme = TextTheme(
    displaySmall: TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 32 / 24, // 1.33
      color: darkTextPrimary,
      letterSpacing: -0.2,
    ),
    headlineMedium: TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 26 / 20, // 1.30
      color: darkTextPrimary,
      letterSpacing: -0.1,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 22 / 16, // 1.375
      color: darkTextPrimary,
    ),
    bodyLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 22 / 15, // 1.467
      color: darkTextPrimary,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 20 / 14, // 1.43
      color: darkTextPrimary,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 16 / 12, // 1.33
      color: darkTextSecondary,
    ),
    labelLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 20 / 15, // 1.33
      color: Colors.white,
      letterSpacing: 0.1,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 16 / 12, // 1.33
      color: darkTextPrimary,
    ),
  );

  static ThemeData get lightTheme {
    const colorScheme = ColorScheme.light(
      primary: abuGreen,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFE8F5E9),
      onPrimaryContainer: abuGreenDark,
      secondary: abuGold,
      onSecondary: Colors.black,
      secondaryContainer: Color(0xFFFEF3C7),
      onSecondaryContainer: Color(0xFFB45309),
      surface: neutralSurface,
      onSurface: textPrimary,
      surfaceContainerLowest: neutralBackground,
      surfaceContainerHighest: neutralSurfaceVariant,
      error: statusError,
      onError: Colors.white,
      errorContainer: Color(0xFFFEE2E2),
      onErrorContainer: statusErrorText,
      outline: neutralBorder,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: neutralBackground,
      fontFamily: 'Roboto',
      textTheme: _lightTextTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: abuGreen,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: Colors.white,
          letterSpacing: 0.15,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: abuGreen,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 20 / 15,
            letterSpacing: 0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: abuGreen,
          side: const BorderSide(color: abuGreen, width: 1.5),
          minimumSize: const Size.fromHeight(48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 20 / 15,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: neutralBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: neutralBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: abuGreen, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: statusError),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: statusError, width: 1.8),
        ),
        labelStyle: const TextStyle(color: textSecondary, fontSize: 14),
        hintStyle: TextStyle(
            color: textSecondary.withValues(alpha: 0.7), fontSize: 14),
      ),
      cardTheme: const CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusLg)),
          side: BorderSide(color: neutralBorder, width: 1),
        ),
        margin: EdgeInsets.symmetric(vertical: 6),
      ),
      dividerTheme: const DividerThemeData(
        color: neutralBorder,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusLg)),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        modalBackgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radiusXl)),
        ),
      ),
    );
  }

  static ThemeData get darkTheme {
    const colorScheme = ColorScheme.dark(
      primary: darkPrimary, // #10B981
      onPrimary: darkBackground, // #0F172A (7.33:1 AAA Pass on emerald #10B981)
      primaryContainer: darkPrimaryContainer, // #064E3B
      onPrimaryContainer: darkOnPrimaryContainer, // #6EE7B7
      secondary: darkSecondary, // #E5C158
      onSecondary: Colors.black,
      secondaryContainer: darkSecondaryContainer, // #422006
      onSecondaryContainer: darkOnSecondaryContainer, // #FDE68A
      surface: darkSurface, // #1E293B
      onSurface: darkTextPrimary, // #F8FAFC
      surfaceContainerLowest: darkBackground, // #0F172A
      surfaceContainerHighest: darkSurfaceVariant, // #334155
      error: darkStatusError, // #F87171
      onError: darkStatusErrorContainer, // #450A0A
      errorContainer: darkStatusErrorContainer, // #450A0A
      onErrorContainer: Color(0xFFFCA5A5),
      outline: darkBorder, // #334155
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: darkBackground,
      fontFamily: 'Roboto',
      textTheme: _darkTextTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: darkSurface,
        foregroundColor: darkTextPrimary,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: darkTextPrimary,
          letterSpacing: 0.15,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: darkPrimary,
          foregroundColor: darkBackground,
          minimumSize: const Size.fromHeight(48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 20 / 15,
            letterSpacing: 0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: darkPrimary,
          side: const BorderSide(color: darkPrimary, width: 1.5),
          minimumSize: const Size.fromHeight(48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 20 / 15,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkSurface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: darkPrimary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: darkStatusError),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: const BorderSide(color: darkStatusError, width: 1.8),
        ),
        labelStyle: const TextStyle(color: darkTextSecondary, fontSize: 14),
        hintStyle: TextStyle(
            color: darkTextSecondary.withValues(alpha: 0.7), fontSize: 14),
      ),
      cardTheme: const CardThemeData(
        color: darkSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusLg)),
          side: BorderSide(color: darkBorder, width: 1),
        ),
        margin: EdgeInsets.symmetric(vertical: 6),
      ),
      dividerTheme: const DividerThemeData(
        color: darkBorder,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: darkSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusLg)),
          side: BorderSide(color: darkBorder, width: 1),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkSurface,
        modalBackgroundColor: darkSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radiusXl)),
        ),
      ),
    );
  }
}
