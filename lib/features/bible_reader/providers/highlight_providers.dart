import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../src/rust/api/study.dart' show HighlightCategoryDto;
import '../../commentary/providers/commentary_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../favorites/providers/favorites_providers.dart';
import 'bible_providers.dart';

/// Categoría semántica inmutable para subrayar versículos bíblicos.
@immutable
class SemanticHighlightCategory {
  /// Identificador persistido en `user_data.sqlite3`.
  final String key;

  /// Etiqueta visible en español.
  final String label;

  /// Color hexadecimal persistido en SQLite (`#RRGGBB`).
  final String colorHex;

  /// Color equivalente para renderizado en Flutter.
  final Color color;

  const SemanticHighlightCategory({
    required this.key,
    required this.label,
    required this.colorHex,
    required this.color,
  });

  static const SemanticHighlightCategory promesa = SemanticHighlightCategory(
    key: 'promesa',
    label: 'Promesa',
    colorHex: '#4ADE80',
    color: Color(0xFF4ADE80),
  );

  static const SemanticHighlightCategory profecia = SemanticHighlightCategory(
    key: 'profecia',
    label: 'Profecía',
    colorHex: '#FBBF24',
    color: Color(0xFFFBBF24),
  );

  static const SemanticHighlightCategory doctrina = SemanticHighlightCategory(
    key: 'doctrina',
    label: 'Doctrina',
    colorHex: '#60A5FA',
    color: Color(0xFF60A5FA),
  );

  static const SemanticHighlightCategory aplicacion = SemanticHighlightCategory(
    key: 'aplicacion',
    label: 'Aplicación',
    colorHex: '#A78BFA',
    color: Color(0xFFA78BFA),
  );

  static const SemanticHighlightCategory investigar = SemanticHighlightCategory(
    key: 'investigar',
    label: 'Investigar',
    colorHex: '#FB7185',
    color: Color(0xFFFB7185),
  );

  /// Lista ordenada de las 5 categorías semánticas soportadas en la UI.
  static const List<SemanticHighlightCategory> values = [
    promesa,
    profecia,
    doctrina,
    aplicacion,
    investigar,
  ];

  /// Convierte esta categoría estática en su equivalente [HighlightCategoryDto].
  HighlightCategoryDto toDto({int sortOrder = 0}) => HighlightCategoryDto(
    id: key,
    name: label,
    colorHex: colorHex,
    sortOrder: sortOrder,
    isDefault: true,
  );

  /// Busca una categoría por su clave normalizada (`null` si no coincide).
  static SemanticHighlightCategory? fromKey(String? raw) {
    if (raw == null) {
      return null;
    }
    final normalized = raw.trim().toLowerCase();
    for (final category in values) {
      if (category.key == normalized) {
        return category;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemanticHighlightCategory &&
          runtimeType == other.runtimeType &&
          key == other.key &&
          label == other.label &&
          colorHex == other.colorHex &&
          color == other.color;

  @override
  int get hashCode => Object.hash(key, label, colorHex, color);
}

/// Las 5 categorías semánticas por defecto convertidas a [HighlightCategoryDto].
final List<HighlightCategoryDto> defaultHighlightCategories = [
  for (var i = 0; i < SemanticHighlightCategory.values.length; i++)
    SemanticHighlightCategory.values[i].toDto(sortOrder: i),
];

/// Resuelve las categorías de resaltado usando [defaultHighlightCategories]
/// únicamente mientras el provider carga por primera vez o en estado de error.
///
/// Cuando el provider ya entregó una lista real (`AsyncData`), la devuelve sin
/// reintroducir categorías eliminadas ni valores por defecto faltantes.
List<HighlightCategoryDto> resolveHighlightCategories(
  AsyncValue<List<HighlightCategoryDto>> categoriesAsync,
) {
  if (categoriesAsync is AsyncData<List<HighlightCategoryDto>>) {
    return categoriesAsync.value;
  }
  if (categoriesAsync.isLoading && categoriesAsync.hasValue) {
    return categoriesAsync.requireValue;
  }
  return defaultHighlightCategories;
}

/// Paleta curada de colores hexadecimales sobrios para categorías personalizadas.
const List<String> highlightCategoryColorPalette = <String>[
  '#4ADE80',
  '#FBBF24',
  '#60A5FA',
  '#A78BFA',
  '#FB7185',
  '#2DD4BF',
  '#FB923C',
  '#818CF8',
  '#F472B6',
  '#94A3B8',
];

/// Parsea una cadena hexadecimal (`#RGB`, `#RRGGBB`, `#AARRGGBB`, `0x...`) a [Color].
Color? parseHighlightColorHex(String? raw) {
  if (raw == null) {
    return null;
  }
  var cleaned = raw.trim();
  if (cleaned.isEmpty) {
    return null;
  }
  if (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1);
  } else if (cleaned.startsWith('0x') || cleaned.startsWith('0X')) {
    cleaned = cleaned.substring(2);
  }
  if (cleaned.length == 3) {
    final r = cleaned[0];
    final g = cleaned[1];
    final b = cleaned[2];
    cleaned = 'FF$r$r$g$g$b$b';
  } else if (cleaned.length == 6) {
    cleaned = 'FF$cleaned';
  }
  if (cleaned.length != 8) {
    return null;
  }
  final value = int.tryParse(cleaned, radix: 16);
  return value == null ? null : Color(value);
}

/// Normaliza un código hexadecimal a formato `#RRGGBB` en mayúsculas, o `null` si es inválido.
String? normalizeHighlightHex(String raw) {
  var cleaned = raw.trim();
  if (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1);
  }
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(cleaned)) {
    return null;
  }
  return '#${cleaned.toUpperCase()}';
}

/// Controlador de acciones para crear, actualizar y quitar subrayados y favoritos.
class HighlightController {
  final Ref _ref;

  const HighlightController(this._ref);

  /// Aplica o actualiza el subrayado semántico (categoría fija) y refresca la vista.
  Future<void> applyHighlight({
    required int bookNumber,
    required int chapter,
    required int verse,
    required SemanticHighlightCategory category,
    String? shortNote,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref
        .read(studyBridgeProvider)
        .upsertHighlight(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verse,
          category: category.key,
          colorHex: category.colorHex,
          shortNote: shortNote,
        );
    _invalidateChapterAndSavedProviders();
  }

  /// Aplica o actualiza el subrayado usando una categoría dinámica [HighlightCategoryDto].
  Future<void> applyCategoryHighlight({
    required int bookNumber,
    required int chapter,
    required int verse,
    required HighlightCategoryDto category,
    String? shortNote,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref
        .read(studyBridgeProvider)
        .upsertHighlight(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verse,
          category: category.id,
          colorHex: category.colorHex,
          shortNote: shortNote,
        );
    _invalidateChapterAndSavedProviders();
  }

  /// Elimina el subrayado semántico de un versículo y refresca la vista.
  Future<void> clearHighlight({
    required int bookNumber,
    required int chapter,
    required int verse,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref
        .read(studyBridgeProvider)
        .removeHighlight(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verse,
        );
    _invalidateChapterAndSavedProviders();
  }

  /// Alterna el estado de favorito (★) de un versículo y refresca capítulos y lista guardada.
  Future<bool> toggleFavorite({
    required int bookNumber,
    required int chapter,
    required int verse,
    String? shortNote,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final isFavorite = await _ref
        .read(studyBridgeProvider)
        .toggleFavoriteVerse(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verse,
          shortNote: shortNote,
        );
    _invalidateChapterAndSavedProviders();
    return isFavorite;
  }

  void _invalidateChapterAndSavedProviders() {
    _ref.invalidate(bibleChapterByKeyProvider);
    _ref.invalidate(currentChapterProvider);
    _ref.invalidate(savedVersesProvider);
  }
}

/// Provider del controlador de subrayados semánticos.
final highlightControllerProvider = Provider<HighlightController>(
  HighlightController.new,
);
