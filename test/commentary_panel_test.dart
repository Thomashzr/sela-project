import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/commentary/widgets/commentary_panel_view.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/src/rust/api/bible.dart';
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

  const cbaModule = ModuleSummary(
    id: 'cba_es',
    moduleType: 'commentary',
    title: 'Comentario Bíblico Adventista',
    shortName: 'CBA',
    language: 'es',
    isIndexed: true,
  );

  const egwModule = ModuleSummary(
    id: 'egw_cs',
    moduleType: 'commentary',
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
    bookNumber: 500,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(900, 700),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  BibleBridgeClient createFakeBibleBridge({
    required List<ModuleSummary> commentaryModules,
  }) {
    final mutableCommentaries = List<ModuleSummary>.from(commentaryModules);
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return List.unmodifiable(mutableCommentaries);
        }
        return const [rv1960];
      },
      importModule:
          ({required String sourceFilePath, required String moduleType}) async {
            mutableCommentaries.add(cbaModule);
            return cbaModule;
          },
      getBooks: ({required String moduleId}) async => const [genesis, john],
      getChapter: ({
        required String moduleId,
        required int bookNumber,
        required int chapter,
      }) async => const [],
      parseReference: ({required String input}) => const ParsedReferenceDto(
        bookNumber: 10,
        chapter: 1,
        normalizedLabel: 'Gn 1',
      ),
    );
  }

  NotesBridgeClient createFakeNotesBridge() {
    return NotesBridgeClient(
      listNotes: ({String? noteType}) async => const [],
      readNote: ({required String noteId}) async => throw UnimplementedError(),
      saveNote: ({
        String? noteId,
        required String title,
        required String noteType,
        required List<String> tags,
        required String markdownBody,
      }) async => throw UnimplementedError(),
      getBacklinksForVerse: ({
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async => const [],
      resolveCitationCommand: ({
        required String command,
        required String defaultBibleId,
      }) async => throw UnimplementedError(),
    );
  }

  Widget buildCommentaryHost({
    required BibleBridgeClient bibleBridge,
    required StudyBridgeClient studyBridge,
    NotesBridgeClient? notesBridge,
    PickCommentaryFileFn? onPickCommentaryFile,
  }) {
    return ProviderScope(
      overrides: [
        appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
        bibleBridgeProvider.overrideWithValue(bibleBridge),
        studyBridgeProvider.overrideWithValue(studyBridge),
        notesBridgeProvider.overrideWithValue(
          notesBridge ?? createFakeNotesBridge(),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CommentaryPanelView(
            panelId: WorkspacePanelsNotifier.defaultCommentaryPanelId,
            linkSetId: LinkSetId.a,
            onPickCommentaryFile: onPickCommentaryFile,
          ),
        ),
      ),
    );
  }

  group('parseBibleRefUri', () {
    test('parsea URIs bible://ref válidas con o sin versículo', () {
      expect(parseBibleRefUri('bible://ref/500/3/16'), (
        bookNumber: 500,
        chapter: 3,
        verse: 16,
      ));
      expect(parseBibleRefUri('bible://ref/10/1'), (
        bookNumber: 10,
        chapter: 1,
        verse: null,
      ));
      expect(parseBibleRefUri('  bible://ref/430/3/17/  '), (
        bookNumber: 430,
        chapter: 3,
        verse: 17,
      ));
    });

    test('rechaza URIs inválidas o de otros esquemas', () {
      expect(parseBibleRefUri(''), isNull);
      expect(parseBibleRefUri('https://example.com/500/3/16'), isNull);
      expect(parseBibleRefUri('bible://other/500/3/16'), isNull);
      expect(parseBibleRefUri('bible://ref/500'), isNull);
      expect(parseBibleRefUri('bible://ref/500/3/16/extra'), isNull);
      expect(parseBibleRefUri('bible://ref/abc/3/16'), isNull);
      expect(parseBibleRefUri('bible://ref/0/3/16'), isNull);
      expect(parseBibleRefUri('bible://ref/500/0/16'), isNull);
      expect(parseBibleRefUri('bible://ref/500/3/0'), isNull);
      expect(parseBibleRefUri('bible://ref/500//16'), isNull);
    });
  });

  group('CommentaryPanelView', () {
    testWidgets(
      'reacciona a cambios de linkSetProvider(LinkSetId.a) y renderiza HTML',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final capturedCalls = <(List<String>, int, int, int)>[];
        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse:
              ({
                required List<String> moduleIds,
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                capturedCalls.add((moduleIds, bookNumber, chapter, verse));
                if (bookNumber == 10 && chapter == 1 && verse == 1) {
                  return const [
                    CommentaryEntryDto(
                      moduleId: 'cba_es',
                      moduleShortName: 'CBA',
                      rangeLabel: 'Gn 1:1',
                      htmlContent:
                          '<p>En el principio Dios creó los cielos.</p>',
                    ),
                  ];
                }
                if (bookNumber == 500 && chapter == 3 && verse == 16) {
                  return const [
                    CommentaryEntryDto(
                      moduleId: 'cba_es',
                      moduleShortName: 'CBA',
                      rangeLabel: 'Jn 3:16',
                      htmlContent:
                          '<p>El amor redentor expresado en <b>Cristo</b>.</p>',
                    ),
                  ];
                }
                return const [];
              },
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

        await tester.pumpWidget(
          buildCommentaryHost(
            bibleBridge: createFakeBibleBridge(
              commentaryModules: const [cbaModule, egwModule],
            ),
            studyBridge: studyBridge,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(find.text('CBA'), findsWidgets);
        expect(find.text('Gn 1:1'), findsOneWidget);
        expect(find.byType(HtmlWidget), findsOneWidget);
        expect(
          find.textContaining(
            'En el principio Dios creó los cielos.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(capturedCalls.last.$1, ['cba_es', 'egw_cs']);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(CommentaryPanelView)),
        );
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 16);
        await tester.pumpAndSettle();

        expect(find.text('Juan 3:16'), findsOneWidget);
        expect(find.text('Jn 3:16'), findsOneWidget);
        expect(
          find.textContaining(
            'El amor redentor expresado en Cristo.',
            findRichText: true,
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'intercepta enlace bible://ref/500/3/16 en HtmlWidget y actualiza linkSetProvider(LinkSetId.a)',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse:
              ({
                required List<String> moduleIds,
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                if (bookNumber == 10 && chapter == 1 && verse == 1) {
                  return const [
                    CommentaryEntryDto(
                      moduleId: 'egw_cs',
                      moduleShortName: 'CS',
                      rangeLabel: '{CS 423.1}',
                      htmlContent: '<p>Ver promesa en <a href="bible://ref/500/3/16">Juan 3:16</a>.</p>',
                    ),
                  ];
                }
                return const [
                  CommentaryEntryDto(
                    moduleId: 'egw_cs',
                    moduleShortName: 'CS',
                    rangeLabel: 'Jn 3:16',
                    htmlContent: '<p>Comentario sincronizado de Juan 3:16.</p>',
                  ),
                ];
              },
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

        await tester.pumpWidget(
          buildCommentaryHost(
            bibleBridge: createFakeBibleBridge(
              commentaryModules: const [egwModule],
            ),
            studyBridge: studyBridge,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('{CS 423.1}'), findsOneWidget);
        final htmlWidget = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        final handled = await htmlWidget.onTapUrl!('bible://ref/500/3/16');
        expect(handled, isTrue);

        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(CommentaryPanelView)),
        );
        final updatedRef = container.read(linkSetProvider(LinkSetId.a));
        expect(updatedRef.bookNumber, 500);
        expect(updatedRef.chapter, 3);
        expect(updatedRef.verse, 16);
        expect(find.text('Juan 3:16'), findsOneWidget);
        expect(
          find.textContaining(
            'Comentario sincronizado de Juan 3:16.',
            findRichText: true,
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'muestra estado vacío sin módulos, permite importar y filtra por módulo',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var importCalled = false;
        final requestedModuleLists = <List<String>>[];

        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse:
              ({
                required List<String> moduleIds,
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                requestedModuleLists.add(moduleIds);
                return [
                  if (moduleIds.contains('cba_es'))
                    const CommentaryEntryDto(
                      moduleId: 'cba_es',
                      moduleShortName: 'CBA',
                      rangeLabel: 'Gn 1:1',
                      htmlContent: '<p>Nota del CBA.</p>',
                    ),
                  if (moduleIds.contains('egw_cs'))
                    const CommentaryEntryDto(
                      moduleId: 'egw_cs',
                      moduleShortName: 'CS',
                      rangeLabel: '{CS 10.1}',
                      htmlContent: '<p>Nota de EGW.</p>',
                    ),
                ];
              },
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

        // 1) Estado vacío sin módulos instalados e importación desde el botón.
        await tester.pumpWidget(
          buildCommentaryHost(
            bibleBridge: createFakeBibleBridge(commentaryModules: const []),
            studyBridge: studyBridge,
            onPickCommentaryFile: () async {
              importCalled = true;
              return '/tmp/cba.commentaries.SQLite3';
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('No hay módulos de comentarios instalados'),
          findsOneWidget,
        );
        expect(find.text('Importar archivo .SQLite3'), findsOneWidget);

        await tester.tap(find.text('Importar archivo .SQLite3'));
        await tester.pumpAndSettle();

        expect(importCalled, isTrue);
        expect(find.text('Nota del CBA.', findRichText: true), findsOneWidget);

        // 2) Filtro por módulo específico cuando hay CBA y CS instalados.
        await tester.pumpWidget(
          buildCommentaryHost(
            bibleBridge: createFakeBibleBridge(
              commentaryModules: const [cbaModule, egwModule],
            ),
            studyBridge: studyBridge,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Nota del CBA.', findRichText: true), findsOneWidget);
        expect(find.text('Nota de EGW.', findRichText: true), findsOneWidget);

        const panelId = WorkspacePanelsNotifier.defaultCommentaryPanelId;
        await tester.tap(
          find.byKey(const ValueKey('commentary_module_filter_$panelId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('CS').last);
        await tester.pumpAndSettle();

        expect(requestedModuleLists.last, ['egw_cs']);
        expect(find.text('Nota del CBA.', findRichText: true), findsNothing);
        expect(find.text('Nota de EGW.', findRichText: true), findsOneWidget);

        // Volver a "Todos" restaura ambos módulos.
        await tester.tap(
          find.byKey(const ValueKey('commentary_module_filter_$panelId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Todos').last);
        await tester.pumpAndSettle();

        expect(requestedModuleLists.last, ['cba_es', 'egw_cs']);
        expect(find.text('Nota del CBA.', findRichText: true), findsOneWidget);
        expect(find.text('Nota de EGW.', findRichText: true), findsOneWidget);
      },
    );

    testWidgets(
      'muestra error con Reintentar si falla al navegar tras una carga exitosa (sin datos obsoletos)',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        var shouldFailSecondVerse = true;

        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse:
              ({
                required List<String> moduleIds,
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                if (bookNumber == 500 && chapter == 3 && verse == 16) {
                  if (shouldFailSecondVerse) {
                    throw Exception('Error de lectura SQLite');
                  }
                  return const [
                    CommentaryEntryDto(
                      moduleId: 'cba_es',
                      moduleShortName: 'CBA',
                      rangeLabel: 'Jn 3:16',
                      htmlContent: '<p>Comentario recuperado de Jn 3:16.</p>',
                    ),
                  ];
                }
                return const [
                  CommentaryEntryDto(
                    moduleId: 'cba_es',
                    moduleShortName: 'CBA',
                    rangeLabel: 'Gn 1:1',
                    htmlContent: '<p>Nota válida de Gn 1:1.</p>',
                  ),
                ];
              },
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

        await tester.pumpWidget(
          buildCommentaryHost(
            bibleBridge: createFakeBibleBridge(
              commentaryModules: const [cbaModule],
            ),
            studyBridge: studyBridge,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SelectionArea), findsOneWidget);
        final htmlWidget = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        expect(htmlWidget.textStyle?.fontFamily, 'Literata');
        expect(htmlWidget.textStyle?.height, 1.65);
        expect(
          find.text('Nota válida de Gn 1:1.', findRichText: true),
          findsOneWidget,
        );

        // Navegar a Jn 3:16 donde la consulta falla: no debe quedar la nota vieja de Gn 1:1.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(CommentaryPanelView)),
        );
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 16);
        await tester.pumpAndSettle();

        expect(
          find.text('No se pudieron cargar los comentarios'),
          findsOneWidget,
        );
        expect(find.textContaining('Error de lectura SQLite'), findsOneWidget);
        expect(find.text('Reintentar'), findsOneWidget);
        expect(
          find.text('Nota válida de Gn 1:1.', findRichText: true),
          findsNothing,
        );

        // Al reintentar cuando se resuelve el error, muestra el comentario nuevo.
        shouldFailSecondVerse = false;
        await tester.tap(find.text('Reintentar'));
        await tester.pumpAndSettle();

        expect(
          find.text('Comentario recuperado de Jn 3:16.', findRichText: true),
          findsOneWidget,
        );
      },
    );
  });
}
