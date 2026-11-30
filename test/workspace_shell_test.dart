import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:multi_split_view/multi_split_view.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/app/theme/theme_provider.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_view.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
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

  const nvi = ModuleSummary(
    id: 'nvi',
    moduleType: 'bible',
    title: 'Nueva Versión Internacional',
    shortName: 'NVI',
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

  BibleBridgeClient createFakeBridge() {
    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return const [];
        }
        return const [rv1960, nvi];
      },
      importModule: ({
        required String sourceFilePath,
        required String moduleType,
      }) async => nvi,
      getBooks: ({required String moduleId}) async => const [genesis, john],
      getChapter:
          ({
            required String moduleId,
            required int bookNumber,
            required int chapter,
          }) async {
            final prefix = moduleId == nvi.id ? '[NVI] ' : '';
            if (bookNumber == 10 && chapter == 1) {
              return [
                VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 1,
                  plainText:
                      '${prefix}En el principio creó Dios los cielos y la tierra.',
                  richHtml: '',
                  isFavorite: false,
                ),
                VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 2,
                  plainText: '${prefix}Y la tierra estaba desordenada y vacía.',
                  richHtml: '',
                  isFavorite: false,
                ),
              ];
            }
            if (bookNumber == 430 && chapter == 3) {
              return [
                VerseDto(
                  bookNumber: 430,
                  chapter: 3,
                  verse: 16,
                  plainText:
                      '${prefix}Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.',
                  richHtml: '',
                  isFavorite: false,
                ),
                VerseDto(
                  bookNumber: 430,
                  chapter: 3,
                  verse: 17,
                  plainText:
                      '${prefix}Porque no envió Dios a su Hijo al mundo para condenar al mundo.',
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
                plainText: '${prefix}Texto de prueba $bookNumber:$chapter:1.',
                richHtml: '',
                isFavorite: false,
              ),
            ];
          },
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
        if (normalized == 'gn 1:2') {
          return const ParsedReferenceDto(
            bookNumber: 10,
            chapter: 1,
            verseStart: 2,
            verseEnd: 2,
            normalizedLabel: 'Gn 1:2',
          );
        }
        throw Exception('Referencia no reconocida: $input');
      },
    );
  }

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
      listHighlightCategories: () async => const [],
      listSavedVerses: ({
        required String bibleModuleId,
        required bool onlyFavorites,
        String? categoryId,
        required String sortBy,
      }) async => const [],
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

  Widget buildWorkspaceHost({
    BibleBridgeClient? bridge,
    StudyBridgeClient? studyBridge,
    NotesBridgeClient? notesBridge,
    CommentaryPanelBuilder? commentaryPanelBuilder,
  }) {
    return ProviderScope(
      overrides: [
        appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
        bibleBridgeProvider.overrideWithValue(bridge ?? createFakeBridge()),
        studyBridgeProvider.overrideWithValue(
          studyBridge ?? createFakeStudyBridge(),
        ),
        notesBridgeProvider.overrideWithValue(
          notesBridge ?? createFakeNotesBridge(),
        ),
      ],
      child: SelaApp(commentaryPanelBuilder: commentaryPanelBuilder),
    );
  }

  group('WorkspaceShell', () {
    testWidgets(
      'renderiza MultiSplitView con divisor 1px y layout inicial Biblia + Comentarios en Link Set A',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildWorkspaceHost());
        await tester.pumpAndSettle();

        expect(find.byType(WorkspaceShell), findsOneWidget);
        expect(find.byType(MultiSplitView), findsOneWidget);
        expect(find.byType(BibleReaderView), findsOneWidget);

        final splitTheme = tester.widget<MultiSplitViewTheme>(
          find.byType(MultiSplitViewTheme),
        );
        expect(splitTheme.data.dividerThickness, 1.0);
        expect(splitTheme.data.dividerHandleBuffer, greaterThan(0));
        expect(
          splitTheme.data.dividerPainter?.backgroundColor,
          AppTheme.light().colorScheme.outlineVariant,
        );

        expect(find.text('Biblia · RV1960'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey(
                'workspace_panel_${WorkspacePanelsNotifier.defaultCommentaryPanelId}',
              ),
            ),
            matching: find.text('Comentarios'),
          ),
          findsOneWidget,
        );
        expect(find.text('2 paneles'), findsOneWidget);
        expect(
          find.byKey(
            const ValueKey(
              'commentary_synced_ref_${WorkspacePanelsNotifier.defaultCommentaryPanelId}',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Génesis 1:1'), findsOneWidget);
      },
    );

    testWidgets(
      'sincroniza navegación y clic en versículo entre Biblia y Comentarios en Link Set A',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildWorkspaceHost());
        await tester.pumpAndSettle();

        const bibleId = WorkspacePanelsNotifier.defaultBiblePanelId;
        const commentaryId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Hacer clic en el versículo 2 de Génesis 1 actualiza Link Set A y Comentarios.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_${bibleId}_10_1_2')),
        );
        await tester.pumpAndSettle();

        expect(container.read(linkSetProvider(LinkSetId.a)).verse, 2);
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('commentary_synced_ref_$commentaryId'),
                ),
              )
              .data,
          'Génesis 1:2',
        );

        // Salto rápido Jn 3:16 en el panel de Biblia sincroniza Comentarios a Juan 3:16.
        final jumpField = find.byKey(
          const ValueKey('bible_quick_jump_field_$bibleId'),
        );
        await tester.enterText(jumpField, 'Jn 3:16');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(find.text('Juan 3'), findsOneWidget);
        expect(container.read(linkSetProvider(LinkSetId.a)).bookNumber, 430);
        expect(container.read(linkSetProvider(LinkSetId.a)).chapter, 3);
        expect(container.read(linkSetProvider(LinkSetId.a)).verse, 16);
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('commentary_synced_ref_$commentaryId'),
                ),
              )
              .data,
          'Juan 3:16',
        );

        // Clic en versículo 17 actualiza el versículo sincronizado en Comentarios.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_${bibleId}_430_3_17')),
        );
        await tester.pumpAndSettle();

        expect(container.read(linkSetProvider(LinkSetId.a)).verse, 17);
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('commentary_synced_ref_$commentaryId'),
                ),
              )
              .data,
          'Juan 3:17',
        );
      },
    );

    testWidgets(
      'cambia LinkSetId desde el badge clicable de cabecera y aísla o sincroniza paneles',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildWorkspaceHost());
        await tester.pumpAndSettle();

        const bibleId = WorkspacePanelsNotifier.defaultBiblePanelId;
        const commentaryId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Cambiar el panel de Comentarios desde Link Set A -> Link Set B vía badge clicable.
        await tester.tap(
          find.byKey(const ValueKey('panel_link_set_badge_$commentaryId')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Link Set B').last);
        await tester.pumpAndSettle();

        expect(
          container.read(workspacePanelByIdProvider(commentaryId))?.linkSetId,
          LinkSetId.b,
        );

        // Navegar en el panel de Biblia (Link Set A) NO debe mover Comentarios (Link Set B).
        final jumpField = find.byKey(
          const ValueKey('bible_quick_jump_field_$bibleId'),
        );
        await tester.enterText(jumpField, 'Jn 3:16');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(find.text('Juan 3'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('commentary_synced_ref_$commentaryId'),
                ),
              )
              .data,
          'Génesis 1:1',
        );

        // Volver a enlazar Comentarios a Link Set A adopta inmediatamente Juan 3:16.
        await tester.tap(
          find.byKey(const ValueKey('panel_link_set_badge_$commentaryId')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Link Set A').last);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('commentary_synced_ref_$commentaryId'),
                ),
              )
              .data,
          'Juan 3:16',
        );
      },
    );

    testWidgets(
      'permite agregar Biblia paralela con versión independiente y cerrar paneles dejando al menos 1',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1440, 800));

        await tester.pumpWidget(buildWorkspaceHost());
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Agregar segundo panel de Biblia desde la barra global.
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_bible_button')),
        );
        await tester.pumpAndSettle();

        final panels = container.read(workspacePanelsProvider);
        expect(panels, hasLength(3));
        expect(find.byType(BibleReaderView), findsNWidgets(2));
        expect(find.text('3 paneles'), findsOneWidget);

        final secondBibleId = panels.last.id;

        // Cambiar la versión del segundo panel a NVI manteniendo RV1960 en el primero.
        await tester.tap(
          find.byKey(ValueKey('bible_module_dropdown_$secondBibleId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('NVI').last);
        await tester.pumpAndSettle();

        expect(find.text('Biblia · RV1960'), findsOneWidget);
        expect(find.text('Biblia · NVI'), findsOneWidget);
        expect(
          find.textContaining('[NVI] En el principio creó Dios'),
          findsOneWidget,
        );

        // Navegar en el primer panel sincroniza el segundo panel en versión NVI.
        const firstBibleId = WorkspacePanelsNotifier.defaultBiblePanelId;
        await tester.enterText(
          find.byKey(const ValueKey('bible_quick_jump_field_$firstBibleId')),
          'Jn 3:16',
        );
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(
          find.textContaining('[NVI] Porque de tal manera amó Dios al mundo'),
          findsOneWidget,
        );

        // Cerrar paneles hasta dejar solo 1: el botón de cierre desaparece en el último.
        await tester.tap(
          find.byKey(ValueKey('panel_close_button_$secondBibleId')),
        );
        await tester.pumpAndSettle();
        expect(container.read(workspacePanelsProvider), hasLength(2));

        await tester.tap(
          find.byKey(
            const ValueKey(
              'panel_close_button_${WorkspacePanelsNotifier.defaultCommentaryPanelId}',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(workspacePanelsProvider), hasLength(1));
        expect(find.text('1 panel'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('panel_close_button_$firstBibleId')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'soporta atajos globales Ctrl++ / Ctrl+0 / Ctrl+\\, alternancia de tema y hook commentaryPanelBuilder',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        String? capturedCommentaryPanelId;
        LinkSetId? capturedLinkSetId;

        await tester.pumpWidget(
          buildWorkspaceHost(
            commentaryPanelBuilder: (context, panelId, linkSetId) {
              capturedCommentaryPanelId = panelId;
              capturedLinkSetId = linkSetId;
              return Center(
                child: Text(
                  'CustomCommentary:$panelId:${linkSetId.badgeLabel}',
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(
          capturedCommentaryPanelId,
          WorkspacePanelsNotifier.defaultCommentaryPanelId,
        );
        expect(capturedLinkSetId, LinkSetId.a);
        expect(
          find.text(
            'CustomCommentary:${WorkspacePanelsNotifier.defaultCommentaryPanelId}:A',
          ),
          findsOneWidget,
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Alternar tema claro/oscuro desde la barra global.
        expect(container.read(themeModeProvider), ThemeMode.light);
        await tester.tap(
          find.byKey(const ValueKey('workspace_theme_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(container.read(themeModeProvider), ThemeMode.dark);

        // Ctrl++ aumenta fuente y Ctrl+0 restablece.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.equal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.equal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(
          container.read(readingFontSizeProvider),
          ReadingFontSizeNotifier.defaultSize + ReadingFontSizeNotifier.step,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.digit0);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.digit0);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(
          container.read(readingFontSizeProvider),
          ReadingFontSizeNotifier.defaultSize,
        );

        // Ctrl+\ divide agregando un nuevo panel de Biblia.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.backslash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.backslash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(container.read(workspacePanelsProvider), hasLength(3));
      },
    );

    testWidgets('se adapta sin overflow al ancho mínimo de 960px', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester, size: const Size(960, 640));

      await tester.pumpWidget(buildWorkspaceHost());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Génesis 1'), findsOneWidget);
      expect(find.text('Génesis 1:1'), findsOneWidget);
    });

    testWidgets(
      'NavigationRail colapsable navega entre secciones M3, cambia idioma ES/EN y preset de color',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 800));

        await tester.pumpWidget(buildWorkspaceHost());
        await tester.pumpAndSettle();

        final railFinder = find.byKey(
          const ValueKey('workspace_navigation_rail'),
        );
        expect(railFinder, findsOneWidget);
        expect(tester.widget<NavigationRail>(railFinder).extended, isFalse);

        // Expandir NavigationRail muestra etiquetas localizadas en español.
        await tester.tap(
          find.byKey(const ValueKey('workspace_rail_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<NavigationRail>(railFinder).extended, isTrue);
        expect(find.text('Favoritos'), findsOneWidget);
        expect(find.text('Diccionario'), findsOneWidget);
        expect(find.text('Configuración'), findsOneWidget);

        // Navegar a Favoritos y Resaltados y volver al Estudio.
        await tester.tap(find.byKey(const ValueKey('workspace_nav_bookmarks')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('favorites_and_highlights_view')),
          findsOneWidget,
        );
        expect(find.text('Favoritos y Resaltados'), findsOneWidget);

        await tester.tap(find.text('Volver al estudio'));
        await tester.pumpAndSettle();
        expect(find.byType(MultiSplitView), findsOneWidget);

        // Navegar a Diccionario.
        await tester.tap(
          find.byKey(const ValueKey('workspace_nav_dictionary')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workspace_dictionary_placeholder')),
          findsOneWidget,
        );

        // Navegar a Configuración, cambiar idioma a Inglés y preset a Salvia.
        await tester.tap(find.byKey(const ValueKey('workspace_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings_view')), findsOneWidget);

        await tester.ensureVisible(find.text('Inglés'));
        await tester.tap(find.text('Inglés'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        expect(container.read(appLocaleProvider), const Locale('en'));
        expect(find.text('Settings'), findsWidgets);
        expect(find.text('2 panels'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_seed_preset_sage')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_seed_preset_sage')),
        );
        await tester.pumpAndSettle();
        expect(container.read(seedColorProvider), SelaColorPreset.sage.color);

        // Volver al estudio verifica títulos de paneles en inglés.
        await tester.tap(find.byKey(const ValueKey('workspace_nav_study')));
        await tester.pumpAndSettle();
        expect(find.text('Bible · RV1960'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey(
                'workspace_panel_${WorkspacePanelsNotifier.defaultCommentaryPanelId}',
              ),
            ),
            matching: find.text('Commentaries'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
