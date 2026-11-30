import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../../src/rust/api/pulpit.dart' as pulpit_api;
import '../../../src/rust/api/pulpit.dart'
    show PreachingRecordDto, SlideDeckExportDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show showSelaSnackBar;
import '../../diagnostics/providers/app_diagnostics_provider.dart';

/// Firma de función para listar el historial de predicación.
typedef ListPreachingHistoryFn = Future<List<PreachingRecordDto>> Function({
  String? noteId,
});

/// Firma de función para crear un registro de predicación.
typedef CreatePreachingRecordFn = Future<PreachingRecordDto> Function({
  required String noteId,
  required String preachedDate,
  required String location,
  String? audienceNotes,
  int? durationMins,
});

/// Firma de función para actualizar un registro de predicación.
typedef UpdatePreachingRecordFn = Future<PreachingRecordDto> Function({
  required PlatformInt64 id,
  required String preachedDate,
  required String location,
  String? audienceNotes,
  int? durationMins,
});

/// Firma de función para eliminar un registro de predicación.
typedef DeletePreachingRecordFn = Future<void> Function({
  required PlatformInt64 id,
});

/// Firma de función para generar diapositivas HTML en memoria.
typedef GenerateSermonSlidesHtmlFn = Future<SlideDeckExportDto> Function({
  required String title,
  required String markdownBody,
});

/// Firma de función para exportar diapositivas HTML a disco desde Rust.
typedef ExportSermonSlidesHtmlFn = Future<SlideDeckExportDto> Function({
  required String title,
  required String markdownBody,
  required String outputPath,
});

/// Firma inyectable para seleccionar la ruta de guardado de diapositivas `.html`.
typedef PickSlideSavePathFn = Future<String?> Function({
  required String suggestedFileName,
});

/// Firma inyectable para cambiar el estado de pantalla completa de la ventana.
typedef SetWindowFullScreenFn = Future<void> Function(bool isFullScreen);

/// Firma inyectable para consultar si la ventana está en pantalla completa.
typedef IsWindowFullScreenFn = Future<bool> Function();

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/pulpit.dart`.
class PulpitBridgeClient {
  final ListPreachingHistoryFn listPreachingHistory;
  final CreatePreachingRecordFn createPreachingRecord;
  final UpdatePreachingRecordFn updatePreachingRecord;
  final DeletePreachingRecordFn deletePreachingRecord;
  final GenerateSermonSlidesHtmlFn generateSermonSlidesHtml;
  final ExportSermonSlidesHtmlFn exportSermonSlidesHtml;

  const PulpitBridgeClient({
    this.listPreachingHistory = pulpit_api.listPreachingHistory,
    this.createPreachingRecord = pulpit_api.createPreachingRecord,
    this.updatePreachingRecord = pulpit_api.updatePreachingRecord,
    this.deletePreachingRecord = pulpit_api.deletePreachingRecord,
    this.generateSermonSlidesHtml = pulpit_api.generateSermonSlidesHtml,
    this.exportSermonSlidesHtml = pulpit_api.exportSermonSlidesHtml,
  });
}

/// Provider del cliente FFI para Modo Púlpito, historial y exportación de diapositivas.
final pulpitBridgeProvider = Provider<PulpitBridgeClient>(
  (ref) => const PulpitBridgeClient(),
);

/// Controlador seguro de ventana fullscreen sobre `window_manager`.
///
/// Captura errores de plataforma o ausencia de plugin (ej. `flutter test`) y
/// permite inyección directa en tests.
class PulpitWindowController {
  final SetWindowFullScreenFn? onSetFullScreen;
  final IsWindowFullScreenFn? onIsFullScreen;

  const PulpitWindowController({this.onSetFullScreen, this.onIsFullScreen});

  bool get _isDesktopPlatform =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  /// Solicita entrar o salir de pantalla completa en escritorio.
  Future<void> setFullScreen(bool isFullScreen) async {
    if (onSetFullScreen != null) {
      await onSetFullScreen!(isFullScreen);
      return;
    }
    if (!_isDesktopPlatform) {
      return;
    }
    try {
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        window.isFullScreen = isFullScreen;
      }
    } on MissingPluginException {
      // Entorno de tests o sin plugin nativo registrado.
    } on PlatformException {
      // Plataforma sin soporte de fullscreen.
    } catch (_) {
      // Ignora fallos no fatales de ventana en entornos headless.
    }
  }

  /// Consulta si la ventana se encuentra actualmente en pantalla completa.
  Future<bool> isFullScreen() async {
    if (onIsFullScreen != null) {
      return onIsFullScreen!();
    }
    if (!_isDesktopPlatform) {
      return false;
    }
    try {
      return WindowManager.instance.getCurrent()?.isFullScreen ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }
}

/// Provider del controlador de ventana para Modo Púlpito.
final pulpitWindowControllerProvider = Provider<PulpitWindowController>(
  (ref) => const PulpitWindowController(),
);

/// Versión monotónica para refrescar las consultas de [preachingHistoryProvider].
class PreachingHistoryRefreshVersionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  /// Incrementa el contador para invalidar las listas de historial.
  void bump() {
    state += 1;
  }
}

/// Versión reactiva de refresco para el historial de predicación.
final preachingHistoryRefreshVersionProvider =
    NotifierProvider<PreachingHistoryRefreshVersionNotifier, int>(
      PreachingHistoryRefreshVersionNotifier.new,
    );

/// Lista el historial de predicación (opcionalmente filtrado por `noteId`).
final preachingHistoryProvider =
    FutureProvider.family<List<PreachingRecordDto>, String?>((
      ref,
      noteId,
    ) async {
      await ref.watch(appDiagnosticsProvider.future);
      ref.watch(preachingHistoryRefreshVersionProvider);
      final trimmed = noteId?.trim();
      final effectiveNoteId = (trimmed == null || trimmed.isEmpty)
          ? null
          : trimmed;
      return ref
          .watch(pulpitBridgeProvider)
          .listPreachingHistory(noteId: effectiveNoteId);
    });

/// Controlador de mutaciones CRUD del historial de predicación.
class PreachingHistoryController {
  final Ref _ref;

  const PreachingHistoryController(this._ref);

  /// Crea un nuevo registro de predicación y refresca el historial.
  Future<PreachingRecordDto> createRecord({
    required String noteId,
    required String preachedDate,
    required String location,
    String? audienceNotes,
    int? durationMins,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final created = await _ref
        .read(pulpitBridgeProvider)
        .createPreachingRecord(
          noteId: noteId,
          preachedDate: preachedDate,
          location: location,
          audienceNotes: audienceNotes,
          durationMins: durationMins,
        );
    _ref.read(preachingHistoryRefreshVersionProvider.notifier).bump();
    return created;
  }

  /// Actualiza un registro de predicación existente y refresca el historial.
  Future<PreachingRecordDto> updateRecord({
    required PlatformInt64 id,
    required String preachedDate,
    required String location,
    String? audienceNotes,
    int? durationMins,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final updated = await _ref
        .read(pulpitBridgeProvider)
        .updatePreachingRecord(
          id: id,
          preachedDate: preachedDate,
          location: location,
          audienceNotes: audienceNotes,
          durationMins: durationMins,
        );
    _ref.read(preachingHistoryRefreshVersionProvider.notifier).bump();
    return updated;
  }

  /// Elimina un registro de predicación por su `id` y refresca el historial.
  Future<void> deleteRecord({required PlatformInt64 id}) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref.read(pulpitBridgeProvider).deletePreachingRecord(id: id);
    _ref.read(preachingHistoryRefreshVersionProvider.notifier).bump();
  }
}

/// Provider del controlador CRUD del historial de predicación.
final preachingHistoryControllerProvider = Provider<PreachingHistoryController>(
  PreachingHistoryController.new,
);

/// Sección `H2` extraída del Markdown del sermón para la barra de progreso del púlpito.
@immutable
class PulpitSection {
  /// Índice secuencial 0-based dentro de la lista de secciones `H2`.
  final int index;

  /// Título limpio de la sección (sin marcador `[slide]`).
  final String title;

  /// Índice de línea 0-based en el Markdown original.
  final int lineIndex;

  const PulpitSection({
    required this.index,
    required this.title,
    required this.lineIndex,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PulpitSection &&
          runtimeType == other.runtimeType &&
          index == other.index &&
          title == other.title &&
          lineIndex == other.lineIndex;

  @override
  int get hashCode => Object.hash(index, title, lineIndex);
}

final RegExp _slideMarkerRegex = RegExp(r'\[slide\]', caseSensitive: false);
final RegExp _trailingHashesRegex = RegExp(r'\s+#+\s*$');
final RegExp _multiWhitespaceRegex = RegExp(r'\s+');

/// Limpia el marcador `[slide]` y espacios redundantes en el texto de una sección o bloque.
String stripSlideMarker(String text) {
  return text
      .replaceAll(_slideMarkerRegex, ' ')
      .replaceAll(_multiWhitespaceRegex, ' ')
      .trim();
}

/// Indica si la línea o texto contiene un marcador `[slide]` (case-insensitive).
bool hasSlideMarker(String text) => _slideMarkerRegex.hasMatch(text);

/// Extrae todos los encabezados Markdown `## ` (nivel 2) fuera de bloques de código,
/// limpiando el marcador `[slide]` si existe.
List<PulpitSection> parsePulpitH2Sections(String markdownBody) {
  final normalized = markdownBody
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final sections = <PulpitSection>[];

  String? activeFence;

  for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    final trimmed = lines[lineIndex].trimLeft();

    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      final fence = trimmed.substring(0, 3);
      if (activeFence == null) {
        activeFence = fence;
      } else if (activeFence == fence) {
        activeFence = null;
      }
      continue;
    }

    if (activeFence != null) {
      continue;
    }

    if (!trimmed.startsWith('##')) {
      continue;
    }
    if (trimmed.length >= 3 && trimmed[2] == '#') {
      continue;
    }
    if (trimmed.length < 3 || (trimmed[2] != ' ' && trimmed[2] != '\t')) {
      continue;
    }

    final rawTitle = trimmed
        .substring(2)
        .trim()
        .replaceFirst(_trailingHashesRegex, '');
    final cleanedTitle = stripSlideMarker(rawTitle);
    if (cleanedTitle.isEmpty) {
      continue;
    }

    sections.add(
      PulpitSection(
        index: sections.length,
        title: cleanedTitle,
        lineIndex: lineIndex,
      ),
    );
  }

  return List<PulpitSection>.unmodifiable(sections);
}

/// Formatea una cantidad de segundos como `MM:SS` (sin signo, siempre 2+ dígitos de minutos).
String formatPulpitClock(int totalSeconds) {
  final absSeconds = totalSeconds.abs();
  final minutes = absSeconds ~/ 60;
  final seconds = absSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return '$mm:$ss';
}

/// Estado inmutable del Modo Púlpito (lectura fullscreen, tipografía y temporizador).
@immutable
class PulpitModeState {
  static const double minFontSize = 20.0;
  static const double maxFontSize = 36.0;
  static const double defaultFontSize = 26.0;
  static const double fontStep = 2.0;

  static const int minDurationMinutes = 5;
  static const int maxDurationMinutes = 120;
  static const int defaultDurationMinutes = 35;

  /// Si la vista fullscreen de Modo Púlpito está activa sobre el workspace.
  final bool isActive;

  /// Tamaño tipográfico en píxeles (`20.0..=36.0`).
  final double fontSize;

  /// `true` para alto contraste oscuro (`#000000` / `#FFFFFF`), `false` para claro (`#FFFFFF` / `#09090B`).
  final bool isHighContrastDark;

  /// Duración objetivo del sermón en minutos (`5..=120`).
  final int targetDurationMinutes;

  /// Segundos transcurridos en el temporizador actual.
  final int elapsedSeconds;

  /// Indica si el temporizador periódico está corriendo.
  final bool isTimerRunning;

  /// `true` muestra tiempo restante (o `+MM:SS` si se excedió); `false` muestra tiempo transcurrido.
  final bool showRemaining;

  /// Índice 0-based de la sección `H2` activa en la barra de progreso.
  final int activeSectionIndex;

  const PulpitModeState({
    this.isActive = false,
    this.fontSize = defaultFontSize,
    this.isHighContrastDark = true,
    this.targetDurationMinutes = defaultDurationMinutes,
    this.elapsedSeconds = 0,
    this.isTimerRunning = false,
    this.showRemaining = true,
    this.activeSectionIndex = 0,
  });

  /// Duración objetivo expresada en segundos.
  int get targetDurationSeconds => targetDurationMinutes * 60;

  /// Segundos restantes respecto al objetivo (negativo cuando hay tiempo excedido).
  int get remainingSeconds => targetDurationSeconds - elapsedSeconds;

  /// `true` durante los últimos 5 minutos antes de llegar a 00:00.
  bool get isWarningZone => remainingSeconds > 0 && remainingSeconds <= 5 * 60;

  /// `true` cuando el tiempo transcurrido supera la duración objetivo.
  bool get isOvertime => elapsedSeconds > targetDurationSeconds;

  /// Texto tabular `MM:SS` (o `+MM:SS` al excederse en modo restante).
  String get formattedTimerText {
    if (showRemaining) {
      if (remainingSeconds < 0) {
        return '+${formatPulpitClock(-remainingSeconds)}';
      }
      return formatPulpitClock(remainingSeconds);
    }
    return formatPulpitClock(elapsedSeconds);
  }

  /// Minutos transcurridos sugeridos para prellenar el historial de predicación.
  int? get suggestedDurationMins {
    if (elapsedSeconds <= 0) {
      return null;
    }
    if (elapsedSeconds < 60) {
      return 1;
    }
    return (elapsedSeconds / 60).round();
  }

  /// Devuelve una copia con los campos indicados actualizados.
  PulpitModeState copyWith({
    bool? isActive,
    double? fontSize,
    bool? isHighContrastDark,
    int? targetDurationMinutes,
    int? elapsedSeconds,
    bool? isTimerRunning,
    bool? showRemaining,
    int? activeSectionIndex,
  }) {
    return PulpitModeState(
      isActive: isActive ?? this.isActive,
      fontSize: fontSize ?? this.fontSize,
      isHighContrastDark: isHighContrastDark ?? this.isHighContrastDark,
      targetDurationMinutes:
          targetDurationMinutes ?? this.targetDurationMinutes,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      isTimerRunning: isTimerRunning ?? this.isTimerRunning,
      showRemaining: showRemaining ?? this.showRemaining,
      activeSectionIndex: activeSectionIndex ?? this.activeSectionIndex,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PulpitModeState &&
          runtimeType == other.runtimeType &&
          isActive == other.isActive &&
          fontSize == other.fontSize &&
          isHighContrastDark == other.isHighContrastDark &&
          targetDurationMinutes == other.targetDurationMinutes &&
          elapsedSeconds == other.elapsedSeconds &&
          isTimerRunning == other.isTimerRunning &&
          showRemaining == other.showRemaining &&
          activeSectionIndex == other.activeSectionIndex;

  @override
  int get hashCode => Object.hash(
    isActive,
    fontSize,
    isHighContrastDark,
    targetDurationMinutes,
    elapsedSeconds,
    isTimerRunning,
    showRemaining,
    activeSectionIndex,
  );
}

/// Controlador de estado del Modo Púlpito (fullscreen, tipografía, contraste y temporizador).
class PulpitModeNotifier extends Notifier<PulpitModeState> {
  Timer? _timer;
  bool _disposed = false;

  @override
  PulpitModeState build() {
    _disposed = false;
    _timer?.cancel();
    _timer = null;

    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
    });

    return const PulpitModeState();
  }

  /// Activa el Modo Púlpito y solicita pantalla completa en la ventana de escritorio.
  Future<void> enterPulpitMode() async {
    state = state.copyWith(isActive: true);
    await ref.read(pulpitWindowControllerProvider).setFullScreen(true);
  }

  /// Sale del Modo Púlpito, detiene el temporizador y restaura la ventana normal.
  Future<void> exitPulpitMode() async {
    _cancelTimer();
    state = state.copyWith(isActive: false, isTimerRunning: false);
    await ref.read(pulpitWindowControllerProvider).setFullScreen(false);
  }

  /// Alterna entre entrar y salir del Modo Púlpito.
  Future<void> togglePulpitMode() async {
    if (state.isActive) {
      await exitPulpitMode();
    } else {
      await enterPulpitMode();
    }
  }

  /// Establece el tamaño tipográfico dentro del rango `[20.0, 36.0]`.
  void setFontSize(double value) {
    final clamped = value
        .clamp(PulpitModeState.minFontSize, PulpitModeState.maxFontSize)
        .toDouble();
    if (clamped == state.fontSize) {
      return;
    }
    state = state.copyWith(fontSize: clamped);
  }

  /// Aumenta el tamaño tipográfico en `2.0px` hasta `36.0px`.
  void increaseFontSize() {
    setFontSize(state.fontSize + PulpitModeState.fontStep);
  }

  /// Reduce el tamaño tipográfico en `2.0px` hasta `20.0px`.
  void decreaseFontSize() {
    setFontSize(state.fontSize - PulpitModeState.fontStep);
  }

  /// Alterna entre alto contraste oscuro (`#000000`/`#FFFFFF`) y claro (`#FFFFFF`/`#09090B`).
  void toggleContrast() {
    state = state.copyWith(isHighContrastDark: !state.isHighContrastDark);
  }

  /// Configura la duración objetivo en minutos dentro del rango `[5, 120]`.
  void setTargetDurationMinutes(int minutes) {
    final clamped = minutes.clamp(
      PulpitModeState.minDurationMinutes,
      PulpitModeState.maxDurationMinutes,
    );
    if (clamped == state.targetDurationMinutes) {
      return;
    }
    state = state.copyWith(targetDurationMinutes: clamped);
  }

  /// Ajusta la duración objetivo sumando [delta] minutos dentro de `[5, 120]`.
  void adjustTargetDurationMinutes(int delta) {
    setTargetDurationMinutes(state.targetDurationMinutes + delta);
  }

  /// Inicia o pausa el temporizador periódico de 1 segundo.
  void toggleTimer() {
    if (state.isTimerRunning) {
      _cancelTimer();
      state = state.copyWith(isTimerRunning: false);
      return;
    }

    _cancelTimer();
    state = state.copyWith(isTimerRunning: true);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed || !state.isTimerRunning) {
        return;
      }
      state = state.copyWith(elapsedSeconds: state.elapsedSeconds + 1);
    });
  }

  /// Detiene el temporizador y reinicia los segundos transcurridos a `0`.
  void resetTimer() {
    _cancelTimer();
    state = state.copyWith(elapsedSeconds: 0, isTimerRunning: false);
  }

  /// Alterna entre visualizar el tiempo restante o el tiempo transcurrido.
  void toggleTimerDisplay() {
    state = state.copyWith(showRemaining: !state.showRemaining);
  }

  /// Permite avanzar [seconds] segundos de forma determinista en tests unitarios/widgets.
  void tickForTest([int seconds = 1]) {
    if (seconds <= 0) {
      return;
    }
    state = state.copyWith(elapsedSeconds: state.elapsedSeconds + seconds);
  }

  /// Actualiza el índice de la sección `H2` activa en la barra de progreso.
  void setActiveSectionIndex(int index) {
    final safeIndex = index < 0 ? 0 : index;
    if (safeIndex == state.activeSectionIndex) {
      return;
    }
    state = state.copyWith(activeSectionIndex: safeIndex);
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Provider principal del estado del Modo Púlpito.
final pulpitModeProvider =
    NotifierProvider<PulpitModeNotifier, PulpitModeState>(
      PulpitModeNotifier.new,
    );

/// Normaliza un título de sermón para proponer un nombre de archivo `.html` seguro.
String buildSuggestedSlideFileName(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) {
    return 'sermon-diapositivas.html';
  }
  final sanitized = trimmed
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9áéíóúüñ_-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (sanitized.isEmpty) {
    return 'sermon-diapositivas.html';
  }
  return '$sanitized.html';
}

/// Garantiza que la ruta seleccionada tenga extensión `.html`.
String ensureHtmlExtension(String rawPath) {
  final trimmed = rawPath.trim();
  if (trimmed.toLowerCase().endsWith('.html')) {
    return trimmed;
  }
  return '$trimmed.html';
}

/// Selecciona una ruta de salida (con `file_picker` o [onPickSlideSavePath]) y
/// exporta las diapositivas HTML 16:9 mediante el motor Rust (`exportSermonSlidesHtml`).
Future<SlideDeckExportDto?> exportActiveSermonSlides({
  required BuildContext context,
  required WidgetRef ref,
  required String title,
  required String markdownBody,
  PickSlideSavePathFn? onPickSlideSavePath,
}) async {
  final effectiveTitle = title.trim().isEmpty ? 'Sin título' : title.trim();
  final suggestedFileName = buildSuggestedSlideFileName(effectiveTitle);

  try {
    final String? pickedPath;
    if (onPickSlideSavePath != null) {
      pickedPath = await onPickSlideSavePath(
        suggestedFileName: suggestedFileName,
      );
    } else {
      pickedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Exportar diapositivas HTML',
        fileName: suggestedFileName,
        type: FileType.custom,
        allowedExtensions: const ['html'],
      );
    }

    if (!context.mounted) {
      return null;
    }

    if (pickedPath == null || pickedPath.trim().isEmpty) {
      return null;
    }

    final outputPath = ensureHtmlExtension(pickedPath);
    final exported = await ref
        .read(pulpitBridgeProvider)
        .exportSermonSlidesHtml(
          title: effectiveTitle,
          markdownBody: markdownBody,
          outputPath: outputPath,
        );

    if (!context.mounted) {
      return null;
    }

    final savedPath = exported.outputPath ?? outputPath;
    final slideLabel = exported.slideCount == 1
        ? '1 diapositiva'
        : '${exported.slideCount} diapositivas';
    showSelaSnackBar(context, message: 'Exportadas $slideLabel en $savedPath');
    return exported;
  } catch (error) {
    if (!context.mounted) {
      return null;
    }
    showSelaSnackBar(
      context,
      message: formatBridgeErrorMessage(
        error,
        fallback: 'No se pudieron exportar las diapositivas HTML.',
      ),
      isError: true,
    );
    return null;
  }
}
