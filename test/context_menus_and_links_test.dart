import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/providers/highlight_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_chapter_view.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/commentary/widgets/commentary_panel_view.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/dictionary/providers/dictionary_providers.dart';
import 'package:sela/features/favorites/widgets/favorites_and_highlights_view.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/notes_sermons/widgets/sermon_editor_panel.dart';
import 'package:sela/features/sabbath_school/providers/sabbath_school_providers.dart';
import 'package:sela/features/sabbath_school/widgets/sabbath_school_panel.dart';
import 'package:sela/features/search/widgets/command_palette_dialog.dart';
import 'package:sela/features/settings/providers/settings_provider.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/l10n/l10n.dart';
import 'package:sela/shared/utils/bible_reference_detector.dart';
import 'package:sela/shared/widgets/dictionary_lookup_popover.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/dictionary.dart';
import 'package:sela/src/rust/api/notes.dart';
import 'package:sela/src/rust/api/sabbath_school.dart';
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

  const nvi = ModuleSummary(
    id: 'nvi',
    moduleType: 'bible',
    title: 'Nueva Versión Internacional',
    shortName: 'NVI',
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
    title: 'Comentarios EGW',
    shortName: 'EGW',
    language: 'es',
    isIndexed: true,
  );

  const strongDict = ModuleSummary(
    id: 'strong_es',
    moduleType: 'dictionary',
    title: 'Diccionario Strong Español',
    shortName: 'Strong',
    language: 'es',
    isIndexed: false,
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
    Size size = const Size(1280, 820),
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
            final args = call.arguments as Map<dynamic, dynamic>?;
            latestClipboard = args?['text'] as String?;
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
    List<VerseDto>? customJohn3Verses,
    bool includeDictionary = true,
  }) {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        return switch (moduleType) {
          'commentary' => const [cbaModule, egwModule],
          'dictionary' => includeDictionary ? const [strongDict] : const [],
          'bible' => const [rv1960, nvi],
          _ => [
            rv1960,
            nvi,
            cbaModule,
            egwModule,
            if (includeDictionary) strongDict,
          ],
        };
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
          }) async {
            if (bookNumber == 500 && chapter == 3) {
              return customJohn3Verses ??
                  const [
                    VerseDto(
                      bookNumber: 500,
                      chapter: 3,
                      verse: 16,
                      plainText: 'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.',
                      richHtml: '',
                      isFavorite: false,
                    ),
                  ];
            }
            return [
              VerseDto(
                bookNumber: bookNumber,
                chapter: chapter,
                verse: 1,
                plainText: 'En el principio creó Dios los cielos y la tierra.',
                richHtml: '',
                isFavorite: false,
              ),
              VerseDto(
                bookNumber: bookNumber,
                chapter: chapter,
                verse: 2,
                plainText: 'Palabra clave G2316 en estudio.',
                richHtml: '',
                isFavorite: false,
              ),
            ];
          },
      parseReference: ({required String input}) {
        final lower = input.trim().toLowerCase();
        if (lower == 'jn 3:16' || lower == 'juan 3:16') {
          return const ParsedReferenceDto(
            bookNumber: 500,
            chapter: 3,
            verseStart: 16,
            verseEnd: 16,
            normalizedLabel: 'Juan 3:16',
          );
        }
        throw Exception('No es cita: $input');
      },
    );
  }

  SettingsBridgeClient createFakeSettingsBridge({
    DictionaryOpenMode dictionaryOpenMode = DictionaryOpenMode.popover,
  }) {
    final store = <String, dynamic>{
      SettingsKeys.dictionaryOpenMode: dictionaryOpenMode.key,
    };
    return SettingsBridgeClient(
      getAllSettings: () async => jsonEncode(store),
      setSetting: ({required String key, required String valueJson}) async {
        store[key] = jsonDecode(valueJson);
      },
    );
  }

  NotesBridgeClient createFakeNotesBridge({
    List<({String title, String noteType, String body})>? savedNotes,
  }) {
    return NotesBridgeClient(
      listNotes: ({String? noteType}) async => const [],
      readNote: ({required String noteId}) async => throw UnimplementedError(),
      saveNote:
          ({
            String? noteId,
            required String title,
            required String noteType,
            required List<String> tags,
            required String markdownBody,
          }) async {
            savedNotes?.add((
              title: title,
              noteType: noteType,
              body: markdownBody,
            ));
            return NoteSummaryDto(
              id: noteId ?? 'linked_note_1',
              title: title,
              noteType: noteType,
              filePath: '/tmp/sela-test/notes/linked_note_1.md',
              tags: tags,
              updatedAt: '2026-12-04T12:00:00Z',
            );
          },
      getBacklinksForVerse: ({
        required int bookNumber,
        required int chapter,
        required int verse,
      }) async => const [],
      resolveCitationCommand:
          ({required String command, required String defaultBibleId}) async =>
              CitationResolutionDto(
                headerLabel: 'Juan 3:16 (RV1960)',
                contentMarkdown: '> **Juan 3:16 (RV1960)**\n> Porque de tal manera amó Dios al mundo.',
                sourceUri: 'bible://ref/500/3/16',
              ),
    );
  }

  group('Unit tests: detección de referencias, palabras, Strong y URIs', () {
    test('detectBibleReferencesInText detecta citas en español y filtra falsos positivos', () {
      const sample =
          'Ver Juan 3:16, también 1 Corintios 13:4-7, Sal. 23 y Judas 24; '
          'no confundir de 10:30 ni el mar 3, pero sí ver 1 Juan 2:1.';
      final matches = detectBibleReferencesInText(sample);

      expect(matches.map((m) => m.matchedText).toList(), [
        'Juan 3:16',
        '1 Corintios 13:4-7',
        'Sal. 23',
        'Judas 24',
        '1 Juan 2:1',
      ]);
      expect(matches[0].uri, 'bible://ref/500/3/16');
      expect(matches[1].uri, 'bible://ref/530/13/4-7');
      expect(matches[2].uri, 'bible://ref/230/23');
      expect(matches[3].uri, 'bible://ref/720/1/24');
      expect(matches[4].uri, 'bible://ref/690/2/1');
    });

    test(
      'normaliza Strong, limpia puntuación y extrae palabra bajo cursor',
      () {
        expect(normalizeStrongCode('G02316'), 'G2316');
        expect(normalizeStrongCode('h0430'), 'H430');
        expect(normalizeStrongCode('strong://g25'), 'G25');
        expect(isStrongCode('Dios'), isFalse);

        expect(sanitizeWordForDictionary('«amó»,'), 'amó');
        expect(sanitizeWordForDictionary('¿Dios?'), 'Dios');

        const text = 'Porque de tal manera amó Dios al mundo.';
        final amoStart = text.indexOf('amó');
        final range = extractWordRangeAtOffset(text, amoStart + 1);
        expect(range?.word, 'amó');

        final parsedRange = parseBibleRefUriRange('bible://ref/530/13/4-7');
        expect(parsedRange, (
          bookNumber: 530,
          chapter: 13,
          verseStart: 4,
          verseEnd: 7,
        ));
      },
    );

    test('ensureCitationMarkdownHasBibleLink envuelve cabecera de /jn, /cba y /egw', () {
      const cbaCitation = CitationResolutionDto(
        headerLabel: 'Daniel 8:14 (CBA)',
        contentMarkdown: '> **Daniel 8:14 (CBA)**\n> Véase [Dan 9:24](bible://ref/340/9/24).',
        sourceUri: 'bible://ref/340/8/14',
      );
      final wrapped = ensureCitationMarkdownHasBibleLink(cbaCitation);
      expect(
        wrapped,
        contains('**[Daniel 8:14 (CBA)](bible://ref/340/8/14)**'),
      );
      expect(wrapped, contains('[Dan 9:24](bible://ref/340/9/24)'));
      // Idempotente si ya fue envuelto.
      expect(
        ensureCitationMarkdownHasBibleLink(
          CitationResolutionDto(
            headerLabel: cbaCitation.headerLabel,
            contentMarkdown: wrapped,
            sourceUri: cbaCitation.sourceUri,
          ),
        ),
        wrapped,
      );
    });
  });

  group('Prompt 7.4 — Enlaces en SermonEditorPanel', () {
    testWidgets(
      'comando slash inserta enlace Markdown navegable y clic izquierdo abre Biblia si no había ninguna abierta',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
            ],
            child: MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                AppFlowyEditorLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const Scaffold(
                body: SermonEditorPanel(
                  panelId: 'panel_notes_1',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SermonEditorPanel)),
        );

        // Remover los paneles iniciales para verificar que el clic izquierdo abre uno nuevo.
        container
            .read(workspacePanelsProvider.notifier)
            .addPanel(WorkspacePanelType.notes, linkSetId: LinkSetId.a);
        container
            .read(workspacePanelsProvider.notifier)
            .removePanel(WorkspacePanelsNotifier.defaultBiblePanelId);
        expect(
          container
              .read(workspacePanelsProvider)
              .any((p) => p.type == WorkspacePanelType.bible),
          isFalse,
        );

        // Insertar cita mediante barra rápida / Cita.
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('notes_quick_citation_field')),
          '/jn 3:16',
        );
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_submit')),
        );
        await tester.pumpAndSettle();

        final editorWidget = tester.widget<AppFlowyEditor>(
          find.byType(AppFlowyEditor),
        );
        final serialized = documentToMarkdown(
          editorWidget.editorState.document,
        );
        expect(serialized, contains('bible://ref/500/3/16'));

        // Probar también detección automática de citas escritas en texto plano.
        final decorator = editorWidget.editorStyle.textSpanDecorator!;
        final firstNode = editorWidget.editorState.document.root.children.first;
        final plainSpan = decorator(
          tester.element(find.byType(AppFlowyEditor)),
          firstNode,
          0,
          TextInsert('Comparar con Juan 3:16 en clase.'),
          const TextSpan(text: 'Comparar con Juan 3:16 en clase.'),
          const TextSpan(text: 'Comparar con Juan 3:16 en clase.'),
        );
        expect(plainSpan, isA<TextSpan>());
        final children = (plainSpan as TextSpan).children!;
        final linkSpan = children.whereType<TextSpan>().firstWhere(
          (s) => s.text == 'Juan 3:16',
        );
        expect(linkSpan.recognizer, isA<TapGestureRecognizer>());

        // Clic izquierdo abre un nuevo panel de Biblia y navega LinkSet A a Juan 3:16.
        (linkSpan.recognizer! as TapGestureRecognizer).onTap!();
        await tester.pumpAndSettle();

        expect(
          container
              .read(workspacePanelsProvider)
              .any((p) => p.type == WorkspacePanelType.bible),
          isTrue,
        );
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 500);
        expect(refA.chapter, 3);
        expect(refA.verse, 16);
      },
    );
  });

  group(
    'Prompt 7.5 — Menú contextual sobre enlaces bible:// en todas las vistas',
    () {
      testWidgets(
        'Notas (SermonEditorPanel): click derecho sobre enlace abre en nuevo panel y copia referencia',
        (WidgetTester tester) async {
          setDesktopViewport(tester);
          final readClipboard = mockClipboard(tester);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDiagnosticsProvider.overrideWith(
                  (ref) async => diagnosticsStub,
                ),
                bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
                notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              ],
              child: MaterialApp(
                localizationsDelegates: [
                  AppLocalizations.delegate,
                  AppFlowyEditorLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                locale: const Locale('es'),
                theme: AppTheme.light(),
                home: const Scaffold(
                  body: SermonEditorPanel(
                    panelId: 'panel_notes_ctx',
                    linkSetId: LinkSetId.a,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final container = ProviderScope.containerOf(
            tester.element(find.byType(SermonEditorPanel)),
          );
          final editorWidget = tester.widget<AppFlowyEditor>(
            find.byType(AppFlowyEditor),
          );
          final decorator = editorWidget.editorStyle.textSpanDecorator!;
          final firstNode =
              editorWidget.editorState.document.root.children.first;

          final decorated = decorator(
            tester.element(find.byType(AppFlowyEditor)),
            firstNode,
            0,
            TextInsert(
              'Juan 3:16',
              attributes: {AppFlowyRichTextKeys.href: 'bible://ref/500/3/16'},
            ),
            const TextSpan(text: 'Juan 3:16'),
            const TextSpan(text: 'Juan 3:16'),
          );
          final recognizer =
              (decorated as TextSpan).recognizer! as TapGestureRecognizer;

          // Simular onSecondaryTapDown sobre el enlace.
          recognizer.onSecondaryTapDown!(
            TapDownDetails(globalPosition: const Offset(240, 240)),
          );
          await tester.pumpAndSettle();

          expect(find.text('Abrir en este Link Set'), findsOneWidget);
          expect(
            find.text('Abrir en un nuevo panel de Biblia'),
            findsOneWidget,
          );
          expect(find.text('Abrir en Comentario'), findsOneWidget);
          expect(find.text('Copiar versículo'), findsOneWidget);
          expect(find.text('Copiar referencia'), findsOneWidget);

          await tester.tap(find.text('Copiar referencia'));
          await tester.pumpAndSettle();
          expect(readClipboard(), 'Juan 3:16');

          // Reabrir y probar "Abrir en un nuevo panel de Biblia -> NVI".
          recognizer.onSecondaryTapDown!(
            TapDownDetails(globalPosition: const Offset(240, 240)),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Abrir en un nuevo panel de Biblia'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('context_menu_bible_module_nvi')),
          );
          await tester.pumpAndSettle();

          final panels = container.read(workspacePanelsProvider);
          final newNviPanel = panels.last;
          expect(newNviPanel.type, WorkspacePanelType.bible);
          expect(newNviPanel.moduleId, 'nvi');
          expect(newNviPanel.linkSetId, LinkSetId.none);
          final localRef = container.read(
            panelLocalReferenceProvider(newNviPanel.id),
          );
          expect(localRef.bookNumber, 500);
          expect(localRef.chapter, 3);
          expect(localRef.verse, 16);
        },
      );

      testWidgets(
        'Comentarios (CommentaryPanelView): click derecho real en HtmlWidget abre menú y cambia módulo de comentario',
        (WidgetTester tester) async {
          setDesktopViewport(tester);

          final studyBridge = StudyBridgeClient(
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
                    htmlContent: '<p>Ver <a href="bible://ref/500/3/16">Juan 3:16</a> aquí.</p>',
                  ),
                ],
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDiagnosticsProvider.overrideWith(
                  (ref) async => diagnosticsStub,
                ),
                bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
                studyBridgeProvider.overrideWithValue(studyBridge),
                notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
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
                  body: CommentaryPanelView(
                    panelId: WorkspacePanelsNotifier.defaultCommentaryPanelId,
                    linkSetId: LinkSetId.a,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final richFinder = find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('Juan 3:16'),
          );
          expect(richFinder, findsOneWidget);
          final richBox = tester.renderObject<RenderParagraph>(richFinder);
          final fullText = richBox.text.toPlainText();
          final linkOffset = fullText.indexOf('Juan 3:16') + 2;
          final boxes = richBox.getBoxesForSelection(
            TextSelection(baseOffset: linkOffset, extentOffset: linkOffset + 2),
          );
          final globalCenter = richBox.localToGlobal(
            boxes.first.toRect().center,
          );

          await tester.tapAt(globalCenter, buttons: kSecondaryMouseButton);
          await tester.pumpAndSettle();

          expect(find.text('Abrir en este Link Set'), findsOneWidget);
          expect(find.text('Abrir en Comentario'), findsOneWidget);
          // SelectionArea no debe abrir su menú nativo encima.
          expect(find.text('Seleccionar todo'), findsNothing);

          await tester.tap(find.text('Abrir en Comentario'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('context_menu_commentary_module_egw_cs')),
          );
          await tester.pumpAndSettle();

          final container = ProviderScope.containerOf(
            tester.element(find.byType(CommentaryPanelView)),
          );
          final commentaryPanel = container.read(
            workspacePanelByIdProvider(
              WorkspacePanelsNotifier.defaultCommentaryPanelId,
            ),
          )!;
          expect(commentaryPanel.moduleId, 'egw_cs');
          final refA = container.read(linkSetProvider(LinkSetId.a));
          expect(refA.bookNumber, 500);
          expect(refA.chapter, 3);
          expect(refA.verse, 16);
        },
      );

      testWidgets(
        'Escuela Sabática (SabbathSchoolPanel): click derecho en enlace bible:// copia versículo',
        (WidgetTester tester) async {
          setDesktopViewport(tester);
          final readClipboard = mockClipboard(tester);

          final ssBridge = SabbathSchoolBridge(
            listQuarterlies:
                ({
                  required String language,
                  required bool refreshRemote,
                }) async => const [
                  QuarterlySummaryDto(
                    id: 'es/2026-04',
                    title: 'El Santuario',
                    humanDate: 'Q4 2026',
                    isDownloaded: true,
                  ),
                ],
            downloadQuarterly: ({required String quarterlyId}) async {},
            getDay:
                ({
                  required String quarterlyId,
                  required int lessonIndex,
                  required int dayIndex,
                }) async => const LessonDayDto(
                  lessonId: 'es/2026-04-01',
                  dayIndex: 1,
                  title: 'El amor de Dios',
                  dateLabel: 'Sábado',
                  htmlContent: '<p>Lee <a href="bible://ref/500/3/16">Juan 3:16</a> hoy.</p>',
                ),
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDiagnosticsProvider.overrideWith(
                  (ref) async => diagnosticsStub,
                ),
                bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
                sabbathSchoolBridgeProvider.overrideWithValue(ssBridge),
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
                  body: SabbathSchoolPanel(
                    panelId: 'ss_ctx_1',
                    linkSetId: LinkSetId.a,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final richFinder = find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('Juan 3:16'),
          );
          final richBox = tester.renderObject<RenderParagraph>(richFinder);
          final offset = richBox.text.toPlainText().indexOf('Juan 3:16') + 2;
          final boxes = richBox.getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 2),
          );
          await tester.tapAt(
            richBox.localToGlobal(boxes.first.toRect().center),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(find.text('Copiar versículo'), findsOneWidget);
          await tester.tap(find.text('Copiar versículo'));
          await tester.pumpAndSettle();

          expect(
            readClipboard(),
            contains('Porque de tal manera amó Dios al mundo'),
          );
          expect(readClipboard(), contains('Juan 3:16'));
        },
      );

      testWidgets(
        'Favoritos (FavoritesAndHighlightsView): click derecho en tarjeta navega Link Set y vuelve al estudio',
        (WidgetTester tester) async {
          setDesktopViewport(tester);
          var backToStudyCalled = false;

          final studyBridge = StudyBridgeClient(
            listHighlightCategories: () async => defaultHighlightCategories,
            listSavedVerses:
                ({
                  required String bibleModuleId,
                  required bool onlyFavorites,
                  String? categoryId,
                  required String sortBy,
                }) async => const [
                  SavedVerseItemDto(
                    bookNumber: 500,
                    chapter: 3,
                    verse: 16,
                    referenceLabel: 'Juan 3:16',
                    verseText: 'Porque de tal manera amó Dios al mundo.',
                    isFavorite: true,
                    updatedAt: '2026-12-04 10:00:00',
                  ),
                ],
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
              child: MaterialApp(
                localizationsDelegates: [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                locale: const Locale('es'),
                theme: AppTheme.light(),
                home: Scaffold(
                  body: FavoritesAndHighlightsView(
                    onBackToStudy: () => backToStudyCalled = true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final cardFinder = find.byKey(
            const ValueKey('saved_verse_card_500_3_16'),
          );
          expect(cardFinder, findsOneWidget);

          await tester.tapAt(
            tester.getCenter(cardFinder),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(find.text('Abrir en este Link Set'), findsOneWidget);
          await tester.tap(find.text('Abrir en este Link Set'));
          await tester.pumpAndSettle();

          final container = ProviderScope.containerOf(
            tester.element(find.byType(FavoritesAndHighlightsView)),
          );
          final refA = container.read(linkSetProvider(LinkSetId.a));
          expect(refA.bookNumber, 500);
          expect(refA.chapter, 3);
          expect(refA.verse, 16);
          expect(backToStudyCalled, isTrue);
        },
      );

      testWidgets(
        'Búsqueda (CommandPaletteDialog): click derecho en salto rápido y hit bíblico abre menú contextual encima del diálogo',
        (WidgetTester tester) async {
          setDesktopViewport(tester);

          final studyBridge = StudyBridgeClient(
            searchGlobal:
                ({
                  required String query,
                  required SearchFiltersDto filters,
                }) async => const [
                  SearchHitDto(
                    sourceType: 'bible',
                    sourceId: 'rv1960',
                    locationKey: '500:3:16',
                    titleLabel: 'Juan 3:16',
                    snippetHtml: 'Porque de tal manera <mark>amó</mark> Dios.',
                  ),
                ],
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
              child: MaterialApp(
                localizationsDelegates: [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                locale: const Locale('es'),
                theme: AppTheme.light(),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showCommandPaletteDialog(context),
                      child: const Text('Abrir paleta'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Abrir paleta'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const ValueKey('command_palette_search_field')),
            'Jn 3:16',
          );
          await tester.pump(const Duration(milliseconds: 140));
          await tester.pumpAndSettle();

          final quickJumpFinder = find.byKey(
            const ValueKey('command_palette_quick_jump_tile'),
          );
          expect(quickJumpFinder, findsOneWidget);
          await tester.tapAt(
            tester.getCenter(quickJumpFinder),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          expect(find.text('Copiar referencia'), findsOneWidget);
          await tester.tap(find.text('Copiar referencia'));
          await tester.pumpAndSettle();

          final hitFinder = find.byKey(const ValueKey('command_palette_hit_0'));
          expect(hitFinder, findsOneWidget);

          await tester.tapAt(
            tester.getCenter(hitFinder),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(find.text('Abrir en este Link Set'), findsOneWidget);
          await tester.tap(find.text('Abrir en este Link Set'));
          await tester.pumpAndSettle();

          expect(find.byType(CommandPaletteDialog), findsNothing);
          final container = ProviderScope.containerOf(
            tester.element(find.text('Abrir paleta')),
          );
          final refA = container.read(linkSetProvider(LinkSetId.a));
          expect(refA.bookNumber, 500);
          expect(refA.chapter, 3);
          expect(refA.verse, 16);
        },
      );
    },
  );

  group(
    'Prompt 7.5 — Menú contextual de palabras y versículos en BibleChapterView',
    () {
      testWidgets(
        'detecta palabra bajo cursor y código Strong, respeta dictionary.open_mode (popover/panel/both), '
        'alterna favoritos, resalta con categorías personalizadas, crea nota vinculada y copia texto/referencia',
        (WidgetTester tester) async {
          setDesktopViewport(tester);
          final readClipboard = mockClipboard(tester);

          var isFav = false;
          String? storedCat;
          String? storedColor;
          final savedNotes = <({String title, String noteType, String body})>[];
          final openedPanelRequests = <DictionaryLookupRequest>[];

          const customCat = HighlightCategoryDto(
            id: 'cristologia',
            name: 'Cristología',
            colorHex: '#2DD4BF',
            sortOrder: 10,
            isDefault: false,
          );

          final studyBridge = StudyBridgeClient(
            listHighlightCategories: () async => [
              ...defaultHighlightCategories,
              customCat,
            ],
            toggleFavoriteVerse:
                ({
                  required int bookNumber,
                  required int chapter,
                  required int verse,
                  String? shortNote,
                }) async {
                  isFav = !isFav;
                  return isFav;
                },
            upsertHighlight:
                ({
                  required int bookNumber,
                  required int chapter,
                  required int verse,
                  required String category,
                  required String colorHex,
                  String? shortNote,
                }) async {
                  storedCat = category;
                  storedColor = colorHex;
                },
            removeHighlight:
                ({
                  required int bookNumber,
                  required int chapter,
                  required int verse,
                }) async {
                  storedCat = null;
                  storedColor = null;
                },
            listSavedVerses: ({
              required String bibleModuleId,
              required bool onlyFavorites,
              String? categoryId,
              required String sortBy,
            }) async => const [],
          );

          final dynamicBibleBridge = BibleBridgeClient(
            listModules: createFakeBibleBridge().listModules,
            importModule: createFakeBibleBridge().importModule,
            getBooks: createFakeBibleBridge().getBooks,
            parseReference: createFakeBibleBridge().parseReference,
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
                    plainText: 'Porque de tal manera amó Dios al mundo.',
                    richHtml: '',
                    isFavorite: isFav,
                    highlightCategory: storedCat,
                    highlightCategoryId: storedCat,
                    highlightColor: storedColor,
                  ),
                  const VerseDto(
                    bookNumber: 10,
                    chapter: 1,
                    verse: 2,
                    plainText: 'Estudio léxico G02316 teológico.',
                    richHtml: '',
                    isFavorite: false,
                  ),
                ],
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDiagnosticsProvider.overrideWith(
                  (ref) async => diagnosticsStub,
                ),
                bibleBridgeProvider.overrideWithValue(dynamicBibleBridge),
                studyBridgeProvider.overrideWithValue(studyBridge),
                notesBridgeProvider.overrideWithValue(
                  createFakeNotesBridge(savedNotes: savedNotes),
                ),
                settingsBridgeProvider.overrideWithValue(
                  createFakeSettingsBridge(
                    dictionaryOpenMode: DictionaryOpenMode.popover,
                  ),
                ),
                dictionaryBridgeProvider.overrideWithValue(
                  DictionaryBridgeClient(
                    lookupDictionary:
                        ({
                          required String query,
                          required List<String> moduleIds,
                        }) async {
                          if (query == 'G2316') {
                            return const [
                              DictionaryEntryDto(
                                moduleId: 'strong_es',
                                moduleShortName: 'Strong',
                                topic: 'G2316',
                                definitionHtml: '<p><strong>Theós</strong>: Dios supremo.</p>',
                              ),
                            ];
                          }
                          return [
                            DictionaryEntryDto(
                              moduleId: 'strong_es',
                              moduleShortName: 'Strong',
                              topic: query,
                              definitionHtml:
                                  '<p>Definición real de <em>$query</em>.</p>',
                            ),
                          ];
                        },
                    searchDictionaryTopics: ({
                      required String prefix,
                      String? moduleId,
                      required int limit,
                    }) async => const [],
                  ),
                ),
                dictionaryPanelOpenerProvider.overrideWithValue(
                  openedPanelRequests.add,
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
                home: const Scaffold(
                  body: BibleChapterView(
                    panelId: WorkspacePanelsNotifier.defaultBiblePanelId,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final container = ProviderScope.containerOf(
            tester.element(find.byType(BibleChapterView)),
          );

          Offset wordCenterInVerse(String substring) {
            final richFinder = find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().contains(substring),
            );
            final richBox = tester.renderObject<RenderParagraph>(richFinder);
            final plain = richBox.text.toPlainText();
            final idx = plain.indexOf(substring);
            final boxes = richBox.getBoxesForSelection(
              TextSelection(
                baseOffset: idx + 1,
                extentOffset: idx + substring.length - 1,
              ),
            );
            return richBox.localToGlobal(boxes.first.toRect().center);
          }

          // 1. Click derecho sobre la palabra "amó" en versículo 1 -> popover mode.
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(find.text('Buscar "amó" en Diccionario'), findsOneWidget);
          expect(find.text('Agregar a favoritos'), findsOneWidget);
          expect(find.text('Resaltar con categoría'), findsOneWidget);
          expect(find.text('Abrir versículo en Comentario'), findsOneWidget);
          expect(find.text('Abrir en otra versión'), findsOneWidget);
          expect(
            find.text('Crear nota vinculada a este versículo'),
            findsOneWidget,
          );
          expect(find.text('Copiar texto del versículo'), findsOneWidget);
          expect(find.text('Copiar referencia'), findsOneWidget);

          await tester.tap(find.text('Buscar "amó" en Diccionario'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('dictionary_lookup_popover')),
            findsOneWidget,
          );
          expect(find.text('Diccionario · amó'), findsOneWidget);
          expect(
            find.textContaining('Definición real de', findRichText: true),
            findsOneWidget,
          );
          expect(
            container.read(dictionaryLookupRequestProvider)?.openMode,
            DictionaryOpenMode.popover,
          );
          expect(openedPanelRequests, isEmpty);

          // Cerrar popover.
          await tester.tap(
            find.byKey(const ValueKey('dictionary_popover_close_button')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('dictionary_lookup_popover')),
            findsNothing,
          );

          // 2. Cambiar dictionary.open_mode = both y consultar código Strong "G02316" -> normaliza a G2316.
          await container
              .read(settingsProvider.notifier)
              .setDictionaryOpenMode(DictionaryOpenMode.both);
          await tester.tapAt(
            wordCenterInVerse('G02316'),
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
          expect(find.text('Código Strong'), findsOneWidget);
          expect(
            find.textContaining('Theós', findRichText: true),
            findsOneWidget,
          );
          expect(openedPanelRequests, hasLength(1));
          expect(openedPanelRequests.single.normalizedQuery, 'G2316');
          expect(openedPanelRequests.single.isStrongCode, isTrue);

          await tester.tap(
            find.byKey(const ValueKey('dictionary_popover_close_button')),
          );
          await tester.pumpAndSettle();

          // 3. Cambiar dictionary.open_mode = panel -> no abre popover, sí dispara panel.
          await container
              .read(settingsProvider.notifier)
              .setDictionaryOpenMode(DictionaryOpenMode.panel);
          await tester.tapAt(
            wordCenterInVerse('Dios'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Buscar "Dios" en Diccionario'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('dictionary_lookup_popover')),
            findsNothing,
          );
          expect(openedPanelRequests, hasLength(2));
          expect(openedPanelRequests.last.openMode, DictionaryOpenMode.panel);

          // 4. Agregar a Favoritos desde click derecho.
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Agregar a favoritos'));
          await tester.pumpAndSettle();
          expect(isFav, isTrue);

          // 5. Resaltar con categoría personalizada ("Cristología") y luego quitar resaltado.
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          expect(find.text('Quitar de favoritos'), findsOneWidget);
          await tester.tap(find.text('Resaltar con categoría'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cristología'));
          await tester.pumpAndSettle();
          expect(storedCat, 'cristologia');

          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Resaltar con categoría'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Quitar resaltado'));
          await tester.pumpAndSettle();
          expect(storedCat, isNull);

          // 6. Copiar texto del versículo y Copiar referencia.
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Copiar texto del versículo'));
          await tester.pumpAndSettle();
          expect(readClipboard(), 'Porque de tal manera amó Dios al mundo.');

          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Copiar referencia'));
          await tester.pumpAndSettle();
          expect(readClipboard(), 'Génesis 1:1');

          // 7. Abrir versículo en otra versión (NVI) y en Comentario (CBA).
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Abrir en otra versión'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('context_menu_bible_module_nvi')),
          );
          await tester.pumpAndSettle();
          expect(
            container
                .read(workspacePanelsProvider)
                .any(
                  (p) =>
                      p.type == WorkspacePanelType.bible && p.moduleId == 'nvi',
                ),
            isTrue,
          );

          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Abrir versículo en Comentario'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('context_menu_commentary_module_cba_es')),
          );
          await tester.pumpAndSettle();
          expect(
            container
                .read(workspacePanelsProvider)
                .any(
                  (p) =>
                      p.type == WorkspacePanelType.commentary &&
                      p.moduleId == 'cba_es',
                ),
            isTrue,
          );

          // 8. Crear nota vinculada a este versículo.
          await tester.tapAt(
            wordCenterInVerse('amó'),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Crear nota vinculada a este versículo'));
          await tester.pumpAndSettle();

          expect(savedNotes, hasLength(1));
          expect(savedNotes.single.title, 'Nota · Génesis 1:1');
          expect(savedNotes.single.noteType, NoteTypes.note);
          expect(savedNotes.single.body, contains('bible://ref/10/1/1'));
          expect(
            container
                .read(workspacePanelsProvider)
                .any((p) => p.type == WorkspacePanelType.notes),
            isTrue,
          );
        },
      );
    },
  );
}
