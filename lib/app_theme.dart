import 'package:flutter/material.dart';

class AppColors {
  // Backgrounds
  static const Color surfacePrimary = Color(0xFF101D25); // Main background
  static const Color surfaceSecondary = Color(0xFF232D36); // Cards, AppBars
  static const Color borderDefault = Color(0xFF232D36); // Borders

  // Content
  static const Color contentPrimary = Color(0xFFFCFFFF); // Main Text
  static const Color contentSecondary = Color(0xFF82878B); // Subtitles

  // Status
  static const Color positive = Color(0xFF0CC370); // Success / Safe
  static const Color negative = Color(0xFFA31016); // Error / Failure
  static const Color warning = Color(0xFFEB6500); // Alerts
  static const Color info = Color(0xFF1677D6); // Information
}

// Helper to keep UI consistent
ThemeData get appTheme {
  return ThemeData(
    scaffoldBackgroundColor: AppColors.surfacePrimary,
    primaryColor: AppColors.surfaceSecondary,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.surfaceSecondary,
      foregroundColor: AppColors.contentPrimary,
      elevation: 0,
    ),
    cardTheme: CardTheme(
      color: AppColors.surfaceSecondary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.borderDefault),
      ),
    ),
    colorScheme: const ColorScheme.dark(
      primary: AppColors.info,
      surface: AppColors.surfaceSecondary,
      onSurface: AppColors.contentPrimary,
    ),
    useMaterial3: true,
  );
}
