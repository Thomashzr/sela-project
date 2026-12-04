import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/sabbath_school.dart' as ss_api;
import '../../../src/rust/api/sabbath_school.dart'
    show LessonDayDto, QuarterlySummaryDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../workspace/providers/workspace_providers.dart';

/// Firma de función para listar trimestres de Escuela Sabática.
typedef ListSabbathSchoolQuarterliesFn =
    Future<List<QuarterlySummaryDto>> Function({
      required String language,
      required bool refreshRemote,
    });

/// Firma de función para descargar e indexar offline un trimestre completo.
typedef DownloadQuarterlyFn = Future<void> Function({
  required String quarterlyId,
});

/// Firma de función para obtener un día específico de una lección descargada.
typedef GetSabbathSchoolDayFn = Future<LessonDayDto> Function({
  required String quarterlyId,
  required int lessonIndex,
  required int dayIndex,
});

/// Clave inmutable para consultar un día específico de Escuela Sabática.
typedef SabbathSchoolDayKey = ({
  String quarterlyId,
  int lessonIndex,
  int dayIndex,
});

/// Resultado tipado al parsear una `locationKey` de Escuela Sabática (`"<lang>/<quarter>/<lesson>/<day>"`).
typedef ParsedSabbathSchoolLocation = ({
  String language,
  String quarterlyId,
  int lessonIndex,
  int dayIndex,
});

/// Etiquetas completas de los 7 días de la semana de Escuela Sabática (`1 = Sábado .. 7 = Viernes`).
const Map<int, String> sabbathSchoolDayLabels = <int, String>{
  1: 'Sábado',
  2: 'Domingo',
  3: 'Lunes',
  4: 'Martes',
  5: 'Miércoles',
  6: 'Jueves',
  7: 'Viernes',
};

/// Etiquetas abreviadas para la barra segmentada de días (`1 = Sáb .. 7 = Vie`).
const Map<int, String> sabbathSchoolDayShortLabels = <int, String>{
  1: 'Sáb',
  2: 'Dom',
  3: 'Lun',
  4: 'Mar',
  5: 'Mié',
  6: 'Jue',
  7: 'Vie',
};

/// Devuelve el nombre completo del día para [dayIndex] (`1..7`).
String sabbathSchoolDayLabel(int dayIndex) =>
    sabbathSchoolDayLabels[dayIndex] ?? 'Día $dayIndex';

/// Devuelve la abreviatura del día para [dayIndex] (`1..7`).
String sabbathSchoolDayShortLabel(int dayIndex) =>
    sabbathSchoolDayShortLabels[dayIndex] ?? 'D$dayIndex';

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/sabbath_school.dart`.
///
/// Permite sobrescribir el acceso al puente Rust en `flutter test` sin requerir
/// la biblioteca nativa compilada.
class SabbathSchoolBridge {
  /// Lista los trimestres de Escuela Sabática para un idioma.
  final ListSabbathSchoolQuarterliesFn listQuarterlies;

  /// Descarga e indexa offline un trimestre completo (ej. `"es/2026-04"`).
  final DownloadQuarterlyFn downloadQuarterly;

  /// Obtiene y renderiza un día concreto (`1..7`) de una lección (`1..13`).
  final GetSabbathSchoolDayFn getDay;

  /// Crea un puente de Escuela Sabática que delega por defecto en `lib/src/rust/api/sabbath_school.dart`.
  const SabbathSchoolBridge({
    this.listQuarterlies = ss_api.listSabbathSchoolQuarterlies,
    this.downloadQuarterly = ss_api.downloadQuarterly,
    this.getDay = ss_api.getSabbathSchoolDay,
  });
}

/// Provider del cliente FFI de Escuela Sabática inyectable para tests y runtime.
final sabbathSchoolBridgeProvider = Provider<SabbathSchoolBridge>(
  (ref) => const SabbathSchoolBridge(),
);

/// Administra el idioma activo del catálogo de Escuela Sabática (por defecto `'es'`).
class SabbathSchoolLanguageNotifier extends Notifier<String> {
  @override
  String build() => 'es';

  /// Cambia el idioma activo (ej. `'es'`, `'en'`).
  void setLanguage(String language) {
    final normalized = language.trim().toLowerCase();
    if (normalized.isEmpty || normalized == state) {
      return;
    }
    state = normalized;
  }
}

/// Idioma activo del catálogo de Escuela Sabática.
final sabbathSchoolLanguageProvider =
    NotifierProvider<SabbathSchoolLanguageNotifier, String>(
      SabbathSchoolLanguageNotifier.new,
    );

/// Administra la lista de trimestres de Escuela Sabática (offline por defecto + refresco remoto).
class SabbathSchoolQuarterliesNotifier
    extends AsyncNotifier<List<QuarterlySummaryDto>> {
  @override
  Future<List<QuarterlySummaryDto>> build() async {
    await ref.watch(appDiagnosticsProvider.future);
    final language = ref.watch(sabbathSchoolLanguageProvider);
    return ref
        .watch(sabbathSchoolBridgeProvider)
        .listQuarterlies(language: language, refreshRemote: false);
  }

  /// Consulta el catálogo remoto (`refreshRemote: true`) actualizando la lista disponible.
  Future<List<QuarterlySummaryDto>> refreshRemoteCatalog() async {
    final previous = state;
    if (!previous.hasValue) {
      state = const AsyncLoading<List<QuarterlySummaryDto>>();
    }
    try {
      await ref.read(appDiagnosticsProvider.future);
      final language = ref.read(sabbathSchoolLanguageProvider);
      final quarterlies = await ref
          .read(sabbathSchoolBridgeProvider)
          .listQuarterlies(language: language, refreshRemote: true);
      state = AsyncData(quarterlies);
      return quarterlies;
    } catch (error, stackTrace) {
      if (previous.hasValue) {
        state = previous;
      } else {
        state = AsyncError(error, stackTrace);
      }
      rethrow;
    }
  }

  /// Recarga la lista offline tras descargar [downloadedQuarterlyId], preservando
  /// entradas remotas previas no descargadas si el índice local aún no las incluye.
  Future<void> reloadAfterDownload(String downloadedQuarterlyId) async {
    final previousList = state.value;
    await ref.read(appDiagnosticsProvider.future);
    final language = ref.read(sabbathSchoolLanguageProvider);
    final freshLocal = await ref
        .read(sabbathSchoolBridgeProvider)
        .listQuarterlies(language: language, refreshRemote: false);

    if (previousList == null || previousList.isEmpty) {
      state = AsyncData(freshLocal);
      return;
    }

    final byId = <String, QuarterlySummaryDto>{
      for (final item in freshLocal) item.id: item,
    };

    final merged = <QuarterlySummaryDto>[
      for (final item in freshLocal)
        item.id == downloadedQuarterlyId && !item.isDownloaded
            ? QuarterlySummaryDto(
                id: item.id,
                title: item.title,
                humanDate: item.humanDate,
                coverUrl: item.coverUrl,
                isDownloaded: true,
              )
            : item,
    ];

    for (final prev in previousList) {
      if (!byId.containsKey(prev.id)) {
        merged.add(
          prev.id == downloadedQuarterlyId
              ? QuarterlySummaryDto(
                  id: prev.id,
                  title: prev.title,
                  humanDate: prev.humanDate,
                  coverUrl: prev.coverUrl,
                  isDownloaded: true,
                )
              : prev,
        );
      }
    }

    state = AsyncData(List<QuarterlySummaryDto>.unmodifiable(merged));
  }
}

/// Lista los trimestres de Escuela Sabática disponibles local y remotamente.
final sabbathSchoolQuarterliesProvider =
    AsyncNotifierProvider<
      SabbathSchoolQuarterliesNotifier,
      List<QuarterlySummaryDto>
    >(SabbathSchoolQuarterliesNotifier.new);

/// Estado de descarga offline para un trimestre específico.
@immutable
class SabbathSchoolDownloadEntry {
  static const Object _unset = Object();

  /// Identificador del trimestre (ej. `"es/2026-04"`).
  final String quarterlyId;

  /// Indica si la descarga e indexación FTS5 está en curso.
  final bool isDownloading;

  /// Indica si la descarga finalizó exitosamente.
  final bool isCompleted;

  /// Mensaje de error legible si la descarga falló.
  final String? errorMessage;

  /// Crea un estado de descarga por trimestre.
  const SabbathSchoolDownloadEntry({
    required this.quarterlyId,
    this.isDownloading = false,
    this.isCompleted = false,
    this.errorMessage,
  });

  /// Devuelve una copia con los campos actualizados.
  SabbathSchoolDownloadEntry copyWith({
    bool? isDownloading,
    bool? isCompleted,
    Object? errorMessage = _unset,
  }) {
    return SabbathSchoolDownloadEntry(
      quarterlyId: quarterlyId,
      isDownloading: isDownloading ?? this.isDownloading,
      isCompleted: isCompleted ?? this.isCompleted,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SabbathSchoolDownloadEntry &&
          runtimeType == other.runtimeType &&
          quarterlyId == other.quarterlyId &&
          isDownloading == other.isDownloading &&
          isCompleted == other.isCompleted &&
          errorMessage == other.errorMessage;

  @override
  int get hashCode =>
      Object.hash(quarterlyId, isDownloading, isCompleted, errorMessage);
}

/// Controlador de descargas offline de trimestres de Escuela Sabática.
class SabbathSchoolDownloadController
    extends Notifier<Map<String, SabbathSchoolDownloadEntry>> {
  bool _disposed = false;

  @override
  Map<String, SabbathSchoolDownloadEntry> build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });
    return const <String, SabbathSchoolDownloadEntry>{};
  }

  /// Descarga e indexa offline el trimestre identificado por [quarterlyId].
  ///
  /// Actualiza [sabbathSchoolQuarterliesProvider] al finalizar y devuelve el
  /// estado resultante de la descarga.
  Future<SabbathSchoolDownloadEntry> downloadQuarterly(
    String quarterlyId,
  ) async {
    final existing = state[quarterlyId];
    if (existing != null && existing.isDownloading) {
      return existing;
    }

    final loadingEntry = SabbathSchoolDownloadEntry(
      quarterlyId: quarterlyId,
      isDownloading: true,
      isCompleted: false,
      errorMessage: null,
    );
    _setEntry(loadingEntry);

    try {
      await ref.read(appDiagnosticsProvider.future);
      await ref
          .read(sabbathSchoolBridgeProvider)
          .downloadQuarterly(quarterlyId: quarterlyId);
      await ref
          .read(sabbathSchoolQuarterliesProvider.notifier)
          .reloadAfterDownload(quarterlyId);

      final completed = SabbathSchoolDownloadEntry(
        quarterlyId: quarterlyId,
        isDownloading: false,
        isCompleted: true,
        errorMessage: null,
      );
      _setEntry(completed);
      return completed;
    } catch (error) {
      final failed = SabbathSchoolDownloadEntry(
        quarterlyId: quarterlyId,
        isDownloading: false,
        isCompleted: false,
        errorMessage: formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo descargar el trimestre para lectura offline.',
        ),
      );
      _setEntry(failed);
      return failed;
    }
  }

  void _setEntry(SabbathSchoolDownloadEntry entry) {
    if (_disposed) {
      return;
    }
    final next = Map<String, SabbathSchoolDownloadEntry>.of(state);
    next[entry.quarterlyId] = entry;
    state = Map<String, SabbathSchoolDownloadEntry>.unmodifiable(next);
  }
}

/// Provider del estado de descarga por `quarterlyId`.
final sabbathSchoolDownloadControllerProvider =
    NotifierProvider<
      SabbathSchoolDownloadController,
      Map<String, SabbathSchoolDownloadEntry>
    >(SabbathSchoolDownloadController.new);

/// Estado de navegación de un panel de Escuela Sabática.
@immutable
class PanelSabbathSchoolState {
  static const int minLessonIndex = 1;
  static const int maxLessonIndex = 13;
  static const int minDayIndex = 1;
  static const int maxDayIndex = 7;
  static const Object _unset = Object();

  /// Trimestre seleccionado (`null` delega al primer trimestre descargado o disponible).
  final String? quarterlyId;

  /// Número de lección activa (`1..13`, por defecto `1`).
  final int lessonIndex;

  /// Día activo (`1..7`, por defecto `1` = Sábado).
  final int dayIndex;

  /// Crea un estado inmutable de navegación para Escuela Sabática.
  const PanelSabbathSchoolState({
    this.quarterlyId,
    this.lessonIndex = minLessonIndex,
    this.dayIndex = minDayIndex,
  });

  /// Devuelve una copia con los campos actualizados.
  PanelSabbathSchoolState copyWith({
    Object? quarterlyId = _unset,
    int? lessonIndex,
    int? dayIndex,
  }) {
    return PanelSabbathSchoolState(
      quarterlyId: identical(quarterlyId, _unset)
          ? this.quarterlyId
          : quarterlyId as String?,
      lessonIndex: lessonIndex ?? this.lessonIndex,
      dayIndex: dayIndex ?? this.dayIndex,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PanelSabbathSchoolState &&
          runtimeType == other.runtimeType &&
          quarterlyId == other.quarterlyId &&
          lessonIndex == other.lessonIndex &&
          dayIndex == other.dayIndex;

  @override
  int get hashCode => Object.hash(quarterlyId, lessonIndex, dayIndex);

  @override
  String toString() =>
      'PanelSabbathSchoolState(quarterlyId: $quarterlyId, '
      'lessonIndex: $lessonIndex, dayIndex: $dayIndex)';
}

/// Administra el trimestre, lección y día activo de un panel de Escuela Sabática.
class PanelSabbathSchoolStateNotifier
    extends Notifier<PanelSabbathSchoolState> {
  PanelSabbathSchoolStateNotifier(this.arg);
  final String arg;

  @override
  PanelSabbathSchoolState build() {
    final initialTarget = ref.read(sabbathSchoolPanelTargetProvider(arg));
    ref.listen<SabbathSchoolPanelLocation?>(
      sabbathSchoolPanelTargetProvider(arg),
      (previous, next) {
        if (next == null || previous?.tick == next.tick) {
          return;
        }
        _applyTarget(next);
      },
    );

    if (initialTarget != null) {
      return PanelSabbathSchoolState(
        quarterlyId: initialTarget.quarterlyId,
        lessonIndex: _clampLesson(
          initialTarget.lessonIndex ?? PanelSabbathSchoolState.minLessonIndex,
        ),
        dayIndex: _clampDay(
          initialTarget.dayIndex ?? PanelSabbathSchoolState.minDayIndex,
        ),
      );
    }

    return const PanelSabbathSchoolState();
  }

  /// Selecciona un trimestre y reinicia a Lección 1, Día 1 (Sábado) si cambió.
  void selectQuarterly(String? quarterlyId) {
    final normalized = quarterlyId?.trim();
    final nextId = (normalized == null || normalized.isEmpty)
        ? null
        : normalized;
    if (nextId == state.quarterlyId) {
      return;
    }
    state = PanelSabbathSchoolState(
      quarterlyId: nextId,
      lessonIndex: PanelSabbathSchoolState.minLessonIndex,
      dayIndex: PanelSabbathSchoolState.minDayIndex,
    );
  }

  /// Selecciona la lección (`1..13`) manteniendo el día activo o reiniciando si se indica.
  void selectLesson(int lessonIndex, {int? dayIndex}) {
    final safeLesson = _clampLesson(lessonIndex);
    final safeDay = dayIndex != null ? _clampDay(dayIndex) : state.dayIndex;
    if (safeLesson == state.lessonIndex && safeDay == state.dayIndex) {
      return;
    }
    state = state.copyWith(lessonIndex: safeLesson, dayIndex: safeDay);
  }

  /// Retrocede a la lección anterior (`>= 1`).
  bool previousLesson() {
    if (state.lessonIndex <= PanelSabbathSchoolState.minLessonIndex) {
      return false;
    }
    state = state.copyWith(lessonIndex: state.lessonIndex - 1);
    return true;
  }

  /// Avanza a la lección siguiente (`<= 13`).
  bool nextLesson() {
    if (state.lessonIndex >= PanelSabbathSchoolState.maxLessonIndex) {
      return false;
    }
    state = state.copyWith(lessonIndex: state.lessonIndex + 1);
    return true;
  }

  /// Selecciona el día de la semana (`1 = Sábado .. 7 = Viernes`).
  void selectDay(int dayIndex) {
    final safeDay = _clampDay(dayIndex);
    if (safeDay == state.dayIndex) {
      return;
    }
    state = state.copyWith(dayIndex: safeDay);
  }

  /// Navega directamente a una ubicación exacta `(quarterlyId, lessonIndex, dayIndex)`.
  void openLocation(String quarterlyId, int lessonIndex, int dayIndex) {
    final cleanId = quarterlyId.trim();
    if (cleanId.isEmpty) {
      return;
    }
    state = PanelSabbathSchoolState(
      quarterlyId: cleanId,
      lessonIndex: _clampLesson(lessonIndex),
      dayIndex: _clampDay(dayIndex),
    );
  }

  void _applyTarget(SabbathSchoolPanelLocation target) {
    final cleanId = target.quarterlyId?.trim();
    state = PanelSabbathSchoolState(
      quarterlyId: (cleanId != null && cleanId.isNotEmpty)
          ? cleanId
          : state.quarterlyId,
      lessonIndex: _clampLesson(target.lessonIndex ?? state.lessonIndex),
      dayIndex: _clampDay(target.dayIndex ?? state.dayIndex),
    );
  }

  int _clampLesson(int value) => value.clamp(
    PanelSabbathSchoolState.minLessonIndex,
    PanelSabbathSchoolState.maxLessonIndex,
  );

  int _clampDay(int value) => value.clamp(
    PanelSabbathSchoolState.minDayIndex,
    PanelSabbathSchoolState.maxDayIndex,
  );
}

/// Estado de navegación de Escuela Sabática indexado por `panelId`.
final panelSabbathSchoolStateProvider =
    NotifierProvider.family<
      PanelSabbathSchoolStateNotifier,
      PanelSabbathSchoolState,
      String
    >(PanelSabbathSchoolStateNotifier.new);

/// Resuelve el trimestre efectivo para [panelId] sin mutar estado.
///
/// Prioriza `state.quarterlyId` si sigue presente en la lista; si es `null`,
/// selecciona el primer trimestre descargado o el primero disponible.
final panelEffectiveQuarterlyProvider =
    Provider.family<QuarterlySummaryDto?, String>((ref, panelId) {
      final selectedId = ref.watch(
        panelSabbathSchoolStateProvider(panelId).select((s) => s.quarterlyId),
      );
      final quarterlies = ref
          .watch(sabbathSchoolQuarterliesProvider)
          .value;
      if (quarterlies == null || quarterlies.isEmpty) {
        return null;
      }

      if (selectedId != null) {
        for (final quarterly in quarterlies) {
          if (quarterly.id == selectedId) {
            return quarterly;
          }
        }
      }

      for (final quarterly in quarterlies) {
        if (quarterly.isDownloaded) {
          return quarterly;
        }
      }
      return quarterlies.first;
    });

/// Obtiene y renderiza un día concreto de Escuela Sabática desde almacenamiento offline.
final sabbathSchoolDayLessonProvider =
    FutureProvider.family<LessonDayDto, SabbathSchoolDayKey>((ref, key) async {
      await ref.watch(appDiagnosticsProvider.future);
      return ref
          .watch(sabbathSchoolBridgeProvider)
          .getDay(
            quarterlyId: key.quarterlyId,
            lessonIndex: key.lessonIndex,
            dayIndex: key.dayIndex,
          );
    });

/// Navega al pasaje bíblico indicado por [uri] (`bible://ref/<book>/<chapter>[/<verse>]`)
/// desde un panel de Escuela Sabática hacia el [LinkSetId] activo.
///
/// - Si el panel está vinculado (`linkSetId.isLinked`), actualiza `linkSetProvider(linkSetId)`.
/// - Si está desvinculado (`LinkSetId.none`), actualiza el Link Set del primer
///   panel bíblico enlazado, o `LinkSetId.a` por defecto.
bool navigateBibleRefFromSabbathSchool(
  WidgetRef ref,
  String panelId,
  LinkSetId linkSetId,
  String uri,
) {
  final parsed = parseBibleRefUriRange(uri);
  if (parsed == null) {
    return false;
  }

  final configuredLinkSet =
      ref.read(workspacePanelByIdProvider(panelId))?.linkSetId ?? linkSetId;

  final LinkSetId targetLinkSet;
  if (configuredLinkSet.isLinked) {
    targetLinkSet = configuredLinkSet;
  } else {
    LinkSetId fallback = LinkSetId.a;
    for (final panel in ref.read(workspacePanelsProvider)) {
      if (panel.type == WorkspacePanelType.bible && panel.linkSetId.isLinked) {
        fallback = panel.linkSetId;
        break;
      }
    }
    targetLinkSet = fallback;
  }

  ref
      .read(linkSetProvider(targetLinkSet).notifier)
      .goToReference(
        bookNumber: parsed.bookNumber,
        chapter: parsed.chapter,
        verse: parsed.verseStart,
        verseEnd: parsed.verseEnd ?? parsed.verseStart,
      );
  return true;
}

/// Parsea una `locationKey` de búsqueda de Escuela Sabática (`"<lang>/<quarter>/<lesson>/<day>"`,
/// ej. `"es/2026-04/01/03"`) en sus componentes tipados.
ParsedSabbathSchoolLocation? parseSabbathSchoolLocationKey(String locationKey) {
  var trimmed = locationKey.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (trimmed.startsWith('/')) {
    trimmed = trimmed.substring(1);
  }
  if (trimmed.endsWith('/')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }

  final parts = trimmed.split('/');
  if (parts.length != 4) {
    return null;
  }

  final language = parts[0].trim().toLowerCase();
  final quarter = parts[1].trim();
  final lessonIndex = int.tryParse(parts[2].trim());
  final dayIndex = int.tryParse(parts[3].trim());

  if (language.isEmpty ||
      quarter.isEmpty ||
      lessonIndex == null ||
      lessonIndex < PanelSabbathSchoolState.minLessonIndex ||
      lessonIndex > PanelSabbathSchoolState.maxLessonIndex ||
      dayIndex == null ||
      dayIndex < PanelSabbathSchoolState.minDayIndex ||
      dayIndex > PanelSabbathSchoolState.maxDayIndex) {
    return null;
  }

  return (
    language: language,
    quarterlyId: '$language/$quarter',
    lessonIndex: lessonIndex,
    dayIndex: dayIndex,
  );
}
