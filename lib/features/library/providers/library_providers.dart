import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../../src/rust/api/library.dart' as library_api;
import '../../../src/rust/api/library.dart' show DocLocationDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../workspace/providers/workspace_providers.dart';

/// Firma de función para obtener la ruta en disco de un documento PDF o EPUB.
typedef GetDocumentPathFn = Future<String> Function({required String moduleId});

/// Firma de función para obtener el HTML sanitizado de un capítulo EPUB (0-based).
typedef GetEpubChapterHtmlFn = Future<String> Function({
  required String moduleId,
  required int chapterIndex,
});

/// Firma de función para resolver una URI `doc://<module_id>#...`.
typedef ResolveDocUriFn = Future<DocLocationDto> Function({
  required String uri,
});

/// Clave inmutable para consultar un capítulo específico de un módulo EPUB.
typedef EpubChapterKey = ({String moduleId, int chapterIndex});

/// Resultado tipado al parsear el fragmento localizador de una URI `doc://`.
typedef ParsedDocLocator = ({int? pageNumber, int? chapterIndex});

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/library.dart`.
///
/// Permite sobrescribir el acceso al puente Rust en `flutter test` sin requerir
/// la biblioteca nativa compilada.
class LibraryBridge {
  /// Obtiene la ruta absoluta en disco de un documento registrado.
  final GetDocumentPathFn getDocumentPath;

  /// Extrae y sanitiza el HTML de un capítulo EPUB (0-based).
  final GetEpubChapterHtmlFn getEpubChapterHtml;

  /// Resuelve una URI `doc://<module_id>#page=N|chapter=N|egw=...`.
  final ResolveDocUriFn resolveDocUri;

  /// Crea un puente de biblioteca que delega por defecto en `lib/src/rust/api/library.dart`.
  const LibraryBridge({
    this.getDocumentPath = library_api.getDocumentPath,
    this.getEpubChapterHtml = library_api.getEpubChapterHtml,
    this.resolveDocUri = library_api.resolveDocUri,
  });
}

/// Provider del cliente FFI de biblioteca inyectable para tests y runtime.
final libraryBridgeProvider = Provider<LibraryBridge>(
  (ref) => const LibraryBridge(),
);

/// Lista los módulos de documentos (`pdf` y `epub`) instalados en `user_data.sqlite3`.
final libraryModulesProvider = FutureProvider<List<ModuleSummary>>((ref) async {
  await ref.watch(appDiagnosticsProvider.future);
  final bridge = ref.watch(bibleBridgeProvider);
  final results = await Future.wait<List<ModuleSummary>>([
    bridge.listModules(moduleType: 'pdf'),
    bridge.listModules(moduleType: 'epub'),
  ]);

  final byId = <String, ModuleSummary>{};
  for (final batch in results) {
    for (final module in batch) {
      if (module.moduleType == 'pdf' || module.moduleType == 'epub') {
        byId.putIfAbsent(module.id, () => module);
      }
    }
  }
  return List<ModuleSummary>.unmodifiable(byId.values);
});

/// Resuelve el `moduleId` de biblioteca efectivo para [panelId] sin mutar estado.
final panelEffectiveLibraryModuleIdProvider = Provider.family<String?, String>((
  ref,
  panelId,
) {
  final selectedModuleId = ref.watch(
    workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
  );
  final modules = ref.watch(libraryModulesProvider).value;

  if (selectedModuleId != null) {
    if (modules == null || modules.any((m) => m.id == selectedModuleId)) {
      return selectedModuleId;
    }
  }

  if (modules == null || modules.isEmpty) {
    return null;
  }
  return modules.first.id;
});

/// Estado de lectura y navegación documental por panel de biblioteca.
@immutable
class PanelDocumentState {
  static const Object _unset = Object();

  /// Página actual (1-based, por defecto `1`) para visores PDF.
  final int pageNumber;

  /// Índice de capítulo actual (0-based, por defecto `0`) para visores EPUB.
  final int chapterIndex;

  /// Código de paginación EGW activo o detectado (ej. `"CS 423.1"`).
  final String? activeEgwRefCode;

  /// Último localizador aplicado mediante navegación `doc://` (ej. `"chapter=24"`).
  final String? targetLocator;

  /// Contador incremental para disparar desplazamientos programáticos tras cada `openDocUri`.
  final int navigationTick;

  /// Crea un estado inmutable de documento por panel.
  const PanelDocumentState({
    this.pageNumber = 1,
    this.chapterIndex = 0,
    this.activeEgwRefCode,
    this.targetLocator,
    this.navigationTick = 0,
  });

  /// Devuelve una copia con los campos actualizados.
  ///
  /// Los campos anulables (`activeEgwRefCode`, `targetLocator`) aceptan
  /// explícitamente `null` para limpiar su valor.
  PanelDocumentState copyWith({
    int? pageNumber,
    int? chapterIndex,
    Object? activeEgwRefCode = _unset,
    Object? targetLocator = _unset,
    int? navigationTick,
  }) {
    return PanelDocumentState(
      pageNumber: pageNumber ?? this.pageNumber,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      activeEgwRefCode: identical(activeEgwRefCode, _unset)
          ? this.activeEgwRefCode
          : activeEgwRefCode as String?,
      targetLocator: identical(targetLocator, _unset)
          ? this.targetLocator
          : targetLocator as String?,
      navigationTick: navigationTick ?? this.navigationTick,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PanelDocumentState &&
          runtimeType == other.runtimeType &&
          pageNumber == other.pageNumber &&
          chapterIndex == other.chapterIndex &&
          activeEgwRefCode == other.activeEgwRefCode &&
          targetLocator == other.targetLocator &&
          navigationTick == other.navigationTick;

  @override
  int get hashCode => Object.hash(
    pageNumber,
    chapterIndex,
    activeEgwRefCode,
    targetLocator,
    navigationTick,
  );

  @override
  String toString() =>
      'PanelDocumentState(pageNumber: $pageNumber, chapterIndex: $chapterIndex, '
      'activeEgwRefCode: $activeEgwRefCode, targetLocator: $targetLocator, '
      'navigationTick: $navigationTick)';
}

/// Administra el estado de navegación documental de un panel de biblioteca.
class PanelDocumentStateNotifier extends Notifier<PanelDocumentState> {
  PanelDocumentStateNotifier(this.arg);
  final String arg;

  @override
  PanelDocumentState build() => const PanelDocumentState();

  /// Actualiza la página PDF actual (1-based) y opcionalmente el código EGW.
  void setPageNumber(
    int pageNumber, {
    String? egwRefCode,
    bool clearEgwRefCode = false,
    String? targetLocator,
    bool bumpTick = false,
  }) {
    final safePage = pageNumber < 1 ? 1 : pageNumber;
    state = state.copyWith(
      pageNumber: safePage,
      activeEgwRefCode: clearEgwRefCode
          ? null
          : (egwRefCode ?? state.activeEgwRefCode),
      targetLocator: targetLocator ?? 'page=$safePage',
      navigationTick: bumpTick
          ? state.navigationTick + 1
          : state.navigationTick,
    );
  }

  /// Actualiza el capítulo EPUB actual (0-based) y opcionalmente el código EGW.
  void setChapterIndex(
    int chapterIndex, {
    String? egwRefCode,
    bool clearEgwRefCode = false,
    String? targetLocator,
    bool bumpTick = false,
  }) {
    final safeIndex = chapterIndex < 0 ? 0 : chapterIndex;
    state = state.copyWith(
      chapterIndex: safeIndex,
      activeEgwRefCode: clearEgwRefCode
          ? null
          : (egwRefCode ?? state.activeEgwRefCode),
      targetLocator: targetLocator ?? 'chapter=${safeIndex + 1}',
      navigationTick: bumpTick
          ? state.navigationTick + 1
          : state.navigationTick,
    );
  }

  /// Actualiza el código EGW activo del panel.
  void setActiveEgwRefCode(String? egwRefCode) {
    if (state.activeEgwRefCode == egwRefCode) {
      return;
    }
    state = state.copyWith(activeEgwRefCode: egwRefCode);
  }

  /// Aplica una ubicación resuelta por `resolveDocUri` e incrementa `navigationTick`.
  void applyResolvedLocation(DocLocationDto location) {
    final parsed = parseDocLocator(location.locator);
    final nextPage = parsed.pageNumber ?? state.pageNumber;
    final nextChapter = parsed.chapterIndex ?? state.chapterIndex;

    state = state.copyWith(
      pageNumber: nextPage < 1 ? 1 : nextPage,
      chapterIndex: nextChapter < 0 ? 0 : nextChapter,
      activeEgwRefCode: location.egwRefCode,
      targetLocator: location.locator,
      navigationTick: state.navigationTick + 1,
    );
  }

  /// Restablece el estado de lectura al inicio del documento.
  void reset() {
    state = const PanelDocumentState();
  }
}

/// Estado documental por `panelId` para paneles `WorkspacePanelType.library`.
final panelDocumentStateProvider =
    NotifierProvider.family<
      PanelDocumentStateNotifier,
      PanelDocumentState,
      String
    >(PanelDocumentStateNotifier.new);

/// Obtiene la ruta en disco del documento identificado por `moduleId`.
final documentPathProvider = FutureProvider.family<String, String>((
  ref,
  moduleId,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  return ref.watch(libraryBridgeProvider).getDocumentPath(moduleId: moduleId);
});

/// Obtiene el HTML sanitizado de un capítulo EPUB (0-based).
final epubChapterHtmlProvider = FutureProvider.family<String, EpubChapterKey>((
  ref,
  key,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  return ref
      .watch(libraryBridgeProvider)
      .getEpubChapterHtml(
        moduleId: key.moduleId,
        chapterIndex: key.chapterIndex,
      );
});

/// Resuelve una URI `doc://<module_id>#...` a su [DocLocationDto].
final docLocationProvider = FutureProvider.family<DocLocationDto, String>((
  ref,
  uri,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  return ref.watch(libraryBridgeProvider).resolveDocUri(uri: uri);
});

final RegExp _egwCodeRegex = RegExp(
  r'\{([A-ZÁÉÍÓÚÑ0-9]{1,8}\s+\d+(?:\.\d+)?)\}',
);

/// Indica si [url] corresponde a una URI interna de documento `doc://...`.
bool isDocUri(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  final uri = Uri.tryParse(trimmed);
  return uri != null &&
      uri.scheme.toLowerCase() == 'doc' &&
      uri.host.trim().isNotEmpty;
}

/// Parsea un fragmento localizador (`"page=42"`, `"chapter=24"`, `"chapter=24&egw=..."`)
/// devolviendo `pageNumber` (1-based) y `chapterIndex` (0-based).
ParsedDocLocator parseDocLocator(String locator) {
  var trimmed = locator.trim();
  if (trimmed.isEmpty) {
    return (pageNumber: null, chapterIndex: null);
  }
  if (trimmed.startsWith('#')) {
    trimmed = trimmed.substring(1);
  }

  int? pageNumber;
  int? chapterIndex;

  for (final segment in trimmed.split('&')) {
    final eqIndex = segment.indexOf('=');
    if (eqIndex <= 0) {
      continue;
    }
    final key = segment.substring(0, eqIndex).trim().toLowerCase();
    final value = segment.substring(eqIndex + 1).trim();
    if (key == 'page') {
      final parsed = int.tryParse(value);
      if (parsed != null && parsed >= 1) {
        pageNumber = parsed;
      }
    } else if (key == 'chapter') {
      final parsed = int.tryParse(value);
      if (parsed != null && parsed >= 1) {
        chapterIndex = parsed - 1;
      }
    }
  }

  return (pageNumber: pageNumber, chapterIndex: chapterIndex);
}

/// Extrae el primer código de paginación EGW (`{CS 423.1}`) encontrado en [text],
/// devolviendo el código interno (`"CS 423.1"`), o `null` si no existe.
String? extractFirstEgwCode(String text) {
  if (text.isEmpty) {
    return null;
  }
  final match = _egwCodeRegex.firstMatch(text);
  final code = match?.group(1)?.trim();
  if (code == null || code.isEmpty) {
    return null;
  }
  return code;
}

/// Formatea una cita viva en Markdown con enlace `doc://` lista para pegar en notas.
///
/// Cuando [egwRefCode] está presente produce:
/// `> "texto..."\n> — [$moduleTitle, {$egw}](doc://$moduleId#$locator&egw=...)`
/// Sin [egwRefCode] produce:
/// `> "texto..."\n> — [$moduleTitle, $locatorLabel](doc://$moduleId#$locator)`
/// Si [quoteText] está vacío, omite las comillas vacías y emite solo la línea de atribución.
String formatLiveDocumentCitation({
  required String quoteText,
  required String moduleId,
  required String moduleTitle,
  required String locator,
  required String locatorLabel,
  String? egwRefCode,
}) {
  final cleanModuleId = moduleId.trim();
  final cleanTitle = moduleTitle.trim();
  final rawLocator = locator.trim();
  final cleanLocator = rawLocator.startsWith('#')
      ? rawLocator.substring(1)
      : rawLocator;
  final cleanLocatorLabel = locatorLabel.trim();
  final cleanEgw = egwRefCode?.trim();
  final hasEgw = cleanEgw != null && cleanEgw.isNotEmpty;

  final String uriFragment;
  if (hasEgw && !cleanLocator.contains('egw=')) {
    final encodedEgw = Uri.encodeComponent(cleanEgw);
    uriFragment = cleanLocator.isEmpty
        ? 'egw=$encodedEgw'
        : '$cleanLocator&egw=$encodedEgw';
  } else {
    uriFragment = cleanLocator;
  }

  final uri = 'doc://$cleanModuleId#$uriFragment';
  final label = hasEgw
      ? '$cleanTitle, {$cleanEgw}'
      : (cleanLocatorLabel.isNotEmpty
            ? '$cleanTitle, $cleanLocatorLabel'
            : cleanTitle);
  final attribution = '> — [$label]($uri)';

  final cleanQuote = quoteText.trim();
  if (cleanQuote.isEmpty) {
    return attribution;
  }
  final normalizedQuote = cleanQuote.replaceAll(RegExp(r'\s+'), ' ');
  return '> "$normalizedQuote"\n$attribution';
}

/// Controlador de alto nivel para navegación de documentos `doc://` e importación PDF/EPUB.
class DocNavigationController {
  final Ref _ref;

  const DocNavigationController(this._ref);

  /// Resuelve una URI `doc://`, abre o enfoca el panel de biblioteca para el
  /// documento destino y actualiza su estado de página/capítulo y código EGW.
  Future<DocLocationDto> openDocUri(String uri) async {
    await _ref.read(appDiagnosticsProvider.future);
    final location = await _ref
        .read(libraryBridgeProvider)
        .resolveDocUri(uri: uri.trim());

    final panel = _ref
        .read(workspacePanelsProvider.notifier)
        .openOrFocusLibraryPanel(moduleId: location.moduleId);

    _ref
        .read(panelDocumentStateProvider(panel.id).notifier)
        .applyResolvedLocation(location);

    return location;
  }

  /// Importa un archivo `.pdf` o `.epub` desde [filePath] y actualiza [libraryModulesProvider].
  Future<ModuleSummary?> importDocument(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final lower = trimmed.toLowerCase();
    final String moduleType;
    if (lower.endsWith('.pdf')) {
      moduleType = 'pdf';
    } else if (lower.endsWith('.epub')) {
      moduleType = 'epub';
    } else {
      throw const FormatException(
        'Formato no soportado. Seleccioná un archivo .pdf o .epub.',
      );
    }

    await _ref.read(appDiagnosticsProvider.future);
    final imported = await _ref
        .read(bibleBridgeProvider)
        .importModule(sourceFilePath: trimmed, moduleType: moduleType);
    _ref.invalidate(libraryModulesProvider);
    return imported;
  }
}

/// Provider del controlador de navegación e importación documental.
final docNavigationControllerProvider = Provider<DocNavigationController>(
  DocNavigationController.new,
);
