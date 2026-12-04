import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../src/rust/api/bible.dart'
    show ModuleSummary, ParsedReferenceDto;
import '../../../src/rust/api/study.dart' show SearchFiltersDto, SearchHitDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../commentary/providers/commentary_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../dictionary/providers/dictionary_providers.dart'
    show dictionaryControllerProvider;
import '../../library/providers/library_providers.dart';
import '../../sabbath_school/providers/sabbath_school_providers.dart';
import '../../workspace/providers/workspace_providers.dart';
import 'bible_books_catalog.dart';

/// Categorías de filtro disponibles en la paleta global `Ctrl+K`.
enum SearchFilterCategory {
  all(label: 'Todos', sourceTypes: <String>[]),
  bible(label: 'Biblias', sourceTypes: <String>['bible']),
  commentary(label: 'Comentarios', sourceTypes: <String>['commentary']),
  books(label: 'Libros', sourceTypes: <String>['pdf', 'epub']),
  notes(label: 'Notas', sourceTypes: <String>['note']),
  dictionary(label: 'Diccionarios', sourceTypes: <String>['dictionary']),
  sabbathSchool(
    label: 'Esc. Sabática',
    sourceTypes: <String>['sabbath_school'],
  );

  /// Etiqueta visible por defecto en español.
  final String label;

  /// Valores de `source_types` enviados a `SearchFiltersDto`.
  final List<String> sourceTypes;

  const SearchFilterCategory({required this.label, required this.sourceTypes});

  /// Etiqueta localizada según el idioma activo.
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SearchFilterCategory.all => l10n.searchFilterAll,
    SearchFilterCategory.bible => l10n.searchFilterBibles,
    SearchFilterCategory.commentary => l10n.searchFilterCommentaries,
    SearchFilterCategory.books => l10n.searchFilterBooks,
    SearchFilterCategory.notes => l10n.searchFilterNotes,
    SearchFilterCategory.dictionary => l10n.searchFilterDictionaries,
    SearchFilterCategory.sabbathSchool => l10n.searchFilterSabbathSchool,
  };
}

/// Estado inmutable de la paleta global de búsqueda y salto rápido.
@immutable
class SearchPaletteState {
  static const Object _unset = Object();

  /// Texto actual ingresado por el usuario.
  final String query;

  /// Categoría activa para filtrar resultados FTS5.
  final SearchFilterCategory filter;

  /// Filtro opcional de testamento (`null`, `'AT'`, `'NT'`).
  final String? testament;

  /// Filtro opcional de libro bíblico (`bookNumber` MyBible).
  final int? bookNumber;

  /// Filtro opcional de módulo específico (`sourceIds`).
  final String? moduleId;

  /// Si `true`, busca la frase exacta en FTS5.
  final bool exactPhrase;

  /// Sugerencias de autocompletado de libros bíblicos según [query].
  final List<CanonicalBibleBook> bookSuggestions;

  /// Referencia bíblica detectada al instante cuando [query] es una cita válida.
  final ParsedReferenceDto? quickJumpReference;

  /// Resultados devueltos por `searchGlobal` con debounce de 120ms.
  final AsyncValue<List<SearchHitDto>> results;

  /// Índice actualmente resaltado para navegación por teclado.
  final int selectedIndex;

  const SearchPaletteState({
    this.query = '',
    this.filter = SearchFilterCategory.all,
    this.testament,
    this.bookNumber,
    this.moduleId,
    this.exactPhrase = false,
    this.bookSuggestions = const <CanonicalBibleBook>[],
    this.quickJumpReference,
    this.results = const AsyncData<List<SearchHitDto>>(<SearchHitDto>[]),
    this.selectedIndex = 0,
  });

  /// Cantidad total de elementos navegables (salto rápido + resultados FTS5).
  int get totalSelectableCount {
    final hitsCount = results.value?.length ?? 0;
    return (quickJumpReference != null ? 1 : 0) + hitsCount;
  }

  /// Indica si hay algún filtro avanzado activo (testamento, libro, módulo o frase exacta).
  bool get hasActiveAdvancedFilters =>
      testament != null ||
      bookNumber != null ||
      moduleId != null ||
      exactPhrase;

  SearchPaletteState copyWith({
    String? query,
    SearchFilterCategory? filter,
    Object? testament = _unset,
    Object? bookNumber = _unset,
    Object? moduleId = _unset,
    bool? exactPhrase,
    List<CanonicalBibleBook>? bookSuggestions,
    Object? quickJumpReference = _unset,
    AsyncValue<List<SearchHitDto>>? results,
    int? selectedIndex,
  }) {
    return SearchPaletteState(
      query: query ?? this.query,
      filter: filter ?? this.filter,
      testament: identical(testament, _unset)
          ? this.testament
          : testament as String?,
      bookNumber: identical(bookNumber, _unset)
          ? this.bookNumber
          : bookNumber as int?,
      moduleId: identical(moduleId, _unset)
          ? this.moduleId
          : moduleId as String?,
      exactPhrase: exactPhrase ?? this.exactPhrase,
      bookSuggestions: bookSuggestions ?? this.bookSuggestions,
      quickJumpReference: identical(quickJumpReference, _unset)
          ? this.quickJumpReference
          : quickJumpReference as ParsedReferenceDto?,
      results: results ?? this.results,
      selectedIndex: selectedIndex ?? this.selectedIndex,
    );
  }
}

/// Lista los módulos instalados disponibles para filtrar dentro de la paleta de búsqueda.
final availableSearchModulesProvider = FutureProvider<List<ModuleSummary>>((
  ref,
) async {
  try {
    await ref.watch(appDiagnosticsProvider.future);
    return await ref.watch(bibleBridgeProvider).listModules(moduleType: null);
  } on Object {
    return const <ModuleSummary>[];
  }
});

/// Controlador de la paleta global `Ctrl+K` (salto rápido + FTS5 con debounce 120ms).
class SearchPaletteNotifier extends Notifier<SearchPaletteState> {
  static const Duration debounceDuration = Duration(milliseconds: 120);
  static const int defaultSearchLimit = 50;

  Timer? _debounceTimer;
  int _requestSeq = 0;
  bool _disposed = false;

  @override
  SearchPaletteState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _debounceTimer?.cancel();
      _debounceTimer = null;
    });
    return const SearchPaletteState();
  }

  /// Actualiza la consulta de búsqueda, detecta cita bíblica instantánea,
  /// calcula sugerencias de libros y programa FTS5 con debounce de 120ms.
  void setQuery(String query) {
    final trimmed = query.trim();
    final quickJump = _tryParseReference(trimmed);
    final suggestions = suggestBibleBooks(
      query,
      testamentFilter: state.testament,
    );

    _debounceTimer?.cancel();
    _requestSeq += 1;
    final requestId = _requestSeq;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: query,
        bookSuggestions: const <CanonicalBibleBook>[],
        quickJumpReference: null,
        results: const AsyncData<List<SearchHitDto>>(<SearchHitDto>[]),
        selectedIndex: 0,
      );
      return;
    }

    state = state.copyWith(
      query: query,
      bookSuggestions: suggestions,
      quickJumpReference: quickJump,
      results: const AsyncLoading<List<SearchHitDto>>(),
      selectedIndex: 0,
    );

    _debounceTimer = Timer(debounceDuration, () {
      _executeSearchFromState(requestId);
    });
  }

  /// Cambia el chip de filtro de tipo de fuente y re-ejecuta la búsqueda si hay texto.
  void setFilter(SearchFilterCategory filter) {
    if (state.filter == filter) {
      return;
    }
    state = state.copyWith(filter: filter);
    _retriggerSearchNow();
  }

  /// Filtra por testamento (`null` = Todo, `'AT'`, `'NT'`).
  void setTestament(String? testament) {
    if (state.testament == testament) {
      return;
    }
    var nextBookNumber = state.bookNumber;
    if (nextBookNumber != null && testament != null) {
      final book = findCanonicalBookByNumber(nextBookNumber);
      if (book != null && book.testament != testament) {
        nextBookNumber = null;
      }
    }
    final suggestions = suggestBibleBooks(
      state.query,
      testamentFilter: testament,
    );
    state = state.copyWith(
      testament: testament,
      bookNumber: nextBookNumber,
      bookSuggestions: suggestions,
    );
    _retriggerSearchNow();
  }

  /// Filtra por un libro bíblico específico (`null` = todos los libros).
  void setBookNumber(int? bookNumber) {
    if (state.bookNumber == bookNumber) {
      return;
    }
    var nextTestament = state.testament;
    if (bookNumber != null && nextTestament != null) {
      final book = findCanonicalBookByNumber(bookNumber);
      if (book != null && book.testament != nextTestament) {
        nextTestament = book.testament;
      }
    }
    state = state.copyWith(bookNumber: bookNumber, testament: nextTestament);
    _retriggerSearchNow();
  }

  /// Filtra por un módulo instalado específico (`null` = todos los módulos).
  void setModuleId(String? moduleId) {
    if (state.moduleId == moduleId) {
      return;
    }
    state = state.copyWith(moduleId: moduleId);
    _retriggerSearchNow();
  }

  /// Activa o desactiva el modo de búsqueda por frase exacta.
  void setExactPhrase(bool exactPhrase) {
    if (state.exactPhrase == exactPhrase) {
      return;
    }
    state = state.copyWith(exactPhrase: exactPhrase);
    _retriggerSearchNow();
  }

  /// Limpia todos los filtros avanzados (testamento, libro, módulo, frase exacta).
  void clearAdvancedFilters() {
    if (!state.hasActiveAdvancedFilters) {
      return;
    }
    state = state.copyWith(
      testament: null,
      bookNumber: null,
      moduleId: null,
      exactPhrase: false,
      bookSuggestions: suggestBibleBooks(state.query),
    );
    _retriggerSearchNow();
  }

  void _retriggerSearchNow() {
    _debounceTimer?.cancel();
    _requestSeq += 1;
    final requestId = _requestSeq;
    final trimmed = state.query.trim();

    if (trimmed.isEmpty) {
      state = state.copyWith(
        results: const AsyncData<List<SearchHitDto>>(<SearchHitDto>[]),
        selectedIndex: 0,
      );
      return;
    }

    state = state.copyWith(
      results: const AsyncLoading<List<SearchHitDto>>(),
      selectedIndex: 0,
    );
    _executeSearchFromState(requestId);
  }

  /// Mueve el foco de selección en la lista de resultados.
  void moveSelection(int delta) {
    final total = state.totalSelectableCount;
    if (total <= 0) {
      return;
    }
    final nextIndex = (state.selectedIndex + delta).clamp(0, total - 1);
    if (nextIndex != state.selectedIndex) {
      state = state.copyWith(selectedIndex: nextIndex);
    }
  }

  /// Establece explícitamente el índice resaltado.
  void setSelectedIndex(int index) {
    final total = state.totalSelectableCount;
    if (total <= 0) {
      return;
    }
    final clamped = index.clamp(0, total - 1);
    if (clamped != state.selectedIndex) {
      state = state.copyWith(selectedIndex: clamped);
    }
  }

  /// Resuelve el [LinkSetId] destino (el Link Set activo del primer panel bíblico, o `LinkSetId.a`).
  LinkSetId resolveTargetLinkSet() => resolveActiveBibleLinkSet(ref);

  /// Navega a la referencia de salto rápido en el Link Set activo y dispara pulso visual.
  void navigateToParsedReference(ParsedReferenceDto parsed) {
    final targetLinkSet = resolveTargetLinkSet();
    ref
        .read(linkSetProvider(targetLinkSet).notifier)
        .goToReference(
          bookNumber: parsed.bookNumber,
          chapter: parsed.chapter,
          verse: parsed.verseStart,
          verseEnd: parsed.verseEnd,
          normalizedLabel: parsed.normalizedLabel,
        );
    final pulseVerse = parsed.verseStart;
    if (pulseVerse != null && pulseVerse > 0) {
      ref
          .read(versePulseProvider.notifier)
          .trigger(
            linkSetId: targetLinkSet,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verse: pulseVerse,
          );
    }
  }

  /// Navega a la ubicación de un resultado FTS5 bíblico, de comentario o documental (`pdf`/`epub`).
  ///
  /// Devuelve `true` si la ubicación correspondía a una referencia navegable.
  bool navigateToSearchHit(SearchHitDto hit) {
    if (hit.sourceType == 'pdf' || hit.sourceType == 'epub') {
      final sourceId = hit.sourceId.trim();
      final rawLocation = hit.locationKey.trim();
      if (sourceId.isEmpty || rawLocation.isEmpty) {
        return false;
      }
      final locator = rawLocation.startsWith('#')
          ? rawLocation.substring(1)
          : rawLocation;
      if (locator.isEmpty) {
        return false;
      }
      final uri = 'doc://$sourceId#$locator';
      final docNav = ref.read(docNavigationControllerProvider);
      unawaited(_openDocumentSearchHit(docNav, uri));
      return true;
    }

    if (hit.sourceType == 'dictionary') {
      final topic = hit.locationKey.trim();
      if (topic.isEmpty) {
        return false;
      }
      final sourceId = hit.sourceId.trim();
      final moduleOverride = sourceId.isNotEmpty ? sourceId : null;
      ref
          .read(workspacePanelsProvider.notifier)
          .openOrFocusDictionaryPanel(moduleId: moduleOverride);
      unawaited(
        ref
            .read(dictionaryControllerProvider.notifier)
            .lookup(topic, moduleIdOverride: moduleOverride),
      );
      return true;
    }

    if (hit.sourceType == 'sabbath_school') {
      final parsed = parseSabbathSchoolLocationKey(hit.locationKey);
      if (parsed == null) {
        return false;
      }
      ref
          .read(sabbathSchoolLanguageProvider.notifier)
          .setLanguage(parsed.language);
      final panel = ref
          .read(workspacePanelsProvider.notifier)
          .openOrFocusSabbathSchoolPanel(
            quarterlyId: parsed.quarterlyId,
            lessonIndex: parsed.lessonIndex,
            dayIndex: parsed.dayIndex,
          );
      ref
          .read(panelSabbathSchoolStateProvider(panel.id).notifier)
          .openLocation(
            parsed.quarterlyId,
            parsed.lessonIndex,
            parsed.dayIndex,
          );
      return true;
    }

    if (hit.sourceType != 'bible' && hit.sourceType != 'commentary') {
      return false;
    }
    final parsed = parseSearchLocationKey(
      hit.locationKey,
      normalizedLabel: hit.titleLabel,
    );
    if (parsed == null) {
      return false;
    }
    final targetLinkSet = resolveTargetLinkSet();
    ref.read(linkSetProvider(targetLinkSet).notifier).setReference(parsed);
    if (parsed.verse != null && parsed.verse! > 0) {
      ref
          .read(versePulseProvider.notifier)
          .trigger(
            linkSetId: targetLinkSet,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verse: parsed.verse!,
          );
    }
    return true;
  }

  Future<void> _openDocumentSearchHit(
    DocNavigationController docNav,
    String uri,
  ) async {
    try {
      await docNav.openDocUri(uri);
    } catch (_) {
      // Silencioso para evitar excepciones no capturadas tras cerrar la paleta.
    }
  }

  ParsedReferenceDto? _tryParseReference(String input) {
    if (input.isEmpty) {
      return null;
    }
    try {
      return ref.read(bibleBridgeProvider).parseReference(input: input);
    } catch (_) {
      return null;
    }
  }

  Future<void> _executeSearchFromState(int requestId) async {
    final snapshot = state;
    final trimmedQuery = snapshot.query.trim();
    if (trimmedQuery.isEmpty) {
      return;
    }
    try {
      await ref.read(appDiagnosticsProvider.future);
      if (_disposed || requestId != _requestSeq) {
        return;
      }
      final hits = await ref
          .read(studyBridgeProvider)
          .searchGlobal(
            query: trimmedQuery,
            filters: SearchFiltersDto(
              sourceTypes: snapshot.filter.sourceTypes,
              sourceIds: snapshot.moduleId != null
                  ? <String>[snapshot.moduleId!]
                  : const <String>[],
              limit: defaultSearchLimit,
              offset: 0,
              bookNumber: snapshot.bookNumber,
              testament: snapshot.testament,
              exactPhrase: snapshot.exactPhrase,
            ),
          );
      if (_disposed || requestId != _requestSeq) {
        return;
      }
      state = state.copyWith(results: AsyncData(hits), selectedIndex: 0);
    } catch (error, stackTrace) {
      if (_disposed || requestId != _requestSeq) {
        return;
      }
      state = state.copyWith(results: AsyncError(error, stackTrace));
    }
  }
}

/// Provider principal de la paleta global `Ctrl+K`.
final searchPaletteProvider =
    NotifierProvider.autoDispose<SearchPaletteNotifier, SearchPaletteState>(
      SearchPaletteNotifier.new,
    );

/// Parsea un `locationKey` de resultados bíblicos o de comentarios
/// (ej. `"500:3:16"`, `"500:3:16-18"` o `"500:3"`) a un [LinkSetReference].
///
/// Devuelve `null` si el formato no corresponde a una coordenada bíblica válida.
LinkSetReference? parseSearchLocationKey(
  String locationKey, {
  String? normalizedLabel,
}) {
  final trimmed = locationKey.trim();
  if (trimmed.isEmpty) {
    return null;
  }

  final parts = trimmed.split(':');
  if (parts.length < 2 || parts.length > 3) {
    return null;
  }

  final bookNumber = int.tryParse(parts[0]);
  final chapter = int.tryParse(parts[1]);
  if (bookNumber == null ||
      bookNumber <= 0 ||
      chapter == null ||
      chapter <= 0) {
    return null;
  }

  if (parts.length == 2) {
    return LinkSetReference(
      bookNumber: bookNumber,
      chapter: chapter,
      normalizedLabel: normalizedLabel,
    );
  }

  final versePart = parts[2];
  final dashIndex = versePart.indexOf('-');
  if (dashIndex == -1) {
    final verse = int.tryParse(versePart);
    if (verse == null || verse <= 0) {
      return null;
    }
    return LinkSetReference(
      bookNumber: bookNumber,
      chapter: chapter,
      verse: verse,
      verseEnd: verse,
      normalizedLabel: normalizedLabel,
    );
  }

  final startText = versePart.substring(0, dashIndex);
  final endText = versePart.substring(dashIndex + 1);
  final verseStart = int.tryParse(startText);
  final verseEnd = int.tryParse(endText);
  if (verseStart == null ||
      verseStart <= 0 ||
      verseEnd == null ||
      verseEnd < verseStart) {
    return null;
  }

  return LinkSetReference(
    bookNumber: bookNumber,
    chapter: chapter,
    verse: verseStart,
    verseEnd: verseEnd,
    normalizedLabel: normalizedLabel,
  );
}
