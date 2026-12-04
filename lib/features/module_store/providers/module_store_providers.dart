import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../src/rust/api/registry.dart' as registry_api;
import '../../../src/rust/api/registry.dart'
    show DownloadProgressDto, ModuleSourceDto, RemoteModuleDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../commentary/providers/commentary_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../dictionary/providers/dictionary_providers.dart';
import '../../library/providers/library_providers.dart';
import '../../search/providers/search_providers.dart'
    show availableSearchModulesProvider;

/// Firma de función para listar repositorios registrados.
typedef ListModuleSourcesFn = Future<List<ModuleSourceDto>> Function();

/// Firma de función para registrar un nuevo repositorio remoto.
typedef AddModuleSourceFn = Future<ModuleSourceDto> Function({
  required String name,
  required String url,
  required String sourceFormat,
});

/// Firma de función para eliminar un repositorio remoto registrado.
typedef RemoveModuleSourceFn = Future<void> Function({
  required String sourceId,
});

/// Firma de función para obtener el catálogo remoto de módulos.
typedef FetchRemoteCatalogFn = Future<List<RemoteModuleDto>> Function({
  String? sourceId,
});

/// Firma de función para descargar e instalar un módulo reportando progreso vía `Stream`.
typedef DownloadAndInstallModuleFn = Stream<DownloadProgressDto> Function({
  required RemoteModuleDto remote,
});

/// Capa fina e inyectable sobre las funciones FFI de `lib/src/rust/api/registry.dart`.
///
/// Permite sobrescribir las llamadas al registro en `flutter test` sin requerir
/// la biblioteca nativa compilada ni acceso de red real.
class RegistryBridgeClient {
  /// Lista los repositorios registrados en `user_data.sqlite3`.
  final ListModuleSourcesFn listModuleSources;

  /// Registra un nuevo repositorio remoto (`sela_v1`, `mybible_registry` o `ebible_catalog`).
  final AddModuleSourceFn addModuleSource;

  /// Elimina un repositorio remoto por `sourceId`.
  final RemoveModuleSourceFn removeModuleSource;

  /// Descarga y parsea el catálogo remoto de uno o todos los repositorios habilitados.
  final FetchRemoteCatalogFn fetchRemoteCatalog;

  /// Descarga, verifica, extrae, instala e indexa un módulo remoto.
  final DownloadAndInstallModuleFn downloadAndInstallModule;

  const RegistryBridgeClient({
    this.listModuleSources = registry_api.listModuleSources,
    this.addModuleSource = registry_api.addModuleSource,
    this.removeModuleSource = registry_api.removeModuleSource,
    this.fetchRemoteCatalog = registry_api.fetchRemoteCatalog,
    this.downloadAndInstallModule = registry_api.downloadAndInstallModule,
  });
}

/// Provider del cliente FFI de repositorios y descargas de módulos.
final registryBridgeProvider = Provider<RegistryBridgeClient>(
  (ref) => const RegistryBridgeClient(),
);

/// Categorías de filtrado para el catálogo remoto de módulos.
enum ModuleStoreCategory {
  all('Todos'),
  bible('Biblia'),
  commentary('Comentario / CBA'),
  egwBooks('EGW / Libros'),
  dictionary('Diccionarios');

  /// Etiqueta visible en el chip de filtro.
  final String label;

  const ModuleStoreCategory(this.label);

  /// Evalúa si [module] pertenece a esta categoría.
  bool matches(RemoteModuleDto module) {
    final type = module.moduleType.trim().toLowerCase();
    return switch (this) {
      ModuleStoreCategory.all => true,
      ModuleStoreCategory.bible => type == 'bible',
      ModuleStoreCategory.commentary => type == 'commentary',
      ModuleStoreCategory.egwBooks =>
        type == 'pdf' || type == 'epub' || _isEgwModule(module),
      ModuleStoreCategory.dictionary => type == 'dictionary',
    };
  }
}

bool _isEgwModule(RemoteModuleDto module) {
  final author = (module.author ?? '').toLowerCase();
  final title = module.title.toLowerCase();
  final shortName = module.shortName.toLowerCase();
  return author.contains('white') ||
      author.contains('egw') ||
      shortName.contains('egw') ||
      title.contains('elena de white') ||
      title.contains('elena g. de white') ||
      title.contains('ellen g. white');
}

/// Formatos de repositorio soportados por el motor Rust.
enum ModuleSourceFormatOption {
  selaV1(value: 'sela_v1', label: 'sela_v1'),
  myBibleRegistry(value: 'mybible_registry', label: 'Registro .registry.json'),
  ebibleCatalog(value: 'ebible_catalog', label: 'ebible_catalog');

  final String value;
  final String label;

  const ModuleSourceFormatOption({required this.value, required this.label});
}

/// Lista los repositorios de módulos registrados tras inicializar el motor.
final moduleSourcesProvider = FutureProvider<List<ModuleSourceDto>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  return ref.watch(registryBridgeProvider).listModuleSources();
});

/// Filtro opcional de fuente (`sourceId`) para [remoteCatalogProvider].
class RemoteCatalogSourceFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setSourceId(String? sourceId) {
    state = (sourceId == null || sourceId.trim().isEmpty) ? null : sourceId;
  }
}

/// Provider del `sourceId` seleccionado para filtrar el catálogo remoto (`null` = todos).
final remoteCatalogSourceFilterProvider =
    NotifierProvider<RemoteCatalogSourceFilterNotifier, String?>(
      RemoteCatalogSourceFilterNotifier.new,
    );

/// Lista el catálogo remoto de módulos disponibles (con soporte para filtro por fuente).
final remoteCatalogProvider = FutureProvider<List<RemoteModuleDto>>((
  ref,
) async {
  await ref.watch(appDiagnosticsProvider.future);
  final sourceId = ref.watch(remoteCatalogSourceFilterProvider);
  return ref
      .watch(registryBridgeProvider)
      .fetchRemoteCatalog(sourceId: sourceId);
});

/// Estado de descarga e instalación de un módulo remoto específico.
@immutable
class ModuleDownloadEntry {
  static const Object _unset = Object();

  final String moduleId;
  final DownloadProgressDto? progress;
  final bool isActive;
  final bool isCompleted;
  final String? errorMessage;

  const ModuleDownloadEntry({
    required this.moduleId,
    this.progress,
    this.isActive = false,
    this.isCompleted = false,
    this.errorMessage,
  });

  ModuleDownloadEntry copyWith({
    Object? progress = _unset,
    bool? isActive,
    bool? isCompleted,
    Object? errorMessage = _unset,
  }) {
    return ModuleDownloadEntry(
      moduleId: moduleId,
      progress: identical(progress, _unset)
          ? this.progress
          : progress as DownloadProgressDto?,
      isActive: isActive ?? this.isActive,
      isCompleted: isCompleted ?? this.isCompleted,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

/// Controla las descargas activas de módulos escuchando `Stream<DownloadProgressDto>`.
class ModuleDownloadController
    extends Notifier<Map<String, ModuleDownloadEntry>> {
  final Map<String, StreamSubscription<DownloadProgressDto>> _subscriptions =
      <String, StreamSubscription<DownloadProgressDto>>{};
  bool _disposed = false;

  @override
  Map<String, ModuleDownloadEntry> build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      for (final sub in _subscriptions.values) {
        unawaited(sub.cancel());
      }
      _subscriptions.clear();
    });
    return const <String, ModuleDownloadEntry>{};
  }

  /// Inicia la descarga, verificación, extracción e indexación FTS5 de [module].
  Future<void> startDownload(RemoteModuleDto module) async {
    final current = state[module.id];
    if (current != null && current.isActive) {
      return;
    }

    _setEntry(
      ModuleDownloadEntry(
        moduleId: module.id,
        isActive: true,
        isCompleted: false,
        progress: DownloadProgressDto(
          moduleId: module.id,
          stage: 'downloading',
          progressPct: 0,
          message: 'Iniciando descarga...',
        ),
      ),
    );

    final existingSub = _subscriptions.remove(module.id);
    if (existingSub != null) {
      await existingSub.cancel();
    }

    if (_disposed) {
      return;
    }

    if (!ref.read(appDiagnosticsProvider).hasValue) {
      try {
        await ref.read(appDiagnosticsProvider.future);
      } catch (error) {
        if (_disposed) {
          return;
        }
        _setEntry(
          ModuleDownloadEntry(
            moduleId: module.id,
            isActive: false,
            isCompleted: false,
            errorMessage: formatBridgeErrorMessage(
              error,
              fallback: 'No se pudo inicializar el motor para descargar.',
            ),
          ),
        );
        return;
      }
    }

    if (_disposed) {
      return;
    }

    var didFinish = false;
    try {
      final stream = ref
          .read(registryBridgeProvider)
          .downloadAndInstallModule(remote: module);

      final subscription = stream.listen(
        (event) {
          if (_disposed || didFinish) {
            return;
          }
          final stage = event.stage.trim().toLowerCase();
          if (stage == 'error') {
            didFinish = true;
            _cleanupSubscription(module.id);
            _setEntry(
              ModuleDownloadEntry(
                moduleId: module.id,
                progress: event,
                isActive: false,
                isCompleted: false,
                errorMessage: event.message.trim().isNotEmpty
                    ? event.message.trim()
                    : 'Error durante la instalación del módulo.',
              ),
            );
            return;
          }

          if (stage == 'done') {
            didFinish = true;
            _cleanupSubscription(module.id);
            _setEntry(
              ModuleDownloadEntry(
                moduleId: module.id,
                progress: event,
                isActive: false,
                isCompleted: true,
              ),
            );
            _invalidateInstalledModules();
            return;
          }

          _setEntry(
            ModuleDownloadEntry(
              moduleId: module.id,
              progress: event,
              isActive: true,
              isCompleted: false,
            ),
          );
        },
        onError: (Object error, StackTrace stackTrace) {
          if (_disposed || didFinish) {
            return;
          }
          didFinish = true;
          _cleanupSubscription(module.id);
          _setEntry(
            ModuleDownloadEntry(
              moduleId: module.id,
              progress: state[module.id]?.progress,
              isActive: false,
              isCompleted: false,
              errorMessage: formatBridgeErrorMessage(
                error,
                fallback: 'Error al descargar o instalar el módulo.',
              ),
            ),
          );
        },
        onDone: () {
          if (_disposed || didFinish) {
            return;
          }
          didFinish = true;
          _cleanupSubscription(module.id);
          final latest = state[module.id];
          if (latest != null && latest.errorMessage == null) {
            _setEntry(
              latest.copyWith(
                isActive: false,
                isCompleted: false,
                errorMessage:
                    'La descarga se interrumpió antes de completarse.',
              ),
            );
          }
        },
        cancelOnError: true,
      );

      if (!didFinish && !_disposed) {
        _subscriptions[module.id] = subscription;
      }
    } catch (error) {
      if (_disposed) {
        return;
      }
      _cleanupSubscription(module.id);
      _setEntry(
        ModuleDownloadEntry(
          moduleId: module.id,
          progress: state[module.id]?.progress,
          isActive: false,
          isCompleted: false,
          errorMessage: formatBridgeErrorMessage(
            error,
            fallback: 'Error al iniciar la descarga del módulo.',
          ),
        ),
      );
    }
  }

  void _cleanupSubscription(String moduleId) {
    final sub = _subscriptions.remove(moduleId);
    if (sub != null) {
      unawaited(sub.cancel());
    }
  }

  void _setEntry(ModuleDownloadEntry entry) {
    if (_disposed) {
      return;
    }
    final next = Map<String, ModuleDownloadEntry>.of(state);
    next[entry.moduleId] = entry;
    state = Map<String, ModuleDownloadEntry>.unmodifiable(next);
  }

  void _invalidateInstalledModules() {
    ref.invalidate(bibleModulesProvider);
    ref.invalidate(commentaryModulesProvider);
    ref.invalidate(dictionaryModulesProvider);
    ref.invalidate(libraryModulesProvider);
    ref.invalidate(availableSearchModulesProvider);
    ref.invalidate(remoteCatalogProvider);
  }
}

/// Provider de descargas activas/completadas/fallidas indexado por `module.id`.
final moduleDownloadsProvider =
    NotifierProvider<
      ModuleDownloadController,
      Map<String, ModuleDownloadEntry>
    >(ModuleDownloadController.new);

/// Controlador de acciones sobre repositorios remotos (`addModuleSource` / `removeModuleSource`).
class ModuleSourcesController {
  final Ref _ref;

  const ModuleSourcesController(this._ref);

  /// Registra un nuevo repositorio remoto e invalida fuentes y catálogo.
  Future<ModuleSourceDto> addSource({
    required String name,
    required String url,
    required String sourceFormat,
  }) async {
    await _ref.read(appDiagnosticsProvider.future);
    final created = await _ref
        .read(registryBridgeProvider)
        .addModuleSource(
          name: name.trim(),
          url: url.trim(),
          sourceFormat: sourceFormat,
        );
    _ref.invalidate(moduleSourcesProvider);
    _ref.invalidate(remoteCatalogProvider);
    return created;
  }

  /// Elimina un repositorio remoto e invalida fuentes y catálogo.
  Future<void> removeSource(String sourceId) async {
    await _ref.read(appDiagnosticsProvider.future);
    await _ref
        .read(registryBridgeProvider)
        .removeModuleSource(sourceId: sourceId);
    if (_ref.read(remoteCatalogSourceFilterProvider) == sourceId) {
      _ref.read(remoteCatalogSourceFilterProvider.notifier).setSourceId(null);
    }
    _ref.invalidate(moduleSourcesProvider);
    _ref.invalidate(remoteCatalogProvider);
  }

  /// Fuerza el refresco del catálogo remoto desde los repositorios habilitados.
  void refreshCatalog() {
    _ref.invalidate(remoteCatalogProvider);
  }
}

/// Provider del controlador de fuentes y refresco del catálogo.
final moduleSourcesControllerProvider = Provider<ModuleSourcesController>(
  ModuleSourcesController.new,
);

/// Filtra una lista de [RemoteModuleDto] por categoría, idioma opcional y texto
/// (título, `shortName`, autor o idioma).
List<RemoteModuleDto> filterRemoteModules({
  required List<RemoteModuleDto> modules,
  required ModuleStoreCategory category,
  required String searchQuery,
  String? languageFilter,
}) {
  final normalizedQuery = searchQuery.trim().toLowerCase();
  final normalizedLanguage = languageFilter?.trim().toLowerCase();
  return modules
      .where((module) {
        if (!category.matches(module)) {
          return false;
        }
        if (normalizedLanguage != null &&
            normalizedLanguage.isNotEmpty &&
            module.language.trim().toLowerCase() != normalizedLanguage) {
          return false;
        }
        if (normalizedQuery.isEmpty) {
          return true;
        }
        final haystack = <String>[
          module.shortName,
          module.title,
          module.author ?? '',
          module.language,
        ].join(' ').toLowerCase();
        return haystack.contains(normalizedQuery);
      })
      .toList(growable: false);
}

/// Formatea `sizeBytes` de un módulo remoto en una cadena legible (`B`, `KB`, `MB`).
String formatModuleSizeBytes(BigInt? sizeBytes) {
  if (sizeBytes == null) {
    return '';
  }
  final bytes = sizeBytes.toInt();
  if (bytes <= 0) {
    return '';
  }
  if (bytes < 1024) {
    return '$bytes B';
  }
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Traduce la etapa de [DownloadProgressDto.stage] a una etiqueta legible en español.
String formatDownloadStageLabel(String stage) {
  return switch (stage.trim().toLowerCase()) {
    'downloading' => 'Descargando...',
    'verifying' => 'Verificando SHA-256...',
    'extracting' => 'Extrayendo...',
    'indexing' => 'Indexando FTS5...',
    'done' => 'Instalado',
    'error' => 'Error',
    _ => stage,
  };
}
