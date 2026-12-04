import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/bible.dart' as bible_api;
import '../../../src/rust/api/bible.dart'
    show BookInfo, ModuleSummary, ParsedReferenceDto, VerseDto;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart' show LinkSetId;

/// Firma de función para listar módulos instalados.
typedef ListModulesFn = Future<List<ModuleSummary>> Function({
  String? moduleType,
});

/// Firma de función para importar un módulo `.SQLite3`.
typedef ImportModuleFn = Future<ModuleSummary> Function({
  required String sourceFilePath,
  required String moduleType,
});

/// Firma de función para obtener libros de un módulo bíblico.
typedef GetBooksFn = Future<List<BookInfo>> Function({
  required String moduleId,
});

/// Firma de función para obtener versículos de un capítulo.
typedef GetChapterFn = Future<List<VerseDto>> Function({
  required String moduleId,
  required int bookNumber,
  required int chapter,
});

/// Firma de función síncrona para parsear citas bíblicas en español.
typedef ParseReferenceFn = ParsedReferenceDto Function({required String input});

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/bible.dart`.
///
/// Permite sobrescribir el acceso al puente Rust en `flutter test` sin requerir
/// la biblioteca nativa compilada.
class BibleBridgeClient {
  /// Lista los módulos registrados en `user_data.sqlite3`.
  final ListModulesFn listModules;

  /// Importa un módulo `.SQLite3` de MyBible.
  final ImportModuleFn importModule;

  /// Obtiene los libros disponibles en un módulo bíblico.
  final GetBooksFn getBooks;

  /// Obtiene los versículos de un capítulo de un módulo bíblico.
  final GetChapterFn getChapter;

  /// Parsea una referencia bíblica en español de forma síncrona.
  final ParseReferenceFn parseReference;

  /// Crea un cliente FFI que delega por defecto en `lib/src/rust/api/bible.dart`.
  const BibleBridgeClient({
    this.listModules = bible_api.listModules,
    this.importModule = bible_api.importModule,
    this.getBooks = bible_api.getBooks,
    this.getChapter = bible_api.getChapter,
    this.parseReference = bible_api.parseReference,
  });
}

/// Provider del cliente FFI bíblico inyectable para tests y runtime.
final bibleBridgeProvider = Provider<BibleBridgeClient>(
  (ref) => const BibleBridgeClient(),
);

/// Posición bíblica activa en el lector.
@immutable
class BiblePosition {
  static const int defaultBookNumber = 10;
  static const int defaultChapter = 1;
  static const Object _unset = Object();

  /// Identificador del módulo seleccionado explícitamente (`null` usa el primero disponible).
  final String? moduleId;

  /// Número de libro MyBible (por defecto `10`, Génesis).
  final int bookNumber;

  /// Capítulo activo (base 1).
  final int chapter;

  /// Versículo inicial resaltado tras un salto por cita, si aplica.
  final int? verseStart;

  /// Versículo final resaltado en rangos, si aplica.
  final int? verseEnd;

  /// Versículo principal visible en el viewport al scrollear (sin selección activa).
  final int? viewportVerse;

  /// Etiqueta normalizada devuelta por el parser (ej. `"Jn 3:16"`).
  final String? normalizedLabel;

  /// Alias explícito del versículo seleccionado (`null` cuando no hay selección).
  int? get selectedVerse => verseStart;

  /// Crea una posición bíblica inmutable.
  const BiblePosition({
    this.moduleId,
    this.bookNumber = defaultBookNumber,
    this.chapter = defaultChapter,
    this.verseStart,
    this.verseEnd,
    this.viewportVerse,
    this.normalizedLabel,
  });

  /// Devuelve una copia con los campos actualizados.
  ///
  /// Los parámetros anulables (`moduleId`, `verseStart`, `verseEnd`,
  /// `viewportVerse`, `normalizedLabel`) aceptan explícitamente `null` para
  /// limpiar su valor.
  BiblePosition copyWith({
    Object? moduleId = _unset,
    int? bookNumber,
    int? chapter,
    Object? verseStart = _unset,
    Object? verseEnd = _unset,
    Object? viewportVerse = _unset,
    Object? normalizedLabel = _unset,
  }) {
    return BiblePosition(
      moduleId: identical(moduleId, _unset)
          ? this.moduleId
          : moduleId as String?,
      bookNumber: bookNumber ?? this.bookNumber,
      chapter: chapter ?? this.chapter,
      verseStart: identical(verseStart, _unset)
          ? this.verseStart
          : verseStart as int?,
      verseEnd: identical(verseEnd, _unset) ? this.verseEnd : verseEnd as int?,
      viewportVerse: identical(viewportVerse, _unset)
          ? this.viewportVerse
          : viewportVerse as int?,
      normalizedLabel: identical(normalizedLabel, _unset)
          ? this.normalizedLabel
          : normalizedLabel as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BiblePosition &&
          runtimeType == other.runtimeType &&
          moduleId == other.moduleId &&
          bookNumber == other.bookNumber &&
          chapter == other.chapter &&
          verseStart == other.verseStart &&
          verseEnd == other.verseEnd &&
          viewportVerse == other.viewportVerse &&
          normalizedLabel == other.normalizedLabel;

  @override
  int get hashCode => Object.hash(
    moduleId,
    bookNumber,
    chapter,
    verseStart,
    verseEnd,
    viewportVerse,
    normalizedLabel,
  );

  @override
  String toString() =>
      'BiblePosition(moduleId: $moduleId, bookNumber: $bookNumber, '
      'chapter: $chapter, verseStart: $verseStart, verseEnd: $verseEnd, '
      'viewportVerse: $viewportVerse, normalizedLabel: $normalizedLabel)';
}

/// Resultado de ejecutar un salto rápido por texto en `jumpToQuery`.
@immutable
class JumpToQueryResult {
  /// Indica si la referencia se parseó y aplicó correctamente.
  final bool isSuccess;

  /// Referencia normalizada resultante cuando [isSuccess] es `true`.
  final ParsedReferenceDto? reference;

  /// Mensaje descriptivo de error cuando [isSuccess] es `false`.
  final String? errorMessage;

  /// Crea un resultado exitoso.
  const JumpToQueryResult.success(ParsedReferenceDto this.reference)
    : isSuccess = true,
      errorMessage = null;

  /// Crea un resultado fallido sin alterar la posición activa.
  const JumpToQueryResult.failure(String this.errorMessage)
    : isSuccess = false,
      reference = null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JumpToQueryResult &&
          runtimeType == other.runtimeType &&
          isSuccess == other.isSuccess &&
          reference == other.reference &&
          errorMessage == other.errorMessage;

  @override
  int get hashCode => Object.hash(isSuccess, reference, errorMessage);
}

/// Lista los módulos bíblicos instalados tras asegurar la inicialización del motor.
final bibleModulesProvider = FutureProvider<List<ModuleSummary>>((ref) async {
  await ref.watch(appDiagnosticsProvider.future);
  final bridge = ref.watch(bibleBridgeProvider);
  return bridge.listModules(moduleType: 'bible');
});

/// Administra la posición bíblica activa y las acciones de navegación.
class ActiveBiblePositionNotifier extends Notifier<BiblePosition> {
  @override
  BiblePosition build() => const BiblePosition();

  /// Selecciona un módulo bíblico manteniendo libro y capítulo actuales.
  void selectModule(String moduleId) {
    state = state.copyWith(moduleId: moduleId);
  }

  /// Selecciona un libro y capítulo limpiando cualquier rango de versículos previo.
  void selectBook(int bookNumber, {int chapter = 1}) {
    final safeChapter = chapter < 1 ? 1 : chapter;
    state = state.copyWith(
      bookNumber: bookNumber,
      chapter: safeChapter,
      verseStart: null,
      verseEnd: null,
      viewportVerse: null,
      normalizedLabel: null,
    );
  }

  /// Selecciona un capítulo dentro del libro actual limpiando versículos resaltados.
  void selectChapter(int chapter) {
    final safeChapter = chapter < 1 ? 1 : chapter;
    state = state.copyWith(
      chapter: safeChapter,
      verseStart: null,
      verseEnd: null,
      viewportVerse: null,
      normalizedLabel: null,
    );
  }

  /// Selecciona un versículo específico (o rango) dentro del capítulo actual.
  ///
  /// Si [verse] es `null`, limpia la selección activa preservando [viewportVerse].
  void selectVerse(int? verse, {int? verseEnd, String? normalizedLabel}) {
    if (verse == null) {
      clearVerseSelection();
      return;
    }
    final safeVerse = verse < 1 ? 1 : verse;
    final safeEnd = verseEnd != null && verseEnd >= safeVerse
        ? verseEnd
        : safeVerse;
    state = state.copyWith(
      verseStart: safeVerse,
      verseEnd: safeEnd,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Limpia la selección explícita de versículo preservando [viewportVerse].
  ///
  /// Es una operación segura (no-op) cuando no existe un versículo seleccionado.
  void clearVerseSelection() {
    if (state.verseStart == null && state.verseEnd == null) {
      return;
    }
    state = state.copyWith(
      verseStart: null,
      verseEnd: null,
      normalizedLabel: null,
    );
  }

  /// Alterna la selección de un versículo (o rango) dentro del capítulo actual.
  ///
  /// Si el mismo versículo ya está seleccionado como selección única, lo deselecciona;
  /// en caso contrario selecciona el versículo indicado.
  void toggleVerseSelection(
    int verse, {
    int? verseEnd,
    String? normalizedLabel,
  }) {
    final safeVerse = verse < 1 ? 1 : verse;
    final safeEnd = verseEnd != null && verseEnd >= safeVerse
        ? verseEnd
        : safeVerse;
    final isSingleTap = safeEnd == safeVerse;
    final isAlreadySelectedSingle =
        state.verseStart == safeVerse &&
        (state.verseEnd == null || state.verseEnd == safeVerse);
    final isAlreadySelectedRange =
        !isSingleTap &&
        state.verseStart == safeVerse &&
        state.verseEnd == safeEnd;
    if ((isSingleTap && isAlreadySelectedSingle) || isAlreadySelectedRange) {
      clearVerseSelection();
      return;
    }
    selectVerse(
      safeVerse,
      verseEnd: verseEnd,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Actualiza el versículo principal visible en el viewport sin alterar la selección.
  void setViewportVerse(int? verse) {
    final safeVerse = verse != null && verse < 1 ? 1 : verse;
    if (state.viewportVerse == safeVerse) {
      return;
    }
    state = state.copyWith(viewportVerse: safeVerse);
  }

  /// Navega directamente a una referencia específica.
  void goToReference({
    required int bookNumber,
    required int chapter,
    int? verseStart,
    int? verseEnd,
    String? normalizedLabel,
  }) {
    final safeChapter = chapter < 1 ? 1 : chapter;
    state = state.copyWith(
      bookNumber: bookNumber,
      chapter: safeChapter,
      verseStart: verseStart,
      verseEnd: verseEnd,
      viewportVerse: null,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Parsea una cita en español (ej. `"Jn 3:16"`) y navega a ella si es válida.
  ///
  /// Si la entrada está vacía o el parser falla, conserva intacto el estado actual
  /// y devuelve un [JumpToQueryResult.failure] con el motivo.
  JumpToQueryResult jumpToQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const JumpToQueryResult.failure(
        'Ingresá una referencia bíblica (ej. Jn 3:16).',
      );
    }

    try {
      final parsed = ref
          .read(bibleBridgeProvider)
          .parseReference(input: trimmed);
      goToReference(
        bookNumber: parsed.bookNumber,
        chapter: parsed.chapter,
        verseStart: parsed.verseStart,
        verseEnd: parsed.verseEnd,
        normalizedLabel: parsed.normalizedLabel,
      );
      return JumpToQueryResult.success(parsed);
    } catch (error) {
      return JumpToQueryResult.failure(
        formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo interpretar la referencia bíblica.',
        ),
      );
    }
  }

  /// Retrocede al capítulo anterior o al último capítulo del libro previo.
  ///
  /// Devuelve `true` si la posición cambió y `false` si ya está al inicio o
  /// el libro actual no pertenece a [books].
  bool previousChapter(List<BookInfo> books) {
    final target = computePreviousChapterTarget(
      books: books,
      currentBookNumber: state.bookNumber,
      currentChapter: state.chapter,
    );
    if (target == null) {
      return false;
    }
    selectBook(target.bookNumber, chapter: target.chapter);
    return true;
  }

  /// Avanza al capítulo siguiente o al capítulo 1 del siguiente libro.
  ///
  /// Devuelve `true` si la posición cambió y `false` si ya está en el último
  /// capítulo del último libro o el libro actual no pertenece a [books].
  bool nextChapter(List<BookInfo> books) {
    final target = computeNextChapterTarget(
      books: books,
      currentBookNumber: state.bookNumber,
      currentChapter: state.chapter,
    );
    if (target == null) {
      return false;
    }
    selectBook(target.bookNumber, chapter: target.chapter);
    return true;
  }
}

/// Provider global de la posición bíblica activa.
final activeBiblePositionProvider =
    NotifierProvider<ActiveBiblePositionNotifier, BiblePosition>(
      ActiveBiblePositionNotifier.new,
    );

/// Solicitud transitoria para disparar un pulso visual sobre un versículo destino.
@immutable
class VersePulseTarget {
  /// Link Set destino al que aplica el pulso (`null` para lectores sin panel/Link Set).
  final LinkSetId? linkSetId;

  /// Número de libro MyBible del versículo destino.
  final int bookNumber;

  /// Capítulo del versículo destino.
  final int chapter;

  /// Versículo destino (base 1).
  final int verse;

  /// Identificador incremental para distinguir pulsos consecutivos sobre el mismo versículo.
  final int tick;

  /// Marca temporal para evitar reproducir pulsos obsoletos al remontar paneles.
  final DateTime triggeredAt;

  const VersePulseTarget({
    this.linkSetId,
    required this.bookNumber,
    required this.chapter,
    required this.verse,
    required this.tick,
    required this.triggeredAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VersePulseTarget &&
          runtimeType == other.runtimeType &&
          linkSetId == other.linkSetId &&
          bookNumber == other.bookNumber &&
          chapter == other.chapter &&
          verse == other.verse &&
          tick == other.tick;

  @override
  int get hashCode => Object.hash(linkSetId, bookNumber, chapter, verse, tick);
}

/// Administra el disparo de pulsos visuales temporales en `BibleChapterView`.
class VersePulseNotifier extends Notifier<VersePulseTarget?> {
  @override
  VersePulseTarget? build() => null;

  /// Dispara un nuevo pulso visual para el versículo indicado en [linkSetId].
  void trigger({
    LinkSetId? linkSetId,
    required int bookNumber,
    required int chapter,
    required int verse,
  }) {
    if (bookNumber <= 0 || chapter <= 0 || verse <= 0) {
      return;
    }
    final nextTick = (state?.tick ?? 0) + 1;
    state = VersePulseTarget(
      linkSetId: linkSetId,
      bookNumber: bookNumber,
      chapter: chapter,
      verse: verse,
      tick: nextTick,
      triggeredAt: DateTime.now(),
    );
  }
}

/// Provider global para animar un pulso breve sobre el versículo recién navegado.
final versePulseProvider =
    NotifierProvider<VersePulseNotifier, VersePulseTarget?>(
      VersePulseNotifier.new,
    );

/// Resuelve el `moduleId` efectivo sin mutar estado durante `build`.
///
/// Usa el módulo seleccionado explícitamente en [activeBiblePositionProvider] o
/// toma el primero disponible en [bibleModulesProvider].
final effectiveModuleIdProvider = Provider<String?>((ref) {
  final selectedModuleId = ref.watch(
    activeBiblePositionProvider.select((pos) => pos.moduleId),
  );
  if (selectedModuleId != null) {
    return selectedModuleId;
  }

  final modules = ref.watch(bibleModulesProvider).value;
  if (modules == null || modules.isEmpty) {
    return null;
  }
  final defaultBibleId = ref.watch(
    settingsProvider.select((s) => s.defaultBibleId),
  );
  return pickPreferredBibleModuleId(modules, defaultBibleId: defaultBibleId);
});

Future<String?> _resolveEffectiveModuleId(Ref ref) async {
  await ref.watch(appDiagnosticsProvider.future);
  final selectedModuleId = ref.watch(
    activeBiblePositionProvider.select((pos) => pos.moduleId),
  );
  if (selectedModuleId != null) {
    return selectedModuleId;
  }

  final modules = await ref.watch(bibleModulesProvider.future);
  if (modules.isEmpty) {
    return null;
  }
  final defaultBibleId = ref.watch(
    settingsProvider.select((s) => s.defaultBibleId),
  );
  return pickPreferredBibleModuleId(modules, defaultBibleId: defaultBibleId);
}

/// Clave inmutable para consultar un capítulo específico de un módulo bíblico.
typedef BibleChapterKey = ({String moduleId, int bookNumber, int chapter});

/// Destino resultante de calcular capítulo anterior o siguiente en una lista de libros.
typedef ChapterNavigationTarget = ({int bookNumber, int chapter});

/// Calcula el capítulo anterior dentro de [books], o `null` si ya está al inicio.
ChapterNavigationTarget? computePreviousChapterTarget({
  required List<BookInfo> books,
  required int currentBookNumber,
  required int currentChapter,
}) {
  if (books.isEmpty) {
    return null;
  }

  final index = books.indexWhere((b) => b.bookNumber == currentBookNumber);
  if (index == -1) {
    return null;
  }

  if (currentChapter > 1) {
    return (bookNumber: currentBookNumber, chapter: currentChapter - 1);
  }

  if (index > 0) {
    final previousBook = books[index - 1];
    final targetChapter = previousBook.chapterCount > 0
        ? previousBook.chapterCount
        : 1;
    return (bookNumber: previousBook.bookNumber, chapter: targetChapter);
  }

  return null;
}

/// Calcula el capítulo siguiente dentro de [books], o `null` si ya está al final.
ChapterNavigationTarget? computeNextChapterTarget({
  required List<BookInfo> books,
  required int currentBookNumber,
  required int currentChapter,
}) {
  if (books.isEmpty) {
    return null;
  }

  final index = books.indexWhere((b) => b.bookNumber == currentBookNumber);
  if (index == -1) {
    return null;
  }

  final currentBook = books[index];
  if (currentChapter < currentBook.chapterCount) {
    return (bookNumber: currentBookNumber, chapter: currentChapter + 1);
  }

  if (index + 1 < books.length) {
    final nextBook = books[index + 1];
    return (bookNumber: nextBook.bookNumber, chapter: 1);
  }

  return null;
}

/// Lista los libros de un módulo bíblico específico (por `moduleId`).
final bibleBooksByModuleProvider =
    FutureProvider.family<List<BookInfo>, String>((ref, moduleId) async {
      await ref.watch(appDiagnosticsProvider.future);
      return ref.watch(bibleBridgeProvider).getBooks(moduleId: moduleId);
    });

/// Carga los versículos de un capítulo específico de un módulo bíblico.
final bibleChapterByKeyProvider =
    FutureProvider.family<List<VerseDto>, BibleChapterKey>((ref, key) async {
      await ref.watch(appDiagnosticsProvider.future);
      return ref
          .watch(bibleBridgeProvider)
          .getChapter(
            moduleId: key.moduleId,
            bookNumber: key.bookNumber,
            chapter: key.chapter,
          );
    });

/// Lista los libros del módulo bíblico activo efectivo.
final bibleBooksProvider = FutureProvider<List<BookInfo>>((ref) async {
  final moduleId = await _resolveEffectiveModuleId(ref);
  if (moduleId == null) {
    return const [];
  }
  return ref.watch(bibleBooksByModuleProvider(moduleId).future);
});

/// Carga los versículos del capítulo activo para el módulo efectivo.
final currentChapterProvider = FutureProvider<List<VerseDto>>((ref) async {
  final moduleId = await _resolveEffectiveModuleId(ref);
  if (moduleId == null) {
    return const [];
  }

  final (bookNumber, chapter) = ref.watch(
    activeBiblePositionProvider.select((pos) => (pos.bookNumber, pos.chapter)),
  );

  return ref.watch(
    bibleChapterByKeyProvider((
      moduleId: moduleId,
      bookNumber: bookNumber,
      chapter: chapter,
    )).future,
  );
});

/// Administra el tamaño de fuente de lectura bíblica dentro de un rango acotado.
class ReadingFontSizeNotifier extends Notifier<double> {
  static const double defaultSize = AppSettingsState.defaultFontSize;
  static const double minSize = AppSettingsState.minFontSize;
  static const double maxSize = AppSettingsState.maxFontSize;
  static const double step = 1.5;

  @override
  double build() => defaultSize;

  /// Indica si aún se puede aumentar el tamaño de fuente.
  bool get canIncrease => state < maxSize;

  /// Indica si aún se puede reducir el tamaño de fuente.
  bool get canDecrease => state > minSize;

  /// Aumenta el tamaño de fuente en [step] hasta [maxSize].
  void increase() {
    if (!canIncrease) {
      return;
    }
    state = (state + step).clamp(minSize, maxSize).toDouble();
  }

  /// Reduce el tamaño de fuente en [step] hasta [minSize].
  void decrease() {
    if (!canDecrease) {
      return;
    }
    state = (state - step).clamp(minSize, maxSize).toDouble();
  }

  /// Restablece el tamaño de fuente a [defaultSize].
  void reset() {
    state = defaultSize;
  }

  /// Establece explícitamente el tamaño de fuente dentro del rango válido.
  void setSize(double value) {
    if (!value.isFinite) {
      return;
    }
    state = value.clamp(minSize, maxSize).toDouble();
  }
}

/// Provider global del tamaño de fuente del lector bíblico.
final readingFontSizeProvider =
    NotifierProvider<ReadingFontSizeNotifier, double>(
      ReadingFontSizeNotifier.new,
    );

/// Controla la importación de módulos bíblicos `.SQLite3` y actualiza el estado.
class BibleModuleImporter extends AsyncNotifier<ModuleSummary?> {
  @override
  FutureOr<ModuleSummary?> build() => null;

  /// Importa un módulo `.SQLite3` desde [sourceFilePath], refresca la lista de
  /// módulos y selecciona automáticamente el módulo importado.
  ///
  /// Si se provee [onModuleSelected], se invoca con el `id` importado en lugar
  /// de mutar [activeBiblePositionProvider] (útil para paneles del workspace).
  Future<ModuleSummary> importBibleModule(
    String sourceFilePath, {
    ValueChanged<String>? onModuleSelected,
  }) async {
    state = const AsyncLoading();
    try {
      await ref.read(appDiagnosticsProvider.future);
      final imported = await ref
          .read(bibleBridgeProvider)
          .importModule(sourceFilePath: sourceFilePath, moduleType: 'bible');
      ref.invalidate(bibleModulesProvider);
      if (onModuleSelected != null) {
        onModuleSelected(imported.id);
      } else {
        ref
            .read(activeBiblePositionProvider.notifier)
            .selectModule(imported.id);
      }
      state = AsyncData(imported);
      return imported;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }
}

/// Provider para importar módulos bíblicos `.SQLite3` desde la interfaz.
final bibleModuleImporterProvider =
    AsyncNotifierProvider<BibleModuleImporter, ModuleSummary?>(
      BibleModuleImporter.new,
    );

/// Limpia prefijos técnicos comunes de excepciones FFI o Dart para mostrar en la UI.
String formatBridgeErrorMessage(
  Object error, {
  String fallback = 'Ocurrió un error inesperado.',
}) {
  final raw = error.toString().trim();
  if (raw.isEmpty) {
    return fallback;
  }

  const prefixes = ['AnyhowException(', 'Exception: ', 'FormatException: '];
  for (final prefix in prefixes) {
    if (raw.startsWith(prefix)) {
      final stripped = raw.substring(prefix.length);
      if (prefix == 'AnyhowException(' && stripped.endsWith(')')) {
        final inner = stripped.substring(0, stripped.length - 1).trim();
        if (inner.isNotEmpty) {
          return inner;
        }
      } else if (stripped.trim().isNotEmpty) {
        return stripped.trim();
      }
    }
  }

  return raw;
}
