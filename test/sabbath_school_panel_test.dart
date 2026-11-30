import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/sabbath_school/providers/sabbath_school_providers.dart';
import 'package:sela/features/sabbath_school/widgets/sabbath_school_panel.dart';
import 'package:sela/features/search/widgets/command_palette_dialog.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/sabbath_school.dart';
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
    bookNumber: 500,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  const qDownloaded = QuarterlySummaryDto(
    id: 'es/2026-04',
    title: 'El santuario celestial',
    humanDate: 'Oct · Nov · Dic 2026',
    coverUrl: null,
    isDownloaded: true,
  );

  const qRemote = QuarterlySummaryDto(
    id: 'es/2027-01',
    title: 'Las cartas de Pablo',
    humanDate: 'Ene · Feb · Mar 2027',
    coverUrl: null,
    isDownloaded: false,
  );

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1360, 820),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  BibleBridgeClient createFakeBibleBridge() {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary' ||
            moduleType == 'pdf' ||
            moduleType == 'epub') {
          return const [];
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
              verse: 16,
              plainText:
                  'Porque de tal manera amó Dios al mundo ($bookNumber:$chapter:16).',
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
    List<SearchHitDto> searchHits = const [],
  }) {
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
      }) async => searchHits,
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

  group('Helpers puros de Escuela Sabática', () {
    test(
      'parseSabbathSchoolLocationKey parsea claves válidas y rechaza inválidas',
      () {
        final parsed = parseSabbathSchoolLocationKey('es/2026-04/01/03');
        expect(parsed, isNotNull);
        expect(parsed!.language, 'es');
        expect(parsed.quarterlyId, 'es/2026-04');
        expect(parsed.lessonIndex, 1);
        expect(parsed.dayIndex, 3);

        final normalized = parseSabbathSchoolLocationKey(
          '  /EN/2027-01/13/7/ ',
        );
        expect(normalized, isNotNull);
        expect(normalized!.language, 'en');
        expect(normalized.quarterlyId, 'en/2027-01');
        expect(normalized.lessonIndex, 13);
        expect(normalized.dayIndex, 7);

        expect(parseSabbathSchoolLocationKey(''), isNull);
        expect(parseSabbathSchoolLocationKey('es/2026-04/01'), isNull);
        expect(parseSabbathSchoolLocationKey('es/2026-04/00/01'), isNull);
        expect(parseSabbathSchoolLocationKey('es/2026-04/14/01'), isNull);
        expect(parseSabbathSchoolLocationKey('es/2026-04/01/08'), isNull);
        expect(parseSabbathSchoolLocationKey('es/2026-04/01/00'), isNull);
      },
    );
  });

  group('SabbathSchoolPanel', () {
    testWidgets(
      'muestra selector de trimestres (descargados vs. remotos), permite actualizar catálogo y descargar offline',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var downloadedRemote = false;
        final refreshFlags = <bool>[];
        final downloadedCalls = <String>[];
        final dayCalls = <(String, int, int)>[];

        final ssBridge = SabbathSchoolBridge(
          listQuarterlies:
              ({required String language, required bool refreshRemote}) async {
                refreshFlags.add(refreshRemote);
                if (!refreshRemote && !downloadedRemote) {
                  return const [qDownloaded];
                }
                return [
                  qDownloaded,
                  QuarterlySummaryDto(
                    id: qRemote.id,
                    title: qRemote.title,
                    humanDate: qRemote.humanDate,
                    coverUrl: qRemote.coverUrl,
                    isDownloaded: downloadedRemote,
                  ),
                ];
              },
          downloadQuarterly: ({required String quarterlyId}) async {
            downloadedCalls.add(quarterlyId);
            downloadedRemote = true;
          },
          getDay:
              ({
                required String quarterlyId,
                required int lessonIndex,
                required int dayIndex,
              }) async {
                dayCalls.add((quarterlyId, lessonIndex, dayIndex));
                return LessonDayDto(
                  lessonId: '$quarterlyId-l$lessonIndex',
                  dayIndex: dayIndex,
                  title: 'Título de $quarterlyId L$lessonIndex D$dayIndex',
                  dateLabel: 'Sábado 3 de octubre',
                  htmlContent:
                      '<p>Contenido offline de <strong>$quarterlyId</strong>.</p>',
                );
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: SabbathSchoolPanel(
                  panelId: 'ss_panel_1',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(refreshFlags, [false]);
        expect(
          find.byKey(const ValueKey('sabbath_school_offline_badge_ss_panel_1')),
          findsOneWidget,
        );
        expect(find.text('Título de es/2026-04 L1 D1'), findsOneWidget);

        // Actualizar catálogo remoto (refreshRemote: true) trae el trimestre remoto.
        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_refresh_catalog_button_ss_panel_1'),
          ),
        );
        await tester.pumpAndSettle();

        expect(refreshFlags, [false, true]);

        // Seleccionar el trimestre remoto no descargado.
        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_quarterly_dropdown_ss_panel_1'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Las cartas de Pablo').last);
        await tester.pumpAndSettle();

        expect(find.text('Descargar trimestre offline'), findsOneWidget);
        expect(
          find.byKey(
            const ValueKey('sabbath_school_download_button_ss_panel_1'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey('sabbath_school_card_download_button_ss_panel_1'),
          ),
          findsOneWidget,
        );

        // Descargar offline: llama downloadQuarterly, recarga estado a isDownloaded = true y renderiza la lección.
        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_card_download_button_ss_panel_1'),
          ),
        );
        await tester.pumpAndSettle();

        expect(downloadedCalls, ['es/2027-01']);
        expect(
          find.byKey(const ValueKey('sabbath_school_offline_badge_ss_panel_1')),
          findsOneWidget,
        );
        expect(find.text('Título de es/2027-01 L1 D1'), findsOneWidget);
        expect(dayCalls.last, ('es/2027-01', 1, 1));
      },
    );

    testWidgets(
      'navega barra de días (1..7) y selector de lección (1..13) con Literata 1.65 maxWidth 720',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final dayCalls = <(String, int, int)>[];
        final ssBridge = SabbathSchoolBridge(
          listQuarterlies: ({
            required String language,
            required bool refreshRemote,
          }) async => const [qDownloaded],
          downloadQuarterly: ({required String quarterlyId}) async {},
          getDay:
              ({
                required String quarterlyId,
                required int lessonIndex,
                required int dayIndex,
              }) async {
                dayCalls.add((quarterlyId, lessonIndex, dayIndex));
                return LessonDayDto(
                  lessonId: '$quarterlyId-$lessonIndex',
                  dayIndex: dayIndex,
                  title: 'Estudio L$lessonIndex D$dayIndex',
                  dateLabel: 'Día $dayIndex',
                  htmlContent:
                      '<p>Lectura de la lección $lessonIndex día $dayIndex.</p>',
                );
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: SabbathSchoolPanel(
                  panelId: 'ss_nav_panel',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verifica estilo editorial: Literata, height 1.65, maxWidth 720.
        final htmlWidget = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        expect(htmlWidget.textStyle?.fontFamily, 'Literata');
        expect(htmlWidget.textStyle?.height, 1.65);

        final constrainedFinder = find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 720,
        );
        expect(constrainedFinder, findsOneWidget);

        expect(dayCalls.last, ('es/2026-04', 1, 1));
        expect(find.text('Estudio L1 D1'), findsOneWidget);

        // Cambiar al día Miércoles (dayIndex = 5) y luego Viernes (dayIndex = 7).
        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_day_button_ss_nav_panel_5'),
          ),
        );
        await tester.pumpAndSettle();
        expect(dayCalls.last, ('es/2026-04', 1, 5));
        expect(find.text('Estudio L1 D5'), findsOneWidget);

        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_day_button_ss_nav_panel_7'),
          ),
        );
        await tester.pumpAndSettle();
        expect(dayCalls.last, ('es/2026-04', 1, 7));
        expect(find.text('Estudio L1 D7'), findsOneWidget);

        // Avanzar a la lección 2 usando botón '>' y luego seleccionar Lección 13 en dropdown.
        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_next_lesson_button_ss_nav_panel'),
          ),
        );
        await tester.pumpAndSettle();
        expect(dayCalls.last, ('es/2026-04', 2, 7));
        expect(find.text('Estudio L2 D7'), findsOneWidget);

        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_prev_lesson_button_ss_nav_panel'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Estudio L1 D7'), findsOneWidget);

        await tester.tap(
          find.byKey(
            const ValueKey('sabbath_school_lesson_dropdown_ss_nav_panel'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lección 13').last);
        await tester.pumpAndSettle();
        expect(dayCalls.last, ('es/2026-04', 13, 7));
        expect(find.text('Estudio L13 D7'), findsOneWidget);
      },
    );

    testWidgets(
      'intercepta clic en cita bible://ref/500/3/16 en HtmlWidget y actualiza LinkSet A y LinkSet B',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final ssBridge = SabbathSchoolBridge(
          listQuarterlies: ({
            required String language,
            required bool refreshRemote,
          }) async => const [qDownloaded],
          downloadQuarterly: ({required String quarterlyId}) async {},
          getDay:
              ({
                required String quarterlyId,
                required int lessonIndex,
                required int dayIndex,
              }) async => const LessonDayDto(
                lessonId: 'es/2026-04-01',
                dayIndex: 1,
                title: 'El amor redentor',
                dateLabel: 'Sábado',
                htmlContent: '<p>Leé <a href="bible://ref/500/3/16">Juan 3:16</a> para hoy.</p>',
              ),
        );

        // 1) Prueba con LinkSetId.a.
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: SabbathSchoolPanel(
                  panelId: 'ss_link_a',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final htmlWidgetA = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        final handledA = await htmlWidgetA.onTapUrl!('bible://ref/500/3/16');
        expect(handledA, isTrue);

        final containerA = ProviderScope.containerOf(
          tester.element(find.byType(SabbathSchoolPanel)),
        );
        final refA = containerA.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 500);
        expect(refA.chapter, 3);
        expect(refA.verse, 16);

        // 2) Prueba con LinkSetId.b.
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: SabbathSchoolPanel(
                  panelId: 'ss_link_b',
                  linkSetId: LinkSetId.b,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final htmlWidgetB = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        final handledB = await htmlWidgetB.onTapUrl!('bible://ref/500/3/16');
        expect(handledB, isTrue);

        final containerB = ProviderScope.containerOf(
          tester.element(find.byType(SabbathSchoolPanel)),
        );
        final refB = containerB.read(linkSetProvider(LinkSetId.b));
        expect(refB.bookNumber, 500);
        expect(refB.chapter, 3);
        expect(refB.verse, 16);
      },
    );

    testWidgets(
      'WorkspaceShell abre Escuela Sabática desde la barra superior, sincroniza cita al Link Set y navega desde CommandPaletteDialog',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final ssBridge = SabbathSchoolBridge(
          listQuarterlies: ({
            required String language,
            required bool refreshRemote,
          }) async => const [qDownloaded],
          downloadQuarterly: ({required String quarterlyId}) async {},
          getDay:
              ({
                required String quarterlyId,
                required int lessonIndex,
                required int dayIndex,
              }) async => LessonDayDto(
                lessonId: '$quarterlyId-$lessonIndex',
                dayIndex: dayIndex,
                title: 'Lección $lessonIndex Día $dayIndex',
                dateLabel: 'Fecha $dayIndex',
                htmlContent: '<p>Meditación sobre <a href="bible://ref/500/3/16">Juan 3:16</a>.</p>',
              ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(
                createFakeStudyBridge(
                  searchHits: const [
                    SearchHitDto(
                      sourceType: 'sabbath_school',
                      sourceId: 'es/2026-04',
                      locationKey: 'es/2026-04/04/03',
                      titleLabel: 'El santuario — Lunes',
                      snippetHtml: 'Estudio sobre el <mark>santuario</mark>.',
                    ),
                  ],
                ),
              ),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Abrir panel de Escuela Sabática desde el botón en _WorkspaceTopBar.
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_sabbath_school_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SabbathSchoolPanel), findsOneWidget);
        expect(find.text('Escuela Sabática'), findsOneWidget);
        expect(find.text('Lección 1 Día 1'), findsOneWidget);

        // Hacer clic en la cita bíblica sincroniza el Link Set A del workspace (Biblia + Comentarios).
        final htmlWidget = tester.widget<HtmlWidget>(find.byType(HtmlWidget));
        final handled = await htmlWidget.onTapUrl!('bible://ref/500/3/16');
        expect(handled, isTrue);
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        final sharedRef = container.read(linkSetProvider(LinkSetId.a));
        expect(sharedRef.bookNumber, 500);
        expect(sharedRef.chapter, 3);
        expect(sharedRef.verse, 16);
        expect(
          find.textContaining('500:3:16', findRichText: true),
          findsWidgets,
        );

        // Probar apertura de resultado sabbath_school desde la paleta global Ctrl+K.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('command_palette_search_field')),
          'santuario',
        );
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();

        expect(find.text('El santuario — Lunes'), findsOneWidget);
        expect(
          find.textContaining('Esc. Sabática · es/2026-04'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('command_palette_hit_0')));
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsNothing);
        expect(find.text('Lección 4 Día 3'), findsOneWidget);
      },
    );
  });
}
