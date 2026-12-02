import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'constants.dart';

class AppTheme {
  static ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      surface: AppColors.surface,
      primary: AppColors.primary,
      secondary: AppColors.primary,
      onSurface: AppColors.textMain,
      outline: AppColors.border,
      surfaceContainerHighest: AppColors.surface, // Used for some UI parts
    ),
    scaffoldBackgroundColor: AppColors.background,
    textTheme: GoogleFonts.interTextTheme(
      const TextTheme(
        headlineLarge: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeDisplay,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        headlineMedium: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeHeading,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        titleLarge: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeTitle,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        titleMedium: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeSubhead,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeBody,
          height: 1.55,
        ),
        bodyMedium: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeBody,
          height: 1.5,
        ),
        bodySmall: TextStyle(
          color: AppColors.textDim,
          fontSize: AppConstants.fontSizeSmall,
          height: 1.45,
        ),
        labelLarge: TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        labelMedium: TextStyle(
          color: AppColors.textDim,
          fontSize: AppConstants.fontSizeCaption,
          fontWeight: FontWeight.w500,
        ),
        labelSmall: TextStyle(
          color: AppColors.textDim,
          fontSize: AppConstants.fontSizeLabelTiny,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
        ),
      ),
    ).apply(
      fontFamilyFallback: [GoogleFonts.notoColorEmoji().fontFamily!],
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.transparent,
      elevation: 0,
      centerTitle: false,
    ),
    // Monolith Rule: No lines, use tonal separation
    dividerTheme: const DividerThemeData(color: AppColors.transparent, thickness: 0),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        foregroundColor: AppColors.background,
        backgroundColor: AppColors.primary,
        elevation: 0,
        minimumSize: const Size(0, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        textStyle: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.textMain,
        minimumSize: const Size(0, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.textMain,
        side: const BorderSide(color: AppColors.border),
        minimumSize: const Size(0, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        textStyle: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      hintStyle: const TextStyle(
        color: AppColors.textDim,
        fontSize: AppConstants.fontSizeSmall,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        borderSide: const BorderSide(color: AppColors.primary),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        borderSide: const BorderSide(color: AppColors.border),
      ),
    ),
  );
}
