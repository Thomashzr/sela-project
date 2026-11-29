import 'package:material_ui/material_ui.dart';

/// Tokens de color minimalistas neutros y semánticos para Sela.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color bgCanvas;
  final Color bgSurface;
  final Color bgElevated;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color accentNeutral;

  final Color highlightPromise;
  final Color highlightProphecy;
  final Color highlightDoctrine;
  final Color highlightApplication;
  final Color highlightInvestigate;

  const AppColors({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgElevated,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.accentNeutral,
    required this.highlightPromise,
    required this.highlightProphecy,
    required this.highlightDoctrine,
    required this.highlightApplication,
    required this.highlightInvestigate,
  });

  static const AppColors light = AppColors(
    bgCanvas: Color(0xFFF7F7F8),
    bgSurface: Color(0xFFFFFFFF),
    bgElevated: Color(0xFFF0F0F2),
    borderSubtle: Color(0xFFE4E4E7),
    textPrimary: Color(0xFF18181B),
    textSecondary: Color(0xFF63636E),
    accentNeutral: Color(0xFF3F3F46),
    highlightPromise: Color(0xFF4ADE80),
    highlightProphecy: Color(0xFFFBBF24),
    highlightDoctrine: Color(0xFF60A5FA),
    highlightApplication: Color(0xFFA78BFA),
    highlightInvestigate: Color(0xFFFB7185),
  );

  static const AppColors dark = AppColors(
    bgCanvas: Color(0xFF121214),
    bgSurface: Color(0xFF1A1A1D),
    bgElevated: Color(0xFF232327),
    borderSubtle: Color(0xFF2C2C32),
    textPrimary: Color(0xFFECECEF),
    textSecondary: Color(0xFF9A9AA6),
    accentNeutral: Color(0xFFD4D4D8),
    highlightPromise: Color(0xFF4ADE80),
    highlightProphecy: Color(0xFFFBBF24),
    highlightDoctrine: Color(0xFF60A5FA),
    highlightApplication: Color(0xFFA78BFA),
    highlightInvestigate: Color(0xFFFB7185),
  );

  @override
  AppColors copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgElevated,
    Color? borderSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? accentNeutral,
    Color? highlightPromise,
    Color? highlightProphecy,
    Color? highlightDoctrine,
    Color? highlightApplication,
    Color? highlightInvestigate,
  }) {
    return AppColors(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgElevated: bgElevated ?? this.bgElevated,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accentNeutral: accentNeutral ?? this.accentNeutral,
      highlightPromise: highlightPromise ?? this.highlightPromise,
      highlightProphecy: highlightProphecy ?? this.highlightProphecy,
      highlightDoctrine: highlightDoctrine ?? this.highlightDoctrine,
      highlightApplication: highlightApplication ?? this.highlightApplication,
      highlightInvestigate: highlightInvestigate ?? this.highlightInvestigate,
    );
  }

  @override
  AppColors lerp(covariant ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) {
      return this;
    }
    return AppColors(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t) ?? bgCanvas,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t) ?? bgSurface,
      bgElevated: Color.lerp(bgElevated, other.bgElevated, t) ?? bgElevated,
      borderSubtle:
          Color.lerp(borderSubtle, other.borderSubtle, t) ?? borderSubtle,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      accentNeutral:
          Color.lerp(accentNeutral, other.accentNeutral, t) ?? accentNeutral,
      highlightPromise:
          Color.lerp(highlightPromise, other.highlightPromise, t) ??
          highlightPromise,
      highlightProphecy:
          Color.lerp(highlightProphecy, other.highlightProphecy, t) ??
          highlightProphecy,
      highlightDoctrine:
          Color.lerp(highlightDoctrine, other.highlightDoctrine, t) ??
          highlightDoctrine,
      highlightApplication:
          Color.lerp(highlightApplication, other.highlightApplication, t) ??
          highlightApplication,
      highlightInvestigate:
          Color.lerp(highlightInvestigate, other.highlightInvestigate, t) ??
          highlightInvestigate,
    );
  }
}

/// Acceso directo a los tokens [AppColors] desde [BuildContext].
extension AppColorsContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}

/// Tema minimalista neutro (estilo Apple / Material 3) para Sela.
abstract final class AppTheme {
  static ThemeData light() =>
      _buildTheme(brightness: Brightness.light, colors: AppColors.light);

  static ThemeData dark() =>
      _buildTheme(brightness: Brightness.dark, colors: AppColors.dark);

  static ThemeData _buildTheme({
    required Brightness brightness,
    required AppColors colors,
  }) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: colors.accentNeutral,
      onPrimary: isDark ? colors.bgCanvas : colors.bgSurface,
      secondary: colors.textSecondary,
      onSecondary: colors.bgSurface,
      error: const Color(0xFFDC2626),
      onError: Colors.white,
      surface: colors.bgSurface,
      onSurface: colors.textPrimary,
      surfaceContainerHighest: colors.bgElevated,
      onSurfaceVariant: colors.textSecondary,
      outline: colors.borderSubtle,
      outlineVariant: colors.borderSubtle,
    );

    final baseBorder = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: colors.borderSubtle, width: 1),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Inter',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.bgCanvas,
      dividerColor: colors.borderSubtle,
      textTheme: _buildTextTheme(colors),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: colors.textPrimary,
          letterSpacing: -0.2,
        ),
        shape: Border(bottom: BorderSide(color: colors.borderSubtle, width: 1)),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.bgSurface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: baseBorder,
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: colors.bgSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: 0,
        color: colors.bgElevated,
        surfaceTintColor: Colors.transparent,
        shape: baseBorder,
      ),
      dividerTheme: DividerThemeData(
        color: colors.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          elevation: 0,
          foregroundColor: colors.textPrimary,
          backgroundColor: colors.bgSurface,
          side: BorderSide(color: colors.borderSubtle, width: 1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          backgroundColor: colors.accentNeutral,
          foregroundColor: isDark ? colors.bgCanvas : colors.bgSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[colors],
    );
  }

  static TextTheme _buildTextTheme(AppColors colors) {
    return TextTheme(
      titleLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: colors.textPrimary,
        letterSpacing: -0.3,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: colors.textPrimary,
        letterSpacing: -0.2,
      ),
      bodyLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: colors.textPrimary,
        height: 1.5,
      ),
      bodyMedium: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        color: colors.textPrimary,
        height: 1.45,
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: colors.textSecondary,
        height: 1.4,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: colors.textSecondary,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: colors.textSecondary,
      ),
    );
  }
}
