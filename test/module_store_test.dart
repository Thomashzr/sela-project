import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/module_store/providers/module_store_providers.dart';
import 'package:sela/features/module_store/widgets/module_store_dialog.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/registry.dart';

void main() {
  const diagnosticsStub = AppDiagnosticsSummary(
    appVersion: '0.1.0',
    sqliteVersion: '3.47.2',
    fts5Enabled: true,
    dataDir: '/tmp/sela-test',
    notesDir: '/tmp/sela-test/notes',
  );

  const rv1909Remote = RemoteModuleDto(
    id: 'rv1909',
    sourceId: 'official_public',
    moduleType: 'bible',
    shortName: 'RV1909',
    title: 'Reina-Valera 1909',
    author: 'Casiodoro de Reina',
    language: 'es',
    format: 'mybible_zip',
    downloadUrl: 'https://example.org/rv1909.zip',
    sha256: 'abc123',
    sizeBytes: null,
    isInstalled: false,
  );

  final mhcRemote = RemoteModuleDto(
    id: 'mhc_es',
    sourceId: 'official_public',
    moduleType: 'commentary',
    shortName: 'MHC',
    title: 'Comentario Bíblico Matthew Henry',
    author: 'Matthew Henry',
    language: 'es',
    format: 'mybible_zip',
    downloadUrl: 'https://example.org/mhc.zip',
    sizeBytes: BigInt.from(2 * 1024 * 1024),
    isInstalled: false,
  );

  final egwRemote = RemoteModuleDto(
    id: 'cs_egw',
    sourceId: 'official_public',
    moduleType: 'epub',
    shortName: 'CS',
    title: 'El Conflicto de los Siglos',
    author: 'Elena G. de White',
    language: 'es',
    format: 'epub',
    downloadUrl: 'https://example.org/cs.epub',
    sizeBytes: BigInt.from(512 * 1024),
    isInstalled: false,
  );

  const dictRemote = RemoteModuleDto(
    id: 'strong_es',
    sourceId: 'official_public',
    moduleType: 'dictionary',
    shortName: 'STRONG',
    title: 'Diccionario Strong Español',
    author: 'James Strong',
    language: 'es',
    format: 'sqlite3',
    downloadUrl: 'https://example.org/strong.sqlite3',
    isInstalled: true,
  );

  void setDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  BibleBridgeClient createFakeBibleBridge({
    required List<ModuleSummary> Function() getInstalledBibles,
  }) {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return const [];
        }
        return getInstalledBibles();
      },
      importModule:
          ({
            required String sourceFilePath,
            required String moduleType,
          }) async => const ModuleSummary(
            id: 'rv1909',
            moduleType: 'bible',
            title: 'Reina-Valera 1909',
            shortName: 'RV1909',
            language: 'es',
            isIndexed: true,
          ),
      getBooks: ({required String moduleId}) async => const [
        BookInfo(
          bookNumber: 10,
          shortName: 'Gn',
          longName: 'Génesis',
          chapterCount: 50,
        ),
      ],
      getChapter:
          ({
            required String moduleId,
            required int bookNumber,
            required int chapter,
          }) async => const [
            VerseDto(
              bookNumber: 10,
              chapter: 1,
              verse: 1,
              plainText: 'En el principio creó Dios los cielos y la tierra.',
              richHtml: '',
            ),
          ],
      parseReference: ({required String input}) => const ParsedReferenceDto(
        bookNumber: 10,
        chapter: 1,
        verseStart: 1,
        verseEnd: 1,
        normalizedLabel: 'Gn 1:1',
      ),
    );
  }

  group('ModuleStoreDialog', () {
    testWidgets(
      'Catálogo filtra por categoría y texto, y Descargar actualiza barra de progreso en vivo e invalida módulos instalados',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var installedBibles = <ModuleSummary>[];
        var rv1909InstalledFlag = false;
        final downloadController = StreamController<DownloadProgressDto>();
        addTearDown(() {
          if (!downloadController.isClosed) {
            unawaited(downloadController.close());
          }
        });

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => const [
            ModuleSourceDto(
              id: 'official_public',
              name: 'Catálogo Público de Sela',
              url: 'https://sela-project.github.io/sela-catalog/registry.json',
              sourceFormat: 'sela_v1',
              enabled: true,
              lastSyncedAt: '2026-11-28T20:00:00Z',
            ),
          ],
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async => ModuleSourceDto(
                id: 'new_src',
                name: name,
                url: url,
                sourceFormat: sourceFormat,
                enabled: true,
              ),
          removeModuleSource: ({required String sourceId}) async {},
          fetchRemoteCatalog: ({String? sourceId}) async => [
            RemoteModuleDto(
              id: rv1909Remote.id,
              sourceId: rv1909Remote.sourceId,
              moduleType: rv1909Remote.moduleType,
              shortName: rv1909Remote.shortName,
              title: rv1909Remote.title,
              author: rv1909Remote.author,
              language: rv1909Remote.language,
              format: rv1909Remote.format,
              downloadUrl: rv1909Remote.downloadUrl,
              sha256: rv1909Remote.sha256,
              sizeBytes: rv1909Remote.sizeBytes,
              isInstalled: rv1909InstalledFlag,
            ),
            mhcRemote,
            egwRemote,
            dictRemote,
          ],
          downloadAndInstallModule: ({required RemoteModuleDto remote}) {
            expect(remote.id, 'rv1909');
            return downloadController.stream;
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(
                  getInstalledBibles: () => installedBibles,
                ),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        expect(await container.read(bibleModulesProvider.future), isEmpty);

        // Abrir el Gestor de Módulos desde la barra superior.
        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ModuleStoreDialog), findsOneWidget);
        expect(find.text('Reina-Valera 1909'), findsOneWidget);
        expect(find.text('Comentario Bíblico Matthew Henry'), findsOneWidget);
        expect(find.text('El Conflicto de los Siglos'), findsOneWidget);
        expect(find.text('Diccionario Strong Español'), findsOneWidget);

        // Filtrar por Comentario / CBA.
        await tester.tap(
          find.byKey(const ValueKey('module_store_category_commentary')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Comentario Bíblico Matthew Henry'), findsOneWidget);
        expect(find.text('Reina-Valera 1909'), findsNothing);

        // Filtrar por EGW / Libros.
        await tester.tap(
          find.byKey(const ValueKey('module_store_category_egwBooks')),
        );
        await tester.pumpAndSettle();
        expect(find.text('El Conflicto de los Siglos'), findsOneWidget);
        expect(find.text('Comentario Bíblico Matthew Henry'), findsNothing);

        // Filtrar por Biblia + búsqueda por texto.
        await tester.tap(
          find.byKey(const ValueKey('module_store_category_bible')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('module_store_catalog_search_field')),
          '1909',
        );
        await tester.pumpAndSettle();
        expect(find.text('Reina-Valera 1909'), findsOneWidget);

        // Iniciar descarga de RV1909 y emitir etapas del stream.
        await tester.tap(
          find.byKey(const ValueKey('module_store_download_rv1909')),
        );
        await tester.pump();

        // Etapa: downloading
        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'downloading',
            progressPct: 35,
            message: 'Descargando...',
          ),
        );
        await tester.pump(Duration.zero);
        expect(find.text('Descargando...'), findsOneWidget);
        expect(find.text('35%'), findsOneWidget);
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator),
              )
              .value,
          closeTo(0.35, 0.001),
        );

        // Etapa: verifying
        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'verifying',
            progressPct: 60,
            message: 'Verificando SHA-256...',
          ),
        );
        await tester.pump(Duration.zero);
        expect(find.text('Verificando SHA-256...'), findsOneWidget);
        expect(find.text('60%'), findsOneWidget);

        // Etapa: extracting
        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'extracting',
            progressPct: 75,
            message: 'Extrayendo...',
          ),
        );
        await tester.pump(Duration.zero);
        expect(find.text('Extrayendo...'), findsOneWidget);

        // Etapa: indexing
        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'indexing',
            progressPct: 90,
            message: 'Indexando FTS5...',
          ),
        );
        await tester.pump(Duration.zero);
        expect(find.text('Indexando FTS5...'), findsOneWidget);
        expect(find.text('90%'), findsOneWidget);

        // Etapa: done -> actualiza catálogo y módulos instalados del workspace.
        rv1909InstalledFlag = true;
        installedBibles = const [
          ModuleSummary(
            id: 'rv1909',
            moduleType: 'bible',
            title: 'Reina-Valera 1909',
            shortName: 'RV1909',
            language: 'es',
            isIndexed: true,
          ),
        ];
        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'done',
            progressPct: 100,
            message: 'Instalación completa',
          ),
        );
        unawaited(downloadController.close());
        await tester.pump(Duration.zero);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('module_store_installed_badge_rv1909')),
          findsOneWidget,
        );
        expect(container.read(bibleModulesProvider).valueOrNull, hasLength(1));
        expect(
          container.read(bibleModulesProvider).valueOrNull!.first.id,
          'rv1909',
        );
      },
    );

    testWidgets(
      'Repositorios lista fuentes, permite agregar sela_v1 y mybible_registry y eliminar una fuente',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final sources = <ModuleSourceDto>[
          const ModuleSourceDto(
            id: 'official_public',
            name: 'Catálogo Público de Sela',
            url: 'https://sela-project.github.io/sela-catalog/registry.json',
            sourceFormat: 'sela_v1',
            enabled: true,
            lastSyncedAt: '2026-11-28T20:00:00Z',
          ),
        ];
        final addedFormats = <String>[];
        final removedIds = <String>[];

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => List<ModuleSourceDto>.of(sources),
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async {
                addedFormats.add(sourceFormat);
                final created = ModuleSourceDto(
                  id: 'src_${sources.length + 1}',
                  name: name,
                  url: url,
                  sourceFormat: sourceFormat,
                  enabled: true,
                );
                sources.add(created);
                return created;
              },
          removeModuleSource: ({required String sourceId}) async {
            removedIds.add(sourceId);
            sources.removeWhere((s) => s.id == sourceId);
          },
          fetchRemoteCatalog: ({String? sourceId}) async => const [],
          downloadAndInstallModule: ({required RemoteModuleDto remote}) =>
              const Stream<DownloadProgressDto>.empty(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(getInstalledBibles: () => const []),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();

        // Cambiar a la pestaña "Repositorios".
        await tester.tap(
          find.byKey(const ValueKey('module_store_tab_sources')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Catálogo Público de Sela'), findsOneWidget);

        // 1) Agregar repositorio en formato sela_v1.
        await tester.tap(
          find.byKey(const ValueKey('module_store_add_source_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_name_field')),
          'Repo Sela Comunidad',
        );
        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_url_field')),
          'https://comunidad.ejemplo.org/registry.json',
        );
        await tester.tap(
          find.byKey(const ValueKey('module_store_format_sela_v1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('module_store_save_source_button')),
        );
        await tester.pumpAndSettle();

        expect(addedFormats, ['sela_v1']);
        expect(find.text('Repo Sela Comunidad'), findsOneWidget);

        // 2) Agregar repositorio en formato mybible_registry.
        await tester.tap(
          find.byKey(const ValueKey('module_store_add_source_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_name_field')),
          'Repo MyBible',
        );
        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_url_field')),
          'https://mybible.ejemplo.org/modules.registry.json',
        );
        await tester.tap(
          find.byKey(const ValueKey('module_store_format_mybible_registry')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('module_store_save_source_button')),
        );
        await tester.pumpAndSettle();

        expect(addedFormats, ['sela_v1', 'mybible_registry']);
        expect(find.text('Repo MyBible'), findsOneWidget);

        // 3) Eliminar el repositorio MyBible recién agregado.
        await tester.tap(
          find.byKey(const ValueKey('module_store_delete_source_src_3')),
        );
        await tester.pumpAndSettle();

        expect(removedIds, ['src_3']);
        expect(find.text('Repo MyBible'), findsNothing);
        expect(find.text('Repo Sela Comunidad'), findsOneWidget);
      },
    );

    testWidgets(
      'cierre prematuro del stream sin evento done marca error de interrupción sin marcar instalado',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var catalogFetchCount = 0;
        final downloadController = StreamController<DownloadProgressDto>();
        addTearDown(() {
          if (!downloadController.isClosed) {
            unawaited(downloadController.close());
          }
        });

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => const [],
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async => ModuleSourceDto(
                id: 's1',
                name: name,
                url: url,
                sourceFormat: sourceFormat,
                enabled: true,
              ),
          removeModuleSource: ({required String sourceId}) async {},
          fetchRemoteCatalog: ({String? sourceId}) async {
            catalogFetchCount += 1;
            return const [rv1909Remote];
          },
          downloadAndInstallModule: ({required RemoteModuleDto remote}) =>
              downloadController.stream,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(getInstalledBibles: () => const []),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();
        expect(catalogFetchCount, 1);

        await tester.tap(
          find.byKey(const ValueKey('module_store_download_rv1909')),
        );
        await tester.pump();

        downloadController.add(
          const DownloadProgressDto(
            moduleId: 'rv1909',
            stage: 'downloading',
            progressPct: 40,
            message: 'Descargando...',
          ),
        );
        await tester.pump(Duration.zero);

        // Cerrar el stream abruptamente sin emitir stage == 'done'.
        unawaited(downloadController.close());
        await tester.pump(Duration.zero);
        await tester.pumpAndSettle();

        final entry = container.read(moduleDownloadsProvider)['rv1909'];
        expect(entry, isNotNull);
        expect(entry!.isActive, isFalse);
        expect(entry.isCompleted, isFalse);
        expect(
          entry.errorMessage,
          'La descarga se interrumpió antes de completarse.',
        );
        expect(
          find.byKey(const ValueKey('module_store_installed_badge_rv1909')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('module_store_retry_rv1909')),
          findsOneWidget,
        );
        expect(
          find.text('La descarga se interrumpió antes de completarse.'),
          findsOneWidget,
        );
        // No invalidó el catálogo ni lo marcó instalado.
        expect(catalogFetchCount, 1);
      },
    );

    testWidgets(
      'Catálogo filtra por idioma (Todos / Español / Inglés), muestra origen y etiqueta eBible -> MyBible',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        const ebibleEs = RemoteModuleDto(
          id: 'ebible_sparv1909',
          sourceId: 'official_public',
          moduleType: 'bible',
          shortName: 'sparv1909',
          title: 'Reina-Valera 1909 (eBible)',
          author: 'eBible.org',
          language: 'es',
          format: 'ebible_vpl_zip',
          downloadUrl: 'https://ebible.org/Scriptures/spaRV1909_vpl.zip',
          isInstalled: false,
        );

        const tkjuEn = RemoteModuleDto(
          id: 'tkju_en',
          sourceId: 'public_tkju_mybible',
          moduleType: 'bible',
          shortName: 'TKJU',
          title: 'Timeless King James Update',
          author: 'TKJU',
          language: 'en',
          format: 'mybible_zip',
          downloadUrl: 'https://tkjubible.com/TKJU.zip',
          isInstalled: false,
        );

        const grcSbl = RemoteModuleDto(
          id: 'ebible_grcsbl',
          sourceId: 'official_public',
          moduleType: 'bible',
          shortName: 'grcsbl',
          title: 'SBL Greek New Testament',
          author: 'SBL',
          language: 'el',
          format: 'ebible_vpl_zip',
          downloadUrl: 'https://ebible.org/Scriptures/grcsbl_vpl.zip',
          isInstalled: false,
        );

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => const [
            ModuleSourceDto(
              id: 'official_public',
              name: 'eBible.org — Biblias Abiertas y Dominio Público',
              url: 'https://ebible.org/Scriptures/translations.csv',
              sourceFormat: 'ebible_catalog',
              enabled: true,
            ),
            ModuleSourceDto(
              id: 'public_tkju_mybible',
              name: 'TKJU — Timeless King James Update (MyBible)',
              url:
                  'https://tkjubible.com/wp-content/uploads/TKJUmyBible.registry.json',
              sourceFormat: 'mybible_registry',
              enabled: true,
            ),
          ],
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async => ModuleSourceDto(
                id: 'custom',
                name: name,
                url: url,
                sourceFormat: sourceFormat,
                enabled: true,
              ),
          removeModuleSource: ({required String sourceId}) async {},
          fetchRemoteCatalog: ({String? sourceId}) async => const [
            ebibleEs,
            tkjuEn,
            grcSbl,
          ],
          downloadAndInstallModule: ({required RemoteModuleDto remote}) =>
              const Stream<DownloadProgressDto>.empty(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(getInstalledBibles: () => const []),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();

        // Por defecto ("Todos") muestra todos los idiomas, origen y formato amigable.
        expect(find.text('Reina-Valera 1909 (eBible)'), findsOneWidget);
        expect(find.text('Timeless King James Update'), findsOneWidget);
        expect(find.text('SBL Greek New Testament'), findsOneWidget);
        expect(find.text('eBible -> MyBible'), findsNWidgets(2));
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('module_store_module_source_ebible_sparv1909'),
            ),
            matching: find.text(
              'eBible.org — Biblias Abiertas y Dominio Público',
            ),
          ),
          findsOneWidget,
        );

        // Filtrar por Español.
        await tester.tap(
          find.byKey(const ValueKey('module_store_language_es')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Reina-Valera 1909 (eBible)'), findsOneWidget);
        expect(find.text('Timeless King James Update'), findsNothing);
        expect(find.text('SBL Greek New Testament'), findsNothing);

        // Filtrar por Inglés.
        await tester.tap(
          find.byKey(const ValueKey('module_store_language_en')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Timeless King James Update'), findsOneWidget);
        expect(find.text('Reina-Valera 1909 (eBible)'), findsNothing);
        expect(find.text('SBL Greek New Testament'), findsNothing);

        // Volver a Todos.
        await tester.tap(
          find.byKey(const ValueKey('module_store_language_all')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Reina-Valera 1909 (eBible)'), findsOneWidget);
        expect(find.text('Timeless King James Update'), findsOneWidget);
        expect(find.text('SBL Greek New Testament'), findsOneWidget);
      },
    );

    testWidgets(
      'Selector de repositorio pasa sourceId a fetchRemoteCatalog y se resetea al borrar el repositorio filtrado',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        const ebibleEs = RemoteModuleDto(
          id: 'ebible_sparv1909',
          sourceId: 'official_public',
          moduleType: 'bible',
          shortName: 'sparv1909',
          title: 'Reina-Valera 1909 (eBible)',
          language: 'es',
          format: 'ebible_vpl_zip',
          downloadUrl: 'https://ebible.org/Scriptures/spaRV1909_vpl.zip',
          isInstalled: false,
        );
        const tkjuEn = RemoteModuleDto(
          id: 'tkju_en',
          sourceId: 'public_tkju_mybible',
          moduleType: 'bible',
          shortName: 'TKJU',
          title: 'Timeless King James Update',
          language: 'en',
          format: 'mybible_zip',
          downloadUrl: 'https://tkjubible.com/TKJU.zip',
          isInstalled: false,
        );

        final sources = <ModuleSourceDto>[
          const ModuleSourceDto(
            id: 'official_public',
            name: 'eBible.org — Biblias Abiertas y Dominio Público',
            url: 'https://ebible.org/Scriptures/translations.csv',
            sourceFormat: 'ebible_catalog',
            enabled: true,
          ),
          const ModuleSourceDto(
            id: 'public_tkju_mybible',
            name: 'TKJU — Timeless King James Update (MyBible)',
            url:
                'https://tkjubible.com/wp-content/uploads/TKJUmyBible.registry.json',
            sourceFormat: 'mybible_registry',
            enabled: true,
          ),
        ];
        final requestedSourceIds = <String?>[];

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => List<ModuleSourceDto>.of(sources),
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async => ModuleSourceDto(
                id: 'custom',
                name: name,
                url: url,
                sourceFormat: sourceFormat,
                enabled: true,
              ),
          removeModuleSource: ({required String sourceId}) async {
            sources.removeWhere((s) => s.id == sourceId);
          },
          fetchRemoteCatalog: ({String? sourceId}) async {
            requestedSourceIds.add(sourceId);
            final all = const [ebibleEs, tkjuEn];
            if (sourceId == null) {
              return all
                  .where((m) => sources.any((s) => s.id == m.sourceId))
                  .toList();
            }
            return all.where((m) => m.sourceId == sourceId).toList();
          },
          downloadAndInstallModule: ({required RemoteModuleDto remote}) =>
              const Stream<DownloadProgressDto>.empty(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(getInstalledBibles: () => const []),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();

        expect(requestedSourceIds, [null]);
        expect(find.text('Reina-Valera 1909 (eBible)'), findsOneWidget);
        expect(find.text('Timeless King James Update'), findsOneWidget);

        // Seleccionar repositorio TKJU en el dropdown.
        await tester.tap(
          find.byKey(const ValueKey('module_store_source_filter_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('TKJU — Timeless King James Update (MyBible)').last,
        );
        await tester.pumpAndSettle();

        expect(
          container.read(remoteCatalogSourceFilterProvider),
          'public_tkju_mybible',
        );
        expect(requestedSourceIds, [null, 'public_tkju_mybible']);
        expect(find.text('Timeless King James Update'), findsOneWidget);
        expect(find.text('Reina-Valera 1909 (eBible)'), findsNothing);

        // Eliminar el repositorio actualmente filtrado debe resetear el filtro a null.
        await tester.tap(
          find.byKey(const ValueKey('module_store_tab_sources')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            const ValueKey('module_store_delete_source_public_tkju_mybible'),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(remoteCatalogSourceFilterProvider), isNull);

        await tester.tap(
          find.byKey(const ValueKey('module_store_tab_catalog')),
        );
        await tester.pumpAndSettle();
        expect(requestedSourceIds.last, isNull);
        expect(find.text('Reina-Valera 1909 (eBible)'), findsOneWidget);
        expect(find.text('Timeless King James Update'), findsNothing);
      },
    );

    testWidgets(
      'Repositorios muestra múltiples fuentes precargadas con etiqueta Precargado y permite crear ebible_catalog',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final sources = <ModuleSourceDto>[
          const ModuleSourceDto(
            id: 'official_public',
            name: 'eBible.org — Biblias Abiertas y Dominio Público',
            url: 'https://ebible.org/Scriptures/translations.csv',
            sourceFormat: 'ebible_catalog',
            enabled: true,
          ),
          const ModuleSourceDto(
            id: 'public_tkju_mybible',
            name: 'TKJU — Timeless King James Update (MyBible)',
            url:
                'https://tkjubible.com/wp-content/uploads/TKJUmyBible.registry.json',
            sourceFormat: 'mybible_registry',
            enabled: true,
          ),
          const ModuleSourceDto(
            id: 'public_pearl_mybible',
            name: 'Pearl Bible NT (MyBible)',
            url: 'https://pearl-bible.com/mybible/registry.json',
            sourceFormat: 'mybible_registry',
            enabled: true,
          ),
        ];
        final addedFormats = <String>[];

        final registryBridge = RegistryBridgeClient(
          listModuleSources: () async => List<ModuleSourceDto>.of(sources),
          addModuleSource:
              ({
                required String name,
                required String url,
                required String sourceFormat,
              }) async {
                addedFormats.add(sourceFormat);
                final created = ModuleSourceDto(
                  id: 'custom_ebible',
                  name: name,
                  url: url,
                  sourceFormat: sourceFormat,
                  enabled: true,
                );
                sources.add(created);
                return created;
              },
          removeModuleSource: ({required String sourceId}) async {
            sources.removeWhere((s) => s.id == sourceId);
          },
          fetchRemoteCatalog: ({String? sourceId}) async => const [],
          downloadAndInstallModule: ({required RemoteModuleDto remote}) =>
              const Stream<DownloadProgressDto>.empty(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(getInstalledBibles: () => const []),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
              registryBridgeProvider.overrideWithValue(registryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_module_store_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('module_store_tab_sources')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('eBible.org — Biblias Abiertas y Dominio Público'),
          findsOneWidget,
        );
        expect(
          find.text('TKJU — Timeless King James Update (MyBible)'),
          findsOneWidget,
        );
        expect(find.text('Pearl Bible NT (MyBible)'), findsOneWidget);
        expect(find.text('Precargado'), findsNWidgets(3));
        expect(
          find.byKey(
            const ValueKey('module_store_source_preloaded_official_public'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey(
              'module_store_source_preloaded_public_tkju_mybible',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey(
              'module_store_source_preloaded_public_pearl_mybible',
            ),
          ),
          findsOneWidget,
        );

        // Agregar repositorio en formato ebible_catalog.
        await tester.tap(
          find.byKey(const ValueKey('module_store_add_source_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_name_field')),
          'Espejo eBible Local',
        );
        await tester.enterText(
          find.byKey(const ValueKey('module_store_source_url_field')),
          'https://mirror.ejemplo.org/translations.csv',
        );
        await tester.tap(
          find.byKey(const ValueKey('module_store_format_ebible_catalog')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('module_store_save_source_button')),
        );
        await tester.pumpAndSettle();

        expect(addedFormats, ['ebible_catalog']);
        expect(find.text('Espejo eBible Local'), findsOneWidget);
        // La nueva fuente personalizada no lleva etiqueta Precargado.
        expect(find.text('Precargado'), findsNWidgets(3));
      },
    );
  });
}
