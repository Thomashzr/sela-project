import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/library/providers/library_providers.dart';
import 'package:sela/features/library/widgets/epub_reader_panel.dart';
import 'package:sela/features/library/widgets/library_panel_view.dart';
import 'package:sela/features/library/widgets/pdf_reader_panel.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/search/providers/search_providers.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/library.dart';
import 'package:sela/src/rust/api/notes.dart';
import 'package:sela/src/rust/api/study.dart';

void main() {
  const diagnosticsStub = AppDiagnosticsSummary(
    appVersion: '0.1.0',
    sqliteVersion: '3.47.2',
    fts5Enabled: true,
    dataDir: '/tmp/sela-test',
    notesDir: '/tmp/sela-test/notes',
  );

  const rv1960 = ModuleSummary(
    id: 'rv1960',
    moduleType: 'bible',
    title: 'Reina-Valera 1960',
    shortName: 'RV1960',
    language: 'es',
    isIndexed: true,
  );

  const manualPdf = ModuleSummary(
    id: 'manual_pdf',
    moduleType: 'pdf',
    title: 'Manual de Estudio',
    shortName: 'MAN',
    language: 'es',
    isIndexed: true,
  );

  const csEpub = ModuleSummary(
    id: 'cs_egw',
    moduleType: 'epub',
    title: 'El Conflicto de los Siglos',
    shortName: 'CS',
    language: 'es',
    isIndexed: true,
  );

  const genesis = BookInfo(
    bookNumber: 10,
    shortName: 'Gn',
    longName: 'Génesis',
    chapterCount: 50,
  );

  const john = BookInfo(
    bookNumber: 430,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1360, 820),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  String? Function() mockClipboard(WidgetTester tester) {
    String? latestClipboard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            latestClipboard = args['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    return () => latestClipboard;
  }

  BibleBridgeClient createFakeBibleBridge({
    List<ModuleSummary> libraryModules = const [manualPdf, csEpub],
    Future<ModuleSummary> Function({
      required String sourceFilePath,
      required String moduleType,
    })?
    onImportModule,
  }) {
    final mutableLibrary = List<ModuleSummary>.of(libraryModules);
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'pdf') {
          return mutableLibrary
              .where((m) => m.moduleType == 'pdf')
              .toList(growable: false);
        }
        if (moduleType == 'epub') {
          return mutableLibrary
              .where((m) => m.moduleType == 'epub')
              .toList(growable: false);
        }
        if (moduleType == 'commentary') {
          return const [];
        }
        return const [rv1960];
      },
      importModule:
          ({required String sourceFilePath, required String moduleType}) async {
            if (onImportModule != null) {
              final created = await onImportModule(
                sourceFilePath: sourceFilePath,
                moduleType: moduleType,
              );
              mutableLibrary.add(created);
              return created;
            }
            final created = ModuleSummary(
              id: 'imported_${mutableLibrary.length + 1}',
              moduleType: moduleType,
              title: 'Documento Importado',
              shortName: 'IMP',
              language: 'es',
              isIndexed: true,
            );
            mutableLibrary.add(created);
            return created;
          },
      getBooks: ({required String moduleId}) async => const [genesis, john],
      getChapter:
          ({
            required String moduleId,
            required int bookNumber,
            required int chapter,
          }) async => [
            VerseDto(
              bookNumber: bookNumber,
              chapter: chapter,
              verse: 1,
              plainText: 'En el principio creó Dios los cielos y la tierra.',
              richHtml: '',
              isFavorite: false,
            ),
          ],
      parseReference: ({required String input}) => const ParsedReferenceDto(
        bookNumber: 430,
        chapter: 3,
        verseStart: 16,
        verseEnd: 16,
        normalizedLabel: 'Jn 3:16',
      ),
    );
  }

  StudyBridgeClient createFakeStudyBridge() {
    return StudyBridgeClient(
      getCommentariesForVerse: ({
        required List<String> moduleIds,
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async => const [],
      upsertHighlight: ({
        required int bookNumber,
        required int chapter,
        required int verse,
        required String category,
        required String colorHex,
        String? shortNote,
      }) async {},
      removeHighlight: ({
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async {},
      searchGlobal: ({
        required String query,
        required SearchFiltersDto filters,
      }) async => const [],
    );
  }

  NotesBridgeClient createFakeNotesBridge({
    Map<String, NoteDetailDto>? initialNotes,
  }) {
    final store = Map<String, NoteDetailDto>.from(initialNotes ?? const {});
    return NotesBridgeClient(
      listNotes: ({String? noteType}) async =>
          store.values.map((e) => e.summary).toList(growable: false),
      readNote: ({required String noteId}) async => store[noteId]!,
      saveNote:
          ({
            String? noteId,
            required String title,
            required String noteType,
            required List<String> tags,
            required String markdownBody,
          }) async {
            final id = noteId ?? 'note_1';
            final summary = NoteSummaryDto(
              id: id,
              title: title,
              noteType: noteType,
              filePath: '/tmp/sela-test/notes/$id.md',
              tags: tags,
              updatedAt: '2026-11-29T12:00:00Z',
            );
            store[id] = NoteDetailDto(
              summary: summary,
              markdownBody: markdownBody,
            );
            return summary;
          },
      getBacklinksForVerse: ({
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async => const [],
      resolveCitationCommand:
          ({required String command, required String defaultBibleId}) async =>
              const CitationResolutionDto(
                headerLabel: 'Jn 3:16',
                contentMarkdown: '> Texto',
                sourceUri: 'bible://ref/430/3/16',
              ),
    );
  }

  group('Helpers puros de biblioteca y citas vivas', () {
    test(
      'parseDocLocator convierte page=N y chapter=N (1-based -> 0-based)',
      () {
        final pdfLoc = parseDocLocator('page=42');
        expect(pdfLoc.pageNumber, 42);
        expect(pdfLoc.chapterIndex, isNull);

        final epubLoc = parseDocLocator('chapter=24&egw=CS%20423.1');
        expect(epubLoc.pageNumber, isNull);
        expect(epubLoc.chapterIndex, 23);

        final withHash = parseDocLocator('#chapter=1');
        expect(withHash.chapterIndex, 0);

        final invalid = parseDocLocator('chapter=0&page=-2');
        expect(invalid.pageNumber, isNull);
        expect(invalid.chapterIndex, isNull);
      },
    );

    test(
      'extractFirstEgwCode extrae códigos válidos y devuelve null si faltan',
      () {
        expect(
          extractFirstEgwCode('<p>El santuario {CS 423.1} y {CS 423.2}.</p>'),
          'CS 423.1',
        );
        expect(extractFirstEgwCode('Texto {1MS 12.2}'), '1MS 12.2');
        expect(extractFirstEgwCode('Texto {DTG 152}'), 'DTG 152');
        expect(extractFirstEgwCode('Sin código EGW presente'), isNull);
      },
    );

    test(
      'formatLiveDocumentCitation formatea con y sin egwRefCode y sin texto',
      () {
        final withEgw = formatLiveDocumentCitation(
          quoteText: 'La purificación del santuario celestial.',
          moduleId: 'cs_egw',
          moduleTitle: 'El Conflicto de los Siglos',
          locator: 'chapter=24',
          locatorLabel: 'Cap. 24',
          egwRefCode: 'CS 423.1',
        );
        expect(
          withEgw,
          '> "La purificación del santuario celestial."\n'
          '> — [El Conflicto de los Siglos, {CS 423.1}](doc://cs_egw#chapter=24&egw=CS%20423.1)',
        );

        final withoutEgw = formatLiveDocumentCitation(
          quoteText: 'Principio hermenéutico central.',
          moduleId: 'manual_pdf',
          moduleTitle: 'Manual de Estudio',
          locator: 'page=42',
          locatorLabel: 'Pág. 42',
        );
        expect(
          withoutEgw,
          '> "Principio hermenéutico central."\n'
          '> — [Manual de Estudio, Pág. 42](doc://manual_pdf#page=42)',
        );

        final emptyQuote = formatLiveDocumentCitation(
          quoteText: '   ',
          moduleId: 'cs_egw',
          moduleTitle: 'El Conflicto de los Siglos',
          locator: 'chapter=24',
          locatorLabel: 'Cap. 24',
          egwRefCode: 'CS 423.1',
        );
        expect(
          emptyQuote,
          '> — [El Conflicto de los Siglos, {CS 423.1}](doc://cs_egw#chapter=24&egw=CS%20423.1)',
        );
      },
    );
  });

  group('PdfReaderPanel', () {
    testWidgets(
      'renderiza canvas inyectado, navega páginas, muestra badge EGW y copia cita viva doc://',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final readClipboard = mockClipboard(tester);
        var reportedPageCount = false;

        final libraryBridge = LibraryBridge(
          getDocumentPath: ({required String moduleId}) async =>
              '/tmp/sela-test/$moduleId.pdf',
          getEpubChapterHtml: ({
            required String moduleId,
            required int chapterIndex,
          }) async => '',
          resolveDocUri: ({required String uri}) async {
            if (uri.contains('page=2')) {
              return const DocLocationDto(
                moduleId: 'manual_pdf',
                moduleTitle: 'Manual de Estudio',
                filePath: '/tmp/sela-test/manual_pdf.pdf',
                locator: 'page=2',
                locatorLabel: 'Pág. 2',
                egwRefCode: 'CS 423.1',
              );
            }
            return const DocLocationDto(
              moduleId: 'manual_pdf',
              moduleTitle: 'Manual de Estudio',
              filePath: '/tmp/sela-test/manual_pdf.pdf',
              locator: 'page=1',
              locatorLabel: 'Pág. 1',
              egwRefCode: null,
            );
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(libraryModules: const [manualPdf]),
              ),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: LibraryPanelView(
                  panelId: 'panel_library_pdf_test',
                  linkSetId: LinkSetId.a,
                  pdfCanvasBuilder: (context, config) {
                    if (!reportedPageCount) {
                      reportedPageCount = true;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        config.onPageCountChanged(120);
                        config.onSelectedTextChanged(
                          'Texto seleccionado del PDF.',
                        );
                      });
                    }
                    return Center(
                      child: Text(
                        'PDF:${config.filePath}:P${config.pageNumber}',
                        key: const ValueKey('fake_pdf_canvas'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PdfReaderPanel), findsOneWidget);
        expect(
          find.text('PDF:/tmp/sela-test/manual_pdf.pdf:P1'),
          findsOneWidget,
        );
        expect(find.text('Pág. 1 / 120'), findsOneWidget);
        expect(find.byKey(const ValueKey('pdf_egw_badge')), findsNothing);

        // Copiar cita viva en página 1 (sin código EGW).
        await tester.tap(
          find.byKey(const ValueKey('pdf_copy_live_citation_button')),
        );
        await tester.pumpAndSettle();

        expect(
          readClipboard(),
          '> "Texto seleccionado del PDF."\n'
          '> — [Manual de Estudio, Pág. 1](doc://manual_pdf#page=1)',
        );

        // Avanzar a página 2: debe mostrar badge {CS 423.1} y actualizar la cita viva.
        await tester.tap(find.byKey(const ValueKey('pdf_next_page_button')));
        await tester.pumpAndSettle();

        expect(find.text('Pág. 2 / 120'), findsOneWidget);
        expect(
          find.text('PDF:/tmp/sela-test/manual_pdf.pdf:P2'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('pdf_egw_badge')), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pdf_copy_live_citation_button')),
        );
        await tester.pumpAndSettle();

        expect(
          readClipboard(),
          '> "Texto seleccionado del PDF."\n'
          '> — [Manual de Estudio, {CS 423.1}](doc://manual_pdf#page=2&egw=CS%20423.1)',
        );
      },
    );

    testWidgets(
      'conserva activeEgwRefCode cuando el canvas PDF re-emite onPageNumberChanged para la misma página tras navegar o abrir doc://',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final readClipboard = mockClipboard(tester);
        PdfViewerCanvasConfig? latestConfig;

        final libraryBridge = LibraryBridge(
          getDocumentPath: ({required String moduleId}) async =>
              '/tmp/sela-test/$moduleId.pdf',
          getEpubChapterHtml: ({
            required String moduleId,
            required int chapterIndex,
          }) async => '',
          resolveDocUri: ({required String uri}) async {
            if (uri.contains('page=2')) {
              return const DocLocationDto(
                moduleId: 'manual_pdf',
                moduleTitle: 'Manual de Estudio',
                filePath: '/tmp/sela-test/manual_pdf.pdf',
                locator: 'page=2',
                locatorLabel: 'Pág. 2',
                egwRefCode: 'CS 423.1',
              );
            }
            return const DocLocationDto(
              moduleId: 'manual_pdf',
              moduleTitle: 'Manual de Estudio',
              filePath: '/tmp/sela-test/manual_pdf.pdf',
              locator: 'page=1',
              locatorLabel: 'Pág. 1',
              egwRefCode: null,
            );
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(libraryModules: const [manualPdf]),
              ),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: LibraryPanelView(
                  panelId: 'panel_library_pdf_preserve_test',
                  linkSetId: LinkSetId.a,
                  pdfCanvasBuilder: (context, config) {
                    latestConfig = config;
                    return Center(
                      child: Text(
                        'PDF:P${config.pageNumber}',
                        key: const ValueKey('fake_pdf_canvas_preserve'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Navegar a página 2 mediante botón '>' y simular callback redundante onPageNumberChanged(2).
        await tester.tap(find.byKey(const ValueKey('pdf_next_page_button')));
        await tester.pumpAndSettle();

        expect(find.text('{CS 423.1}'), findsOneWidget);
        latestConfig!.onPageNumberChanged(2);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pdf_egw_badge')), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pdf_copy_live_citation_button')),
        );
        await tester.pumpAndSettle();
        expect(
          readClipboard(),
          '> — [Manual de Estudio, {CS 423.1}](doc://manual_pdf#page=2&egw=CS%20423.1)',
        );

        // 2. Abrir vía docNavigationControllerProvider.openDocUri en WorkspaceShell y re-emitir onPageNumberChanged(2).
        PdfViewerCanvasConfig? shellCanvasConfig;
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(libraryModules: const [manualPdf]),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: SelaApp(
              pdfCanvasBuilder: (context, config) {
                shellCanvasConfig = config;
                return Center(
                  child: Text(
                    'ShellPDF:P${config.pageNumber}',
                    key: const ValueKey('fake_shell_pdf_canvas'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final shellContainer = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        await shellContainer
            .read(docNavigationControllerProvider)
            .openDocUri('doc://manual_pdf#page=2&egw=CS%20423.1');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pdf_egw_badge')), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);

        shellCanvasConfig!.onPageNumberChanged(2);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pdf_egw_badge')), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pdf_copy_live_citation_button')),
        );
        await tester.pumpAndSettle();
        expect(
          readClipboard(),
          '> — [Manual de Estudio, {CS 423.1}](doc://manual_pdf#page=2&egw=CS%20423.1)',
        );
      },
    );
  });

  group('EpubReaderPanel', () {
    testWidgets(
      'renderiza HTML con Literata 1.65 maxWidth 720, detecta {CS 423.1}, navega capítulos, enlaza bible://ref y copia cita viva',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final readClipboard = mockClipboard(tester);

        final libraryBridge = LibraryBridge(
          getDocumentPath: ({required String moduleId}) async =>
              '/tmp/sela-test/$moduleId.epub',
          getEpubChapterHtml:
              ({required String moduleId, required int chapterIndex}) async {
                if (chapterIndex == 0) {
                  return '<p>Capítulo inicial {CS 423.1}. Ver <a href="bible://ref/430/3/16">Juan 3:16</a>.</p>';
                }
                return '<p>Segundo capítulo {CS 424.2} sobre la fe.</p>';
              },
          resolveDocUri: ({required String uri}) async => const DocLocationDto(
            moduleId: 'cs_egw',
            moduleTitle: 'El Conflicto de los Siglos',
            filePath: '/tmp/sela-test/cs_egw.epub',
            locator: 'chapter=1',
            locatorLabel: 'Cap. 1',
            egwRefCode: 'CS 423.1',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(libraryModules: const [csEpub]),
              ),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: LibraryPanelView(
                  panelId: 'panel_library_epub_test',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(EpubReaderPanel), findsOneWidget);
        expect(find.text('Cap. 1'), findsOneWidget);
        expect(find.byKey(const ValueKey('epub_egw_badge')), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);
        expect(
          find.textContaining('Capítulo inicial', findRichText: true),
          findsOneWidget,
        );

        final htmlWidget = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        expect(htmlWidget.textStyle?.fontFamily, 'Literata');
        expect(htmlWidget.textStyle?.height, 1.65);

        final constrainedFinder = find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 720,
        );
        expect(constrainedFinder, findsOneWidget);

        // Copiar cita viva del capítulo 1 con {CS 423.1}.
        await tester.tap(
          find.byKey(const ValueKey('epub_copy_live_citation_button')),
        );
        await tester.pumpAndSettle();

        expect(
          readClipboard(),
          '> — [El Conflicto de los Siglos, {CS 423.1}](doc://cs_egw#chapter=1&egw=CS%20423.1)',
        );

        // Navegar al capítulo siguiente.
        await tester.tap(
          find.byKey(const ValueKey('epub_next_chapter_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cap. 2'), findsOneWidget);
        expect(find.text('{CS 424.2}'), findsOneWidget);
        expect(
          find.textContaining('Segundo capítulo', findRichText: true),
          findsOneWidget,
        );

        // Volver al capítulo 1 y verificar onTapUrl de bible://ref/...
        await tester.tap(
          find.byKey(const ValueKey('epub_prev_chapter_button')),
        );
        await tester.pumpAndSettle();

        final updatedHtmlWidget = tester.widget<HtmlWidget>(
          find.byType(HtmlWidget),
        );
        final handled = await updatedHtmlWidget.onTapUrl!(
          'bible://ref/430/3/16',
        );
        expect(handled, isTrue);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(EpubReaderPanel)),
        );
        // Al estar en LinkSetId.a pero sin WorkspacePanelConfig registrado en este test aislado,
        // PanelNavigationController lee LinkSetId.none -> panelLocalReferenceProvider.
        final localRef = container.read(
          panelLocalReferenceProvider('panel_library_epub_test'),
        );
        expect(localRef.bookNumber, 430);
        expect(localRef.chapter, 3);
        expect(localRef.verse, 16);
      },
    );
  });

  group('Integración Workspace, Editor y Búsqueda', () {
    testWidgets(
      'WorkspaceShell muestra estado vacío de Biblioteca, permite importar EPUB y actualiza cabecera dinámica',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final libraryBridge = LibraryBridge(
          getDocumentPath: ({required String moduleId}) async =>
              '/tmp/sela-test/$moduleId.epub',
          getEpubChapterHtml: ({
            required String moduleId,
            required int chapterIndex,
          }) async => '<p>Texto importado {CS 10.1}.</p>',
          resolveDocUri: ({required String uri}) async => const DocLocationDto(
            moduleId: 'cs_egw',
            moduleTitle: 'El Conflicto de los Siglos',
            filePath: '/tmp/sela-test/cs_egw.epub',
            locator: 'chapter=1',
            locatorLabel: 'Cap. 1',
            egwRefCode: 'CS 10.1',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(
                  libraryModules: const [],
                  onImportModule:
                      ({
                        required String sourceFilePath,
                        required String moduleType,
                      }) async {
                        expect(moduleType, 'epub');
                        return csEpub;
                      },
                ),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: SelaApp(
              onPickDocumentFile: () async => '/tmp/conflicto.epub',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_add_library_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('No hay documentos en la biblioteca'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('library_empty_import_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('library_empty_import_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Biblioteca · CS'), findsOneWidget);
        expect(find.byType(EpubReaderPanel), findsOneWidget);
        expect(find.text('{CS 10.1}'), findsOneWidget);
      },
    );

    testWidgets(
      'SermonEditorPanel intercepta enlaces doc://, llama resolveDocUri, abre panel Library y navega al capítulo y EGW exacto',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final resolvedUris = <String>[];

        final libraryBridge = LibraryBridge(
          getDocumentPath: ({required String moduleId}) async =>
              '/tmp/sela-test/$moduleId.epub',
          getEpubChapterHtml:
              ({required String moduleId, required int chapterIndex}) async {
                if (chapterIndex == 23) {
                  return '<p>En el año 1844 comenzó el juicio investigador {CS 423.1}.</p>';
                }
                return '<p>Otro capítulo.</p>';
              },
          resolveDocUri: ({required String uri}) async {
            resolvedUris.add(uri);
            return const DocLocationDto(
              moduleId: 'cs_egw',
              moduleTitle: 'El Conflicto de los Siglos',
              filePath: '/tmp/sela-test/cs_egw.epub',
              locator: 'chapter=24',
              locatorLabel: 'Cap. 24',
              egwRefCode: 'CS 423.1',
            );
          },
        );

        final notesBridge = createFakeNotesBridge(
          initialNotes: {
            'sermon_egw': const NoteDetailDto(
              summary: NoteSummaryDto(
                id: 'sermon_egw',
                title: 'Sermón del Santuario',
                noteType: 'sermon',
                filePath: '/tmp/sela-test/notes/sermon_egw.md',
                tags: ['santuario'],
                updatedAt: '2026-11-29T12:00:00Z',
              ),
              markdownBody: 'Cita clave [El Conflicto de los Siglos, {CS 423.1}](doc://cs_egw#chapter=24&egw=CS%20423.1).',
            ),
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(libraryModules: const [csEpub]),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(notesBridge),
              libraryBridgeProvider.overrideWithValue(libraryBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Abrir Notas y cargar el sermón con el enlace doc://.
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_notes_button')),
        );
        await tester.pumpAndSettle();
        await container
            .read(noteEditorControllerProvider.notifier)
            .openNote('sermon_egw');
        await tester.pumpAndSettle();

        final editorWidget = tester.widget<AppFlowyEditor>(
          find.byType(AppFlowyEditor),
        );
        final decorator = editorWidget.editorStyle.textSpanDecorator!;
        final firstNode = editorWidget.editorState.document.root.children.first;
        final decoratedSpan = decorator(
          tester.element(find.byType(AppFlowyEditor)),
          firstNode,
          0,
          TextInsert(
            'El Conflicto de los Siglos, {CS 423.1}',
            attributes: {
              AppFlowyRichTextKeys.href:
                  'doc://cs_egw#chapter=24&egw=CS%20423.1',
            },
          ),
          const TextSpan(text: 'El Conflicto de los Siglos, {CS 423.1}'),
          const TextSpan(text: 'El Conflicto de los Siglos, {CS 423.1}'),
        );

        expect(decoratedSpan, isA<TextSpan>());
        final recognizer = (decoratedSpan as TextSpan).recognizer;
        expect(recognizer, isNotNull);
        (recognizer as dynamic).onTap!();
        await tester.pumpAndSettle();

        expect(resolvedUris, ['doc://cs_egw#chapter=24&egw=CS%20423.1']);

        final libraryPanels = container
            .read(workspacePanelsProvider)
            .where((p) => p.type == WorkspacePanelType.library)
            .toList();
        expect(libraryPanels, hasLength(1));
        expect(libraryPanels.single.moduleId, 'cs_egw');

        final docState = container.read(
          panelDocumentStateProvider(libraryPanels.single.id),
        );
        expect(docState.chapterIndex, 23);
        expect(docState.activeEgwRefCode, 'CS 423.1');
        expect(find.text('Biblioteca · CS'), findsOneWidget);
        expect(find.text('Cap. 24'), findsOneWidget);
        expect(find.text('{CS 423.1}'), findsOneWidget);
        expect(
          find.textContaining('juicio investigador', findRichText: true),
          findsOneWidget,
        );
      },
    );

    test('SearchPaletteNotifier.navigateToSearchHit soporta hits epub y pdf abriendo Library', () async {
      final resolvedUris = <String>[];
      final libraryBridge = LibraryBridge(
        getDocumentPath: ({required String moduleId}) async =>
            '/tmp/sela-test/$moduleId',
        getEpubChapterHtml: ({
          required String moduleId,
          required int chapterIndex,
        }) async => '',
        resolveDocUri: ({required String uri}) async {
          resolvedUris.add(uri);
          if (uri.startsWith('doc://cs_egw')) {
            return const DocLocationDto(
              moduleId: 'cs_egw',
              moduleTitle: 'El Conflicto de los Siglos',
              filePath: '/tmp/sela-test/cs_egw.epub',
              locator: 'chapter=24',
              locatorLabel: 'Cap. 24',
              egwRefCode: 'CS 423.1',
            );
          }
          return const DocLocationDto(
            moduleId: 'manual_pdf',
            moduleTitle: 'Manual de Estudio',
            filePath: '/tmp/sela-test/manual_pdf.pdf',
            locator: 'page=42',
            locatorLabel: 'Pág. 42',
            egwRefCode: null,
          );
        },
      );

      final container = ProviderContainer(
        overrides: [
          appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
          bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
          studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
          libraryBridgeProvider.overrideWithValue(libraryBridge),
        ],
      );
      addTearDown(container.dispose);

      final subscription = container.listen(searchPaletteProvider, (_, _) {});
      addTearDown(subscription.close);

      final notifier = container.read(searchPaletteProvider.notifier);

      final epubHandled = notifier.navigateToSearchHit(
        const SearchHitDto(
          sourceType: 'epub',
          sourceId: 'cs_egw',
          titleLabel: 'El Conflicto de los Siglos · Cap. 24',
          snippetHtml: '<mark>santuario</mark> celestial',
          locationKey: 'chapter=24',
        ),
      );
      expect(epubHandled, isTrue);

      // Esperar microtasks del Future lanzado por openDocUri.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(resolvedUris, ['doc://cs_egw#chapter=24']);
      final panelsAfterEpub = container.read(workspacePanelsProvider);
      final libraryPanel = panelsAfterEpub.firstWhere(
        (p) => p.type == WorkspacePanelType.library,
      );
      expect(libraryPanel.moduleId, 'cs_egw');
      final epubState = container.read(
        panelDocumentStateProvider(libraryPanel.id),
      );
      expect(epubState.chapterIndex, 23);
      expect(epubState.activeEgwRefCode, 'CS 423.1');

      final pdfHandled = notifier.navigateToSearchHit(
        const SearchHitDto(
          sourceType: 'pdf',
          sourceId: 'manual_pdf',
          titleLabel: 'Manual de Estudio · Pág. 42',
          snippetHtml: '<mark>principio</mark>',
          locationKey: 'page=42',
        ),
      );
      expect(pdfHandled, isTrue);

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(resolvedUris, [
        'doc://cs_egw#chapter=24',
        'doc://manual_pdf#page=42',
      ]);
      final updatedPanel = container
          .read(workspacePanelsProvider)
          .firstWhere((p) => p.type == WorkspacePanelType.library);
      expect(updatedPanel.moduleId, 'manual_pdf');
      final pdfState = container.read(
        panelDocumentStateProvider(updatedPanel.id),
      );
      expect(pdfState.pageNumber, 42);
      expect(pdfState.activeEgwRefCode, isNull);
    });
  });
}
