import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/notes_sermons/widgets/sermon_editor_panel.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/notes.dart';
import 'package:sela/src/rust/api/study.dart';

class _SavedNoteCall {
  final String? noteId;
  final String title;
  final String noteType;
  final List<String> tags;
  final String markdownBody;

  const _SavedNoteCall({
    required this.noteId,
    required this.title,
    required this.noteType,
    required this.tags,
    required this.markdownBody,
  });
}

class _SlashCommandCall {
  final String command;
  final String defaultBibleId;

  const _SlashCommandCall({
    required this.command,
    required this.defaultBibleId,
  });
}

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

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1360, 820),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('NoteEditorController', () {
    testWidgets(
      'auto-guarda con debounce de 800ms, hace flush al cambiar de nota y actualiza backlinksRefreshVersionProvider',
      (WidgetTester tester) async {
        final saveCalls = <_SavedNoteCall>[];
        final notesStore = <String, NoteDetailDto>{
          'sermon_daniel': const NoteDetailDto(
            summary: NoteSummaryDto(
              id: 'sermon_daniel',
              title: 'El Santuario en Daniel 8',
              noteType: 'sermon',
              filePath: '/tmp/sela-test/notes/sermon_daniel.md',
              tags: ['profecia', 'santuario'],
              updatedAt: '2026-11-29T10:00:00Z',
            ),
            markdownBody: '# Introducción\n\nEstudio sobre Dn 8:14.',
          ),
        };
        var backlinksFetchCount = 0;

        final notesBridge = NotesBridgeClient(
          listNotes: ({String? noteType}) async {
            final all = notesStore.values
                .map((detail) => detail.summary)
                .toList(growable: false);
            if (noteType == null) {
              return all;
            }
            return all
                .where((note) => note.noteType == noteType)
                .toList(growable: false);
          },
          readNote: ({required String noteId}) async {
            final found = notesStore[noteId];
            if (found == null) {
              throw Exception('Nota no encontrada: $noteId');
            }
            return found;
          },
          saveNote:
              ({
                String? noteId,
                required String title,
                required String noteType,
                required List<String> tags,
                required String markdownBody,
              }) async {
                saveCalls.add(
                  _SavedNoteCall(
                    noteId: noteId,
                    title: title,
                    noteType: noteType,
                    tags: List<String>.from(tags),
                    markdownBody: markdownBody,
                  ),
                );
                final id = noteId ?? 'note_${saveCalls.length}';
                final summary = NoteSummaryDto(
                  id: id,
                  title: title,
                  noteType: noteType,
                  filePath: '/tmp/sela-test/notes/$id.md',
                  tags: List<String>.unmodifiable(tags),
                  updatedAt: '2026-11-29T12:00:00Z',
                );
                notesStore[id] = NoteDetailDto(
                  summary: summary,
                  markdownBody: markdownBody,
                );
                return summary;
              },
          getBacklinksForVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                backlinksFetchCount += 1;
                return [
                  BacklinkDto(
                    noteId: 'note_1',
                    noteTitle: 'Sermón de Gracia',
                    noteType: 'sermon',
                    excerpt: 'Cita de Jn 3:16 (#$backlinksFetchCount)',
                  ),
                ];
              },
          resolveCitationCommand:
              ({
                required String command,
                required String defaultBibleId,
              }) async => const CitationResolutionDto(
                headerLabel: 'Jn 3:16 (RV1960)',
                contentMarkdown: '> **Jn 3:16 (RV1960)**\n> Porque de tal manera amó Dios al mundo.',
                sourceUri: 'bible://ref/430/3/16',
              ),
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
            child: const MaterialApp(home: SizedBox.shrink()),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SizedBox)),
        );

        // Escuchar verseBacklinksProvider para verificar refresco automático tras guardar.
        const john316Key = (bookNumber: 430, chapter: 3, verse: 16);
        final initialBacklinks = await container.read(
          verseBacklinksProvider(john316Key).future,
        );
        expect(initialBacklinks, hasLength(1));
        expect(backlinksFetchCount, 1);
        expect(container.read(backlinksRefreshVersionProvider), 0);

        final controller = container.read(
          noteEditorControllerProvider.notifier,
        );

        // Crear nota, editar título, tipo, etiquetas y cuerpo Markdown.
        await controller.createNewNote(noteType: NoteTypes.sermon);
        final initialRevision = container
            .read(noteEditorControllerProvider)
            .revision;

        controller.updateTitle('Sermón de Gracia');
        controller.updateNoteType(NoteTypes.note);
        controller.addTag('Gracia');
        controller.addTag('Evangelio');
        controller.removeTag('Evangelio');
        controller.updateMarkdownBody('Reflexión inicial sobre Jn 3:16.');

        expect(
          container.read(noteEditorControllerProvider).saveStatus,
          NoteSaveStatus.dirty,
        );

        // A los 700ms aún no debe haberse disparado el debounce de 800ms.
        await tester.pump(const Duration(milliseconds: 700));
        expect(saveCalls, isEmpty);

        // Tras superar 800ms (total 850ms) debe persistirse automáticamente.
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();

        expect(saveCalls, hasLength(1));
        expect(saveCalls.single.title, 'Sermón de Gracia');
        expect(saveCalls.single.noteType, NoteTypes.note);
        expect(saveCalls.single.tags, ['Gracia']);
        expect(
          saveCalls.single.markdownBody,
          'Reflexión inicial sobre Jn 3:16.',
        );

        final savedState = container.read(noteEditorControllerProvider);
        expect(savedState.noteId, 'note_1');
        expect(savedState.saveStatus, NoteSaveStatus.saved);
        expect(savedState.revision, initialRevision);
        expect(container.read(activeNoteIdProvider), 'note_1');
        expect(container.read(backlinksRefreshVersionProvider), 1);

        // Al haberse incrementado backlinksRefreshVersionProvider, verseBacklinksProvider recarga.
        final refreshedBacklinks = await container.read(
          verseBacklinksProvider(john316Key).future,
        );
        expect(backlinksFetchCount, 2);
        expect(refreshedBacklinks.single.excerpt, contains('#2'));

        // Editar sin esperar 800ms y abrir otra nota debe hacer flush seguro antes de cambiar.
        controller.updateMarkdownBody('Edición pendiente antes de cambiar.');
        expect(
          container.read(noteEditorControllerProvider).saveStatus,
          NoteSaveStatus.dirty,
        );

        await controller.openNote('sermon_daniel');
        await tester.pumpAndSettle();

        expect(saveCalls, hasLength(2));
        expect(saveCalls.last.noteId, 'note_1');
        expect(
          saveCalls.last.markdownBody,
          'Edición pendiente antes de cambiar.',
        );

        final openedState = container.read(noteEditorControllerProvider);
        expect(openedState.noteId, 'sermon_daniel');
        expect(openedState.title, 'El Santuario en Daniel 8');
        expect(openedState.noteType, NoteTypes.sermon);
        expect(openedState.tags, ['profecia', 'santuario']);
        expect(openedState.revision, initialRevision + 1);
        expect(container.read(activeNoteIdProvider), 'sermon_daniel');
      },
    );
  });

  group('SermonEditorPanel', () {
    testWidgets(
      'permite editar título/tipo/etiquetas y resuelve /jn 3:16, /cba dn 8:14 y /egw dn 8:14 en AppFlowyEditor',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final slashCalls = <_SlashCommandCall>[];
        final saveCalls = <_SavedNoteCall>[];
        final notesStore = <String, NoteDetailDto>{
          'nota_previa': const NoteDetailDto(
            summary: NoteSummaryDto(
              id: 'nota_previa',
              title: 'Ilustración del Faro',
              noteType: 'illustration',
              filePath: '/tmp/sela-test/notes/nota_previa.md',
              tags: ['fe'],
              updatedAt: '2026-11-29T09:00:00Z',
            ),
            markdownBody: 'Una breve ilustración.',
          ),
        };

        final notesBridge = NotesBridgeClient(
          listNotes: ({String? noteType}) async {
            final all = notesStore.values.map((e) => e.summary).toList();
            if (noteType == null) {
              return all;
            }
            return all.where((n) => n.noteType == noteType).toList();
          },
          readNote: ({required String noteId}) async => notesStore[noteId]!,
          saveNote:
              ({
                String? noteId,
                required String title,
                required String noteType,
                required List<String> tags,
                required String markdownBody,
              }) async {
                saveCalls.add(
                  _SavedNoteCall(
                    noteId: noteId,
                    title: title,
                    noteType: noteType,
                    tags: List<String>.from(tags),
                    markdownBody: markdownBody,
                  ),
                );
                final id = noteId ?? 'sermon_nuevo';
                final summary = NoteSummaryDto(
                  id: id,
                  title: title,
                  noteType: noteType,
                  filePath: '/tmp/sela-test/notes/$id.md',
                  tags: List<String>.unmodifiable(tags),
                  updatedAt: '2026-11-29T13:00:00Z',
                );
                notesStore[id] = NoteDetailDto(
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
              ({
                required String command,
                required String defaultBibleId,
              }) async {
                slashCalls.add(
                  _SlashCommandCall(
                    command: command,
                    defaultBibleId: defaultBibleId,
                  ),
                );
                return switch (command.toLowerCase()) {
                  '/jn 3:16' => const CitationResolutionDto(
                    headerLabel: 'Jn 3:16 (RV1960)',
                    contentMarkdown: '> **Jn 3:16 (RV1960)**\n> Porque de tal manera amó Dios al mundo.',
                    sourceUri: 'bible://ref/430/3/16',
                  ),
                  '/cba dn 8:14' => const CitationResolutionDto(
                    headerLabel: 'Dn 8:14 (CBA)',
                    contentMarkdown: '> **Dn 8:14 (CBA)**\n> Las 2.300 tardes y mañanas señalan la purificación del santuario.',
                    sourceUri: 'bible://ref/340/8/14',
                  ),
                  '/egw dn 8:14' => const CitationResolutionDto(
                    headerLabel: 'Dn 8:14 (EGW)',
                    contentMarkdown: '> **Dn 8:14 (EGW)**\n> La purificación del santuario celestial comenzó en 1844 {CS 423.1}.',
                    sourceUri: 'bible://ref/340/8/14',
                  ),
                  _ => throw Exception('Módulo no encontrado para $command'),
                };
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
            child: MaterialApp(
              localizationsDelegates: const [
                AppFlowyEditorLocalizations.delegate,
              ],
              home: const Scaffold(
                body: SermonEditorPanel(
                  panelId: 'panel_notes_test',
                  linkSetId: LinkSetId.a,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Editar título, cambiar tipo a Nota y luego a Sermón, agregar y quitar etiquetas.
        await tester.enterText(
          find.byKey(const ValueKey('notes_title_field')),
          'Sermón Profético',
        );
        await tester.tap(
          find.byKey(const ValueKey('notes_type_option_illustration')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('notes_type_option_sermon')),
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const ValueKey('notes_add_tag_field')),
          'profecia',
        );
        await tester.tap(find.byKey(const ValueKey('notes_add_tag_button')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const ValueKey('notes_add_tag_field')),
          'temporal',
        );
        await tester.tap(find.byKey(const ValueKey('notes_add_tag_button')));
        await tester.pump();

        expect(find.text('#profecia'), findsOneWidget);
        expect(find.text('#temporal'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('notes_remove_tag_temporal')),
        );
        await tester.pump();
        expect(find.text('#temporal'), findsNothing);

        // 2. Escribir `/jn 3:16` directamente en AppFlowyEditor y disparar Enter.
        final editorWidget = tester.widget<AppFlowyEditor>(
          find.byType(AppFlowyEditor),
        );
        final editorState = editorWidget.editorState;
        final firstNode = editorState.document.root.children.first;
        final txJn = editorState.transaction
          ..insertText(firstNode, 0, '/jn 3:16')
          ..afterSelection = Selection.collapsed(
            Position(path: [0], offset: '/jn 3:16'.length),
          );
        await editorState.apply(txJn);
        await tester.pumpAndSettle();

        // Debe aparecer el pill contextual del comando slash detectado.
        expect(
          find.byKey(const ValueKey('notes_slash_command_pill')),
          findsOneWidget,
        );
        expect(find.text('Comando detectado: /jn 3:16'), findsOneWidget);

        // Disparar Enter vía CommandShortcutEvent del editor (mismo flujo de teclado real).
        editorWidget.focusNode?.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // 3. Escribir `/cba dn 8:14` en la línea siguiente y resolver vía botón "Insertar" del pill.
        final cbaPath = editorState.selection!.start.path;
        final cbaNode = editorState.getNodeAtPath(cbaPath)!;
        final txCba = editorState.transaction
          ..insertText(cbaNode, 0, '/cba dn 8:14')
          ..afterSelection = Selection.collapsed(
            Position(path: cbaPath, offset: '/cba dn 8:14'.length),
          );
        await editorState.apply(txCba);
        await tester.pumpAndSettle();

        expect(find.text('Comando detectado: /cba dn 8:14'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('notes_slash_resolve_button')),
        );
        await tester.pumpAndSettle();

        // 4. Insertar `/egw dn 8:14` vía barra rápida "/ Cita".
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('notes_quick_citation_field')),
          '/egw dn 8:14',
        );
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_submit')),
        );
        await tester.pumpAndSettle();

        // Verificar que se invocó resolveCitationCommand para los 3 comandos con defaultBibleId='rv1960'.
        expect(slashCalls.map((c) => c.command).toList(), [
          '/jn 3:16',
          '/cba dn 8:14',
          '/egw dn 8:14',
        ]);
        expect(
          slashCalls.every((call) => call.defaultBibleId == 'rv1960'),
          isTrue,
        );

        // Verificar que el documento en AppFlowyEditor contiene bloques quote con las 3 citas resueltas.
        final quoteNodes = editorState.document.root.children
            .where((node) => node.type == QuoteBlockKeys.type)
            .toList();
        expect(quoteNodes.length, greaterThanOrEqualTo(3));

        final serializedMarkdown = documentToMarkdown(editorState.document);
        expect(
          serializedMarkdown,
          contains('Porque de tal manera amó Dios al mundo.'),
        );
        expect(serializedMarkdown, contains('2.300 tardes y mañanas'));
        expect(serializedMarkdown, contains('{CS 423.1}'));

        // Esperar debounce de 800ms y verificar llamado a saveNote con título, etiquetas y citas.
        await tester.pump(const Duration(milliseconds: 900));
        await tester.pumpAndSettle();

        expect(saveCalls, isNotEmpty);
        final lastSave = saveCalls.last;
        expect(lastSave.title, 'Sermón Profético');
        expect(lastSave.noteType, NoteTypes.sermon);
        expect(lastSave.tags, ['profecia']);
        expect(lastSave.markdownBody, contains('Jn 3:16 (RV1960)'));
        expect(lastSave.markdownBody, contains('Dn 8:14 (CBA)'));
        expect(lastSave.markdownBody, contains('{CS 423.1}'));
        expect(find.text('Guardado'), findsOneWidget);

        // 5. Verificar feedback de error claro ante comando inválido.
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('notes_quick_citation_field')),
          '/inexistente jn 3:16',
        );
        await tester.tap(
          find.byKey(const ValueKey('notes_quick_citation_submit')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('notes_slash_error_banner')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Módulo no encontrado para /inexistente jn 3:16'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'filtra notas en la lista colapsable, abre nota existente y navega Link Set al pulsar enlace bible://ref/...',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final notesStore = <String, NoteDetailDto>{
          'sermon_1': const NoteDetailDto(
            summary: NoteSummaryDto(
              id: 'sermon_1',
              title: 'Sermón sobre Juan 3',
              noteType: 'sermon',
              filePath: '/tmp/sela-test/notes/sermon_1.md',
              tags: ['evangelio'],
              updatedAt: '2026-11-29T10:00:00Z',
            ),
            markdownBody: 'Ver referencia clave [Juan 3:16](bible://ref/430/3/16) para el cierre.',
          ),
          'ilustracion_1': const NoteDetailDto(
            summary: NoteSummaryDto(
              id: 'ilustracion_1',
              title: 'El Faro en la Tormenta',
              noteType: 'illustration',
              filePath: '/tmp/sela-test/notes/ilustracion_1.md',
              tags: ['fe'],
              updatedAt: '2026-11-29T11:00:00Z',
            ),
            markdownBody: 'Una historia breve.',
          ),
        };

        final notesBridge = NotesBridgeClient(
          listNotes: ({String? noteType}) async {
            final all = notesStore.values.map((e) => e.summary).toList();
            if (noteType == null) {
              return all;
            }
            return all.where((n) => n.noteType == noteType).toList();
          },
          readNote: ({required String noteId}) async => notesStore[noteId]!,
          saveNote:
              ({
                String? noteId,
                required String title,
                required String noteType,
                required List<String> tags,
                required String markdownBody,
              }) async {
                final id = noteId ?? 'saved_note';
                return NoteSummaryDto(
                  id: id,
                  title: title,
                  noteType: noteType,
                  filePath: '/tmp/sela-test/notes/$id.md',
                  tags: tags,
                  updatedAt: '2026-11-29T13:30:00Z',
                );
              },
          getBacklinksForVerse: ({
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async => const [],
          resolveCitationCommand:
              ({
                required String command,
                required String defaultBibleId,
              }) async => const CitationResolutionDto(
                headerLabel: 'Jn 3:16',
                contentMarkdown: '> Texto',
                sourceUri: 'bible://ref/430/3/16',
              ),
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

        // Abrir panel de Notas y Sermones en modo oscuro también para verificar tema.
        await tester.tap(
          find.byKey(const ValueKey('workspace_theme_toggle_button')),
        );
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_notes_button')),
        );
        await tester.pumpAndSettle();

        // Abrir lista colapsable de notas y filtrar por Ilustración / Sermón.
        await tester.tap(
          find.byKey(const ValueKey('notes_list_toggle_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sermón sobre Juan 3'), findsOneWidget);
        expect(find.text('El Faro en la Tormenta'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('notes_filter_illustration')),
        );
        await tester.pumpAndSettle();
        expect(find.text('El Faro en la Tormenta'), findsOneWidget);
        expect(find.text('Sermón sobre Juan 3'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('notes_filter_sermon')));
        await tester.pumpAndSettle();
        expect(find.text('Sermón sobre Juan 3'), findsOneWidget);

        // Seleccionar el sermón y verificar que carga título, etiqueta y cuerpo.
        await tester.tap(
          find.byKey(const ValueKey('notes_list_item_sermon_1')),
        );
        await tester.pumpAndSettle();

        expect(container.read(noteEditorControllerProvider).noteId, 'sermon_1');
        expect(find.text('#evangelio'), findsOneWidget);

        // Verificar que la decoración del enlace `bible://ref/430/3/16` navega Link Set A.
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
            'Juan 3:16',
            attributes: {AppFlowyRichTextKeys.href: 'bible://ref/430/3/16'},
          ),
          const TextSpan(text: 'Juan 3:16'),
          const TextSpan(text: 'Juan 3:16'),
        );
        expect(decoratedSpan, isA<TextSpan>());
        final recognizer = (decoratedSpan as TextSpan).recognizer;
        expect(recognizer, isNotNull);
        (recognizer as dynamic).onTap!();
        await tester.pumpAndSettle();

        final linkRef = container.read(linkSetProvider(LinkSetId.a));
        expect(linkRef.bookNumber, 430);
        expect(linkRef.chapter, 3);
        expect(linkRef.verse, 16);
      },
    );
  });

  group('WorkspaceShell + Notes Panel', () {
    testWidgets(
      'permite agregar y enfocar el panel de Notas y Sermones desde la barra superior sin duplicarlo',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final fakeNotesBridge = NotesBridgeClient(
          listNotes: ({String? noteType}) async => const [],
          readNote: ({required String noteId}) async =>
              throw Exception('No existe'),
          saveNote:
              ({
                String? noteId,
                required String title,
                required String noteType,
                required List<String> tags,
                required String markdownBody,
              }) async => NoteSummaryDto(
                id: noteId ?? 'note_ws',
                title: title,
                noteType: noteType,
                filePath: '/tmp/sela-test/notes/note_ws.md',
                tags: tags,
                updatedAt: '2026-11-29T13:00:00Z',
              ),
          getBacklinksForVerse: ({
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async => const [],
          resolveCitationCommand:
              ({
                required String command,
                required String defaultBibleId,
              }) async => const CitationResolutionDto(
                headerLabel: 'Jn 3:16 (RV1960)',
                contentMarkdown: '> **Jn 3:16 (RV1960)**\n> Texto.',
                sourceUri: 'bible://ref/430/3/16',
              ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(fakeNotesBridge),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Layout inicial intacto: 2 paneles (Biblia + Comentarios).
        expect(container.read(workspacePanelsProvider), hasLength(2));
        expect(find.byType(SermonEditorPanel), findsNothing);

        // Clic en "+ Notas" agrega el panel de Notas y Sermones.
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_notes_button')),
        );
        await tester.pumpAndSettle();

        expect(container.read(workspacePanelsProvider), hasLength(3));
        expect(find.byType(SermonEditorPanel), findsOneWidget);
        expect(find.text('Notas y Sermones'), findsOneWidget);

        // Clic repetido en "+ Notas" reutiliza el panel existente (openOrFocusNotesPanel).
        await tester.tap(
          find.byKey(const ValueKey('workspace_add_notes_button')),
        );
        await tester.pumpAndSettle();

        expect(container.read(workspacePanelsProvider), hasLength(3));
        expect(find.byType(SermonEditorPanel), findsOneWidget);
      },
    );
  });
}
