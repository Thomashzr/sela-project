import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../../src/rust/api/study.dart' as study_api;
import '../../../src/rust/api/study.dart'
    show
        CommentaryEntryDto,
        HighlightCategoryDto,
        SavedVerseItemDto,
        SearchFiltersDto,
        SearchHitDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart';

/// Firma de función para obtener comentarios de un versículo.
typedef GetCommentariesForVerseFn = Future<List<CommentaryEntryDto>> Function({
  required List<String> moduleIds,
  required int bookNumber,
  required int chapter,
  required int verse,
});

/// Firma de función para crear o actualizar un subrayado semántico.
typedef UpsertHighlightFn = Future<void> Function({
  required int bookNumber,
  required int chapter,
  required int verse,
  required String category,
  required String colorHex,
  String? shortNote,
});

/// Firma de función para eliminar el subrayado semántico de un versículo.
typedef RemoveHighlightFn = Future<void> Function({
  required int bookNumber,
  required int chapter,
  required int verse,
});

/// Firma de función para ejecutar la búsqueda global FTS5.
typedef SearchGlobalFn = Future<List<SearchHitDto>> Function({
  required String query,
  required SearchFiltersDto filters,
});

/// Firma de función para listar las categorías de resaltado.
typedef ListHighlightCategoriesFn =
    Future<List<HighlightCategoryDto>> Function();

/// Firma de función para crear o actualizar una categoría de resaltado.
typedef UpsertHighlightCategoryFn = Future<HighlightCategoryDto> Function({
  String? id,
  required String name,
  required String colorHex,
  required int sortOrder,
});

/// Firma de función para eliminar una categoría de resaltado.
typedef DeleteHighlightCategoryFn = Future<void> Function({
  required String id,
  String? reassignToId,
});

/// Firma de función para alternar el estado de favorito de un versículo.
typedef ToggleFavoriteVerseFn = Future<bool> Function({
  required int bookNumber,
  required int chapter,
  required int verse,
  String? shortNote,
});

/// Firma de función para listar los versículos guardados (favoritos y/o resaltados).
typedef ListSavedVersesFn = Future<List<SavedVerseItemDto>> Function({
  required String bibleModuleId,
  required bool onlyFavorites,
  String? categoryId,
  required String sortBy,
});

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/study.dart`.
///
/// Permite sobrescribir el acceso al puente Rust en `flutter test` sin requerir
/// la biblioteca nativa compilada.
class StudyBridgeClient {
  /// Obtiene comentarios aplicables a un versículo desde los módulos indicados.
  final GetCommentariesForVerseFn getCommentariesForVerse;

  /// Crea o actualiza un subrayado semántico en `user_data.sqlite3`.
  final UpsertHighlightFn upsertHighlight;

  /// Elimina el subrayado de un versículo en `user_data.sqlite3`.
  final RemoveHighlightFn removeHighlight;

  /// Ejecuta una búsqueda global FTS5 sobre módulos y contenidos indexados.
  final SearchGlobalFn searchGlobal;

  /// Lista las categorías de resaltado registradas en `user_data.sqlite3`.
  final ListHighlightCategoriesFn listHighlightCategories;

  /// Crea o actualiza una categoría de resaltado.
  final UpsertHighlightCategoryFn upsertHighlightCategory;

  /// Elimina una categoría de resaltado (con reasignación opcional).
  final DeleteHighlightCategoryFn deleteHighlightCategory;

  /// Alterna el estado de favorito de un versículo.
  final ToggleFavoriteVerseFn toggleFavoriteVerse;

  /// Lista los versículos guardados (favoritos y/o resaltados).
  final ListSavedVersesFn listSavedVerses;

  /// Crea un cliente FFI que delega por defecto en `lib/src/rust/api/study.dart`.
  const StudyBridgeClient({
    this.getCommentariesForVerse = study_api.getCommentariesForVerse,
    this.upsertHighlight = study_api.upsertHighlight,
    this.removeHighlight = study_api.removeHighlight,
    this.searchGlobal = study_api.searchGlobal,
    this.listHighlightCategories = study_api.listHighlightCategories,
    this.upsertHighlightCategory = study_api.upsertHighlightCategory,
    this.deleteHighlightCategory = study_api.deleteHighlightCategory,
    this.toggleFavoriteVerse = study_api.toggleFavoriteVerse,
    this.listSavedVerses = study_api.listSavedVerses,
  });
}

/// Provider del cliente FFI de estudio (comentarios, subrayados y búsqueda).
final studyBridgeProvider = Provider<StudyBridgeClient>(
  (ref) => const StudyBridgeClient(),
);

/// Lista los módulos de comentarios (CBA / EGW) instalados en `user_data.sqlite3`.
final commentaryModulesProvider = FutureProvider<List<ModuleSummary>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  final bridge = ref.watch(bibleBridgeProvider);
  return bridge.listModules(moduleType: 'commentary');
});

/// Controla la importación de módulos de comentarios `.commentaries.SQLite3`.
class CommentaryModuleImporter extends AsyncNotifier<ModuleSummary?> {
  @override
  FutureOr<ModuleSummary?> build() => null;

  /// Importa un módulo `.SQLite3` de tipo `commentary` y refresca la lista.
  Future<ModuleSummary> importCommentaryModule(
    String sourceFilePath, {
    ValueChanged<String>? onModuleSelected,
  }) async {
    state = const AsyncLoading();
    try {
      await ref.read(appDiagnosticsProvider.future);
      final imported = await ref
          .read(bibleBridgeProvider)
          .importModule(
            sourceFilePath: sourceFilePath,
            moduleType: 'commentary',
          );
      ref.invalidate(commentaryModulesProvider);
      if (onModuleSelected != null) {
        onModuleSelected(imported.id);
      }
      state = AsyncData(imported);
      return imported;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }
}

/// Provider para importar módulos de comentarios `.SQLite3` desde la interfaz.
final commentaryModuleImporterProvider =
    AsyncNotifierProvider<CommentaryModuleImporter, ModuleSummary?>(
      CommentaryModuleImporter.new,
    );

/// Resuelve el versículo objetivo (`>= 1`) para el panel de comentarios,
/// priorizando [LinkSetReference.selectedVerse], luego
/// [LinkSetReference.viewportVerse] cuando [commentaryScrollSync] está activo,
/// y finalmente [LinkSetReference.defaultVerse] (`1`).
int resolveCommentaryTargetVerse(
  LinkSetReference reference, {
  required bool commentaryScrollSync,
}) {
  final selected = reference.selectedVerse;
  if (selected != null && selected >= 1) {
    return selected;
  }
  if (commentaryScrollSync) {
    final viewport = reference.viewportVerse;
    if (viewport != null && viewport >= 1) {
      return viewport;
    }
  }
  return LinkSetReference.defaultVerse;
}

/// Carga las entradas de comentarios correspondientes a la referencia activa de [panelId].
///
/// Observa `panelReferenceProvider(panelId)` (que a su vez sigue a `linkSetProvider`
/// si el panel está vinculado), `settingsProvider.commentaryScrollSync`,
/// `commentaryModulesProvider` y el filtro de módulo asignado al panel
/// (`panel.moduleId`, o todos si es `null`).
final panelCommentaryEntriesProvider =
    FutureProvider.family<List<CommentaryEntryDto>, String>((
      ref,
      panelId,
    ) async {
      await ref.watch(appDiagnosticsProvider.future);
      final modules = await ref.watch(commentaryModulesProvider.future);
      if (modules.isEmpty) {
        return const <CommentaryEntryDto>[];
      }

      final selectedModuleId = ref.watch(
        workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
      );

      final List<String> targetModuleIds;
      if (selectedModuleId != null &&
          modules.any((module) => module.id == selectedModuleId)) {
        targetModuleIds = <String>[selectedModuleId];
      } else {
        targetModuleIds = modules
            .map((module) => module.id)
            .toList(growable: false);
      }

      final commentaryScrollSync = ref.watch(
        settingsProvider.select((s) => s.commentaryScrollSync),
      );
      final (bookNumber, chapter, verse) = ref.watch(
        panelReferenceProvider(panelId).select(
          (reference) => (
            reference.bookNumber,
            reference.chapter,
            resolveCommentaryTargetVerse(
              reference,
              commentaryScrollSync: commentaryScrollSync,
            ),
          ),
        ),
      );

      return ref
          .watch(studyBridgeProvider)
          .getCommentariesForVerse(
            moduleIds: targetModuleIds,
            bookNumber: bookNumber,
            chapter: chapter,
            verse: verse,
          );
    });

/// Resultado tipado al parsear una URI interna `bible://ref/<book>/<chapter>[/<verse>]`.
typedef ParsedBibleRefUri = ({int bookNumber, int chapter, int? verse});

/// Resultado tipado al parsear una URI interna `bible://ref/<book>/<chapter>[/<vStart>[-<vEnd>]]`.
typedef ParsedBibleRefRange = ({
  int bookNumber,
  int chapter,
  int? verseStart,
  int? verseEnd,
});

/// Parsea una URI interna de cita bíblica soportando versículo único o rango
/// (`bible://ref/<book>/<chapter>`, `bible://ref/<book>/<chapter>/<verse>` o
/// `bible://ref/<book>/<chapter>/<vStart>-<vEnd>`).
ParsedBibleRefRange? parseBibleRefUriRange(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) {
    return null;
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'bible' ||
      uri.host.toLowerCase() != 'ref') {
    return null;
  }

  var segments = uri.pathSegments;
  if (segments.isNotEmpty && segments.last.isEmpty) {
    segments = segments.sublist(0, segments.length - 1);
  }
  if (segments.length < 2 || segments.length > 3) {
    return null;
  }

  final bookNumber = int.tryParse(segments[0]);
  final chapter = int.tryParse(segments[1]);
  if (bookNumber == null ||
      bookNumber <= 0 ||
      chapter == null ||
      chapter <= 0) {
    return null;
  }

  if (segments.length == 2) {
    return (
      bookNumber: bookNumber,
      chapter: chapter,
      verseStart: null,
      verseEnd: null,
    );
  }

  final verseSegment = segments[2].trim();
  if (verseSegment.contains('-')) {
    final parts = verseSegment.split('-');
    if (parts.length != 2) {
      return null;
    }
    final verseStart = int.tryParse(parts[0]);
    final verseEnd = int.tryParse(parts[1]);
    if (verseStart == null ||
        verseEnd == null ||
        verseStart <= 0 ||
        verseEnd < verseStart) {
      return null;
    }
    return (
      bookNumber: bookNumber,
      chapter: chapter,
      verseStart: verseStart,
      verseEnd: verseEnd,
    );
  }

  final verse = int.tryParse(verseSegment);
  if (verse == null || verse <= 0) {
    return null;
  }
  return (
    bookNumber: bookNumber,
    chapter: chapter,
    verseStart: verse,
    verseEnd: null,
  );
}

/// Parsea una URI interna de cita bíblica (`bible://ref/<book>/<chapter>/<verse>`
/// o `bible://ref/<book>/<chapter>`).
///
/// Devuelve `null` si el esquema, host o los componentes numéricos son inválidos.
ParsedBibleRefUri? parseBibleRefUri(String url) {
  final parsed = parseBibleRefUriRange(url);
  if (parsed == null) {
    return null;
  }
  return (
    bookNumber: parsed.bookNumber,
    chapter: parsed.chapter,
    verse: parsed.verseStart,
  );
}
