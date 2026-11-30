import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Administra el modo de tema activo (claro / oscuro / sistema).
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.light;

  /// Alterna entre modo claro y modo oscuro.
  void toggle() {
    state = state == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }

  /// Establece explícitamente un [ThemeMode].
  void setThemeMode(ThemeMode mode) {
    state = mode;
  }
}

/// Provider global del modo de tema de la aplicación.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// Administra el color semilla Material 3 activo de la aplicación.
class SeedColorNotifier extends Notifier<Color> {
  @override
  Color build() => defaultSeedColor;

  /// Establece un color semilla explícito.
  void setSeedColor(Color color) {
    state = color;
  }

  /// Selecciona uno de los presets sobrios definidos en [SelaColorPreset].
  void setPreset(SelaColorPreset preset) {
    state = preset.color;
  }

  /// Parsea y aplica un color hexadecimal, usando [defaultSeedColor] si es inválido.
  void setHex(String hex) {
    state = parseSeedColor(hex);
  }
}

/// Provider global del color semilla Material Design 3.
final seedColorProvider = NotifierProvider<SeedColorNotifier, Color>(
  SeedColorNotifier.new,
);

/// Administra el idioma activo de la interfaz (`es` / `en`).
class AppLocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => const Locale('es');

  /// Establece el [Locale] activo si está soportado (`es` o `en`).
  void setLocale(Locale locale) {
    final code = locale.languageCode.toLowerCase();
    state = code == 'en' ? const Locale('en') : const Locale('es');
  }

  /// Cambia el idioma por código (`es` o `en`).
  void setLanguageCode(String code) {
    setLocale(Locale(code));
  }
}

/// Provider global del idioma de la interfaz.
final appLocaleProvider = NotifierProvider<AppLocaleNotifier, Locale>(
  AppLocaleNotifier.new,
);
