import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/utils/spanish_text_utils.dart';
import '../../../src/rust/api/study.dart' as study_api;
import '../../../src/rust/api/study.dart'
    show HighlightCategoryDto, SavedVerseItemDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../bible_reader/providers/highlight_providers.dart';
import '../../commentary/providers/commentary_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../workspace/providers/workspace_providers.dart';

/// Modo de filtro principal de la sección Favoritos y Resaltados.
enum FavoritesFilterMode {
  /// Muestra tanto versículos favoritos como versículos resaltados.
  all,

  /// Muestra únicamente versículos marcados como favoritos (★).
  favoritesOnly,
}

/// Criterio de ordenamiento para los versículos guardados.
enum SavedVersesSortOrder {
  /// Más recientemente modificados o agregados primero.
  recent('recent'),

  /// Orden bíblico canónico (Génesis -> Apocalipsis).
  canonical('canonical');

  /// Valor esperado por `listSavedVerses` en `sela_core`.
  final String apiValue;

  const SavedVersesSortOrder(this.apiValue);
}

/// Estado inmutable de los filtros activos en Favoritos y Resaltados.
@immutable
class FavoritesFilterState {
  static const Object _unset = Object();

  /// Modo de listado (`all` o `favoritesOnly`).
  final FavoritesFilterMode mode;

  /// Identificador de categoría seleccionada (`null` = todas las categorías).
  final String? selectedCategoryId;

  /// Ordenamiento activo (`recent` o `canonical`).
  final SavedVersesSortOrder sortBy;

  /// Texto de búsqueda rápida por referencia, contenido del versículo o nota.
  final String searchQuery;

  const FavoritesFilterState({
    this.mode = FavoritesFilterMode.all,
    this.selectedCategoryId,
    this.sortBy = SavedVersesSortOrder.recent,
    this.searchQuery = '',
  });

  /// Indica si existe algún filtro o búsqueda activa.
  bool get hasActiveFilters =>
      mode != FavoritesFilterMode.all ||
      selectedCategoryId != null ||
      searchQuery.trim().isNotEmpty;

  FavoritesFilterState copyWith({
    FavoritesFilterMode? mode,
    Object? selectedCategoryId = _unset,
    SavedVersesSortOrder? sortBy,
    String? searchQuery,
  }) {
    return FavoritesFilterState(
      mode: mode ?? this.mode,
      selectedCategoryId: identical(selectedCategoryId, _unset)
          ? this.selectedCategoryId
          : selectedCategoryId as String?,
      sortBy: sortBy ?? this.sortBy,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FavoritesFilterState &&
          runtimeType == other.runtimeType &&
          mode == other.mode &&
          selectedCategoryId == other.selectedCategoryId &&
          sortBy == other.sortBy &&
          searchQuery == other.searchQuery;

  @override
  int get hashCode =>
      Object.hash(mode, selectedCategoryId, sortBy, searchQuery);
}

/// Administra los filtros reactivos de la sección Favoritos y Resaltados.
class FavoritesFilterNotifier extends Notifier<FavoritesFilterState> {
  @override
  FavoritesFilterState build() => const FavoritesFilterState();

  /// Cambia entre mostrar todos los versículos marcados o solo favoritos.
  void setMode(FavoritesFilterMode mode) {
    if (state.mode == mode) {
      return;
    }
    state = state.copyWith(mode: mode);
  }

  /// Selecciona o deselecciona una categoría específica.
  void toggleCategory(String categoryId) {
    final normalized = categoryId.trim();
    if (normalized.isEmpty) {
      return;
    }
    if (state.selectedCategoryId == normalized) {
      state = state.copyWith(selectedCategoryId: null);
    } else {
      state = state.copyWith(selectedCategoryId: normalized);
    }
  }

  /// Establece explícitamente la categoría seleccionada (`null` = todas).
  void selectCategory(String? categoryId) {
    state = state.copyWith(selectedCategoryId: categoryId);
  }

  /// Cambia el criterio de ordenamiento (`recent` o `canonical`).
  void setSortBy(SavedVersesSortOrder sortBy) {
    if (state.sortBy == sortBy) {
      return;
    }
    state = state.copyWith(sortBy: sortBy);
  }

  /// Actualiza el buscador rápido interno.
  void setSearchQuery(String query) {
    if (state.searchQuery == query) {
      return;
    }
    state = state.copyWith(searchQuery: query);
  }

  /// Restablece los filtros manteniendo el ordenamiento actual.
  void clearFilters() {
    state = state.copyWith(
      mode: FavoritesFilterMode.all,
      selectedCategoryId: null,
      searchQuery: '',
    );
  }
}

/// Provider del estado de filtros para Favoritos y Resaltados.
final favoritesFilterProvider =
    NotifierProvider<FavoritesFilterNotifier, FavoritesFilterState>(
      FavoritesFilterNotifier.new,
    );

/// Lista todas las categorías de resaltado (predefinidas + personalizadas).
final highlightCategoriesProvider = FutureProvider<List<HighlightCategoryDto>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  final bridge = ref.watch(studyBridgeProvider);

  // En tests aislados donde no se inicializó RustLib ni se sobreescribió
  // listHighlightCategories, devolvemos las 5 categorías por defecto.
  if (identical(
    bridge.listHighlightCategories,
    study_api.listHighlightCategories,
  )) {
    try {
      return await bridge.listHighlightCategories();
    } on Object {
      return defaultHighlightCategories;
    }
  }

  return bridge.listHighlightCategories();
});

/// Resuelve el `bibleModuleId` usado para hidratar el texto de versículos guardados.
final favoritesBibleModuleIdProvider = FutureProvider<String>((ref) async {
  final preferred = ref.watch(effectiveModuleIdProvider);
  if (preferred != null && preferred.trim().isNotEmpty) {
    return preferred;
  }
  try {
    final modules = await ref.watch(bibleModulesProvider.future);
    if (modules.isNotEmpty) {
      return modules.first.id;
    }
  } on Object {
    // Permite consultar favoritos/resaltados aunque no haya módulos bíblicos cargados.
  }
  return '';
});

/// Carga los versículos guardados (favoritos y/o resaltados) según los filtros remotos activos.
final savedVersesProvider = FutureProvider<List<SavedVerseItemDto>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  final bibleModuleId = await ref.watch(favoritesBibleModuleIdProvider.future);
  final (mode, categoryId, sortBy) = ref.watch(
    favoritesFilterProvider.select(
      (s) => (s.mode, s.selectedCategoryId, s.sortBy),
    ),
  );

  return ref
      .watch(studyBridgeProvider)
      .listSavedVerses(
        bibleModuleId: bibleModuleId,
        onlyFavorites: mode == FavoritesFilterMode.favoritesOnly,
        categoryId: categoryId,
        sortBy: sortBy.apiValue,
      );
});

/// Filtra en memoria los versículos guardados por la búsqueda rápida interna.
final filteredSavedVersesProvider =
    Provider<AsyncValue<List<SavedVerseItemDto>>>((ref) {
      final savedAsync = ref.watch(savedVersesProvider);
      final rawQuery = ref.watch(
        favoritesFilterProvider.select((s) => s.searchQuery),
      );
      final normalizedQuery = normalizeSpanishSearchText(rawQuery);
      if (normalizedQuery.isEmpty) {
        return savedAsync;
      }

      return savedAsync.whenData(
        (items) => items
            .where((item) => _matchesSavedVerseQuery(item, normalizedQuery))
            .toList(growable: false),
      );
    });

bool _matchesSavedVerseQuery(SavedVerseItemDto item, String normalizedQuery) {
  final haystack = [
    item.referenceLabel,
    item.verseText,
    item.shortNote ?? '',
    item.categoryName ?? '',
  ].map(normalizeSpanishSearchText).join(' ');
  return haystack.contains(normalizedQuery);
}

/// Controlador de mutaciones y navegación para Favoritos y Categorías de Resaltado.
class FavoritesController {
  final Ref _ref;

  const FavoritesController(this._ref);

  /// Alterna el estado de favorito (★) de un versículo y sincroniza todas las vistas.
  Future<bool> toggleFavorite({
    required int bookNumber,
    required int chapter,
    required int verse,
    String? shortNote,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final result = await _ref
        .read(studyBridgeProvider)
        .toggleFavoriteVerse(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verse,
          shortNote: shortNote,
        );
    _invalidateAll();
    return result;
  }

  /// Crea o actualiza una categoría de resaltado personalizada y refresca UI.
  Future<HighlightCategoryDto> upsertCategory({
    String? id,
    required String name,
    required String colorHex,
    required int sortOrder,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final saved = await _ref
        .read(studyBridgeProvider)
        .upsertHighlightCategory(
          id: id,
          name: name.trim(),
          colorHex: colorHex.trim().toUpperCase(),
          sortOrder: sortOrder,
        );
    _invalidateAll(includeCategories: true);
    return saved;
  }

  /// Elimina una categoría de resaltado (con reasignación opcional) y refresca UI.
  Future<void> deleteCategory({
    required String id,
    String? reassignToId,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref
        .read(studyBridgeProvider)
        .deleteHighlightCategory(id: id, reassignToId: reassignToId);
    final selectedCatId = _ref.read(favoritesFilterProvider).selectedCategoryId;
    if (selectedCatId == id) {
      _ref.read(favoritesFilterProvider.notifier).selectCategory(reassignToId);
    }
    _invalidateAll(includeCategories: true);
  }

  /// Navega al versículo guardado en el Link Set activo (o indicado) y dispara pulso visual.
  void navigateToSavedVerse(
    SavedVerseItemDto item, {
    LinkSetId? targetLinkSetId,
  }) {
    final effectiveLinkSet =
        (targetLinkSetId != null && targetLinkSetId.isLinked)
        ? targetLinkSetId
        : resolveActiveBibleLinkSet(_ref);

    _ref
        .read(linkSetProvider(effectiveLinkSet).notifier)
        .goToReference(
          bookNumber: item.bookNumber,
          chapter: item.chapter,
          verse: item.verse,
          verseEnd: item.verse,
          normalizedLabel: item.referenceLabel,
        );

    _ref
        .read(versePulseProvider.notifier)
        .trigger(
          linkSetId: effectiveLinkSet,
          bookNumber: item.bookNumber,
          chapter: item.chapter,
          verse: item.verse,
        );
  }

  void _invalidateAll({bool includeCategories = false}) {
    if (includeCategories) {
      _ref.invalidate(highlightCategoriesProvider);
    }
    _ref.invalidate(savedVersesProvider);
    _ref.invalidate(bibleChapterByKeyProvider);
    _ref.invalidate(currentChapterProvider);
  }
}

/// Provider principal del controlador de Favoritos y Categorías.
final favoritesControllerProvider = Provider<FavoritesController>(
  FavoritesController.new,
);
