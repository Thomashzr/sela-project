import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../commentary/providers/commentary_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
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

/// Controlador de acciones para crear, actualizar y quitar subrayados semánticos.
class HighlightController {
  final Ref _ref;

  const HighlightController(this._ref);

  /// Aplica o actualiza el subrayado semántico de un versículo y refresca la vista.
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
    _invalidateChapterProviders();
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
    _invalidateChapterProviders();
  }

  void _invalidateChapterProviders() {
    _ref.invalidate(bibleChapterByKeyProvider);
    _ref.invalidate(currentChapterProvider);
  }
}

/// Provider del controlador de subrayados semánticos.
final highlightControllerProvider = Provider<HighlightController>(
  HighlightController.new,
);
