import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/commentary/widgets/commentary_panel_view.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/notes_sermons/widgets/sermon_editor_panel.dart';
import 'package:sela/features/notes_sermons/widgets/verse_backlinks_section.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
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

  const cbaModule = ModuleSummary(
    id: 'cba_es',
    moduleType: 'commentary',
    title: 'Comentario Bíblico Adventista',
    shortName: 'CBA',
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
    Size size = const Size(1360, 820),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  BibleBridgeClient createFakeBibleBridge({
    List<ModuleSummary> commentaryModules = const [],
  }) {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return commentaryModules;
        }
        return const [rv1960];
      },
      importModule: ({
        required String sourceFilePath,
        required String moduleType,
      }) async => rv1960,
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
        bookNumber: 500,
        chapter: 3,
        verseStart: 16,
        verseEnd: 16,
        normalizedLabel: 'Jn 3:16',
      ),
    );
  }

  StudyBridgeClient createFakeStudyBridge({
    List<CommentaryEntryDto> entries = const [],
  }) {
    return StudyBridgeClient(
      getCommentariesForVerse: ({
        required List<String> moduleIds,
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async => entries,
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

  NotesBridgeClient createBaseNotesBridge({
    Future<List<BacklinkDto>> Function({
      required int bookNumber,
      required int chapter,
      required int verse,
    })?
    getBacklinksForVerse,
    Future<NoteDetailDto> Function({required String noteId})? readNote,
    Future<NoteSummaryDto> Function({
      String? noteId,
      required String title,
      required String noteType,
      required List<String> tags,
      required String markdownBody,
    })?
    saveNote,
    Future<List<NoteSummaryDto>> Function({String? noteType})? listNotes,
  }) {
    return NotesBridgeClient(
      listNotes: listNotes ?? ({String? noteType}) async => const [],
      readNote:
          readNote ??
          ({required String noteId}) async => throw Exception('No encontrada'),
      saveNote:
          saveNote ??
          ({
            String? noteId,
            required String title,
            required String noteType,
            required List<String> tags,
            required String markdownBody,
          }) async => NoteSummaryDto(
            id: noteId ?? 'saved_note',
            title: title,
            noteType: noteType,
            filePath: '/tmp/sela-test/notes/saved_note.md',
            tags: tags,
            updatedAt: '2026-11-29T15:00:00Z',
          ),
      getBacklinksForVerse:
          getBacklinksForVerse ??
          ({
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async => const [],
      resolveCitationCommand:
          ({required String command, required String defaultBibleId}) async =>
              const CitationResolutionDto(
                headerLabel: 'Jn 3:16',
                contentMarkdown: '> Texto',
                sourceUri: 'bible://ref/500/3/16',
              ),
    );
  }

  group('VerseBacklinksSection', () {
    testWidgets(
      'muestra título exacto, sincroniza con linkSetProvider(LinkSetId.a), colapsa/expande y muestra estado vacío',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(900, 700));
        const panelId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

        final requestedVerses = <VerseBacklinksKey>[];
        final notesBridge = createBaseNotesBridge(
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                requestedVerses.add((
                  bookNumber: bookNumber,
                  chapter: chapter,
                  verse: verse,
                ));
                if (bookNumber == 10 && chapter == 1 && verse == 1) {
                  return const [
                    BacklinkDto(
                      noteId: 'sermon_creacion',
                      noteTitle: 'La Creación y el Sábado',
                      noteType: 'sermon',
                      excerpt: 'En el principio creó Dios los cielos y la tierra como fundamento de la adoración.',
                    ),
                    BacklinkDto(
                      noteId: 'nota_origen',
                      noteTitle: 'Apunte exegético Gn 1',
                      noteType: 'note',
                      excerpt: 'Verbo bará usado exclusivamente con Dios.',
                    ),
                  ];
                }
                if (bookNumber == 500 && chapter == 3 && verse == 16) {
                  return const [
                    BacklinkDto(
                      noteId: 'ilus_amor',
                      noteTitle: 'El Regalo Inmerecido',
                      noteType: 'illustration',
                      excerpt: 'Ilustración sobre entrega y sacrificio en Juan 3:16.',
                    ),
                  ];
                }
                return const [];
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: VerseBacklinksSection(
                  panelId: panelId,
                  referenceLabel: 'Génesis 1:1',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mis Notas y Sermones (Backlinks)'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('La Creación y el Sábado'), findsOneWidget);
        expect(find.text('Sermón'), findsOneWidget);
        expect(find.text('Apunte exegético Gn 1'), findsOneWidget);
        expect(find.text('Nota'), findsOneWidget);
        expect(
          find.textContaining('En el principio creó Dios los cielos'),
          findsOneWidget,
        );
        expect(requestedVerses.last, (bookNumber: 10, chapter: 1, verse: 1));

        // Colapsar y expandir la sección.
        await tester.tap(
          find.byKey(const ValueKey('verse_backlinks_toggle_$panelId')),
        );
        await tester.pumpAndSettle();
        expect(find.text('La Creación y el Sábado'), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('verse_backlinks_toggle_$panelId')),
        );
        await tester.pumpAndSettle();
        expect(find.text('La Creación y el Sábado'), findsOneWidget);

        // Cambiar el Link Set A a Juan 3:16 actualiza automáticamente los backlinks.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(VerseBacklinksSection)),
        );
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 16);
        await tester.pumpAndSettle();

        expect(requestedVerses.last, (bookNumber: 500, chapter: 3, verse: 16));
        expect(find.text('1'), findsOneWidget);
        expect(find.text('El Regalo Inmerecido'), findsOneWidget);
        expect(find.text('Ilustración'), findsOneWidget);
        expect(find.text('La Creación y el Sábado'), findsNothing);

        // Cambiar a Juan 3:17 sin citas muestra el estado vacío sobrio.
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 17);
        await tester.pumpAndSettle();

        expect(find.text('0'), findsOneWidget);
        expect(
          find.text('Ninguna nota o sermón cita este versículo todavía.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'muestra estado de error y recupera backlinks al pulsar Reintentar',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(900, 700));
        const panelId = WorkspacePanelsNotifier.defaultCommentaryPanelId;
        var shouldFail = true;

        final notesBridge = createBaseNotesBridge(
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                if (shouldFail) {
                  throw Exception('Fallo temporal de índice FTS5');
                }
                return const [
                  BacklinkDto(
                    noteId: 'nota_recuperada',
                    noteTitle: 'Nota Recuperada',
                    noteType: 'note',
                    excerpt: 'Extracto recuperado tras reintentar.',
                  ),
                ];
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: VerseBacklinksSection(panelId: panelId),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Fallo temporal de índice FTS5'),
          findsOneWidget,
        );
        expect(find.text('Reintentar'), findsOneWidget);

        shouldFail = false;
        await tester.tap(
          find.byKey(const ValueKey('verse_backlinks_retry_$panelId')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Nota Recuperada'), findsOneWidget);
        expect(
          find.text('Extracto recuperado tras reintentar.'),
          findsOneWidget,
        );
        expect(find.text('Reintentar'), findsNothing);
      },
    );

    testWidgets(
      'es visible en CommentaryPanelView con y sin módulos de comentarios en viewport compacto',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(900, 700));
        const panelId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

        final notesBridge = createBaseNotesBridge(
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async => const [
                BacklinkDto(
                  noteId: 'nota_gn_1',
                  noteTitle: 'Bosquejo Génesis 1',
                  noteType: 'sermon',
                  excerpt: 'Referencia de apertura en Gn 1:1.',
                ),
              ],
        );

        // 1) Sin módulos de comentarios instalados.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: CommentaryPanelView(
                  panelId: panelId,
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text('No hay módulos de comentarios instalados'),
          findsOneWidget,
        );
        expect(find.text('Mis Notas y Sermones (Backlinks)'), findsOneWidget);
        expect(find.text('Bosquejo Génesis 1'), findsOneWidget);

        // 2) Con módulo CBA y comentario HTML dentro de SelectionArea.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(commentaryModules: const [cbaModule]),
              ),
              studyBridgeProvider.overrideWithValue(
                createFakeStudyBridge(
                  entries: const [
                    CommentaryEntryDto(
                      moduleId: 'cba_es',
                      moduleShortName: 'CBA',
                      rangeLabel: 'Gn 1:1',
                      htmlContent: '<p>Comentario exegético de Gn 1:1.</p>',
                    ),
                  ],
                ),
              ),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: CommentaryPanelView(
                  panelId: panelId,
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(SelectionArea), findsOneWidget);
        expect(find.byType(HtmlWidget), findsOneWidget);
        expect(find.text('Mis Notas y Sermones (Backlinks)'), findsOneWidget);
        expect(find.text('Bosquejo Génesis 1'), findsOneWidget);
      },
    );

    testWidgets(
      'en WorkspaceShell completo, hacer clic en un backlink abre/enfoca el panel de Notas y carga la nota exacta en el editor',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1360, 820));
        const commentaryId = WorkspacePanelsNotifier.defaultCommentaryPanelId;
        final readNoteCalls = <String>[];

        const detailCreacion = NoteDetailDto(
          summary: NoteSummaryDto(
            id: 'sermon_creacion',
            title: 'Sermón sobre la Creación',
            noteType: 'sermon',
            filePath: '/tmp/sela-test/notes/sermon_creacion.md',
            tags: ['creacion'],
            updatedAt: '2026-11-29T14:00:00Z',
          ),
          markdownBody: 'Desarrollo homilético sobre Génesis 1:1.',
        );

        const detailGracia = NoteDetailDto(
          summary: NoteSummaryDto(
            id: 'nota_gracia',
            title: 'Nota sobre la Gracia',
            noteType: 'note',
            filePath: '/tmp/sela-test/notes/nota_gracia.md',
            tags: ['gracia'],
            updatedAt: '2026-11-29T14:15:00Z',
          ),
          markdownBody: 'Análisis de Juan 3:16.',
        );

        final notesBridge = createBaseNotesBridge(
          listNotes: ({String? noteType}) async => [
            detailCreacion.summary,
            detailGracia.summary,
          ],
          readNote: ({required String noteId}) async {
            readNoteCalls.add(noteId);
            if (noteId == detailCreacion.summary.id) {
              return detailCreacion;
            }
            if (noteId == detailGracia.summary.id) {
              return detailGracia;
            }
            throw Exception('Nota no encontrada: $noteId');
          },
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                if (bookNumber == 10 && chapter == 1 && verse == 1) {
                  return const [
                    BacklinkDto(
                      noteId: 'sermon_creacion',
                      noteTitle: 'Sermón sobre la Creación',
                      noteType: 'sermon',
                      excerpt: 'Desarrollo homilético sobre Génesis 1:1.',
                    ),
                  ];
                }
                if (bookNumber == 500 && chapter == 3 && verse == 16) {
                  return const [
                    BacklinkDto(
                      noteId: 'nota_gracia',
                      noteTitle: 'Nota sobre la Gracia',
                      noteType: 'note',
                      excerpt: 'Análisis de Juan 3:16.',
                    ),
                  ];
                }
                return const [];
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        expect(container.read(workspacePanelsProvider), hasLength(2));
        expect(find.byType(SermonEditorPanel), findsNothing);
        expect(find.text('Sermón sobre la Creación'), findsOneWidget);

        // Clic en la tarjeta del backlink abre el panel de Notas y carga la nota.
        await tester.tap(
          find.byKey(
            const ValueKey(
              'verse_backlink_card_${commentaryId}_sermon_creacion',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final panelsAfterFirstClick = container.read(workspacePanelsProvider);
        expect(panelsAfterFirstClick, hasLength(3));
        expect(
          panelsAfterFirstClick.any(
            (panel) => panel.type == WorkspacePanelType.notes,
          ),
          isTrue,
        );
        expect(find.byType(SermonEditorPanel), findsOneWidget);
        expect(readNoteCalls, ['sermon_creacion']);
        expect(
          container.read(noteEditorControllerProvider).noteId,
          'sermon_creacion',
        );
        expect(
          container.read(noteEditorControllerProvider).title,
          'Sermón sobre la Creación',
        );
        expect(find.text('Sermón sobre la Creación'), findsWidgets);

        // Navegar a Jn 3:16 y abrir el segundo backlink reutiliza el panel de Notas existente.
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 16);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(
            const ValueKey('verse_backlink_card_${commentaryId}_nota_gracia'),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(workspacePanelsProvider), hasLength(3));
        expect(find.byType(SermonEditorPanel), findsOneWidget);
        expect(readNoteCalls, ['sermon_creacion', 'nota_gracia']);
        expect(
          container.read(noteEditorControllerProvider).noteId,
          'nota_gracia',
        );
        expect(
          container.read(noteEditorControllerProvider).title,
          'Nota sobre la Gracia',
        );
        expect(find.text('Nota sobre la Gracia'), findsWidgets);
      },
    );

    testWidgets(
      'guardar una nota en noteEditorControllerProvider refresca automáticamente VerseBacklinksSection vía backlinksRefreshVersionProvider',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(900, 700));
        const panelId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

        final indexedBacklinks = <BacklinkDto>[];

        final notesBridge = createBaseNotesBridge(
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                if (bookNumber == 10 && chapter == 1 && verse == 1) {
                  return List<BacklinkDto>.unmodifiable(indexedBacklinks);
                }
                return const [];
              },
          saveNote:
              ({
                String? noteId,
                required String title,
                required String noteType,
                required List<String> tags,
                required String markdownBody,
              }) async {
                final resolvedId = noteId ?? 'note_gn1';
                indexedBacklinks
                  ..clear()
                  ..add(
                    BacklinkDto(
                      noteId: resolvedId,
                      noteTitle: title,
                      noteType: noteType,
                      excerpt: markdownBody,
                    ),
                  );
                return NoteSummaryDto(
                  id: resolvedId,
                  title: title,
                  noteType: noteType,
                  filePath: '/tmp/sela-test/notes/$resolvedId.md',
                  tags: tags,
                  updatedAt: '2026-11-29T15:30:00Z',
                );
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              notesBridgeProvider.overrideWithValue(notesBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: VerseBacklinksSection(panelId: panelId),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0'), findsOneWidget);
        expect(
          find.text('Ninguna nota o sermón cita este versículo todavía.'),
          findsOneWidget,
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(VerseBacklinksSection)),
        );
        expect(container.read(backlinksRefreshVersionProvider), 0);

        final editor = container.read(noteEditorControllerProvider.notifier);
        editor.updateTitle('Nuevo Sermón Gn 1:1');
        editor.updateMarkdownBody('Cita clave en Génesis 1:1 sobre el origen.');
        await editor.saveNow();
        await tester.pumpAndSettle();

        expect(container.read(backlinksRefreshVersionProvider), 1);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('Nuevo Sermón Gn 1:1'), findsOneWidget);
        expect(
          find.text('Cita clave en Génesis 1:1 sobre el origen.'),
          findsOneWidget,
        );
      },
    );
  });
}
