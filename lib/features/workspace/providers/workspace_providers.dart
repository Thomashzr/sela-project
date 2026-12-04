import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/bible.dart' show BookInfo, VerseDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../settings/providers/settings_provider.dart';

/// Grupo de sincronización (*Link Set*) para coordinar paneles en paralelo.
enum LinkSetId {
  /// Panel independiente (sin sincronización con otros paneles).
  none,

  /// Link Set A (grupo principal por defecto).
  a,

  /// Link Set B (grupo secundario independiente).
  b,

  /// Link Set C (tercer grupo independiente).
  c;

  /// Etiqueta breve para el badge circular de 18px en la cabecera de cada panel.
  String get badgeLabel => switch (this) {
    LinkSetId.none => '—',
    LinkSetId.a => 'A',
    LinkSetId.b => 'B',
    LinkSetId.c => 'C',
  };

  /// Etiqueta legible para menús, tooltips y accesibilidad.
  String get displayLabel => switch (this) {
    LinkSetId.none => 'Sin enlace (—)',
    LinkSetId.a => 'Link Set A',
    LinkSetId.b => 'Link Set B',
    LinkSetId.c => 'Link Set C',
  };

  /// Indica si este [LinkSetId] sincroniza paneles activamente.
  bool get isLinked => this != LinkSetId.none;
}

/// Referencia bíblica compartida dentro de un [LinkSetId] o panel local.
///
/// No incluye `moduleId` para que múltiples versiones bíblicas (ej. RV1960 y NVI)
/// y comentarios (CBA/EGW) compartan libro, capítulo y versículo en paralelo.
@immutable
class LinkSetReference {
  static const int defaultBookNumber = BiblePosition.defaultBookNumber;
  static const int defaultChapter = BiblePosition.defaultChapter;
  static const int defaultVerse = 1;
  static const Object _unset = Object();

  /// Número de libro MyBible (por defecto `10`, Génesis).
  final int bookNumber;

  /// Capítulo activo (base 1).
  final int chapter;

  /// Versículo activo o inicial de un rango (`null` si solo se seleccionó capítulo).
  final int? verse;

  /// Versículo final cuando existe un rango (ej. `Jn 3:16-18`).
  final int? verseEnd;

  /// Versículo principal visible en el viewport al scrollear (sin selección activa).
  final int? viewportVerse;

  /// Etiqueta normalizada opcional (ej. `"Jn 3:16"`).
  final String? normalizedLabel;

  /// Alias explícito del versículo seleccionado (`null` cuando no hay selección).
  int? get selectedVerse => verse;

  /// Crea una referencia bíblica compartida inmutable.
  const LinkSetReference({
    this.bookNumber = defaultBookNumber,
    this.chapter = defaultChapter,
    this.verse,
    this.verseEnd,
    this.viewportVerse,
    this.normalizedLabel,
  });

  /// Versículo efectivo (`>= 1`), priorizando `selectedVerse ?? viewportVerse`
  /// con fallback a [defaultVerse] (`1`).
  int get effectiveVerse {
    if (verse != null && verse! >= 1) {
      return verse!;
    }
    if (viewportVerse != null && viewportVerse! >= 1) {
      return viewportVerse!;
    }
    return defaultVerse;
  }

  /// Crea un [LinkSetReference] a partir de una [BiblePosition].
  factory LinkSetReference.fromBiblePosition(BiblePosition position) {
    return LinkSetReference(
      bookNumber: position.bookNumber,
      chapter: position.chapter,
      verse: position.verseStart,
      verseEnd: position.verseEnd,
      viewportVerse: position.viewportVerse,
      normalizedLabel: position.normalizedLabel,
    );
  }

  /// Convierte esta referencia en una [BiblePosition] añadiendo el [moduleId] del panel.
  BiblePosition toBiblePosition({String? moduleId}) {
    return BiblePosition(
      moduleId: moduleId,
      bookNumber: bookNumber,
      chapter: chapter,
      verseStart: verse,
      verseEnd: verseEnd,
      viewportVerse: viewportVerse,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Devuelve una copia con los campos actualizados.
  ///
  /// Los parámetros anulables (`verse`, `verseEnd`, `viewportVerse`,
  /// `normalizedLabel`) aceptan explícitamente `null` para limpiar su valor.
  LinkSetReference copyWith({
    int? bookNumber,
    int? chapter,
    Object? verse = _unset,
    Object? verseEnd = _unset,
    Object? viewportVerse = _unset,
    Object? normalizedLabel = _unset,
  }) {
    return LinkSetReference(
      bookNumber: bookNumber ?? this.bookNumber,
      chapter: chapter ?? this.chapter,
      verse: identical(verse, _unset) ? this.verse : verse as int?,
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
      other is LinkSetReference &&
          runtimeType == other.runtimeType &&
          bookNumber == other.bookNumber &&
          chapter == other.chapter &&
          verse == other.verse &&
          verseEnd == other.verseEnd &&
          viewportVerse == other.viewportVerse &&
          normalizedLabel == other.normalizedLabel;

  @override
  int get hashCode => Object.hash(
    bookNumber,
    chapter,
    verse,
    verseEnd,
    viewportVerse,
    normalizedLabel,
  );

  @override
  String toString() =>
      'LinkSetReference(bookNumber: $bookNumber, chapter: $chapter, '
      'verse: $verse, verseEnd: $verseEnd, viewportVerse: $viewportVerse, '
      'normalizedLabel: $normalizedLabel)';
}

/// Administra la referencia compartida de un [LinkSetId].
///
/// Para [LinkSetId.none] devuelve siempre la referencia por defecto y las
/// mutaciones se ignoran de forma segura, ya que los paneles sin enlace usan
/// [panelLocalReferenceProvider].
class LinkSetNotifier extends Notifier<LinkSetReference> {
  LinkSetNotifier(this.arg);
  final LinkSetId arg;

  @override
  LinkSetReference build() => const LinkSetReference();

  /// Actualiza la referencia compartida del Link Set.
  void setReference(LinkSetReference reference) {
    if (!arg.isLinked) {
      return;
    }
    state = _sanitizeReference(reference);
  }

  /// Navega a una referencia específica (libro, capítulo y versículo opcional).
  void goToReference({
    required int bookNumber,
    required int chapter,
    int? verse,
    int? verseEnd,
    String? normalizedLabel,
  }) {
    setReference(
      LinkSetReference(
        bookNumber: bookNumber,
        chapter: chapter,
        verse: verse,
        verseEnd: verseEnd,
        viewportVerse: null,
        normalizedLabel: normalizedLabel,
      ),
    );
  }

  /// Selecciona libro y capítulo limpiando cualquier versículo resaltado previo.
  void selectBook(int bookNumber, {int chapter = 1}) {
    goToReference(bookNumber: bookNumber, chapter: chapter);
  }

  /// Selecciona un capítulo dentro del libro actual limpiando versículos previos.
  void selectChapter(int chapter) {
    goToReference(bookNumber: state.bookNumber, chapter: chapter);
  }

  /// Selecciona un versículo (o rango) dentro del capítulo actual.
  ///
  /// Si [verse] es `null`, limpia la selección preservando [LinkSetReference.viewportVerse].
  void selectVerse(int? verse, {int? verseEnd, String? normalizedLabel}) {
    if (!arg.isLinked) {
      return;
    }
    if (verse == null) {
      clearVerseSelection();
      return;
    }
    final safeVerse = verse < 1 ? 1 : verse;
    final safeEnd = verseEnd != null && verseEnd >= safeVerse
        ? verseEnd
        : safeVerse;
    state = state.copyWith(
      verse: safeVerse,
      verseEnd: safeEnd,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Limpia el versículo seleccionado preservando [LinkSetReference.viewportVerse].
  void clearVerseSelection() {
    if (!arg.isLinked) {
      return;
    }
    if (state.verse == null && state.verseEnd == null) {
      return;
    }
    state = state.copyWith(verse: null, verseEnd: null, normalizedLabel: null);
  }

  /// Alterna la selección de un versículo (o rango) dentro del capítulo actual.
  void toggleVerseSelection(
    int verse, {
    int? verseEnd,
    String? normalizedLabel,
  }) {
    if (!arg.isLinked) {
      return;
    }
    final safeVerse = verse < 1 ? 1 : verse;
    final safeEnd = verseEnd != null && verseEnd >= safeVerse
        ? verseEnd
        : safeVerse;
    final isSingleTap = safeEnd == safeVerse;
    final isAlreadySelectedSingle =
        state.verse == safeVerse &&
        (state.verseEnd == null || state.verseEnd == safeVerse);
    final isAlreadySelectedRange =
        !isSingleTap && state.verse == safeVerse && state.verseEnd == safeEnd;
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
    if (!arg.isLinked) {
      return;
    }
    final safeVerse = verse != null && verse < 1 ? 1 : verse;
    if (state.viewportVerse == safeVerse) {
      return;
    }
    state = state.copyWith(viewportVerse: safeVerse);
  }
}

LinkSetReference _sanitizeReference(LinkSetReference reference) {
  final safeChapter = reference.chapter < 1 ? 1 : reference.chapter;
  final safeVerse = reference.verse != null && reference.verse! < 1
      ? 1
      : reference.verse;
  final safeVerseEnd = reference.verseEnd != null && reference.verseEnd! < 1
      ? 1
      : reference.verseEnd;
  final safeViewportVerse =
      reference.viewportVerse != null && reference.viewportVerse! < 1
      ? 1
      : reference.viewportVerse;
  return reference.copyWith(
    chapter: safeChapter,
    verse: safeVerse,
    verseEnd: safeVerseEnd,
    viewportVerse: safeViewportVerse,
  );
}

/// Provider principal de sincronización entre paneles indexado por [LinkSetId].
///
/// Todos los paneles vinculados al mismo `LinkSetId` (`a`, `b`, `c`) leen y
/// publican sus cambios de pasaje aquí.
final linkSetProvider =
    NotifierProvider.family<LinkSetNotifier, LinkSetReference, LinkSetId>(
      LinkSetNotifier.new,
    );

/// Tipos de paneles soportados en el workspace multi-panel.
enum WorkspacePanelType {
  /// Lector bíblico multi-versión.
  bible,

  /// Visor de comentarios (CBA / EGW).
  commentary,

  /// Editor de notas, sermones e ilustraciones en Markdown.
  notes,

  /// Visor de documentos de biblioteca (PDF / EPUB).
  library,

  /// Lector offline de Escuela Sabática con citas bíblicas clicables.
  sabbathSchool,

  /// Explorador de versículos favoritos y resaltados por categoría.
  bookmarks,

  /// Diccionario léxico y concordancia Strong.
  dictionary;

  /// Título corto por defecto para la cabecera del panel.
  String get defaultTitle => switch (this) {
    WorkspacePanelType.bible => 'Biblia',
    WorkspacePanelType.commentary => 'Comentarios',
    WorkspacePanelType.notes => 'Notas y Sermones',
    WorkspacePanelType.library => 'Biblioteca',
    WorkspacePanelType.sabbathSchool => 'Escuela Sabática',
    WorkspacePanelType.bookmarks => 'Favoritos y Resaltados',
    WorkspacePanelType.dictionary => 'Diccionario',
  };
}

/// Ubicación objetivo solicitada externamente para un panel de Escuela Sabática.
typedef SabbathSchoolPanelLocation = ({
  String? quarterlyId,
  int? lessonIndex,
  int? dayIndex,
  int tick,
});

/// Administra solicitudes de navegación externa hacia un panel de Escuela Sabática.
class SabbathSchoolPanelTargetNotifier
    extends Notifier<SabbathSchoolPanelLocation?> {
  SabbathSchoolPanelTargetNotifier(this.arg);
  final String arg;

  @override
  SabbathSchoolPanelLocation? build() => null;

  /// Registra una nueva solicitud de ubicación e incrementa su contador `tick`.
  void setTarget({String? quarterlyId, int? lessonIndex, int? dayIndex}) {
    final nextTick = (state?.tick ?? 0) + 1;
    state = (
      quarterlyId: quarterlyId,
      lessonIndex: lessonIndex,
      dayIndex: dayIndex,
      tick: nextTick,
    );
  }
}

/// Provider de ubicación objetivo por `panelId` para `WorkspacePanelType.sabbathSchool`.
final sabbathSchoolPanelTargetProvider =
    NotifierProvider.family<
      SabbathSchoolPanelTargetNotifier,
      SabbathSchoolPanelLocation?,
      String
    >(SabbathSchoolPanelTargetNotifier.new);

/// Configuración inmutable de un panel dentro del workspace.
@immutable
class WorkspacePanelConfig {
  static const Object _unset = Object();

  /// Identificador único y estable del panel.
  final String id;

  /// Tipo de panel (`bible` o `commentary`).
  final WorkspacePanelType type;

  /// Grupo de sincronización asignado (`none`, `a`, `b`, `c`).
  final LinkSetId linkSetId;

  /// Módulo seleccionado explícitamente para este panel (`null` usa el primero disponible).
  final String? moduleId;

  /// Peso relativo (`flex`) ocupado dentro del `MultiSplitView`.
  final double weight;

  /// Crea una configuración de panel inmutable.
  const WorkspacePanelConfig({
    required this.id,
    required this.type,
    this.linkSetId = LinkSetId.a,
    this.moduleId,
    this.weight = 0.5,
  });

  /// Devuelve una copia con los campos especificados actualizados.
  WorkspacePanelConfig copyWith({
    String? id,
    WorkspacePanelType? type,
    LinkSetId? linkSetId,
    Object? moduleId = _unset,
    double? weight,
  }) {
    return WorkspacePanelConfig(
      id: id ?? this.id,
      type: type ?? this.type,
      linkSetId: linkSetId ?? this.linkSetId,
      moduleId: identical(moduleId, _unset)
          ? this.moduleId
          : moduleId as String?,
      weight: weight ?? this.weight,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspacePanelConfig &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          type == other.type &&
          linkSetId == other.linkSetId &&
          moduleId == other.moduleId &&
          weight == other.weight;

  @override
  int get hashCode => Object.hash(id, type, linkSetId, moduleId, weight);

  @override
  String toString() =>
      'WorkspacePanelConfig(id: $id, type: $type, linkSetId: $linkSetId, '
      'moduleId: $moduleId, weight: $weight)';
}

/// Administra la referencia local independiente de un panel cuando `linkSetId == LinkSetId.none`.
class PanelLocalReferenceNotifier extends Notifier<LinkSetReference> {
  PanelLocalReferenceNotifier(this.arg);
  final String arg;

  @override
  LinkSetReference build() => const LinkSetReference();

  /// Establece la referencia local del panel.
  void setReference(LinkSetReference reference) {
    state = _sanitizeReference(reference);
  }

  /// Navega a una referencia específica de forma local.
  void goToReference({
    required int bookNumber,
    required int chapter,
    int? verse,
    int? verseEnd,
    String? normalizedLabel,
  }) {
    setReference(
      LinkSetReference(
        bookNumber: bookNumber,
        chapter: chapter,
        verse: verse,
        verseEnd: verseEnd,
        viewportVerse: null,
        normalizedLabel: normalizedLabel,
      ),
    );
  }

  /// Selecciona libro y capítulo localmente limpiando versículos previos.
  void selectBook(int bookNumber, {int chapter = 1}) {
    goToReference(bookNumber: bookNumber, chapter: chapter);
  }

  /// Selecciona un capítulo localmente dentro del libro actual.
  void selectChapter(int chapter) {
    goToReference(bookNumber: state.bookNumber, chapter: chapter);
  }

  /// Selecciona un versículo localmente dentro del capítulo actual.
  ///
  /// Si [verse] es `null`, limpia la selección preservando [LinkSetReference.viewportVerse].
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
      verse: safeVerse,
      verseEnd: safeEnd,
      normalizedLabel: normalizedLabel,
    );
  }

  /// Limpia la selección local de versículo preservando [LinkSetReference.viewportVerse].
  void clearVerseSelection() {
    if (state.verse == null && state.verseEnd == null) {
      return;
    }
    state = state.copyWith(verse: null, verseEnd: null, normalizedLabel: null);
  }

  /// Alterna la selección de un versículo (o rango) localmente.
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
        state.verse == safeVerse &&
        (state.verseEnd == null || state.verseEnd == safeVerse);
    final isAlreadySelectedRange =
        !isSingleTap && state.verse == safeVerse && state.verseEnd == safeEnd;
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
}

/// Estado de posición bíblica local por `panelId` cuando el panel no está enlazado.
final panelLocalReferenceProvider =
    NotifierProvider.family<
      PanelLocalReferenceNotifier,
      LinkSetReference,
      String
    >(PanelLocalReferenceNotifier.new);

/// Administra la lista ordenada de paneles del workspace multi-panel.
class WorkspacePanelsNotifier extends Notifier<List<WorkspacePanelConfig>> {
  static const String defaultBiblePanelId = 'panel_bible_1';
  static const String defaultCommentaryPanelId = 'panel_commentary_1';

  /// Layout inicial por defecto: Biblia (62%) + Comentarios (38%) en Link Set A.
  static const List<WorkspacePanelConfig> defaultPanels = [
    WorkspacePanelConfig(
      id: defaultBiblePanelId,
      type: WorkspacePanelType.bible,
      linkSetId: LinkSetId.a,
      weight: 0.62,
    ),
    WorkspacePanelConfig(
      id: defaultCommentaryPanelId,
      type: WorkspacePanelType.commentary,
      linkSetId: LinkSetId.a,
      weight: 0.38,
    ),
  ];

  int _nextPanelSeq = 2;

  @override
  List<WorkspacePanelConfig> build() => defaultPanels;

  /// Cambia el [LinkSetId] asignado a [panelId].
  ///
  /// - Si pasa desde un Link Set activo hacia [LinkSetId.none], copia la
  ///   referencia compartida actual a [panelLocalReferenceProvider] para que
  ///   el panel conserve el pasaje donde estaba y continúe independiente.
  /// - Si pasa desde [LinkSetId.none] hacia un Link Set activo (`a`/`b`/`c`),
  ///   el panel adopta automáticamente la posición actual de ese Link Set.
  void setPanelLinkSet(String panelId, LinkSetId linkSetId) {
    final index = state.indexWhere((panel) => panel.id == panelId);
    if (index == -1) {
      return;
    }

    final current = state[index];
    if (current.linkSetId == linkSetId) {
      return;
    }

    if (current.linkSetId.isLinked && !linkSetId.isLinked) {
      final currentSharedRef = ref.read(linkSetProvider(current.linkSetId));
      ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .setReference(currentSharedRef);
    } else if (linkSetId.isLinked) {
      final targetSharedRef = ref.read(linkSetProvider(linkSetId));
      ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .setReference(targetSharedRef);
    }

    final updated = List<WorkspacePanelConfig>.of(state);
    updated[index] = current.copyWith(linkSetId: linkSetId);
    state = List<WorkspacePanelConfig>.unmodifiable(updated);
  }

  /// Asigna un `moduleId` específico a [panelId] sin afectar otros paneles.
  void setPanelModule(String panelId, String? moduleId) {
    final index = state.indexWhere((panel) => panel.id == panelId);
    if (index == -1) {
      return;
    }

    final current = state[index];
    if (current.moduleId == moduleId) {
      return;
    }

    final updated = List<WorkspacePanelConfig>.of(state);
    updated[index] = current.copyWith(moduleId: moduleId);
    state = List<WorkspacePanelConfig>.unmodifiable(updated);
  }

  /// Agrega un nuevo panel al final del workspace recalculando pesos de forma balanceada.
  WorkspacePanelConfig addPanel(
    WorkspacePanelType type, {
    LinkSetId linkSetId = LinkSetId.a,
    String? moduleId,
  }) {
    final id = _generatePanelId(type);
    final newCount = state.length + 1;
    final newPanelWeight = 1.0 / newCount;
    final scaleExisting = 1.0 - newPanelWeight;

    final existingTotal = state.fold<double>(
      0,
      (sum, panel) => sum + (panel.weight > 0 ? panel.weight : 0),
    );

    final updated = <WorkspacePanelConfig>[
      for (final panel in state)
        panel.copyWith(
          weight: existingTotal > 0
              ? (panel.weight / existingTotal) * scaleExisting
              : scaleExisting / state.length,
        ),
    ];

    final created = WorkspacePanelConfig(
      id: id,
      type: type,
      linkSetId: linkSetId,
      moduleId: moduleId,
      weight: newPanelWeight,
    );
    updated.add(created);

    state = List<WorkspacePanelConfig>.unmodifiable(updated);
    return created;
  }

  /// Devuelve el panel de Notas y Sermones existente o crea uno nuevo si no hay ninguno abierto.
  WorkspacePanelConfig openOrFocusNotesPanel({
    LinkSetId linkSetId = LinkSetId.a,
  }) {
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.notes) {
        return panel;
      }
    }
    return addPanel(WorkspacePanelType.notes, linkSetId: linkSetId);
  }

  /// Devuelve un panel de Biblioteca existente (actualizando su `moduleId` si
  /// se especifica) o crea uno nuevo si no hay ninguno abierto.
  WorkspacePanelConfig openOrFocusLibraryPanel({
    String? moduleId,
    LinkSetId linkSetId = LinkSetId.a,
  }) {
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.library &&
          (moduleId == null || panel.moduleId == moduleId)) {
        return panel;
      }
    }
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.library) {
        if (moduleId != null) {
          setPanelModule(panel.id, moduleId);
          return panel.copyWith(moduleId: moduleId);
        }
        return panel;
      }
    }
    return addPanel(
      WorkspacePanelType.library,
      linkSetId: linkSetId,
      moduleId: moduleId,
    );
  }

  /// Devuelve un panel de Escuela Sabática existente (enfocando o actualizando
  /// su trimestre/lección/día si se especifican) o crea uno nuevo si no hay ninguno abierto.
  WorkspacePanelConfig openOrFocusSabbathSchoolPanel({
    String? quarterlyId,
    int? lessonIndex,
    int? dayIndex,
    LinkSetId linkSetId = LinkSetId.a,
  }) {
    WorkspacePanelConfig? target;
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.sabbathSchool &&
          (quarterlyId == null || panel.moduleId == quarterlyId)) {
        target = panel;
        break;
      }
    }
    if (target == null) {
      for (final panel in state) {
        if (panel.type == WorkspacePanelType.sabbathSchool) {
          if (quarterlyId != null) {
            setPanelModule(panel.id, quarterlyId);
            target = panel.copyWith(moduleId: quarterlyId);
          } else {
            target = panel;
          }
          break;
        }
      }
    }
    target ??= addPanel(
      WorkspacePanelType.sabbathSchool,
      linkSetId: linkSetId,
      moduleId: quarterlyId,
    );

    if (quarterlyId != null || lessonIndex != null || dayIndex != null) {
      ref
          .read(sabbathSchoolPanelTargetProvider(target.id).notifier)
          .setTarget(
            quarterlyId: quarterlyId,
            lessonIndex: lessonIndex,
            dayIndex: dayIndex,
          );
    }
    return target;
  }

  /// Devuelve un panel de Favoritos y Resaltados existente o crea uno nuevo.
  WorkspacePanelConfig openOrFocusBookmarksPanel({
    LinkSetId linkSetId = LinkSetId.a,
  }) {
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.bookmarks) {
        return panel;
      }
    }
    return addPanel(WorkspacePanelType.bookmarks, linkSetId: linkSetId);
  }

  /// Devuelve un panel de Diccionario existente o crea uno nuevo si no hay ninguno visible.
  WorkspacePanelConfig openOrFocusDictionaryPanel({
    String? moduleId,
    LinkSetId linkSetId = LinkSetId.a,
  }) {
    for (final panel in state) {
      if (panel.type == WorkspacePanelType.dictionary) {
        if (moduleId != null && panel.moduleId != moduleId) {
          setPanelModule(panel.id, moduleId);
          return panel.copyWith(moduleId: moduleId);
        }
        return panel;
      }
    }
    return addPanel(
      WorkspacePanelType.dictionary,
      linkSetId: linkSetId,
      moduleId: moduleId,
    );
  }

  /// Cierra un panel por su [panelId], garantizando que siempre quede al menos 1 panel.
  ///
  /// Devuelve `true` si el panel fue removido, o `false` si no existía o era el último.
  bool removePanel(String panelId) {
    if (state.length <= 1) {
      return false;
    }
    final index = state.indexWhere((panel) => panel.id == panelId);
    if (index == -1) {
      return false;
    }

    final remaining = List<WorkspacePanelConfig>.of(state)..removeAt(index);
    state = List<WorkspacePanelConfig>.unmodifiable(
      _normalizeWeights(remaining),
    );
    ref.invalidate(panelLocalReferenceProvider(panelId));
    ref.invalidate(sabbathSchoolPanelTargetProvider(panelId));
    return true;
  }

  /// Actualiza los pesos relativos de los paneles a partir de un mapa `panelId -> weight`.
  ///
  /// Los pesos positivos se normalizan para sumar `1.0`.
  void updatePanelWeights(Map<String, double> weightsByPanelId) {
    if (state.isEmpty || weightsByPanelId.isEmpty) {
      return;
    }

    final updated = <WorkspacePanelConfig>[
      for (final panel in state)
        panel.copyWith(
          weight:
              (weightsByPanelId[panel.id] != null &&
                  weightsByPanelId[panel.id]!.isFinite &&
                  weightsByPanelId[panel.id]! > 0)
              ? weightsByPanelId[panel.id]!
              : panel.weight,
        ),
    ];

    state = List<WorkspacePanelConfig>.unmodifiable(_normalizeWeights(updated));
  }

  /// Restablece el workspace al layout inicial por defecto.
  void resetLayout() {
    state = defaultPanels;
  }

  String _generatePanelId(WorkspacePanelType type) {
    final prefix = switch (type) {
      WorkspacePanelType.bible => 'panel_bible',
      WorkspacePanelType.commentary => 'panel_commentary',
      WorkspacePanelType.notes => 'panel_notes',
      WorkspacePanelType.library => 'panel_library',
      WorkspacePanelType.sabbathSchool => 'panel_sabbath_school',
      WorkspacePanelType.bookmarks => 'panel_bookmarks',
      WorkspacePanelType.dictionary => 'panel_dictionary',
    };
    while (true) {
      final candidate = '${prefix}_$_nextPanelSeq';
      _nextPanelSeq += 1;
      if (!state.any((panel) => panel.id == candidate)) {
        return candidate;
      }
    }
  }

  List<WorkspacePanelConfig> _normalizeWeights(
    List<WorkspacePanelConfig> panels,
  ) {
    if (panels.isEmpty) {
      return panels;
    }
    final total = panels.fold<double>(
      0,
      (sum, panel) => sum + (panel.weight > 0 ? panel.weight : 0),
    );
    if (total <= 0) {
      final equalWeight = 1.0 / panels.length;
      return panels.map((p) => p.copyWith(weight: equalWeight)).toList();
    }
    return panels.map((p) => p.copyWith(weight: p.weight / total)).toList();
  }
}

/// Provider de la lista de paneles abiertos en el workspace.
final workspacePanelsProvider =
    NotifierProvider<WorkspacePanelsNotifier, List<WorkspacePanelConfig>>(
      WorkspacePanelsNotifier.new,
    );

/// Busca la configuración de un panel específico minimizando rebuilds.
final workspacePanelByIdProvider =
    Provider.family<WorkspacePanelConfig?, String>((ref, panelId) {
      return ref.watch(
        workspacePanelsProvider.select((panels) {
          for (final panel in panels) {
            if (panel.id == panelId) {
              return panel;
            }
          }
          return null;
        }),
      );
    });

/// Referencia bíblica efectiva de un panel según su [LinkSetId].
///
/// - Si el panel tiene `linkSetId != LinkSetId.none`, observa [linkSetProvider].
/// - Si el panel tiene `linkSetId == LinkSetId.none`, observa [panelLocalReferenceProvider].
final panelReferenceProvider = Provider.family<LinkSetReference, String>((
  ref,
  panelId,
) {
  final linkSetId = ref.watch(
    workspacePanelByIdProvider(panelId)
        .select((panel) => panel?.linkSetId ?? LinkSetId.none),
  );
  if (linkSetId.isLinked) {
    return ref.watch(linkSetProvider(linkSetId));
  }
  return ref.watch(panelLocalReferenceProvider(panelId));
});

/// Posición bíblica completa de un panel (combina `panel.moduleId` + referencia efectiva).
final panelBiblePositionProvider = Provider.family<BiblePosition, String>((
  ref,
  panelId,
) {
  final moduleId = ref.watch(
    workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
  );
  final reference = ref.watch(panelReferenceProvider(panelId));
  return reference.toBiblePosition(moduleId: moduleId);
});

/// Resuelve el `moduleId` bíblico efectivo para un panel específico sin mutar estado.
final panelEffectiveModuleIdProvider = Provider.family<String?, String>((
  ref,
  panelId,
) {
  final selectedModuleId = ref.watch(
    workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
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

Future<String?> _resolvePanelEffectiveModuleId(Ref ref, String panelId) async {
  await ref.watch(appDiagnosticsProvider.future);
  final selectedModuleId = ref.watch(
    workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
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

/// Lista los libros del módulo bíblico efectivo para [panelId].
final panelBibleBooksProvider = FutureProvider.family<List<BookInfo>, String>((
  ref,
  panelId,
) async {
  final moduleId = await _resolvePanelEffectiveModuleId(ref, panelId);
  if (moduleId == null) {
    return const [];
  }
  return ref.watch(bibleBooksByModuleProvider(moduleId).future);
});

/// Carga los versículos del capítulo activo para [panelId].
///
/// Usa `.select(...)` sobre `(bookNumber, chapter)` para evitar recargas FFI
/// cuando solo cambia el versículo seleccionado.
final panelCurrentChapterProvider =
    FutureProvider.family<List<VerseDto>, String>((ref, panelId) async {
      final moduleId = await _resolvePanelEffectiveModuleId(ref, panelId);
      if (moduleId == null) {
        return const [];
      }

      final (bookNumber, chapter) = ref.watch(
        panelReferenceProvider(panelId)
            .select((reference) => (reference.bookNumber, reference.chapter)),
      );

      return ref.watch(
        bibleChapterByKeyProvider((
          moduleId: moduleId,
          bookNumber: bookNumber,
          chapter: chapter,
        )).future,
      );
    });

/// Controlador de navegación bíblica acotado a un panel específico del workspace.
///
/// Enruta todas las mutaciones de libro/capítulo/versículo hacia [linkSetProvider]
/// cuando el panel está vinculado, o hacia [panelLocalReferenceProvider] cuando
/// el panel tiene [LinkSetId.none].
class PanelNavigationController {
  final Ref _ref;
  final String panelId;

  const PanelNavigationController(this._ref, this.panelId);

  LinkSetId get _linkSetId =>
      _ref.read(workspacePanelByIdProvider(panelId))?.linkSetId ??
      LinkSetId.none;

  LinkSetReference get currentReference =>
      _ref.read(panelReferenceProvider(panelId));

  /// Cambia únicamente la versión/módulo de este panel sin afectar otros paneles.
  void selectModule(String moduleId) {
    _ref
        .read(workspacePanelsProvider.notifier)
        .setPanelModule(panelId, moduleId);
  }

  /// Selecciona un libro y capítulo limpiando versículos resaltados previos.
  void selectBook(int bookNumber, {int chapter = 1}) {
    goToReference(bookNumber: bookNumber, chapter: chapter);
  }

  /// Selecciona un capítulo dentro del libro actual limpiando versículos previos.
  void selectChapter(int chapter) {
    goToReference(bookNumber: currentReference.bookNumber, chapter: chapter);
  }

  /// Selecciona un versículo (o rango) dentro del capítulo actual.
  ///
  /// Si [verse] es `null`, limpia la selección preservando `viewportVerse`.
  void selectVerse(int? verse, {int? verseEnd, String? normalizedLabel}) {
    final linkSetId = _linkSetId;
    if (linkSetId.isLinked) {
      _ref
          .read(linkSetProvider(linkSetId).notifier)
          .selectVerse(
            verse,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    } else {
      _ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .selectVerse(
            verse,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    }
  }

  /// Limpia la selección explícita de versículo preservando `viewportVerse`.
  void clearVerseSelection() {
    final linkSetId = _linkSetId;
    if (linkSetId.isLinked) {
      _ref.read(linkSetProvider(linkSetId).notifier).clearVerseSelection();
    } else {
      _ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .clearVerseSelection();
    }
  }

  /// Alterna la selección de un versículo (o rango) dentro del capítulo actual.
  void toggleVerseSelection(
    int verse, {
    int? verseEnd,
    String? normalizedLabel,
  }) {
    final linkSetId = _linkSetId;
    if (linkSetId.isLinked) {
      _ref
          .read(linkSetProvider(linkSetId).notifier)
          .toggleVerseSelection(
            verse,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    } else {
      _ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .toggleVerseSelection(
            verse,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    }
  }

  /// Actualiza el versículo principal visible en el viewport sin alterar la selección.
  void setViewportVerse(int? verse) {
    final linkSetId = _linkSetId;
    if (linkSetId.isLinked) {
      _ref.read(linkSetProvider(linkSetId).notifier).setViewportVerse(verse);
    } else {
      _ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .setViewportVerse(verse);
    }
  }

  /// Navega directamente a una referencia completa (libro, capítulo, versículo opcional).
  void goToReference({
    required int bookNumber,
    required int chapter,
    int? verseStart,
    int? verseEnd,
    String? normalizedLabel,
  }) {
    final linkSetId = _linkSetId;
    if (linkSetId.isLinked) {
      _ref
          .read(linkSetProvider(linkSetId).notifier)
          .goToReference(
            bookNumber: bookNumber,
            chapter: chapter,
            verse: verseStart,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    } else {
      _ref
          .read(panelLocalReferenceProvider(panelId).notifier)
          .goToReference(
            bookNumber: bookNumber,
            chapter: chapter,
            verse: verseStart,
            verseEnd: verseEnd,
            normalizedLabel: normalizedLabel,
          );
    }
  }

  /// Parsea una cita en español (ej. `"Jn 3:16"`) y navega a ella en el Link Set del panel.
  JumpToQueryResult jumpToQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const JumpToQueryResult.failure(
        'Ingresá una referencia bíblica (ej. Jn 3:16).',
      );
    }

    try {
      final parsed = _ref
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
  bool previousChapter(List<BookInfo> books) {
    final current = currentReference;
    final target = computePreviousChapterTarget(
      books: books,
      currentBookNumber: current.bookNumber,
      currentChapter: current.chapter,
    );
    if (target == null) {
      return false;
    }
    selectBook(target.bookNumber, chapter: target.chapter);
    return true;
  }

  /// Avanza al capítulo siguiente o al capítulo 1 del siguiente libro.
  bool nextChapter(List<BookInfo> books) {
    final current = currentReference;
    final target = computeNextChapterTarget(
      books: books,
      currentBookNumber: current.bookNumber,
      currentChapter: current.chapter,
    );
    if (target == null) {
      return false;
    }
    selectBook(target.bookNumber, chapter: target.chapter);
    return true;
  }
}

/// Provider del controlador de navegación por `panelId`.
final panelNavigationControllerProvider =
    Provider.family<PanelNavigationController, String>(
      PanelNavigationController.new,
    );

/// Resuelve el [LinkSetId] activo del primer panel bíblico vinculado dentro de [panels], o `LinkSetId.a`.
LinkSetId resolveActiveBibleLinkSetFromPanels(
  List<WorkspacePanelConfig> panels,
) {
  for (final panel in panels) {
    if (panel.type == WorkspacePanelType.bible && panel.linkSetId.isLinked) {
      return panel.linkSetId;
    }
  }
  return LinkSetId.a;
}

/// Resuelve el [LinkSetId] activo del primer panel bíblico vinculado, o `LinkSetId.a`.
LinkSetId resolveActiveBibleLinkSet(Ref ref) =>
    resolveActiveBibleLinkSetFromPanels(ref.read(workspacePanelsProvider));
