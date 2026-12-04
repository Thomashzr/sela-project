import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/dictionary/providers/dictionary_providers.dart';
import 'package:sela/features/dictionary/widgets/dictionary_panel_view.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/search/widgets/command_palette_dialog.dart';
import 'package:sela/features/settings/providers/settings_provider.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/l10n/l10n.dart';
import 'package:sela/shared/utils/verse_rich_html_parser.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/dictionary.dart';
import 'package:sela/src/rust/api/study.dart';

void main() {
  const diagnosticsStub = AppDiagnosticsSummary(
    appVersion: '1.1.0',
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

  const strongDict = ModuleSummary(
    id: 'strong_es',
    moduleType: 'dictionary',
    title: 'Diccionario Strong Español',
    shortName: 'Strong',
    language: 'es',
    isIndexed: true,
  );

  const bibDict = ModuleSummary(
    id: 'bib_es',
    moduleType: 'dictionary',
    title: 'Diccionario Bíblico Ilustrado',
    shortName: 'DBI',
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

  const hebrews = BookInfo(
    bookNumber: 650,
    shortName: 'Heb',
    longName: 'Hebreos',
    chapterCount: 13,
  );

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1360, 860),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  BibleBridgeClient createFakeBibleBridge({bool includeDictionaries = true}) {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        return switch (moduleType) {
          'bible' => const [rv1960],
          'commentary' => const [cbaModule],
          'dictionary' =>
            includeDictionaries ? const [strongDict, bibDict] : const [],
          _ => [
            rv1960,
            cbaModule,
            if (includeDictionaries) ...[strongDict, bibDict],
          ],
        };
      },
      importModule: ({
        required String sourceFilePath,
        required String moduleType,
      }) async => strongDict,
      getBooks: ({required String moduleId}) async => const [
        genesis,
        john,
        hebrews,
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
              plainText: 'Porque de tal manera amó Dios al mundo Luc 3:16.',
              richHtml:
                  '<span class="jesus">Porque de tal manera amó'
                  '<a class="strong" href="strong://G25">G25</a> '
                  'Dios<a class="strong" href="strong://G2316">G2316</a> '
                  'al mundo<sup class="footnote">[1]</sup> '
                  '<a href="bible://ref/500/3/16">Luc 3:16</a>.</span>',
              isFavorite: false,
            ),
          ],
      parseReference: ({required String input}) => throw Exception(input),
    );
  }

  DictionaryBridgeClient createFakeDictionaryBridge({
    List<(String query, List<String> moduleIds)>? lookupCalls,
    List<(String prefix, String? moduleId)>? topicCalls,
  }) {
    return DictionaryBridgeClient(
      lookupDictionary:
          ({required String query, required List<String> moduleIds}) async {
            lookupCalls?.add((query, List<String>.of(moduleIds)));
            final norm = query.trim().toUpperCase();
            if (norm == 'G25' || norm == 'G0025') {
              return const [
                DictionaryEntryDto(
                  moduleId: 'strong_es',
                  moduleShortName: 'Strong',
                  topic: 'G25',
                  definitionHtml:
                      '<p><strong>Agapáo</strong>: amar incondicionalmente. '
                      'Ver <a class="strong" href="strong://G2316">G2316</a>.</p>',
                ),
              ];
            }
            if (norm == 'G2316' || norm == 'G02316') {
              return const [
                DictionaryEntryDto(
                  moduleId: 'strong_es',
                  moduleShortName: 'Strong',
                  topic: 'G2316',
                  definitionHtml:
                      '<p><strong>Theós</strong>: Dios supremo y creador. '
                      'Véase <a href="bible://ref/500/3/16">Juan 3:16</a>.</p>',
                ),
              ];
            }
            if (query.toLowerCase() == 'santuario') {
              final entries = <DictionaryEntryDto>[
                if (moduleIds.isEmpty || moduleIds.contains('bib_es'))
                  const DictionaryEntryDto(
                    moduleId: 'bib_es',
                    moduleShortName: 'DBI',
                    topic: 'Santuario',
                    definitionHtml:
                        '<p>Tabernáculo celestial en '
                        '<a href="bible://ref/650/8/1-2">Heb 8:1-2</a> y '
                        '<a class="strong" href="strong://G2316">G2316</a>.</p>',
                  ),
              ];
              return entries;
            }
            return const [];
          },
      searchDictionaryTopics:
          ({
            required String prefix,
            String? moduleId,
            required int limit,
          }) async {
            topicCalls?.add((prefix, moduleId));
            if (prefix.toLowerCase().startsWith('san')) {
              return const ['Santidad', 'Santuario'];
            }
            return const [];
          },
    );
  }

  SettingsBridgeClient createFakeSettingsBridge({
    DictionaryOpenMode openMode = DictionaryOpenMode.popover,
  }) {
    final store = <String, dynamic>{
      SettingsKeys.dictionaryOpenMode: openMode.key,
    };
    return SettingsBridgeClient(
      getAllSettings: () async => jsonEncode(store),
      setSetting: ({required String key, required String valueJson}) async {
        store[key] = jsonDecode(valueJson);
      },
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

  group('Unit tests: parseVerseRichHtml', () {
    test('parsea palabras de Jesús, códigos Strong, enlaces bible://, notas y entidades sin doble desescape', () {
      const html =
          '<span class="jesus">Amó<a class="strong" href="strong://G0025">G0025</a> '
          '&amp;lt;mundo&amp;gt;<sup class="footnote">[1]</sup> '
          '<em>eterno</em> <a href="bible://ref/500/3/16">Jn 3:16</a></span>';

      final parsed = parseVerseRichHtml(
        richHtml: html,
        fallbackPlainText: 'Amó &lt;mundo&gt; eterno Jn 3:16',
      );

      expect(parsed.renderedText, 'Amó G25 &lt;mundo&gt;[1] eterno Jn 3:16');

      final strongSeg = parsed.segments.firstWhere(
        (s) => s.kind == VerseSegmentKind.strongLink,
      );
      expect(strongSeg.strongCode, 'G25');
      expect(strongSeg.isJesusWords, isTrue);
      expect(
        parsed.findInteractiveSegmentAtOffset(strongSeg.start),
        same(strongSeg),
      );

      final bibleSeg = parsed.segments.firstWhere(
        (s) => s.kind == VerseSegmentKind.bibleLink,
      );
      expect(bibleSeg.bibleUri, 'bible://ref/500/3/16');

      final emptyFallback = parseVerseRichHtml(
        richHtml: '',
        fallbackPlainText: 'Texto simple',
      );
      expect(emptyFallback.renderedText, 'Texto simple');
      expect(emptyFallback.segments, hasLength(1));
    });
  });

  group('Prompt 8.3 — DictionaryPanelView y estado vacío/importación', () {
    testWidgets(
      'selector de diccionario, autocompletado con searchDictionaryTopics, HTML con links bible:// (izquierdo/derecho) y strong://',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final lookupCalls = <(String, List<String>)>[];
        final topicCalls = <(String, String?)>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              dictionaryBridgeProvider.overrideWithValue(
                createFakeDictionaryBridge(
                  lookupCalls: lookupCalls,
                  topicCalls: topicCalls,
                ),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
            ],
            child: MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const Scaffold(
                body: DictionaryPanelView(
                  panelId: 'dict_panel_1',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filtrar por módulo específico ("DBI").
        await tester.tap(
          find.byKey(const ValueKey('dictionary_module_selector')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('DBI · Diccionario Bíblico Ilustrado').last);
        await tester.pumpAndSettle();

        // Escribir prefijo "san" -> debounce 120ms -> autocompletado.
        await tester.enterText(
          find.byKey(const ValueKey('dictionary_search_field')),
          'san',
        );
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();

        expect(topicCalls, contains(('san', 'bib_es')));
        expect(
          find.byKey(const ValueKey('dictionary_autocomplete_suggestions')),
          findsOneWidget,
        );
        expect(find.text('Santuario'), findsOneWidget);

        // Tocar sugerencia "Santuario" -> lookupDictionary con moduleIds: ['bib_es'].
        await tester.tap(find.text('Santuario'));
        await tester.pumpAndSettle();

        expect(lookupCalls.last.$1, 'Santuario');
        expect(lookupCalls.last.$2, ['bib_es']);
        expect(
          find.textContaining('Tabernáculo celestial', findRichText: true),
          findsOneWidget,
        );

        // Click derecho sobre enlace bible://ref/650/8/1-2 ("Heb 8:1-2") dentro del HtmlWidget.
        final richFinder = find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('Heb 8:1-2'),
        );
        final richBox = tester.renderObject<RenderParagraph>(richFinder);
        final hebOffset = richBox.text.toPlainText().indexOf('Heb 8:1-2') + 2;
        final boxes = richBox.getBoxesForSelection(
          TextSelection(baseOffset: hebOffset, extentOffset: hebOffset + 2),
        );
        final hebCenter = richBox.localToGlobal(boxes.first.toRect().center);

        await tester.tapAt(hebCenter, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(find.text('Abrir en este Link Set'), findsOneWidget);

        await tester.tap(find.text('Abrir en este Link Set'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(DictionaryPanelView)),
        );
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 650);
        expect(refA.chapter, 8);
        expect(refA.verse, 1);
        expect(refA.verseEnd, 2);

        // Click izquierdo en enlace strong://G2316 dentro de la definición navega a G2316.
        final gOffset = richBox.text.toPlainText().indexOf('G2316') + 1;
        final gBoxes = richBox.getBoxesForSelection(
          TextSelection(baseOffset: gOffset, extentOffset: gOffset + 2),
        );
        await tester.tapAt(richBox.localToGlobal(gBoxes.first.toRect().center));
        await tester.pumpAndSettle();

        expect(lookupCalls.last.$1, 'G2316');
        expect(
          find.textContaining('Theós', findRichText: true),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'muestra estado vacío cuando no hay diccionarios e importa archivo .dictionary.SQLite3',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        var importedOnce = false;

        final dynamicBibleBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async {
            if (moduleType == 'dictionary') {
              return importedOnce ? const [strongDict] : const [];
            }
            return const [rv1960];
          },
          importModule:
              ({
                required String sourceFilePath,
                required String moduleType,
              }) async {
                importedOnce = true;
                return strongDict;
              },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(dynamicBibleBridge),
              dictionaryBridgeProvider.overrideWithValue(
                createFakeDictionaryBridge(),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: Scaffold(
                body: DictionaryPanelView(
                  onPickDictionaryFile: () async =>
                      '/tmp/StrongES.dictionary.SQLite3',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_empty_modules_card')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('dictionary_import_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_empty_modules_card')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey('dictionary_module_selector')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Strong · Diccionario Strong'),
          findsWidgets,
        );
      },
    );
  });

  group('Prompt 8.3 + richHtml Strong links en WorkspaceShell y Ctrl+K', () {
    testWidgets(
      'renderiza códigos Strong de richHtml clicables (izquierdo y derecho), soporta open_mode popover/panel/both, '
      'y navega resultados de diccionario desde Ctrl+K',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final studyBridge = StudyBridgeClient(
          listHighlightCategories: () async => const [],
          getCommentariesForVerse:
              ({
                required List<String> moduleIds,
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async => const [
                CommentaryEntryDto(
                  moduleId: 'cba_es',
                  moduleShortName: 'CBA',
                  rangeLabel: 'Gn 1:1',
                  htmlContent: '<p>Análisis de <a class="strong" href="strong://G25">G25</a> aquí.</p>',
                ),
              ],
          searchGlobal:
              ({
                required String query,
                required SearchFiltersDto filters,
              }) async {
                if (filters.sourceTypes.contains('dictionary')) {
                  return const [
                    SearchHitDto(
                      sourceType: 'dictionary',
                      sourceId: 'strong_es',
                      locationKey: 'G2316',
                      titleLabel: 'G2316 (Strong)',
                      snippetHtml:
                          '<mark>Theós</mark>: Dios supremo y creador.',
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
              dictionaryBridgeProvider.overrideWithValue(
                createFakeDictionaryBridge(),
              ),
              studyBridgeProvider.overrideWithValue(studyBridge),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(openMode: DictionaryOpenMode.popover),
              ),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        Offset centerInBibleRich(String substring) {
          final richFinder = find.byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText().contains('Porque de tal manera') &&
                w.text.toPlainText().contains(substring),
          );
          final richBox = tester.renderObject<RenderParagraph>(richFinder);
          final idx = richBox.text.toPlainText().indexOf(substring);
          final boxes = richBox.getBoxesForSelection(
            TextSelection(
              baseOffset: idx,
              extentOffset: idx + substring.length,
            ),
          );
          return richBox.localToGlobal(boxes.first.toRect().center);
        }

        // 1. Click izquierdo sobre G25 renderizado desde richHtml -> abre popover real.
        await tester.tapAt(centerInBibleRich('G25'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_lookup_popover')),
          findsOneWidget,
        );
        expect(find.text('Diccionario · G25'), findsOneWidget);
        expect(
          find.textContaining('Agapáo', findRichText: true),
          findsOneWidget,
        );
        // No abrió la barra de resaltado del versículo.
        expect(find.byKey(const ValueKey('highlight_bar_1')), findsNothing);

        // Botón "Abrir en panel" abre el panel lateral real de Diccionario en MultiSplitView.
        await tester.tap(
          find.byKey(const ValueKey('dictionary_popover_open_panel_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_lookup_popover')),
          findsNothing,
        );
        expect(find.byType(DictionaryPanelView), findsOneWidget);
        expect(
          find.textContaining('Agapáo', findRichText: true),
          findsOneWidget,
        );

        // 2. Modo "both": click derecho sobre G2316 en richHtml muestra "Buscar "G2316" en Diccionario",
        // abre popover Y actualiza el panel lateral de Diccionario.
        await container
            .read(settingsProvider.notifier)
            .setDictionaryOpenMode(DictionaryOpenMode.both);
        await tester.tapAt(
          centerInBibleRich('G2316'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(find.text('Buscar "G2316" en Diccionario'), findsOneWidget);
        await tester.tap(find.text('Buscar "G2316" en Diccionario'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_lookup_popover')),
          findsOneWidget,
        );
        expect(find.textContaining('Theós', findRichText: true), findsWidgets);

        await tester.tap(
          find.byKey(const ValueKey('dictionary_popover_close_button')),
        );
        await tester.pumpAndSettle();

        // 3. Modo "panel": click izquierdo en enlace strong://G25 dentro de CommentaryPanelView
        // actualiza el panel de Diccionario sin abrir popover.
        await container
            .read(settingsProvider.notifier)
            .setDictionaryOpenMode(DictionaryOpenMode.panel);
        final commRichFinder = find.byWidgetPredicate(
          (w) =>
              w is RichText &&
              w.text.toPlainText().contains('Análisis de') &&
              w.text.toPlainText().contains('G25'),
        );
        final commBox = tester.renderObject<RenderParagraph>(commRichFinder);
        final g25Offset = commBox.text.toPlainText().indexOf('G25') + 1;
        final commBoxes = commBox.getBoxesForSelection(
          TextSelection(baseOffset: g25Offset, extentOffset: g25Offset + 1),
        );
        await tester.tapAt(
          commBox.localToGlobal(commBoxes.first.toRect().center),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dictionary_lookup_popover')),
          findsNothing,
        );
        expect(
          find.textContaining('Agapáo', findRichText: true),
          findsOneWidget,
        );

        // 4. Búsqueda Ctrl+K filtrada por Diccionarios navega a G2316 en el panel de Diccionario.
        await tester.tap(
          find.byKey(const ValueKey('workspace_command_palette_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('command_palette_filter_dictionary')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('command_palette_search_field')),
          'Theós',
        );
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();

        expect(find.text('G2316 (Strong)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('command_palette_hit_0')));
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsNothing);
        expect(find.textContaining('Theós', findRichText: true), findsWidgets);
      },
    );

    testWidgets(
      'en vista completa (panelId == null), tocar enlace bible:// invoca onBackToStudy tras navegar',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        var backToStudyCalls = 0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              dictionaryBridgeProvider.overrideWithValue(
                createFakeDictionaryBridge(),
              ),
              studyBridgeProvider.overrideWithValue(const StudyBridgeClient()),
            ],
            child: MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: Scaffold(
                body: DictionaryPanelView(
                  onBackToStudy: () => backToStudyCalls += 1,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('dictionary_search_field')),
          'Santuario',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        final richFinder = find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('Heb 8:1-2'),
        );
        final richBox = tester.renderObject<RenderParagraph>(richFinder);
        final hebOffset = richBox.text.toPlainText().indexOf('Heb 8:1-2') + 2;
        final boxes = richBox.getBoxesForSelection(
          TextSelection(baseOffset: hebOffset, extentOffset: hebOffset + 2),
        );
        await tester.tapAt(richBox.localToGlobal(boxes.first.toRect().center));
        await tester.pumpAndSettle();

        expect(backToStudyCalls, 1);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(DictionaryPanelView)),
        );
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 650);
        expect(refA.chapter, 8);
      },
    );
  });
}
