import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_chapter_view.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_screen.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/commentary/widgets/commentary_panel_view.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/pulpit_mode/providers/pulpit_providers.dart';
import 'package:sela/features/pulpit_mode/widgets/pulpit_mode_view.dart';
import 'package:sela/features/search/widgets/command_palette_dialog.dart';
import 'package:sela/features/settings/providers/settings_provider.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/l10n/app_localizations.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/notes.dart';
import 'package:sela/src/rust/api/pulpit.dart';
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

  List<VerseDto> buildLongChapterVerses({
    int bookNumber = 10,
    int chapter = 1,
    int count = 30,
  }) {
    return [
      for (var v = 1; v <= count; v++)
        VerseDto(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: v,
          plainText:
              'Versículo $v del capítulo $chapter con texto suficientemente extenso para ocupar varias líneas en el lector bíblico de escritorio y permitir probar el desplazamiento vertical de forma determinista.',
          richHtml: '',
          isFavorite: false,
        ),
    ];
  }

  BibleBridgeClient createFakeBibleBridge({int verseCount = 30}) {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return const [cbaModule];
        }
        return const [rv1960];
      },
      importModule: ({
        required String sourceFilePath,
        required String moduleType,
      }) async => moduleType == 'commentary' ? cbaModule : rv1960,
      getBooks: ({required String moduleId}) async => const [genesis],
      getChapter:
          ({
            required String moduleId,
            required int bookNumber,
            required int chapter,
          }) async => buildLongChapterVerses(
            bookNumber: bookNumber,
            chapter: chapter,
            count: verseCount,
          ),
      parseReference: ({required String input}) => const ParsedReferenceDto(
        bookNumber: 10,
        chapter: 1,
        verseStart: 1,
        verseEnd: 1,
        normalizedLabel: 'Gn 1:1',
      ),
    );
  }

  StudyBridgeClient createFakeStudyBridge({
    bool longCommentary = false,
    void Function(int bookNumber, int chapter, int verse)? onQuery,
  }) {
    return StudyBridgeClient(
      getCommentariesForVerse:
          ({
            required List<String> moduleIds,
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async {
            onQuery?.call(bookNumber, chapter, verse);
            final filler = longCommentary
                ? List.generate(
                    18,
                    (i) =>
                        '<p>Párrafo extendido ${i + 1} para versículo $verse con notas exegéticas detalladas.</p>',
                  ).join()
                : '';
            return [
              CommentaryEntryDto(
                moduleId: 'cba_es',
                moduleShortName: 'CBA',
                rangeLabel: 'Gn $chapter:$verse',
                htmlContent: '<p>Comentario de versículo $verse.</p>$filler',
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
      listHighlightCategories: () async => const [],
      listSavedVerses: ({
        required String bibleModuleId,
        required bool onlyFavorites,
        String? categoryId,
        required String sortBy,
      }) async => const [],
    );
  }

  NotesBridgeClient createFakeNotesBridge({
    Future<List<BacklinkDto>> Function(int bookNumber, int chapter, int verse)?
    onBacklinksQuery,
  }) {
    return NotesBridgeClient(
      listNotes: ({String? noteType}) async => const [
        NoteSummaryDto(
          id: 'sermon_1',
          title: 'Sermón de prueba',
          noteType: 'sermon',
          filePath: '/tmp/sela-test/notes/sermon_1.md',
          tags: ['fe'],
          updatedAt: '2026-11-30T10:00:00Z',
        ),
      ],
      readNote: ({required String noteId}) async => const NoteDetailDto(
        summary: NoteSummaryDto(
          id: 'sermon_1',
          title: 'Sermón de prueba',
          noteType: 'sermon',
          filePath: '/tmp/sela-test/notes/sermon_1.md',
          tags: ['fe'],
          updatedAt: '2026-11-30T10:00:00Z',
        ),
        markdownBody: '## Introducción\nTexto del sermón.',
      ),
      saveNote: ({
        String? noteId,
        required String title,
        required String noteType,
        required List<String> tags,
        required String markdownBody,
      }) async => throw UnimplementedError(),
      getBacklinksForVerse:
          ({
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async {
            if (onBacklinksQuery != null) {
              return onBacklinksQuery(bookNumber, chapter, verse);
            }
            return const [];
          },
      resolveCitationCommand: ({
        required String command,
        required String defaultBibleId,
      }) async => throw UnimplementedError(),
    );
  }

  SettingsBridgeClient createFakeSettingsBridge({
    bool commentaryScrollSync = true,
  }) {
    final store = <String, String>{
      SettingsKeys.readingCommentaryScrollSync: jsonEncode(
        commentaryScrollSync,
      ),
    };
    return SettingsBridgeClient(
      getAllSettings: () async => jsonEncode({
        for (final entry in store.entries) entry.key: jsonDecode(entry.value),
      }),
      setSetting: ({required String key, required String valueJson}) async {
        store[key] = valueJson;
      },
    );
  }

  PulpitBridgeClient createFakePulpitBridge() {
    return PulpitBridgeClient(
      listPreachingHistory: ({String? noteId}) async => const [],
      createPreachingRecord: ({
        required String noteId,
        required String preachedDate,
        required String location,
        String? audienceNotes,
        int? durationMins,
      }) async => throw UnimplementedError(),
      updatePreachingRecord: ({
        required int id,
        required String preachedDate,
        required String location,
        String? audienceNotes,
        int? durationMins,
      }) async => throw UnimplementedError(),
      deletePreachingRecord: ({required int id}) async {},
      generateSermonSlidesHtml:
          ({required String title, required String markdownBody}) async =>
              SlideDeckExportDto(
                title: title,
                slideCount: 1,
                htmlDocument: '<html></html>',
                outputPath: null,
              ),
      exportSermonSlidesHtml:
          ({
            required String title,
            required String markdownBody,
            required String outputPath,
          }) async => SlideDeckExportDto(
            title: title,
            slideCount: 1,
            htmlDocument: '<html></html>',
            outputPath: outputPath,
          ),
    );
  }

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1280, 620),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('Unit tests: ActiveBiblePositionNotifier y BiblePosition', () {
    test('soporta selectedVerse nullable, selectVerse(null), clearVerseSelection, toggle y viewportVerse', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      var notifications = 0;
      container.listen(activeBiblePositionProvider, (_, _) {
        notifications += 1;
      });

      final notifier = container.read(activeBiblePositionProvider.notifier);

      // Inicialmente selectedVerse y viewportVerse son null.
      expect(container.read(activeBiblePositionProvider).selectedVerse, isNull);
      expect(container.read(activeBiblePositionProvider).viewportVerse, isNull);

      // clearVerseSelection cuando ya es null es no-op.
      notifier.clearVerseSelection();
      expect(notifications, 0);

      // setViewportVerse actualiza solo viewportVerse y es no-op si no cambia.
      notifier.setViewportVerse(0); // sanitiza < 1 -> 1
      expect(container.read(activeBiblePositionProvider).viewportVerse, 1);
      expect(notifications, 1);

      notifier.setViewportVerse(1);
      expect(notifications, 1);

      notifier.setViewportVerse(7);
      expect(container.read(activeBiblePositionProvider).viewportVerse, 7);
      expect(container.read(activeBiblePositionProvider).selectedVerse, isNull);
      expect(notifications, 2);

      // Seleccionar un versículo preserva viewportVerse.
      notifier.selectVerse(12, normalizedLabel: 'Gn 1:12');
      var pos = container.read(activeBiblePositionProvider);
      expect(pos.selectedVerse, 12);
      expect(pos.verseStart, 12);
      expect(pos.verseEnd, 12);
      expect(pos.normalizedLabel, 'Gn 1:12');
      expect(pos.viewportVerse, 7);

      // selectVerse(null) deselecciona y preserva viewportVerse.
      notifier.selectVerse(null);
      pos = container.read(activeBiblePositionProvider);
      expect(pos.selectedVerse, isNull);
      expect(pos.verseStart, isNull);
      expect(pos.verseEnd, isNull);
      expect(pos.normalizedLabel, isNull);
      expect(pos.viewportVerse, 7);

      // toggleVerseSelection alterna on y off.
      notifier.toggleVerseSelection(5, normalizedLabel: 'Gn 1:5');
      expect(container.read(activeBiblePositionProvider).selectedVerse, 5);
      expect(container.read(activeBiblePositionProvider).viewportVerse, 7);

      notifier.toggleVerseSelection(5);
      expect(container.read(activeBiblePositionProvider).selectedVerse, isNull);
      expect(container.read(activeBiblePositionProvider).viewportVerse, 7);

      // Rango seleccionado + tap simple en verseStart selecciona solo ese versículo.
      notifier.selectVerse(5, verseEnd: 8, normalizedLabel: 'Gn 1:5-8');
      notifier.toggleVerseSelection(5, normalizedLabel: 'Gn 1:5');
      pos = container.read(activeBiblePositionProvider);
      expect(pos.verseStart, 5);
      expect(pos.verseEnd, 5);

      // Cambiar capítulo / libro / goToReference limpia viewportVerse.
      notifier.setViewportVerse(9);
      notifier.selectChapter(2);
      expect(container.read(activeBiblePositionProvider).viewportVerse, isNull);

      notifier.setViewportVerse(4);
      notifier.selectBook(20, chapter: 1);
      expect(container.read(activeBiblePositionProvider).viewportVerse, isNull);

      notifier.setViewportVerse(6);
      notifier.goToReference(bookNumber: 10, chapter: 3, verseStart: 2);
      expect(container.read(activeBiblePositionProvider).viewportVerse, isNull);
      expect(container.read(activeBiblePositionProvider).selectedVerse, 2);
    });
  });

  group('Unit tests: LinkSetReference, LinkSetNotifier y PanelNavigationController', () {
    test('effectiveVerse prioriza selectedVerse ?? viewportVerse ?? 1 y preserva conversión con BiblePosition', () {
      const base = LinkSetReference(bookNumber: 10, chapter: 1);
      expect(base.selectedVerse, isNull);
      expect(base.viewportVerse, isNull);
      expect(base.effectiveVerse, 1);

      final withViewport = base.copyWith(viewportVerse: 8);
      expect(withViewport.selectedVerse, isNull);
      expect(withViewport.viewportVerse, 8);
      expect(withViewport.effectiveVerse, 8);

      final withBoth = withViewport.copyWith(verse: 16, verseEnd: 16);
      expect(withBoth.selectedVerse, 16);
      expect(withBoth.viewportVerse, 8);
      expect(withBoth.effectiveVerse, 16);

      final biblePos = withBoth.toBiblePosition(moduleId: 'rv1960');
      expect(biblePos.viewportVerse, 8);
      expect(LinkSetReference.fromBiblePosition(biblePos), withBoth);

      final clearedViewport = withViewport.copyWith(viewportVerse: null);
      expect(clearedViewport.viewportVerse, isNull);
      expect(clearedViewport.effectiveVerse, 1);
    });

    test('LinkSetNotifier y PanelNavigationController manejan deselección, toggle, viewportVerse y LinkSetId.none', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // LinkSetId.none ignora setViewportVerse / clearVerseSelection / toggle.
      final noneNotifier = container.read(
        linkSetProvider(LinkSetId.none).notifier,
      );
      noneNotifier.setViewportVerse(5);
      noneNotifier.toggleVerseSelection(3);
      noneNotifier.clearVerseSelection();
      expect(
        container.read(linkSetProvider(LinkSetId.none)),
        const LinkSetReference(),
      );

      // LinkSetId.a soporta todas las operaciones sin emisiones redundantes.
      var aChanges = 0;
      container.listen(linkSetProvider(LinkSetId.a), (_, _) {
        aChanges += 1;
      });

      final biblePanel = WorkspacePanelsNotifier.defaultBiblePanelId;
      final controller = container.read(
        panelNavigationControllerProvider(biblePanel),
      );

      controller.setViewportVerse(6);
      expect(container.read(linkSetProvider(LinkSetId.a)).viewportVerse, 6);
      expect(container.read(linkSetProvider(LinkSetId.a)).effectiveVerse, 6);
      expect(aChanges, 1);

      // No-op si no cambia.
      controller.setViewportVerse(6);
      expect(aChanges, 1);

      // Toggle selecciona y luego deselecciona preservando viewportVerse.
      controller.toggleVerseSelection(11, normalizedLabel: 'Gn 1:11');
      expect(container.read(linkSetProvider(LinkSetId.a)).selectedVerse, 11);
      expect(container.read(linkSetProvider(LinkSetId.a)).effectiveVerse, 11);

      controller.toggleVerseSelection(11);
      expect(
        container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
        isNull,
      );
      expect(container.read(linkSetProvider(LinkSetId.a)).viewportVerse, 6);
      expect(container.read(linkSetProvider(LinkSetId.a)).effectiveVerse, 6);

      // selectVerse(null) y clearVerseSelection en panel sin enlace (local).
      container
          .read(workspacePanelsProvider.notifier)
          .setPanelLinkSet(biblePanel, LinkSetId.none);
      controller.setViewportVerse(9);
      controller.selectVerse(4, normalizedLabel: 'Gn 1:4');
      expect(
        container.read(panelLocalReferenceProvider(biblePanel)).selectedVerse,
        4,
      );
      expect(
        container.read(panelLocalReferenceProvider(biblePanel)).viewportVerse,
        9,
      );

      controller.selectVerse(null);
      expect(
        container.read(panelLocalReferenceProvider(biblePanel)).selectedVerse,
        isNull,
      );
      expect(
        container.read(panelLocalReferenceProvider(biblePanel)).viewportVerse,
        9,
      );

      controller.selectChapter(2);
      expect(
        container.read(panelLocalReferenceProvider(biblePanel)).viewportVerse,
        isNull,
      );
    });

    test(
      'resolveCommentaryTargetVerse respeta prioridad y commentaryScrollSync',
      () {
        const onlyViewport = LinkSetReference(viewportVerse: 9);
        const selectedAndViewport = LinkSetReference(
          verse: 4,
          viewportVerse: 9,
        );
        const none = LinkSetReference();

        expect(
          resolveCommentaryTargetVerse(
            selectedAndViewport,
            commentaryScrollSync: true,
          ),
          4,
        );
        expect(
          resolveCommentaryTargetVerse(
            selectedAndViewport,
            commentaryScrollSync: false,
          ),
          4,
        );
        expect(
          resolveCommentaryTargetVerse(
            onlyViewport,
            commentaryScrollSync: true,
          ),
          9,
        );
        expect(
          resolveCommentaryTargetVerse(
            onlyViewport,
            commentaryScrollSync: false,
          ),
          1,
        );
        expect(
          resolveCommentaryTargetVerse(none, commentaryScrollSync: true),
          1,
        );
      },
    );
  });

  group('Widget tests: Deselección de versículo (segundo clic y Escape)', () {
    testWidgets(
      'segundo clic en versículo seleccionado limpia selectedVerse, oculta highlight_bar y no dispara onVerseSelected',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final selectedCallbacks = <int>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 5),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: BibleChapterView(
                  onVerseSelected: (verse) =>
                      selectedCallbacks.add(verse.verse),
                  verseAccessoryBuilder: (context, verse, isSelected) {
                    if (!isSelected) {
                      return null;
                    }
                    return Text('Acc:${verse.verse}');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterView)),
        );

        final verse1Finder = find.byKey(
          const ValueKey('bible_verse_default_10_1_1'),
        );

        // Primer clic selecciona versículo 1.
        await tester.tap(verse1Finder);
        await tester.pumpAndSettle();

        expect(container.read(activeBiblePositionProvider).selectedVerse, 1);
        expect(find.byKey(const ValueKey('highlight_bar_1')), findsOneWidget);
        expect(find.text('Acc:1'), findsOneWidget);
        expect(selectedCallbacks, [1]);

        // Segundo clic sobre el mismo versículo deselecciona y oculta barra y accessory.
        await tester.tap(verse1Finder);
        await tester.pumpAndSettle();

        expect(
          container.read(activeBiblePositionProvider).selectedVerse,
          isNull,
        );
        expect(find.byKey(const ValueKey('highlight_bar_1')), findsNothing);
        expect(find.text('Acc:1'), findsNothing);
        expect(selectedCallbacks, [1]);
      },
    );

    testWidgets(
      'Escape deselecciona en BibleChapterView y BibleReaderScreen, e ignora si no hay selección',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var parentEscapes = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 5),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Focus(
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape) {
                    parentEscapes += 1;
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: const BibleReaderScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterView)),
        );

        // Sin selección: Escape se propaga al ancestro.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(parentEscapes, 1);

        // Con selección: Escape deselecciona y consume el evento.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_2')),
        );
        await tester.pumpAndSettle();
        expect(container.read(activeBiblePositionProvider).selectedVerse, 2);
        expect(find.byKey(const ValueKey('highlight_bar_2')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(
          container.read(activeBiblePositionProvider).selectedVerse,
          isNull,
        );
        expect(find.byKey(const ValueKey('highlight_bar_2')), findsNothing);
        expect(parentEscapes, 1);

        // Nuevo Escape ya sin selección vuelve a propagarse.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(parentEscapes, 2);
      },
    );

    testWidgets(
      'WorkspaceShell limpia selección con Escape sin interferir con CommandPaletteDialog ni PulpitModeView',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final fullscreenCalls = <bool>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 10),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(),
              ),
              pulpitBridgeProvider.overrideWithValue(createFakePulpitBridge()),
              pulpitWindowControllerProvider.overrideWithValue(
                PulpitWindowController(
                  onSetFullScreen: (value) async => fullscreenCalls.add(value),
                  onIsFullScreen: () async =>
                      fullscreenCalls.isNotEmpty && fullscreenCalls.last,
                ),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const WorkspaceShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // 1) Seleccionar versículo programáticamente en Link Set A y limpiar con Escape desde WorkspaceShell.
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .selectVerse(3, normalizedLabel: 'Gn 1:3');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('highlight_bar_3')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(
          container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
          isNull,
        );
        expect(find.byKey(const ValueKey('highlight_bar_3')), findsNothing);

        // 2) Abrir CommandPaletteDialog con versículo seleccionado -> Escape cierra el diálogo y conserva selección.
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .selectVerse(4, normalizedLabel: 'Gn 1:4');
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('workspace_command_palette_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CommandPaletteDialog), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(CommandPaletteDialog), findsNothing);
        expect(container.read(linkSetProvider(LinkSetId.a)).selectedVerse, 4);

        // 3) Entrar en PulpitModeView con versículo seleccionado -> Escape sale de Modo Púlpito.
        await tester.tap(
          find.byKey(const ValueKey('workspace_pulpit_mode_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PulpitModeView), findsOneWidget);
        expect(container.read(pulpitModeProvider).isActive, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PulpitModeView), findsNothing);
        expect(container.read(pulpitModeProvider).isActive, isFalse);

        // 4) Ahora en el workspace, Escape limpia la selección del versículo 4.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
          isNull,
        );
      },
    );
  });

  group('Widget tests: Scroll-Sync de comentarios', () {
    testWidgets(
      'scrollear BibleChapterView con commentaryScrollSync=true actualiza viewportVerse tras 180ms sin resaltar y sincroniza CommentaryPanelView con prioridad a selectedVerse',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 520));

        final queriedVerses = <int>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(
                createFakeStudyBridge(
                  longCommentary: true,
                  onQuery: (_, _, verse) => queriedVerses.add(verse),
                ),
              ),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: true),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const Scaffold(
                body: Row(
                  children: [
                    Expanded(
                      child: BibleChapterView(
                        panelId: WorkspacePanelsNotifier.defaultBiblePanelId,
                      ),
                    ),
                    Expanded(
                      child: CommentaryPanelView(
                        panelId:
                            WorkspacePanelsNotifier.defaultCommentaryPanelId,
                        linkSetId: LinkSetId.a,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterView)),
        );

        // Estado inicial: comentario de versículo 1 y ningún versículo seleccionado.
        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(
          find.textContaining('Comentario de versículo 1.', findRichText: true),
          findsOneWidget,
        );
        expect(
          container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
          isNull,
        );

        // Scrollear el panel de comentarios hacia abajo para comprobar que se reinicia al cambiar versículo.
        final commentaryScrollable = find.descendant(
          of: find.byType(CommentaryPanelView),
          matching: find.byType(ListView),
        );
        await tester.drag(commentaryScrollable, const Offset(0, -300));
        await tester.pumpAndSettle();
        final commentaryListState = tester.widget<ListView>(
          commentaryScrollable,
        );
        expect(commentaryListState.controller!.offset, greaterThan(0));

        // Scrollear BibleChapterView hacia abajo.
        final bibleScrollable = find.descendant(
          of: find.byType(BibleChapterView),
          matching: find.byType(SingleChildScrollView),
        );
        await tester.drag(bibleScrollable, const Offset(0, -520));
        await tester.pump(const Duration(milliseconds: 100));

        // Antes de los 180ms de debounce todavía no se publicó viewportVerse.
        expect(
          container.read(linkSetProvider(LinkSetId.a)).viewportVerse,
          isNull,
        );

        // Al cumplirse los 180ms de debounce se publica viewportVerse sin seleccionar visualmente.
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        final syncedRef = container.read(linkSetProvider(LinkSetId.a));
        expect(syncedRef.selectedVerse, isNull);
        expect(syncedRef.viewportVerse, isNotNull);
        expect(syncedRef.viewportVerse!, greaterThan(1));

        final topVerse = syncedRef.viewportVerse!;
        expect(find.byKey(ValueKey('highlight_bar_$topVerse')), findsNothing);
        expect(find.text('Génesis 1:$topVerse'), findsOneWidget);
        expect(
          find.textContaining(
            'Comentario de versículo $topVerse.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        // El scroll del panel de comentarios se acomodó al inicio (0).
        expect(commentaryListState.controller!.offset, 0);

        // Seleccionar un versículo diferente prioriza selectedVerse sobre viewportVerse.
        final selectedVerse = topVerse + 1;
        await tester.tap(
          find.byKey(
            ValueKey(
              'bible_verse_${WorkspacePanelsNotifier.defaultBiblePanelId}_10_1_$selectedVerse',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
          selectedVerse,
        );
        expect(
          find.byKey(ValueKey('highlight_bar_$selectedVerse')),
          findsOneWidget,
        );
        expect(find.text('Génesis 1:$selectedVerse'), findsOneWidget);
        expect(
          find.textContaining(
            'Comentario de versículo $selectedVerse.',
            findRichText: true,
          ),
          findsOneWidget,
        );

        // Al deseleccionar con Escape vuelve inmediatamente al comentario de viewportVerse.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(
          container.read(linkSetProvider(LinkSetId.a)).selectedVerse,
          isNull,
        );
        expect(
          find.byKey(ValueKey('highlight_bar_$selectedVerse')),
          findsNothing,
        );
        expect(find.text('Génesis 1:$topVerse'), findsOneWidget);
        expect(
          find.textContaining(
            'Comentario de versículo $topVerse.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          queriedVerses,
          containsAllInOrder([1, topVerse, selectedVerse, topVerse]),
        );
      },
    );

    testWidgets(
      'con commentaryScrollSync=false scrollear NO actualiza viewportVerse ni cambia el comentario',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 520));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: false),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const Scaffold(
                body: Row(
                  children: [
                    Expanded(
                      child: BibleChapterView(
                        panelId: WorkspacePanelsNotifier.defaultBiblePanelId,
                      ),
                    ),
                    Expanded(
                      child: CommentaryPanelView(
                        panelId:
                            WorkspacePanelsNotifier.defaultCommentaryPanelId,
                        linkSetId: LinkSetId.a,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterView)),
        );
        expect(container.read(settingsProvider).commentaryScrollSync, isFalse);

        final bibleScrollable = find.descendant(
          of: find.byType(BibleChapterView),
          matching: find.byType(SingleChildScrollView),
        );
        await tester.drag(bibleScrollable, const Offset(0, -520));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(
          container.read(linkSetProvider(LinkSetId.a)).viewportVerse,
          isNull,
        );
        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(
          find.textContaining('Comentario de versículo 1.', findRichText: true),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'cancela el timer de debounce al desmontar BibleChapterView sin dejar timers pendientes',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1024, 520));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: true),
              ),
            ],
            child: MaterialApp(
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

        // Inicia un scroll (programa timer de 180ms) y desmonta inmediatamente antes de vencer.
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -400),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        // Si quedara algún Timer pendiente sin cancelar en dispose(), Flutter test fallaría automáticamente.
      },
    );

    testWidgets(
      'desactivar commentaryScrollSync durante el debounce cancela el timer y evita actualizar viewportVerse',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1024, 520));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: true),
              ),
            ],
            child: MaterialApp(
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

        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -520),
        );
        await tester.pump(const Duration(milliseconds: 80));

        // Desactivar commentaryScrollSync antes de los 180ms cancela el timer pendiente.
        await container
            .read(settingsProvider.notifier)
            .setCommentaryScrollSync(false);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        expect(
          container.read(linkSetProvider(LinkSetId.a)).viewportVerse,
          isNull,
        );
      },
    );

    testWidgets(
      'actualizar viewportVerse en un panel bíblico NO dispara loops de scroll en un segundo panel del mismo Link Set',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 520));

        final container = ProviderContainer(
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
            bibleBridgeProvider.overrideWithValue(
              createFakeBibleBridge(verseCount: 30),
            ),
            studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
            settingsBridgeProvider.overrideWithValue(
              createFakeSettingsBridge(commentaryScrollSync: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final secondPanel = container
            .read(workspacePanelsProvider.notifier)
            .addPanel(WorkspacePanelType.bible, linkSetId: LinkSetId.a);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Row(
                  children: [
                    const Expanded(
                      child: BibleChapterView(
                        key: ValueKey('bible_panel_left'),
                        panelId: WorkspacePanelsNotifier.defaultBiblePanelId,
                      ),
                    ),
                    Expanded(
                      child: BibleChapterView(
                        key: const ValueKey('bible_panel_right'),
                        panelId: secondPanel.id,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final leftScroll = find.descendant(
          of: find.byKey(const ValueKey('bible_panel_left')),
          matching: find.byType(SingleChildScrollView),
        );
        final rightScroll = find.descendant(
          of: find.byKey(const ValueKey('bible_panel_right')),
          matching: find.byType(SingleChildScrollView),
        );

        await tester.drag(leftScroll, const Offset(0, -520));
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();

        final viewportVerse = container
            .read(linkSetProvider(LinkSetId.a))
            .viewportVerse;
        expect(viewportVerse, isNotNull);
        expect(viewportVerse!, greaterThan(1));

        final rightWidget = tester.widget<SingleChildScrollView>(rightScroll);
        expect(rightWidget.controller!.offset, 0);
      },
    );

    testWidgets(
      'al desactivar commentaryScrollSync con viewportVerse != 1, tanto CommentaryPanelView como VerseBacklinksSection consultan el versículo 1',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1024, 620));

        final commentaryQueries = <int>[];
        final backlinksQueries = <int>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(
                createFakeStudyBridge(
                  onQuery: (_, _, verse) => commentaryQueries.add(verse),
                ),
              ),
              notesBridgeProvider.overrideWithValue(
                createFakeNotesBridge(
                  onBacklinksQuery: (_, _, verse) async {
                    backlinksQueries.add(verse);
                    return [
                      BacklinkDto(
                        noteId: 'note_v$verse',
                        noteTitle: 'Nota del versículo $verse',
                        noteType: 'note',
                        excerpt: 'Cita de Gn 1:$verse',
                      ),
                    ];
                  },
                ),
              ),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: true),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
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

        final container = ProviderScope.containerOf(
          tester.element(find.byType(CommentaryPanelView)),
        );

        // Con scroll-sync activo, viewportVerse = 8 sincroniza comentarios y backlinks al versículo 8.
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .setViewportVerse(8);
        await tester.pumpAndSettle();

        expect(find.text('Génesis 1:8'), findsOneWidget);
        expect(find.text('Nota del versículo 8'), findsOneWidget);
        expect(find.text('Nota del versículo 1'), findsNothing);
        expect(commentaryQueries.last, 8);
        expect(backlinksQueries.last, 8);

        // Al desactivar commentaryScrollSync, ambos vuelven al versículo 1 y no quedan en 8.
        await container
            .read(settingsProvider.notifier)
            .setCommentaryScrollSync(false);
        await tester.pumpAndSettle();

        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(find.text('Nota del versículo 1'), findsOneWidget);
        expect(find.text('Nota del versículo 8'), findsNothing);
        expect(commentaryQueries.last, 1);

        // Al refrescar backlinks, el versículo consultado activamente es el 1 (no 8).
        container.read(backlinksRefreshVersionProvider.notifier).bump();
        await tester.pumpAndSettle();
        expect(backlinksQueries.last, 1);
      },
    );

    testWidgets(
      'Escape NO deselecciona el versículo cuando bible_quick_jump_field tiene el foco ni fuera de WorkspaceSection.study',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 720));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 10),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(),
              ),
              pulpitBridgeProvider.overrideWithValue(createFakePulpitBridge()),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const WorkspaceShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // 1) Seleccionar versículo 2 en el lector bíblico.
        await tester.tap(
          find.byKey(
            const ValueKey(
              'bible_verse_${WorkspacePanelsNotifier.defaultBiblePanelId}_10_1_2',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(container.read(linkSetProvider(LinkSetId.a)).selectedVerse, 2);

        // 2) Enfocar bible_quick_jump_field y presionar Escape -> conserva la selección.
        final quickJumpFinder = find.byKey(
          const ValueKey(
            'bible_quick_jump_field_${WorkspacePanelsNotifier.defaultBiblePanelId}',
          ),
        );
        await tester.tap(quickJumpFinder);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(container.read(linkSetProvider(LinkSetId.a)).selectedVerse, 2);

        // 3) Cambiar de sección a Favoritos (fuera de WorkspaceSection.study) y presionar Escape -> conserva la selección.
        await tester.tap(find.byKey(const ValueKey('workspace_nav_bookmarks')));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(container.read(linkSetProvider(LinkSetId.a)).selectedVerse, 2);
      },
    );

    testWidgets(
      'salto programático goToReference con verseStart NO sobrescribe viewportVerse durante Scrollable.ensureVisible',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1024, 520));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(
                createFakeBibleBridge(verseCount: 30),
              ),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              settingsBridgeProvider.overrideWithValue(
                createFakeSettingsBridge(commentaryScrollSync: true),
              ),
            ],
            child: MaterialApp(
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

        // Salto programático al versículo 20 dispara animación Scrollable.ensureVisible (280ms).
        container
            .read(linkSetProvider(LinkSetId.a).notifier)
            .goToReference(
              bookNumber: 10,
              chapter: 1,
              verse: 20,
              normalizedLabel: 'Gn 1:20',
            );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 250));

        // El scroll animado no debe haber sobrescrito viewportVerse (se mantiene en null).
        final refAfterJump = container.read(linkSetProvider(LinkSetId.a));
        expect(refAfterJump.selectedVerse, 20);
        expect(refAfterJump.viewportVerse, isNull);
        final scrollView = tester.widget<SingleChildScrollView>(
          find.byType(SingleChildScrollView),
        );
        expect(scrollView.controller!.offset, greaterThan(0));
      },
    );
  });
}
