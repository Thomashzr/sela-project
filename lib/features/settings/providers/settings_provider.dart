import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../../src/rust/api/settings.dart' as settings_api;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';

/// Claves persistentes de configuración en `app_settings` (`sela_core`).
abstract final class SettingsKeys {
  static const String uiThemeMode = 'ui.theme_mode';
  static const String uiSeedColor = 'ui.seed_color';
  static const String uiLocale = 'ui.locale';
  static const String readingFontFamily = 'reading.font_family';
  static const String readingFontSize = 'reading.font_size';
  static const String readingLineHeight = 'reading.line_height';
  static const String readingDefaultBibleId = 'reading.default_bible_id';
  static const String readingCommentaryScrollSync =
      'reading.commentary_scroll_sync';
  static const String dictionaryOpenMode = 'dictionary.open_mode';
  static const String editorAutosaveMs = 'editor.autosave_ms';
}

/// Resuelve el `moduleId` preferido buscando [defaultBibleId] en [modules]
/// y haciendo fallback al primer módulo disponible si no existe.
String? pickPreferredBibleModuleId(
  List<ModuleSummary> modules, {
  required String defaultBibleId,
}) {
  if (modules.isEmpty) {
    return null;
  }
  for (final module in modules) {
    if (module.id == defaultBibleId) {
      return module.id;
    }
  }
  return modules.first.id;
}

/// Firma de función para obtener todas las configuraciones persistentes como JSON.
typedef GetAllSettingsFn = Future<String> Function();

/// Firma de función para guardar una configuración persistente.
typedef SetSettingFn = Future<void> Function({
  required String key,
  required String valueJson,
});

/// Capa fina e inyectable sobre `lib/src/rust/api/settings.dart`.
class SettingsBridgeClient {
  final GetAllSettingsFn getAllSettings;
  final SetSettingFn setSetting;

  const SettingsBridgeClient({
    this.getAllSettings = settings_api.getAllSettings,
    this.setSetting = settings_api.setSetting,
  });
}

/// Provider del cliente FFI de configuración inyectable para runtime y tests.
final settingsBridgeProvider = Provider<SettingsBridgeClient>(
  (ref) => const SettingsBridgeClient(),
);

/// Comportamiento al consultar códigos Strong o palabras desde el lector.
enum DictionaryOpenMode {
  popover('popover'),
  panel('panel'),
  both('both');

  final String key;

  const DictionaryOpenMode(this.key);

  /// Convierte un valor persistido en [DictionaryOpenMode], con fallback seguro.
  static DictionaryOpenMode fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final mode in values) {
      if (mode.key == normalized) {
        return mode;
      }
    }
    return DictionaryOpenMode.popover;
  }
}

/// Normaliza un color hexadecimal `#RRGGBB` o `RRGGBB` a `#RRGGBB` mayúsculas.
///
/// Devuelve `null` si no representa exactamente 6 dígitos hexadecimales válidos.
String? normalizeSeedColorHex(String raw) {
  var cleaned = raw.trim();
  if (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1);
  }
  if (cleaned.length != 6) {
    return null;
  }
  final validHex = RegExp(r'^[0-9a-fA-F]{6}$');
  if (!validHex.hasMatch(cleaned)) {
    return null;
  }
  return '#${cleaned.toUpperCase()}';
}

/// Estado inmutable de configuración persistente de Sela.
@immutable
class AppSettingsState {
  static const List<String> supportedFontFamilies = [
    'Literata',
    'Merriweather',
    'Inter',
    'System',
  ];

  static const double defaultFontSize = 17.0;
  static const double minFontSize = 14.0;
  static const double maxFontSize = 28.0;
  static const double minLineHeight = 1.3;
  static const double maxLineHeight = 2.0;
  static const int minAutosaveMs = 200;
  static const int maxAutosaveMs = 30000;

  final ThemeMode themeMode;
  final String seedColorHex;
  final String localeCode;
  final String fontFamily;
  final double fontSize;
  final double lineHeight;
  final String defaultBibleId;
  final bool commentaryScrollSync;
  final DictionaryOpenMode dictionaryOpenMode;
  final int autosaveMs;
  final bool isLoaded;

  const AppSettingsState({
    this.themeMode = ThemeMode.system,
    this.seedColorHex = '#3F51B5',
    this.localeCode = 'es',
    this.fontFamily = 'Literata',
    this.fontSize = defaultFontSize,
    this.lineHeight = 1.65,
    this.defaultBibleId = 'rv1909',
    this.commentaryScrollSync = true,
    this.dictionaryOpenMode = DictionaryOpenMode.popover,
    this.autosaveMs = 800,
    this.isLoaded = false,
  });

  /// Color semilla parseado listo para [AppTheme.light] / [AppTheme.dark].
  Color get seedColor => parseSeedColor(seedColorHex);

  /// [Locale] activo correspondiente a [localeCode].
  Locale get locale => Locale(localeCode == 'en' ? 'en' : 'es');

  /// Construye [AppSettingsState] desde el JSON devuelto por `getAllSettings()`.
  ///
  /// Tolera JSON malformado, tipos inesperados y claves faltantes usando
  /// valores por defecto seguros.
  factory AppSettingsState.fromJsonString(
    String rawJson, {
    bool isLoaded = true,
  }) {
    const defaults = AppSettingsState();
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return defaults.copyWith(isLoaded: isLoaded);
      }

      final themeMode = _parseThemeMode(decoded[SettingsKeys.uiThemeMode]);
      final seedColorHex =
          normalizeSeedColorHex(
            decoded[SettingsKeys.uiSeedColor]?.toString() ?? '',
          ) ??
          defaults.seedColorHex;
      final localeCode = _parseLocaleCode(decoded[SettingsKeys.uiLocale]);
      final fontFamily = _parseFontFamily(
        decoded[SettingsKeys.readingFontFamily],
      );
      final fontSize = _parseClampedDouble(
        decoded[SettingsKeys.readingFontSize],
        min: minFontSize,
        max: maxFontSize,
        fallback: defaults.fontSize,
      );
      final lineHeight = _parseClampedDouble(
        decoded[SettingsKeys.readingLineHeight],
        min: minLineHeight,
        max: maxLineHeight,
        fallback: defaults.lineHeight,
      );
      final rawBibleId =
          decoded[SettingsKeys.readingDefaultBibleId]?.toString().trim() ?? '';
      final defaultBibleId = rawBibleId.isEmpty
          ? defaults.defaultBibleId
          : rawBibleId;
      final rawSync = decoded[SettingsKeys.readingCommentaryScrollSync];
      final commentaryScrollSync = rawSync is bool
          ? rawSync
          : defaults.commentaryScrollSync;
      final dictionaryOpenMode = DictionaryOpenMode.fromKey(
        decoded[SettingsKeys.dictionaryOpenMode]?.toString(),
      );
      final autosaveMs = _parseClampedInt(
        decoded[SettingsKeys.editorAutosaveMs],
        min: minAutosaveMs,
        max: maxAutosaveMs,
        fallback: defaults.autosaveMs,
      );

      return AppSettingsState(
        themeMode: themeMode,
        seedColorHex: seedColorHex,
        localeCode: localeCode,
        fontFamily: fontFamily,
        fontSize: fontSize,
        lineHeight: lineHeight,
        defaultBibleId: defaultBibleId,
        commentaryScrollSync: commentaryScrollSync,
        dictionaryOpenMode: dictionaryOpenMode,
        autosaveMs: autosaveMs,
        isLoaded: isLoaded,
      );
    } on Object {
      return defaults.copyWith(isLoaded: isLoaded);
    }
  }

  AppSettingsState copyWith({
    ThemeMode? themeMode,
    String? seedColorHex,
    String? localeCode,
    String? fontFamily,
    double? fontSize,
    double? lineHeight,
    String? defaultBibleId,
    bool? commentaryScrollSync,
    DictionaryOpenMode? dictionaryOpenMode,
    int? autosaveMs,
    bool? isLoaded,
  }) {
    return AppSettingsState(
      themeMode: themeMode ?? this.themeMode,
      seedColorHex: seedColorHex ?? this.seedColorHex,
      localeCode: localeCode ?? this.localeCode,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      defaultBibleId: defaultBibleId ?? this.defaultBibleId,
      commentaryScrollSync: commentaryScrollSync ?? this.commentaryScrollSync,
      dictionaryOpenMode: dictionaryOpenMode ?? this.dictionaryOpenMode,
      autosaveMs: autosaveMs ?? this.autosaveMs,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettingsState &&
          runtimeType == other.runtimeType &&
          themeMode == other.themeMode &&
          seedColorHex == other.seedColorHex &&
          localeCode == other.localeCode &&
          fontFamily == other.fontFamily &&
          fontSize == other.fontSize &&
          lineHeight == other.lineHeight &&
          defaultBibleId == other.defaultBibleId &&
          commentaryScrollSync == other.commentaryScrollSync &&
          dictionaryOpenMode == other.dictionaryOpenMode &&
          autosaveMs == other.autosaveMs &&
          isLoaded == other.isLoaded;

  @override
  int get hashCode => Object.hash(
    themeMode,
    seedColorHex,
    localeCode,
    fontFamily,
    fontSize,
    lineHeight,
    defaultBibleId,
    commentaryScrollSync,
    dictionaryOpenMode,
    autosaveMs,
    isLoaded,
  );

  static ThemeMode _parseThemeMode(Object? raw) {
    final normalized = raw?.toString().trim().toLowerCase();
    return switch (normalized) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.system,
    };
  }

  static String _parseLocaleCode(Object? raw) {
    final normalized = raw?.toString().trim().toLowerCase();
    return normalized == 'en' ? 'en' : 'es';
  }

  static String _parseFontFamily(Object? raw) {
    final trimmed = raw?.toString().trim() ?? '';
    for (final family in supportedFontFamilies) {
      if (family.toLowerCase() == trimmed.toLowerCase()) {
        return family;
      }
    }
    return 'Literata';
  }

  static double _parseClampedDouble(
    Object? raw, {
    required double min,
    required double max,
    required double fallback,
  }) {
    final value = switch (raw) {
      num n => n.toDouble(),
      String s => double.tryParse(s),
      _ => null,
    };
    if (value == null || !value.isFinite) {
      return fallback;
    }
    return value.clamp(min, max).toDouble();
  }

  static int _parseClampedInt(
    Object? raw, {
    required int min,
    required int max,
    required int fallback,
  }) {
    final value = switch (raw) {
      int i => i,
      num n when n.isFinite => n.round(),
      String s => int.tryParse(s),
      _ => null,
    };
    if (value == null) {
      return fallback;
    }
    return value.clamp(min, max);
  }
}

/// Administra la hidratación y persistencia de configuración vía [SettingsBridgeClient].
class SettingsNotifier extends Notifier<AppSettingsState> {
  final Set<String> _mutatedKeys = <String>{};
  Future<void> _persistChain = Future<void>.value();

  @override
  AppSettingsState build() {
    _mutatedKeys.clear();
    _persistChain = Future<void>.value();
    unawaited(_loadFromBridge());
    return const AppSettingsState();
  }

  Future<void> _loadFromBridge() async {
    try {
      await ref.read(appDiagnosticsProvider.future);
      final rawJson = await ref.read(settingsBridgeProvider).getAllSettings();
      if (!ref.mounted) {
        return;
      }
      final loaded = AppSettingsState.fromJsonString(rawJson, isLoaded: true);
      final mutatedSnapshot = Set<String>.of(_mutatedKeys);
      final merged = state.copyWith(
        themeMode: mutatedSnapshot.contains(SettingsKeys.uiThemeMode)
            ? state.themeMode
            : loaded.themeMode,
        seedColorHex: mutatedSnapshot.contains(SettingsKeys.uiSeedColor)
            ? state.seedColorHex
            : loaded.seedColorHex,
        localeCode: mutatedSnapshot.contains(SettingsKeys.uiLocale)
            ? state.localeCode
            : loaded.localeCode,
        fontFamily: mutatedSnapshot.contains(SettingsKeys.readingFontFamily)
            ? state.fontFamily
            : loaded.fontFamily,
        fontSize: mutatedSnapshot.contains(SettingsKeys.readingFontSize)
            ? state.fontSize
            : loaded.fontSize,
        lineHeight: mutatedSnapshot.contains(SettingsKeys.readingLineHeight)
            ? state.lineHeight
            : loaded.lineHeight,
        defaultBibleId:
            mutatedSnapshot.contains(SettingsKeys.readingDefaultBibleId)
            ? state.defaultBibleId
            : loaded.defaultBibleId,
        commentaryScrollSync:
            mutatedSnapshot.contains(SettingsKeys.readingCommentaryScrollSync)
            ? state.commentaryScrollSync
            : loaded.commentaryScrollSync,
        dictionaryOpenMode:
            mutatedSnapshot.contains(SettingsKeys.dictionaryOpenMode)
            ? state.dictionaryOpenMode
            : loaded.dictionaryOpenMode,
        autosaveMs: mutatedSnapshot.contains(SettingsKeys.editorAutosaveMs)
            ? state.autosaveMs
            : loaded.autosaveMs,
        isLoaded: true,
      );
      state = merged;
      _syncVisualProviders(merged, mutatedKeys: mutatedSnapshot);
    } on Object {
      // Silencioso en tests o entornos donde RustLib no está inicializado.
    }
  }

  void _syncVisualProviders(
    AppSettingsState settings, {
    required Set<String> mutatedKeys,
  }) {
    if (!mutatedKeys.contains(SettingsKeys.uiThemeMode)) {
      ref.read(themeModeProvider.notifier).setThemeMode(settings.themeMode);
    }
    if (!mutatedKeys.contains(SettingsKeys.uiSeedColor)) {
      ref.read(seedColorProvider.notifier).setSeedColor(settings.seedColor);
    }
    if (!mutatedKeys.contains(SettingsKeys.uiLocale)) {
      ref.read(appLocaleProvider.notifier).setLocale(settings.locale);
    }
    if (!mutatedKeys.contains(SettingsKeys.readingFontSize)) {
      ref.read(readingFontSizeProvider.notifier).setSize(settings.fontSize);
    }
  }

  /// Serializa escrituras secuencialmente para evitar carreras en SQLite.
  Future<void> _persist(String key, Object? value) {
    final next = _persistChain.then((_) async {
      try {
        await ref
            .read(settingsBridgeProvider)
            .setSetting(key: key, valueJson: jsonEncode(value));
      } on Object {
        // Evita excepciones no controladas en UI o tests sin puente nativo.
      }
    });
    _persistChain = next;
    return next;
  }

  static String themeModeToKey(ThemeMode mode) => switch (mode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => 'system',
  };

  /// Actualiza y persiste `ui.theme_mode`.
  Future<void> setThemeMode(ThemeMode mode) async {
    _mutatedKeys.add(SettingsKeys.uiThemeMode);
    state = state.copyWith(themeMode: mode, isLoaded: true);
    ref.read(themeModeProvider.notifier).setThemeMode(mode);
    await _persist(SettingsKeys.uiThemeMode, themeModeToKey(mode));
  }

  /// Actualiza y persiste `ui.seed_color` si [hex] tiene formato `#RRGGBB`.
  Future<bool> setSeedColorHex(String hex) async {
    final normalized = normalizeSeedColorHex(hex);
    if (normalized == null) {
      return false;
    }
    _mutatedKeys.add(SettingsKeys.uiSeedColor);
    final next = state.copyWith(seedColorHex: normalized, isLoaded: true);
    state = next;
    ref.read(seedColorProvider.notifier).setSeedColor(next.seedColor);
    await _persist(SettingsKeys.uiSeedColor, normalized);
    return true;
  }

  /// Actualiza y persiste `ui.locale` (`es` / `en`).
  Future<void> setLocaleCode(String code) async {
    final normalized = code.trim().toLowerCase() == 'en' ? 'en' : 'es';
    _mutatedKeys.add(SettingsKeys.uiLocale);
    final next = state.copyWith(localeCode: normalized, isLoaded: true);
    state = next;
    ref.read(appLocaleProvider.notifier).setLocale(next.locale);
    await _persist(SettingsKeys.uiLocale, normalized);
  }

  /// Actualiza y persiste `reading.font_family`.
  Future<void> setFontFamily(String fontFamily) async {
    final normalized = AppSettingsState._parseFontFamily(fontFamily);
    _mutatedKeys.add(SettingsKeys.readingFontFamily);
    state = state.copyWith(fontFamily: normalized, isLoaded: true);
    await _persist(SettingsKeys.readingFontFamily, normalized);
  }

  /// Actualiza y opcionalmente persiste `reading.font_size` (`14.0..=28.0`),
  /// manteniendo sincronizado [readingFontSizeProvider].
  Future<void> setFontSize(
    double size, {
    bool syncReadingProvider = true,
    bool persist = true,
  }) async {
    if (!size.isFinite) {
      return;
    }
    final clamped = size
        .clamp(AppSettingsState.minFontSize, AppSettingsState.maxFontSize)
        .toDouble();
    _mutatedKeys.add(SettingsKeys.readingFontSize);
    state = state.copyWith(fontSize: clamped, isLoaded: true);
    if (syncReadingProvider) {
      ref.read(readingFontSizeProvider.notifier).setSize(clamped);
    }
    if (persist) {
      await _persist(SettingsKeys.readingFontSize, clamped);
    }
  }

  /// Actualiza y opcionalmente persiste `reading.line_height` (`1.3..=2.0`).
  Future<void> setLineHeight(double lineHeight, {bool persist = true}) async {
    if (!lineHeight.isFinite) {
      return;
    }
    final clamped = double.parse(
      lineHeight
          .clamp(AppSettingsState.minLineHeight, AppSettingsState.maxLineHeight)
          .toStringAsFixed(2),
    );
    _mutatedKeys.add(SettingsKeys.readingLineHeight);
    state = state.copyWith(lineHeight: clamped, isLoaded: true);
    if (persist) {
      await _persist(SettingsKeys.readingLineHeight, clamped);
    }
  }

  /// Actualiza y persiste `reading.default_bible_id`.
  Future<void> setDefaultBibleId(String bibleId) async {
    final trimmed = bibleId.trim();
    if (trimmed.isEmpty) {
      return;
    }
    _mutatedKeys.add(SettingsKeys.readingDefaultBibleId);
    state = state.copyWith(defaultBibleId: trimmed, isLoaded: true);
    await _persist(SettingsKeys.readingDefaultBibleId, trimmed);
  }

  /// Actualiza y persiste `reading.commentary_scroll_sync`.
  Future<void> setCommentaryScrollSync(bool enabled) async {
    _mutatedKeys.add(SettingsKeys.readingCommentaryScrollSync);
    state = state.copyWith(commentaryScrollSync: enabled, isLoaded: true);
    await _persist(SettingsKeys.readingCommentaryScrollSync, enabled);
  }

  /// Actualiza y persiste `dictionary.open_mode`.
  Future<void> setDictionaryOpenMode(DictionaryOpenMode mode) async {
    _mutatedKeys.add(SettingsKeys.dictionaryOpenMode);
    state = state.copyWith(dictionaryOpenMode: mode, isLoaded: true);
    await _persist(SettingsKeys.dictionaryOpenMode, mode.key);
  }

  /// Actualiza y persiste `editor.autosave_ms` (`200..=30000`).
  Future<void> setAutosaveMs(int ms) async {
    final clamped = ms.clamp(
      AppSettingsState.minAutosaveMs,
      AppSettingsState.maxAutosaveMs,
    );
    _mutatedKeys.add(SettingsKeys.editorAutosaveMs);
    state = state.copyWith(autosaveMs: clamped, isLoaded: true);
    await _persist(SettingsKeys.editorAutosaveMs, clamped);
  }
}

/// Provider global de configuraciones persistentes de Sela.
final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettingsState>(
      SettingsNotifier.new,
    );
