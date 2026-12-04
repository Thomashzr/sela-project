import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/utils/bible_reference_detector.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../../src/rust/api/dictionary.dart' as dict_api;
import '../../../src/rust/api/dictionary.dart' show DictionaryEntryDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../search/providers/search_providers.dart'
    show availableSearchModulesProvider;

/// Firma de función para consultar definiciones en diccionarios instalados.
typedef LookupDictionaryFn =
    Future<List<DictionaryEntryDto>> Function({
      required String query,
      required List<String> moduleIds,
    });

/// Firma de función para autocompletar términos de diccionario por prefijo.
typedef SearchDictionaryTopicsFn =
    Future<List<String>> Function({
      required String prefix,
      String? moduleId,
      required int limit,
    });

/// Capa fina e inyectable sobre `lib/src/rust/api/dictionary.dart`.
class DictionaryBridgeClient {
  final LookupDictionaryFn lookupDictionary;
  final SearchDictionaryTopicsFn searchDictionaryTopics;

  const DictionaryBridgeClient({
    this.lookupDictionary = dict_api.lookupDictionary,
    this.searchDictionaryTopics = dict_api.searchDictionaryTopics,
  });
}

/// Provider del cliente FFI de diccionarios inyectable para runtime y tests.
final dictionaryBridgeProvider = Provider<DictionaryBridgeClient>(
  (ref) => const DictionaryBridgeClient(),
);

/// Lista los módulos de diccionario (`.dictionary.SQLite3`) instalados.
final dictionaryModulesProvider = FutureProvider<List<ModuleSummary>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  return ref.watch(bibleBridgeProvider).listModules(moduleType: 'dictionary');
});

/// Importador reactivo de archivos `.dictionary.SQLite3`.
class DictionaryImporterNotifier extends Notifier<AsyncValue<ModuleSummary?>> {
  @override
  AsyncValue<ModuleSummary?> build() => const AsyncData(null);

  /// Importa un módulo `.dictionary.SQLite3` e invalida los providers de diccionarios.
  Future<ModuleSummary?> importDictionaryFile(String sourceFilePath) async {
    state = const AsyncLoading();
    try {
      await ref.read(appDiagnosticsProvider.future);
      final imported = await ref
          .read(bibleBridgeProvider)
          .importModule(
            sourceFilePath: sourceFilePath,
            moduleType: 'dictionary',
          );
      ref.invalidate(dictionaryModulesProvider);
      ref.invalidate(availableSearchModulesProvider);
      state = AsyncData(imported);
      return imported;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }
}

/// Provider del importador de diccionarios locales.
final dictionaryImporterProvider =
    NotifierProvider<DictionaryImporterNotifier, AsyncValue<ModuleSummary?>>(
      DictionaryImporterNotifier.new,
    );

/// Estado inmutable de búsqueda, autocompletado y definiciones del Diccionario.
@immutable
class DictionaryState {
  static const Object _unset = Object();

  /// Texto actualmente escrito o consultado en el buscador.
  final String query;

  /// Identificador de diccionario seleccionado (`null` = todos los diccionarios).
  final String? selectedModuleId;

  /// Último término efectivamente consultado en `lookupDictionary`.
  final String? lastLookedUpQuery;

  /// Sugerencias de autocompletado devueltas por `searchDictionaryTopics`.
  final AsyncValue<List<String>> suggestions;

  /// Entradas léxicas devueltas por `lookupDictionary`.
  final AsyncValue<List<DictionaryEntryDto>> entries;

  /// Si `true`, muestra las sugerencias debajo del campo de búsqueda.
  final bool showSuggestions;

  /// Contador incremental para sincronizar el campo de texto cuando cambia externamente.
  final int externalQueryRevision;

  const DictionaryState({
    this.query = '',
    this.selectedModuleId,
    this.lastLookedUpQuery,
    this.suggestions = const AsyncData<List<String>>(<String>[]),
    this.entries = const AsyncData<List<DictionaryEntryDto>>(
      <DictionaryEntryDto>[],
    ),
    this.showSuggestions = false,
    this.externalQueryRevision = 0,
  });

  DictionaryState copyWith({
    String? query,
    Object? selectedModuleId = _unset,
    Object? lastLookedUpQuery = _unset,
    AsyncValue<List<String>>? suggestions,
    AsyncValue<List<DictionaryEntryDto>>? entries,
    bool? showSuggestions,
    int? externalQueryRevision,
  }) {
    return DictionaryState(
      query: query ?? this.query,
      selectedModuleId: identical(selectedModuleId, _unset)
          ? this.selectedModuleId
          : selectedModuleId as String?,
      lastLookedUpQuery: identical(lastLookedUpQuery, _unset)
          ? this.lastLookedUpQuery
          : lastLookedUpQuery as String?,
      suggestions: suggestions ?? this.suggestions,
      entries: entries ?? this.entries,
      showSuggestions: showSuggestions ?? this.showSuggestions,
      externalQueryRevision:
          externalQueryRevision ?? this.externalQueryRevision,
    );
  }
}

/// Controlador compartido para el panel y la sección de Diccionario.
class DictionaryController extends Notifier<DictionaryState> {
  static const Duration autocompleteDebounce = Duration(milliseconds: 120);
  static const int defaultTopicsLimit = 20;

  Timer? _autocompleteTimer;
  int _autocompleteSeq = 0;
  int _lookupSeq = 0;
  bool _disposed = false;

  @override
  DictionaryState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _autocompleteTimer?.cancel();
      _autocompleteTimer = null;
    });
    return const DictionaryState();
  }

  /// Actualiza el texto de búsqueda y programa autocompletado de términos (`searchDictionaryTopics`).
  void setQueryInput(String rawQuery) {
    final trimmed = rawQuery.trim();
    _autocompleteTimer?.cancel();
    _autocompleteSeq += 1;
    final requestId = _autocompleteSeq;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: rawQuery,
        lastLookedUpQuery: null,
        suggestions: const AsyncData<List<String>>(<String>[]),
        entries: const AsyncData<List<DictionaryEntryDto>>(
          <DictionaryEntryDto>[],
        ),
        showSuggestions: false,
      );
      return;
    }

    state = state.copyWith(
      query: rawQuery,
      suggestions: const AsyncLoading<List<String>>(),
      showSuggestions: true,
    );

    _autocompleteTimer = Timer(autocompleteDebounce, () {
      unawaited(_fetchTopicSuggestions(requestId, trimmed));
    });
  }

  /// Selecciona el diccionario activo (`null` = Todos) y refresca resultados/sugerencias.
  void selectModule(String? moduleId) {
    final normalized = (moduleId != null && moduleId.trim().isNotEmpty)
        ? moduleId.trim()
        : null;
    if (state.selectedModuleId == normalized) {
      return;
    }
    state = state.copyWith(selectedModuleId: normalized);

    final activeQuery = state.lastLookedUpQuery ?? state.query.trim();
    if (activeQuery.isNotEmpty) {
      unawaited(lookup(activeQuery, updateInputField: false));
    }
    if (state.showSuggestions && state.query.trim().isNotEmpty) {
      _autocompleteSeq += 1;
      unawaited(_fetchTopicSuggestions(_autocompleteSeq, state.query.trim()));
    }
  }

  /// Selecciona una sugerencia de autocompletado y ejecuta su búsqueda exacta.
  Future<void> selectSuggestion(String topic) async {
    await lookup(topic, updateInputField: true);
  }

  /// Ejecuta una consulta en el diccionario (normalizando códigos Strong y puntuación).
  Future<void> lookup(
    String rawQuery, {
    String? moduleIdOverride,
    bool updateInputField = true,
  }) async {
    final cleaned = sanitizeWordForDictionary(rawQuery);
    final effectiveQuery = cleaned.isNotEmpty ? cleaned : rawQuery.trim();

    _autocompleteTimer?.cancel();
    _autocompleteSeq += 1;
    _lookupSeq += 1;
    final requestId = _lookupSeq;

    final nextModuleId = moduleIdOverride != null
        ? (moduleIdOverride.trim().isNotEmpty ? moduleIdOverride.trim() : null)
        : state.selectedModuleId;

    if (effectiveQuery.isEmpty) {
      state = state.copyWith(
        query: updateInputField ? '' : state.query,
        selectedModuleId: nextModuleId,
        lastLookedUpQuery: null,
        suggestions: const AsyncData<List<String>>(<String>[]),
        entries: const AsyncData<List<DictionaryEntryDto>>(
          <DictionaryEntryDto>[],
        ),
        showSuggestions: false,
        externalQueryRevision: updateInputField
            ? state.externalQueryRevision + 1
            : state.externalQueryRevision,
      );
      return;
    }

    state = state.copyWith(
      query: updateInputField ? effectiveQuery : state.query,
      selectedModuleId: nextModuleId,
      lastLookedUpQuery: effectiveQuery,
      entries: const AsyncLoading<List<DictionaryEntryDto>>(),
      showSuggestions: false,
      externalQueryRevision: updateInputField
          ? state.externalQueryRevision + 1
          : state.externalQueryRevision,
    );

    try {
      await ref.read(appDiagnosticsProvider.future);
      if (_disposed || requestId != _lookupSeq) {
        return;
      }

      final moduleIds = nextModuleId != null
          ? <String>[nextModuleId]
          : const <String>[];
      final results = await ref
          .read(dictionaryBridgeProvider)
          .lookupDictionary(query: effectiveQuery, moduleIds: moduleIds);
      if (_disposed || requestId != _lookupSeq) {
        return;
      }

      state = state.copyWith(entries: AsyncData(results));
    } catch (error, stackTrace) {
      if (_disposed || requestId != _lookupSeq) {
        return;
      }
      state = state.copyWith(entries: AsyncError(error, stackTrace));
    }
  }

  /// Limpia el buscador, las sugerencias y las entradas mostradas.
  void clear() {
    _autocompleteTimer?.cancel();
    _autocompleteSeq += 1;
    _lookupSeq += 1;
    state = state.copyWith(
      query: '',
      lastLookedUpQuery: null,
      suggestions: const AsyncData<List<String>>(<String>[]),
      entries: const AsyncData<List<DictionaryEntryDto>>(
        <DictionaryEntryDto>[],
      ),
      showSuggestions: false,
      externalQueryRevision: state.externalQueryRevision + 1,
    );
  }

  /// Oculta la lista desplegable de sugerencias conservando el resto del estado.
  void hideSuggestions() {
    if (!state.showSuggestions) {
      return;
    }
    state = state.copyWith(showSuggestions: false);
  }

  Future<void> _fetchTopicSuggestions(int requestId, String prefix) async {
    try {
      await ref.read(appDiagnosticsProvider.future);
      if (_disposed || requestId != _autocompleteSeq) {
        return;
      }

      final topics = await ref
          .read(dictionaryBridgeProvider)
          .searchDictionaryTopics(
            prefix: prefix,
            moduleId: state.selectedModuleId,
            limit: defaultTopicsLimit,
          );
      if (_disposed || requestId != _autocompleteSeq) {
        return;
      }

      state = state.copyWith(suggestions: AsyncData(topics));
    } catch (error, stackTrace) {
      if (_disposed || requestId != _autocompleteSeq) {
        return;
      }
      state = state.copyWith(suggestions: AsyncError(error, stackTrace));
    }
  }
}

/// Provider del estado y controlador principal de Diccionario.
final dictionaryControllerProvider =
    NotifierProvider<DictionaryController, DictionaryState>(
      DictionaryController.new,
    );
