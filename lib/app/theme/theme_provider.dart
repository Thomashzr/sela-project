import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Administra el modo de tema activo (claro / oscuro).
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
