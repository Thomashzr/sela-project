import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/notes.dart' as notes_api;
import '../../../src/rust/api/notes.dart'
    show BacklinkDto, CitationResolutionDto, NoteDetailDto, NoteSummaryDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../settings/providers/settings_provider.dart';

/// Firma de función para listar notas indexadas en `user_data.sqlite3`.
typedef ListNotesFn = Future<List<NoteSummaryDto>> Function({String? noteType});

/// Firma de función para leer el detalle completo de una nota Markdown.
typedef ReadNoteFn = Future<NoteDetailDto> Function({required String noteId});

/// Firma de función para guardar (crear o actualizar) una nota Markdown.
typedef SaveNoteFn = Future<NoteSummaryDto> Function({
  String? noteId,
  required String title,
  required String noteType,
  required List<String> tags,
  required String markdownBody,
});

/// Firma de función para obtener backlinks de un versículo bíblico.
typedef GetBacklinksForVerseFn = Future<List<BacklinkDto>> Function({
  required int bookNumber,
  required int chapter,
  required int verse,
});

/// Firma de función para resolver comandos slash (`/jn 3:16`, `/cba ...`, `/egw ...`).
typedef ResolveCitationCommandFn = Future<CitationResolutionDto> Function({
  required String command,
  required String defaultBibleId,
});

/// Clave inmutable para consultar backlinks por versículo.
typedef VerseBacklinksKey = ({int bookNumber, int chapter, int verse});

/// Tipos soportados de documentos en el editor de Sela.
abstract final class NoteTypes {
  static const String sermon = 'sermon';
  static const String note = 'note';
  static const String illustration = 'illustration';

  static const List<String> values = <String>[sermon, note, illustration];

  /// Normaliza un `noteType` recibido desde disco o UI a uno de los tipos válidos.
  static String normalize(String raw) {
    final normalized = raw.trim().toLowerCase();
    return switch (normalized) {
      sermon => sermon,
      note => note,
      illustration => illustration,
      _ => sermon,
    };
  }

  /// Etiqueta legible en español para chips, filtros y cabeceras.
  static String label(String noteType) => switch (noteType) {
    sermon => 'Sermón',
    note => 'Nota',
    illustration => 'Ilustración',
    _ => 'Sermón',
  };
}

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/notes.dart`.
///
/// Permite sobrescribir el acceso al puente Rust en `flutter test` sin requerir
/// la biblioteca nativa compilada.
class NotesBridgeClient {
  /// Lista las notas indexadas, filtrando opcionalmente por `noteType`.
  final ListNotesFn listNotes;

  /// Lee una nota completa (metadatos + cuerpo Markdown).
  final ReadNoteFn readNote;

  /// Guarda una nota en disco de forma atómica e indexa backlinks y FTS5.
  final SaveNoteFn saveNote;

  /// Obtiene las notas/sermones que citan un versículo bíblico.
  final GetBacklinksForVerseFn getBacklinksForVerse;

  /// Resuelve un comando slash de cita bíblica o de comentario a Markdown.
  final ResolveCitationCommandFn resolveCitationCommand;

  /// Crea un cliente FFI que delega por defecto en `lib/src/rust/api/notes.dart`.
  const NotesBridgeClient({
    this.listNotes = notes_api.listNotes,
    this.readNote = notes_api.readNote,
    this.saveNote = notes_api.saveNote,
    this.getBacklinksForVerse = notes_api.getBacklinksForVerse,
    this.resolveCitationCommand = notes_api.resolveCitationCommand,
  });
}

/// Provider del cliente FFI de notas, sermones y backlinks.
final notesBridgeProvider = Provider<NotesBridgeClient>(
  (ref) => const NotesBridgeClient(),
);

/// Administra el filtro activo por tipo de nota (`null` = todos).
class NotesTypeFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  /// Establece el filtro por tipo (`null`, `'sermon'`, `'note'`, `'illustration'`).
  void setFilter(String? noteType) {
    if (noteType == null || noteType.trim().isEmpty) {
      state = null;
      return;
    }
    state = NoteTypes.normalize(noteType);
  }
}

/// Filtro activo en el selector de notas (`null` significa "Todos").
final notesTypeFilterProvider =
    NotifierProvider<NotesTypeFilterNotifier, String?>(
      NotesTypeFilterNotifier.new,
    );

/// Lista reactiva de notas filtrada por [notesTypeFilterProvider].
final notesListProvider = FutureProvider<List<NoteSummaryDto>>((ref) async {
  await ref.watch(appDiagnosticsProvider.future);
  final noteType = ref.watch(notesTypeFilterProvider);
  final bridge = ref.watch(notesBridgeProvider);
  return bridge.listNotes(noteType: noteType);
});

/// Administra el identificador de la nota actualmente abierta o guardada.
class ActiveNoteIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  /// Actualiza el identificador de la nota activa (`null` para borrador nuevo).
  void setActiveNoteId(String? noteId) {
    state = noteId;
  }
}

/// Identificador de la nota abierta actualmente en el editor.
final activeNoteIdProvider = NotifierProvider<ActiveNoteIdNotifier, String?>(
  ActiveNoteIdNotifier.new,
);

/// Contador monotónico que se incrementa tras cada guardado exitoso de notas.
///
/// Permite que los paneles de backlinks se refresquen automáticamente sin
/// acoplar el editor al árbol de widgets de otros paneles.
class BacklinksRefreshVersionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  /// Incrementa la versión para invalidar lectores de backlinks.
  void bump() {
    state += 1;
  }
}

/// Versión de refresco para los *backlinks* de versículos.
final backlinksRefreshVersionProvider =
    NotifierProvider<BacklinksRefreshVersionNotifier, int>(
      BacklinksRefreshVersionNotifier.new,
    );

/// Obtiene los *backlinks* (notas y sermones que citan un versículo) escuchando
/// [backlinksRefreshVersionProvider] para refrescar tras cada guardado.
final verseBacklinksProvider =
    FutureProvider.family<List<BacklinkDto>, VerseBacklinksKey>((
      ref,
      key,
    ) async {
      await ref.watch(appDiagnosticsProvider.future);
      ref.watch(backlinksRefreshVersionProvider);
      return ref
          .watch(notesBridgeProvider)
          .getBacklinksForVerse(
            bookNumber: key.bookNumber,
            chapter: key.chapter,
            verse: key.verse,
          );
    });

/// Estado de persistencia del editor de notas y sermones.
enum NoteSaveStatus {
  /// Sin cambios locales pendientes (borrador vacío o inicial).
  idle,

  /// Existen ediciones locales pendientes del auto-guardado.
  dirty,

  /// Guardado atómico en curso contra Rust.
  saving,

  /// Última versión guardada correctamente en disco.
  saved,

  /// Ocurrió un error al cargar o guardar la nota.
  error,
}

/// Estado inmutable de la nota abierta en el editor Markdown.
@immutable
class NoteEditorState {
  static const Object _unset = Object();

  /// Identificador de la nota en disco (`null` si aún no se guardó).
  final String? noteId;

  /// Título editable de la nota o sermón.
  final String title;

  /// Tipo de documento (`'sermon'`, `'note'` o `'illustration'`).
  final String noteType;

  /// Etiquetas normalizadas asociadas a la nota.
  final List<String> tags;

  /// Cuerpo Markdown sin frontmatter YAML.
  final String markdownBody;

  /// Revisión de carga del documento.
  ///
  /// Se incrementa únicamente al abrir una nota desde disco o crear una nueva,
  /// permitiendo que la UI recree `EditorState` solo cuando cambia el documento
  /// y no en cada pulsación de tecla ni tras el auto-guardado.
  final int revision;

  /// Indica si se está cargando una nota existente desde disco.
  final bool isLoading;

  /// Estado actual del ciclo de auto-guardado.
  final NoteSaveStatus saveStatus;

  /// Mensaje de error legible en caso de fallo de carga o guardado.
  final String? errorMessage;

  /// Marca de tiempo de la última actualización devuelta por Rust.
  final String? updatedAt;

  /// Crea un estado inmutable del editor de notas.
  const NoteEditorState({
    this.noteId,
    this.title = '',
    this.noteType = NoteTypes.sermon,
    this.tags = const <String>[],
    this.markdownBody = '',
    this.revision = 0,
    this.isLoading = false,
    this.saveStatus = NoteSaveStatus.idle,
    this.errorMessage,
    this.updatedAt,
  });

  /// Indica si la nota aún no tiene contenido ni identificador en disco.
  bool get isBlankDraft =>
      noteId == null &&
      title.trim().isEmpty &&
      markdownBody.trim().isEmpty &&
      tags.isEmpty;

  /// Devuelve una copia con los campos especificados actualizados.
  NoteEditorState copyWith({
    Object? noteId = _unset,
    String? title,
    String? noteType,
    List<String>? tags,
    String? markdownBody,
    int? revision,
    bool? isLoading,
    NoteSaveStatus? saveStatus,
    Object? errorMessage = _unset,
    Object? updatedAt = _unset,
  }) {
    return NoteEditorState(
      noteId: identical(noteId, _unset) ? this.noteId : noteId as String?,
      title: title ?? this.title,
      noteType: noteType ?? this.noteType,
      tags: tags != null ? List<String>.unmodifiable(tags) : this.tags,
      markdownBody: markdownBody ?? this.markdownBody,
      revision: revision ?? this.revision,
      isLoading: isLoading ?? this.isLoading,
      saveStatus: saveStatus ?? this.saveStatus,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      updatedAt: identical(updatedAt, _unset)
          ? this.updatedAt
          : updatedAt as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NoteEditorState &&
          runtimeType == other.runtimeType &&
          noteId == other.noteId &&
          title == other.title &&
          noteType == other.noteType &&
          listEquals(tags, other.tags) &&
          markdownBody == other.markdownBody &&
          revision == other.revision &&
          isLoading == other.isLoading &&
          saveStatus == other.saveStatus &&
          errorMessage == other.errorMessage &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    noteId,
    title,
    noteType,
    Object.hashAll(tags),
    markdownBody,
    revision,
    isLoading,
    saveStatus,
    errorMessage,
    updatedAt,
  );
}

/// Controlador principal del editor de notas y sermones con auto-guardado (debounce `800ms`).
class NoteEditorController extends Notifier<NoteEditorState> {
  /// Espera de inactividad antes de persistir cambios automáticamente.
  static const Duration autoSaveDebounce = Duration(milliseconds: 800);

  Timer? _debounceTimer;
  Future<NoteSummaryDto?>? _inFlightSave;
  bool _disposed = false;
  bool _hasPendingChanges = false;
  bool _dirtyWhileSaving = false;
  int _loadToken = 0;

  @override
  NoteEditorState build() {
    _disposed = false;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _inFlightSave = null;
    _hasPendingChanges = false;
    _dirtyWhileSaving = false;
    _loadToken = 0;

    ref.onDispose(() {
      _disposed = true;
      _debounceTimer?.cancel();
      _debounceTimer = null;
    });

    return const NoteEditorState();
  }

  /// Crea un borrador nuevo haciendo flush seguro de cambios pendientes antes de limpiar.
  Future<void> createNewNote({String noteType = NoteTypes.sermon}) async {
    await _flushPendingChanges();
    if (_disposed) {
      return;
    }

    _debounceTimer?.cancel();
    _debounceTimer = null;
    _hasPendingChanges = false;
    _dirtyWhileSaving = false;
    _loadToken += 1;

    final normalizedType = NoteTypes.normalize(noteType);
    state = NoteEditorState(
      noteType: normalizedType,
      revision: state.revision + 1,
      saveStatus: NoteSaveStatus.idle,
    );
    ref.read(activeNoteIdProvider.notifier).setActiveNoteId(null);
  }

  /// Crea una nota nueva pre-vinculada a un versículo bíblico con cita Markdown navegable.
  Future<NoteSummaryDto?> createNoteForVerse({
    required int bookNumber,
    required int chapter,
    required int verse,
    required String referenceLabel,
    required String verseText,
    String? moduleShortName,
  }) async {
    await createNewNote(noteType: NoteTypes.note);
    if (_disposed) {
      return null;
    }

    final cleanLabel = referenceLabel.trim().isEmpty
        ? 'Libro $bookNumber $chapter:$verse'
        : referenceLabel.trim();
    final shortSuffix =
        (moduleShortName != null && moduleShortName.trim().isNotEmpty)
        ? ' (${moduleShortName.trim()})'
        : '';
    final uri = 'bible://ref/$bookNumber/$chapter/$verse';
    final cleanText = verseText.trim();
    final markdown = cleanText.isEmpty
        ? '> **[$cleanLabel$shortSuffix]($uri)**\n\n'
        : '> **[$cleanLabel$shortSuffix]($uri)**\n> $cleanText\n\n';

    state = state.copyWith(
      title: 'Nota · $cleanLabel',
      noteType: NoteTypes.note,
      markdownBody: markdown,
      revision: state.revision + 1,
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    return saveNow();
  }

  /// Abre una nota existente desde disco, guardando cambios pendientes de la nota previa.
  Future<void> openNote(String noteId) async {
    final trimmedId = noteId.trim();
    if (trimmedId.isEmpty) {
      return;
    }

    if (state.noteId != trimmedId) {
      await _flushPendingChanges();
      if (_disposed) {
        return;
      }
    }

    _debounceTimer?.cancel();
    _debounceTimer = null;
    _hasPendingChanges = false;
    _dirtyWhileSaving = false;

    final token = ++_loadToken;
    state = state.copyWith(isLoading: true, errorMessage: null);

    try {
      await ref.read(appDiagnosticsProvider.future);
      final detail = await ref
          .read(notesBridgeProvider)
          .readNote(noteId: trimmedId);
      if (_disposed || token != _loadToken) {
        return;
      }

      state = NoteEditorState(
        noteId: detail.summary.id,
        title: detail.summary.title,
        noteType: NoteTypes.normalize(detail.summary.noteType),
        tags: List<String>.unmodifiable(detail.summary.tags),
        markdownBody: detail.markdownBody,
        revision: state.revision + 1,
        isLoading: false,
        saveStatus: NoteSaveStatus.saved,
        errorMessage: null,
        updatedAt: detail.summary.updatedAt,
      );
      ref
          .read(activeNoteIdProvider.notifier)
          .setActiveNoteId(detail.summary.id);
    } catch (error) {
      if (_disposed || token != _loadToken) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        saveStatus: NoteSaveStatus.error,
        errorMessage: formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo abrir la nota seleccionada.',
        ),
      );
    }
  }

  /// Actualiza el título local y programa el auto-guardado.
  void updateTitle(String title) {
    if (title == state.title) {
      return;
    }
    state = state.copyWith(
      title: title,
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    _scheduleAutoSave();
  }

  /// Actualiza el tipo de documento (`'sermon'`, `'note'`, `'illustration'`).
  void updateNoteType(String noteType) {
    final normalized = NoteTypes.normalize(noteType);
    if (normalized == state.noteType) {
      return;
    }
    state = state.copyWith(
      noteType: normalized,
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    _scheduleAutoSave();
  }

  /// Agrega una etiqueta normalizada (sin duplicados) y programa el auto-guardado.
  void addTag(String rawTag) {
    final cleaned = rawTag
        .trim()
        .replaceFirst(RegExp(r'^#+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) {
      return;
    }

    final alreadyExists = state.tags.any(
      (existing) => existing.toLowerCase() == cleaned.toLowerCase(),
    );
    if (alreadyExists) {
      return;
    }

    state = state.copyWith(
      tags: <String>[...state.tags, cleaned],
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    _scheduleAutoSave();
  }

  /// Elimina una etiqueta existente y programa el auto-guardado.
  void removeTag(String tag) {
    if (!state.tags.contains(tag)) {
      return;
    }
    state = state.copyWith(
      tags: state.tags.where((item) => item != tag).toList(growable: false),
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    _scheduleAutoSave();
  }

  /// Actualiza el cuerpo Markdown desde el editor y programa el auto-guardado.
  void updateMarkdownBody(String markdownBody) {
    if (markdownBody == state.markdownBody) {
      return;
    }
    state = state.copyWith(
      markdownBody: markdownBody,
      saveStatus: NoteSaveStatus.dirty,
      errorMessage: null,
    );
    _scheduleAutoSave();
  }

  /// Persiste inmediatamente el estado actual de la nota en Rust.
  Future<NoteSummaryDto?> saveNow() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;

    if (_disposed) {
      return null;
    }

    if (_inFlightSave != null) {
      await _inFlightSave;
      _debounceTimer?.cancel();
      _debounceTimer = null;
      if (_disposed || (!_hasPendingChanges && !_dirtyWhileSaving)) {
        return null;
      }
    }

    if (state.isBlankDraft) {
      _hasPendingChanges = false;
      _dirtyWhileSaving = false;
      if (state.saveStatus != NoteSaveStatus.idle) {
        state = state.copyWith(
          saveStatus: NoteSaveStatus.idle,
          errorMessage: null,
        );
      }
      return null;
    }

    final snapshot = state;
    final effectiveTitle = snapshot.title.trim().isEmpty
        ? 'Sin título'
        : snapshot.title.trim();

    _hasPendingChanges = false;
    _dirtyWhileSaving = false;
    state = state.copyWith(
      saveStatus: NoteSaveStatus.saving,
      errorMessage: null,
    );

    final saveFuture = _executeSave(
      snapshot: snapshot,
      effectiveTitle: effectiveTitle,
    );
    _inFlightSave = saveFuture;

    try {
      return await saveFuture;
    } finally {
      if (identical(_inFlightSave, saveFuture)) {
        _inFlightSave = null;
      }
    }
  }

  /// Resuelve un comando slash (`/jn 3:16`, `/rv1909 jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`).
  Future<CitationResolutionDto> resolveSlashCommand(String command) async {
    final trimmed = command.trim();
    await ref.read(appDiagnosticsProvider.future);
    final defaultBibleId = await _resolveDefaultBibleId();
    return ref
        .read(notesBridgeProvider)
        .resolveCitationCommand(
          command: trimmed,
          defaultBibleId: defaultBibleId,
        );
  }

  Future<String> _resolveDefaultBibleId() async {
    final preferredId = ref.read(settingsProvider).defaultBibleId;
    final cached = ref.read(bibleModulesProvider).value;
    if (cached != null) {
      return pickPreferredBibleModuleId(cached, defaultBibleId: preferredId) ??
          '';
    }
    try {
      final modules = await ref.read(bibleModulesProvider.future);
      return pickPreferredBibleModuleId(
            modules,
            defaultBibleId: preferredId,
          ) ??
          '';
    } catch (_) {
      return '';
    }
  }

  void _scheduleAutoSave() {
    _debounceTimer?.cancel();
    _hasPendingChanges = true;
    if (_inFlightSave != null) {
      _dirtyWhileSaving = true;
    }
    final autosaveMs = ref.read(settingsProvider).autosaveMs;
    _debounceTimer = Timer(Duration(milliseconds: autosaveMs), () {
      _debounceTimer = null;
      unawaited(saveNow());
    });
  }

  Future<void> _flushPendingChanges() async {
    if (_debounceTimer != null ||
        _hasPendingChanges ||
        state.saveStatus == NoteSaveStatus.dirty) {
      await saveNow();
      return;
    }
    if (_inFlightSave != null) {
      await _inFlightSave;
    }
  }

  Future<NoteSummaryDto?> _executeSave({
    required NoteEditorState snapshot,
    required String effectiveTitle,
  }) async {
    try {
      await ref.read(appDiagnosticsProvider.future);
      final saved = await ref
          .read(notesBridgeProvider)
          .saveNote(
            noteId: snapshot.noteId,
            title: effectiveTitle,
            noteType: snapshot.noteType,
            tags: snapshot.tags,
            markdownBody: snapshot.markdownBody,
          );

      if (_disposed) {
        return saved;
      }

      if (state.revision == snapshot.revision) {
        state = state.copyWith(
          noteId: saved.id,
          updatedAt: saved.updatedAt,
          saveStatus: _dirtyWhileSaving
              ? NoteSaveStatus.dirty
              : NoteSaveStatus.saved,
          errorMessage: null,
        );
        ref.read(activeNoteIdProvider.notifier).setActiveNoteId(saved.id);
      }

      ref.invalidate(notesListProvider);
      ref.read(backlinksRefreshVersionProvider.notifier).bump();

      if (_dirtyWhileSaving &&
          !_disposed &&
          state.revision == snapshot.revision) {
        _dirtyWhileSaving = false;
        _scheduleAutoSave();
      }

      return saved;
    } catch (error) {
      if (!_disposed && state.revision == snapshot.revision) {
        state = state.copyWith(
          saveStatus: NoteSaveStatus.error,
          errorMessage: formatBridgeErrorMessage(
            error,
            fallback: 'No se pudo guardar la nota.',
          ),
        );
      }
      return null;
    }
  }
}

/// Provider del controlador del editor de notas y sermones.
final noteEditorControllerProvider =
    NotifierProvider<NoteEditorController, NoteEditorState>(
      NoteEditorController.new,
    );
