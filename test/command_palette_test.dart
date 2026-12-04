import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/search/providers/search_providers.dart';
import 'package:sela/features/search/widgets/command_palette_dialog.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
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

  const romans = BookInfo(
    bookNumber: 500,
    shortName: 'Ro',
    longName: 'Romanos',
    chapterCount: 16,
  );

  BibleBridgeClient createFakeBibleBridge() {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return const [];
        }
        return const [rv1960];
      },
      importModule: ({
        required String sourceFilePath,
        required String moduleType,
      }) async => rv1960,
      getBooks: ({required String moduleId}) async => const [
        genesis,
        john,
        romans,
      ],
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
              plainText: 'Texto $bookNumber:$chapter:1',
              richHtml: '',
              isFavorite: false,
            ),
          ],
      parseReference: ({required String input}) {
        final normalized = input.trim().toLowerCase();
        if (normalized == 'jn 3:16') {
          return const ParsedReferenceDto(
            bookNumber: 430,
            chapter: 3,
            verseStart: 16,
            verseEnd: 16,
            normalizedLabel: 'Jn 3:16',
          );
        }
        if (normalized == 'dan 8:14') {
          return const ParsedReferenceDto(
            bookNumber: 340,
            chapter: 8,
            verseStart: 14,
            verseEnd: 14,
            normalizedLabel: 'Dn 8:14',
          );
        }
        throw Exception('No es referencia: $input');
      },
    );
  }

  void setDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('parseSearchLocationKey', () {
    test(
      'parsea formatos 500:3:16, 500:3:16-18 y 500:3 y rechaza inválidos',
      () {
        final single = parseSearchLocationKey('500:3:16');
        expect(single, isNotNull);
        expect(single!.bookNumber, 500);
        expect(single.chapter, 3);
        expect(single.verse, 16);
        expect(single.verseEnd, 16);

        final range = parseSearchLocationKey('500:3:16-18');
        expect(range, isNotNull);
        expect(range!.bookNumber, 500);
        expect(range.chapter, 3);
        expect(range.verse, 16);
        expect(range.verseEnd, 18);

        final chapterOnly = parseSearchLocationKey('500:3');
        expect(chapterOnly, isNotNull);
        expect(chapterOnly!.bookNumber, 500);
        expect(chapterOnly.chapter, 3);
        expect(chapterOnly.verse, isNull);

        expect(parseSearchLocationKey('sermon_1.md'), isNull);
        expect(parseSearchLocationKey('500:0:1'), isNull);
        expect(parseSearchLocationKey('500:3:18-16'), isNull);
        expect(parseSearchLocationKey(''), isNull);
      },
    );
  });

  group('buildSnippetTextSpans', () {
    test(
      'evita doble desescape de &amp;lt; y resalta <mark> correctamente',
      () {
        const baseStyle = TextStyle(fontSize: 12);
        const highlightStyle = TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        );

        final spans = buildSnippetTextSpans(
          snippetHtml:
              'Literal &amp;lt;tag&amp;gt; y <mark>gracia</mark> &amp; paz',
          baseStyle: baseStyle,
          highlightStyle: highlightStyle,
        );

        final combined = spans.map((s) => (s as TextSpan).text).join();
        expect(combined, 'Literal &lt;tag&gt; y gracia & paz');
        final marked = spans.whereType<TextSpan>().firstWhere(
          (s) => s.text == 'gracia',
        );
        expect(marked.style?.fontWeight, FontWeight.w600);
      },
    );
  });

  group('CommandPaletteDialog', () {
    testWidgets(
      'aplica debounce de 120ms al escribir en la paleta antes de consultar searchGlobal',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final recordedQueries = <(String, List<String>)>[];

        final studyBridge = StudyBridgeClient(
          searchGlobal:
              ({
                required String query,
                required SearchFiltersDto filters,
              }) async {
                recordedQueries.add((query, filters.sourceTypes));
                return const [
                  SearchHitDto(
                    sourceType: 'bible',
                    sourceId: 'rv1960',
                    locationKey: '500:3:16',
                    titleLabel: 'Romanos 3:16',
                    snippetHtml: 'Texto sobre <mark>gracia</mark> divina.',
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
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(studyBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_command_palette_button')),
        );
        await tester.pumpAndSettle();

        final searchField = find.byKey(
          const ValueKey('command_palette_search_field'),
        );
        expect(searchField, findsOneWidget);

        await tester.enterText(searchField, 'gra');
        await tester.pump(const Duration(milliseconds: 60));
        expect(recordedQueries, isEmpty);

        // Se vuelve a tipear antes de cumplir 120ms: reinicia el temporizador.
        await tester.enterText(searchField, 'gracia');
        await tester.pump(const Duration(milliseconds: 80));
        expect(recordedQueries, isEmpty);

        // Al completar 120ms se dispara una única búsqueda con "gracia".
        await tester.pump(const Duration(milliseconds: 45));
        await tester.pumpAndSettle();

        expect(recordedQueries, hasLength(1));
        expect(recordedQueries.first.$1, 'gracia');
        expect(recordedQueries.first.$2, isEmpty);
        expect(find.text('Romanos 3:16'), findsOneWidget);
      },
    );

    testWidgets(
      'salto rápido por cita bíblica ("Jn 3:16") actualiza linkSetProvider(LinkSetId.a) y cierra el diálogo',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(
                StudyBridgeClient(
                  searchGlobal: ({
                    required String query,
                    required SearchFiltersDto filters,
                  }) async => const [],
                ),
              ),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Abrir con atajo global Ctrl+K.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('command_palette_search_field')),
          'Jn 3:16',
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('command_palette_quick_jump_tile')),
          findsOneWidget,
        );
        expect(find.text('Ir a Jn 3:16'), findsOneWidget);

        // Avanzar debounce y presionar Enter para ejecutar Salto rápido.
        await tester.pump(const Duration(milliseconds: 130));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsNothing);
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 430);
        expect(refA.chapter, 3);
        expect(refA.verse, 16);
        expect(refA.normalizedLabel, 'Jn 3:16');
      },
    );

    testWidgets(
      'renderiza snippets con <mark> resaltado, respeta chips de filtro y navega al hacer clic en un resultado FTS5',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final recordedFilters = <List<String>>[];

        final studyBridge = StudyBridgeClient(
          searchGlobal:
              ({
                required String query,
                required SearchFiltersDto filters,
              }) async {
                recordedFilters.add(List<String>.of(filters.sourceTypes));
                if (filters.sourceTypes.contains('commentary')) {
                  return const [
                    SearchHitDto(
                      sourceType: 'commentary',
                      sourceId: 'cba',
                      locationKey: '500:3:16-18',
                      titleLabel: 'Romanos 3:16-18 (CBA)',
                      snippetHtml: 'Comentario sobre la <mark>justificación</mark> por fe.',
                    ),
                  ];
                }
                return const [
                  SearchHitDto(
                    sourceType: 'bible',
                    sourceId: 'rv1960',
                    locationKey: '430:3:16',
                    titleLabel: 'Juan 3:16',
                    snippetHtml:
                        'Porque de tal manera <mark>amó</mark> Dios al mundo.',
                  ),
                  SearchHitDto(
                    sourceType: 'note',
                    sourceId: 'notes',
                    locationKey: 'sermon.md',
                    titleLabel: 'Bosquejo de sermón',
                    snippetHtml: 'Estudio sobre el <mark>amor</mark> ágape.',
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
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(studyBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        await tester.tap(
          find.byKey(const ValueKey('workspace_command_palette_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('command_palette_search_field')),
          'amor',
        );
        await tester.pump(const Duration(milliseconds: 130));
        await tester.pumpAndSettle();

        expect(recordedFilters.last, isEmpty);
        expect(find.text('Juan 3:16'), findsOneWidget);
        expect(find.text('Bosquejo de sermón'), findsOneWidget);

        // Verificar que <mark>amó</mark> se renderizó como TextSpan resaltado en RichText.
        final snippetWidget = tester.widget<RichText>(
          find.byKey(const ValueKey('command_palette_snippet_0')),
        );
        final rootSpan = snippetWidget.text as TextSpan;
        expect(
          rootSpan.toPlainText(),
          'Porque de tal manera amó Dios al mundo.',
        );
        final markedSpan = rootSpan.children!.whereType<TextSpan>().firstWhere(
          (span) => span.text == 'amó',
        );
        expect(markedSpan.style?.fontWeight, FontWeight.w600);
        expect(markedSpan.style?.backgroundColor, isNotNull);

        // Filtrar por Comentarios -> envía sourceTypes: ['commentary'].
        await tester.tap(
          find.byKey(const ValueKey('command_palette_filter_commentary')),
        );
        await tester.pumpAndSettle();

        expect(recordedFilters.last, const ['commentary']);
        expect(find.text('Romanos 3:16-18 (CBA)'), findsOneWidget);
        expect(find.text('Juan 3:16'), findsNothing);

        // Clic en el resultado de comentario navega a 500:3:16-18 en Link Set A y cierra.
        await tester.tap(find.byKey(const ValueKey('command_palette_hit_0')));
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsNothing);
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 500);
        expect(refA.chapter, 3);
        expect(refA.verse, 16);
        expect(refA.verseEnd, 18);
      },
    );

    testWidgets(
      'abre la paleta con Ctrl+K desde WorkspaceShell y cierra con Escape',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsNothing);
      },
    );

    testWidgets(
      'autocompleta libros bíblicos ("1 co" -> "1 Corintios"), aplica filtros AT/NT, libro, módulo y frase exacta, y dispara pulso visual',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final recordedFilters = <SearchFiltersDto>[];

        const nvi = ModuleSummary(
          id: 'nvi',
          moduleType: 'bible',
          title: 'Nueva Versión Internacional',
          shortName: 'NVI',
          language: 'es',
          isIndexed: true,
        );

        final bibleBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async {
            if (moduleType == 'commentary') {
              return const [];
            }
            return const [rv1960, nvi];
          },
          importModule: ({
            required String sourceFilePath,
            required String moduleType,
          }) async => rv1960,
          getBooks: ({required String moduleId}) async => const [
            genesis,
            john,
            romans,
          ],
          getChapter:
              ({
                required String moduleId,
                required int bookNumber,
                required int chapter,
              }) async => [
                VerseDto(
                  bookNumber: bookNumber,
                  chapter: chapter,
                  verse: 16,
                  plainText: 'Texto $bookNumber:$chapter:16',
                  richHtml: '',
                  isFavorite: false,
                ),
                VerseDto(
                  bookNumber: bookNumber,
                  chapter: chapter,
                  verse: 1,
                  plainText: 'Texto $bookNumber:$chapter:1',
                  richHtml: '',
                  isFavorite: false,
                ),
              ],
          parseReference: ({required String input}) {
            if (input.trim().toLowerCase() == 'jn 3:16') {
              return const ParsedReferenceDto(
                bookNumber: 430,
                chapter: 3,
                verseStart: 16,
                verseEnd: 16,
                normalizedLabel: 'Jn 3:16',
              );
            }
            throw Exception('No es referencia: $input');
          },
        );

        final studyBridge = StudyBridgeClient(
          searchGlobal:
              ({
                required String query,
                required SearchFiltersDto filters,
              }) async {
                recordedFilters.add(filters);
                return const [
                  SearchHitDto(
                    sourceType: 'bible',
                    sourceId: 'rv1960',
                    locationKey: '500:3:16',
                    titleLabel: 'Juan 3:16',
                    snippetHtml: 'De tal manera <mark>amó</mark> Dios.',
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
              bibleBridgeProvider.overrideWithValue(bibleBridge),
              studyBridgeProvider.overrideWithValue(studyBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        await tester.tap(
          find.byKey(const ValueKey('workspace_command_palette_button')),
        );
        await tester.pumpAndSettle();

        // 1) Autocompletado de libros: escribir "1 co" -> sugiere "1 Corintios"
        final searchField = find.byKey(
          const ValueKey('command_palette_search_field'),
        );
        await tester.enterText(searchField, '1 co');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('command_palette_book_suggestions_bar')),
          findsOneWidget,
        );
        final corinthiansChip = find.byKey(
          const ValueKey('command_palette_book_suggestion_530'),
        );
        expect(corinthiansChip, findsOneWidget);
        expect(find.textContaining('1 Corintios'), findsOneWidget);

        // Tocar la sugerencia completa "1 Corintios " en el campo de búsqueda.
        await tester.tap(corinthiansChip);
        await tester.pumpAndSettle();
        final textFieldWidget = tester.widget<TextField>(searchField);
        expect(textFieldWidget.controller?.text, '1 Corintios ');

        // 2) Escribir palabra clave y aplicar filtros M3: NT, Libro Juan, Módulo rv1960 y Frase exacta.
        await tester.enterText(searchField, 'de tal manera');
        await tester.pump(const Duration(milliseconds: 130));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('command_palette_testament_NT')),
        );
        await tester.pumpAndSettle();
        expect(recordedFilters.last.testament, 'NT');

        await tester.tap(
          find.byKey(const ValueKey('command_palette_exact_phrase_chip')),
        );
        await tester.pumpAndSettle();
        expect(recordedFilters.last.exactPhrase, isTrue);

        await tester.tap(
          find.byKey(const ValueKey('command_palette_book_filter_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Juan').last);
        await tester.pumpAndSettle();
        expect(recordedFilters.last.bookNumber, 500);

        await tester.tap(
          find.byKey(const ValueKey('command_palette_module_filter_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('RV1960 · Reina-Valera 1960').last);
        await tester.pumpAndSettle();
        expect(recordedFilters.last.sourceIds, const ['rv1960']);

        // 3) Seleccionar resultado navega y dispara pulso visual.
        await tester.tap(find.byKey(const ValueKey('command_palette_hit_0')));
        await tester.pump();

        final pulse = container.read(versePulseProvider);
        expect(pulse, isNotNull);
        expect(pulse!.linkSetId, LinkSetId.a);
        expect(pulse.bookNumber, 500);
        expect(pulse.chapter, 3);
        expect(pulse.verse, 16);

        await tester.pumpAndSettle();
        expect(find.byType(CommandPaletteDialog), findsNothing);
      },
    );

    testWidgets(
      'versePulseProvider aplica el pulso solo al panel cuyo LinkSetId coincide',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        const rv1960 = ModuleSummary(
          id: 'rv1960',
          moduleType: 'bible',
          title: 'Reina-Valera 1960',
          shortName: 'RV1960',
          language: 'es',
          isIndexed: true,
        );
        const john = BookInfo(
          bookNumber: 500,
          shortName: 'Jn',
          longName: 'Juan',
          chapterCount: 21,
        );
        final bibleBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async =>
              moduleType == 'commentary' ? const [] : const [rv1960],
          importModule: ({
            required String sourceFilePath,
            required String moduleType,
          }) async => rv1960,
          getBooks: ({required String moduleId}) async => const [john],
          getChapter:
              ({
                required String moduleId,
                required int bookNumber,
                required int chapter,
              }) async => [
                VerseDto(
                  bookNumber: bookNumber,
                  chapter: chapter,
                  verse: 16,
                  plainText: 'Porque de tal manera amó Dios al mundo.',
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
        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse: ({
            required List<String> moduleIds,
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async => const [],
          searchGlobal: ({
            required String query,
            required SearchFiltersDto filters,
          }) async => const [],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(bibleBridge),
              studyBridgeProvider.overrideWithValue(studyBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        final panelsNotifier = container.read(workspacePanelsProvider.notifier);
        final panelA = container.read(workspacePanelsProvider).first;
        final panelB = panelsNotifier.addPanel(
          WorkspacePanelType.bible,
          linkSetId: LinkSetId.b,
        );

        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(bookNumber: 500, chapter: 3, verse: 16);
        container
            .read(linkSetProvider(LinkSetId.b).notifier)
            .goToReference(bookNumber: 500, chapter: 3);
        await tester.pumpAndSettle();

        // Disparar pulso únicamente hacia LinkSetId.a
        container
            .read(versePulseProvider.notifier)
            .trigger(
              linkSetId: LinkSetId.a,
              bookNumber: 500,
              chapter: 3,
              verse: 16,
            );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        final elementA = tester.element(
          find.byKey(ValueKey('bible_verse_${panelA.id}_500_3_16')),
        );
        final primaryColor = Theme.of(elementA).colorScheme.primary;

        Container? findPulseContainer(String panelId) {
          final verseFinder = find.byKey(
            ValueKey('bible_verse_${panelId}_500_3_16'),
          );
          final containers = tester.widgetList<Container>(
            find.descendant(of: verseFinder, matching: find.byType(Container)),
          );
          for (final c in containers) {
            final dec = c.decoration;
            if (dec is BoxDecoration && dec.border is Border) {
              final border = dec.border! as Border;
              if (border.top.color.toARGB32() & 0x00FFFFFF ==
                      primaryColor.toARGB32() & 0x00FFFFFF &&
                  border.top.color.a > 0) {
                return c;
              }
            }
          }
          return null;
        }

        expect(findPulseContainer(panelA.id), isNotNull);
        expect(findPulseContainer(panelB.id), isNull);

        await tester.pumpAndSettle();
      },
    );
  });
}
