import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

/// Color semilla Material Design 3 por defecto para Sela (Índigo).
const Color defaultSeedColor = Color(0xFF3F51B5);

/// Presets sobrios de color semilla Material Design 3 para Sela.
enum SelaColorPreset {
  indigo(id: 'indigo', hex: '#3F51B5', color: Color(0xFF3F51B5)),
  sage(id: 'sage', hex: '#4A7C59', color: Color(0xFF4A7C59)),
  terracotta(id: 'terracotta', hex: '#B85D43', color: Color(0xFFB85D43)),
  slate(id: 'slate', hex: '#475569', color: Color(0xFF475569)),
  deepBlue(id: 'deep_blue', hex: '#1E40AF', color: Color(0xFF1E40AF)),
  amber(id: 'amber', hex: '#B45309', color: Color(0xFFB45309)),
  graphite(id: 'graphite', hex: '#52525B', color: Color(0xFF52525B));

  final String id;
  final String hex;
  final Color color;

  const SelaColorPreset({
    required this.id,
    required this.hex,
    required this.color,
  });

  /// Etiqueta localizada del preset para selectores de apariencia.
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SelaColorPreset.indigo => l10n.colorPresetIndigo,
    SelaColorPreset.sage => l10n.colorPresetSage,
    SelaColorPreset.terracotta => l10n.colorPresetTerracotta,
    SelaColorPreset.slate => l10n.colorPresetSlate,
    SelaColorPreset.deepBlue => l10n.colorPresetDeepBlue,
    SelaColorPreset.amber => l10n.colorPresetAmber,
    SelaColorPreset.graphite => l10n.colorPresetGraphite,
  };

  /// Busca un preset por su identificador estable (`indigo`, `sage`, etc.).
  static SelaColorPreset? tryFromId(String id) {
    final normalized = id.trim().toLowerCase();
    for (final preset in values) {
      if (preset.id == normalized) {
        return preset;
      }
    }
    return null;
  }
}

/// Parsea una cadena hexadecimal (`#RRGGBB`, `RRGGBB`, `#AARRGGBB`, `0xAARRGGBB`).
///
/// Devuelve [fallback] si el formato es inválido.
Color parseSeedColor(String hex, {Color fallback = defaultSeedColor}) {
  var cleaned = hex.trim();
  if (cleaned.isEmpty) {
    return fallback;
  }
  if (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1);
  } else if (cleaned.toLowerCase().startsWith('0x')) {
    cleaned = cleaned.substring(2);
  }
  if (cleaned.length == 6) {
    cleaned = 'FF$cleaned';
  }
  if (cleaned.length != 8) {
    return fallback;
  }
  final parsed = int.tryParse(cleaned, radix: 16);
  if (parsed == null) {
    return fallback;
  }
  return Color(parsed);
}

/// Tokens de color tonales (derivados de Material Design 3) y semánticos para Sela.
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

  /// Construye tokens tonales coherentes a partir de un [ColorScheme] Material 3.
  factory AppColors.fromColorScheme(ColorScheme colorScheme) {
    return AppColors(
      bgCanvas: colorScheme.surfaceContainer,
      bgSurface: colorScheme.surface,
      bgElevated: colorScheme.surfaceContainerHigh,
      borderSubtle: colorScheme.outlineVariant,
      textPrimary: colorScheme.onSurface,
      textSecondary: colorScheme.onSurfaceVariant,
      accentNeutral: colorScheme.primary,
      highlightPromise: const Color(0xFF4ADE80),
      highlightProphecy: const Color(0xFFFBBF24),
      highlightDoctrine: const Color(0xFF60A5FA),
      highlightApplication: const Color(0xFFA78BFA),
      highlightInvestigate: const Color(0xFFFB7185),
    );
  }

  /// Constante de compatibilidad para modo claro.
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

  /// Constante de compatibilidad para modo oscuro.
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

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppColors &&
          runtimeType == other.runtimeType &&
          bgCanvas == other.bgCanvas &&
          bgSurface == other.bgSurface &&
          bgElevated == other.bgElevated &&
          borderSubtle == other.borderSubtle &&
          textPrimary == other.textPrimary &&
          textSecondary == other.textSecondary &&
      accentNeutral == other.accentNeutral &&
      highlightPromise == other.highlightPromise &&
      highlightProphecy == other.highlightProphecy &&
      highlightDoctrine == other.highlightDoctrine &&
      highlightApplication == other.highlightApplication &&
      highlightInvestigate == other.highlightInvestigate;

  @override
  int get hashCode => Object.hash(
    bgCanvas,
    bgSurface,
    bgElevated,
    borderSubtle,
    textPrimary,
    textSecondary,
    accentNeutral,
    highlightPromise,
    highlightProphecy,
    highlightDoctrine,
    highlightApplication,
    highlightInvestigate,
  );
}

/// Acceso directo a los tokens [AppColors] desde [BuildContext].
extension AppColorsContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ??
      AppColors.fromColorScheme(Theme.of(this).colorScheme);
}

/// Sistema visual Material Design 3 para escritorio en Sela.
abstract final class AppTheme {
  static ThemeData light({Color seedColor = defaultSeedColor}) => _buildTheme(
    brightness: Brightness.light,
    seedColor: seedColor,
  );

  static ThemeData dark({Color seedColor = defaultSeedColor}) => _buildTheme(
    brightness: Brightness.dark,
    seedColor: seedColor,
  );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required Color seedColor,
  }) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    final colors = AppColors.fromColorScheme(colorScheme);

    final subtleOutlineSide = BorderSide(
      color: colorScheme.outlineVariant,
      width: 1,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Inter',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surfaceContainer,
      dividerColor: colorScheme.outlineVariant,
      textTheme: _buildTextTheme(colorScheme),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: colorScheme.surfaceContainerLow,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurface,
          letterSpacing: -0.2,
        ),
        shape: Border(bottom: subtleOutlineSide),
      ),
      navigationRailTheme: NavigationRailThemeData(
        elevation: 0,
        backgroundColor: colorScheme.surfaceContainerLow,
        indicatorColor: colorScheme.secondaryContainer,
        selectedIconTheme: IconThemeData(
          color: colorScheme.onSecondaryContainer,
          size: 20,
        ),
        unselectedIconTheme: IconThemeData(
          color: colorScheme.onSurfaceVariant,
          size: 20,
        ),
        selectedLabelTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurface,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: subtleOutlineSide,
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: subtleOutlineSide,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: subtleOutlineSide,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          elevation: const WidgetStatePropertyAll<double>(0),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.secondaryContainer;
            }
            return colorScheme.surfaceContainerLow;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.onSecondaryContainer;
            }
            return colorScheme.onSurface;
          }),
          side: WidgetStatePropertyAll<BorderSide>(subtleOutlineSide),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          textStyle: const WidgetStatePropertyAll<TextStyle>(
            TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          elevation: 0,
          foregroundColor: colorScheme.onSurface,
          backgroundColor: colorScheme.surface,
          side: subtleOutlineSide,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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

  static TextTheme _buildTextTheme(ColorScheme colorScheme) {
    return TextTheme(
      titleLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
        letterSpacing: -0.3,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
        letterSpacing: -0.2,
      ),
      bodyLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: colorScheme.onSurface,
        height: 1.5,
      ),
      bodyMedium: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        color: colorScheme.onSurface,
        height: 1.45,
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: colorScheme.onSurfaceVariant,
        height: 1.4,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: colorScheme.onSurfaceVariant,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }
}
