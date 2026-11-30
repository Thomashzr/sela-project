import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/pulpit_mode/providers/pulpit_providers.dart';
import 'package:sela/features/pulpit_mode/widgets/preaching_history_dialog.dart';
import 'package:sela/features/pulpit_mode/widgets/pulpit_mode_view.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/notes.dart';
import 'package:sela/src/rust/api/pulpit.dart';
import 'package:sela/src/rust/api/study.dart';

class _ExportSlideCall {
  final String title;
  final String markdownBody;
  final String outputPath;

  const _ExportSlideCall({
    required this.title,
    required this.markdownBody,
    required this.outputPath,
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
      getBooks: ({required String moduleId}) async => const [genesis],
      getChapter:
          ({
            required String moduleId,
            required int bookNumber,
            required int chapter,
          }) async => [
            const VerseDto(
              bookNumber: 10,
              chapter: 1,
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
    Map<String, NoteDetailDto>? initialStore,
  }) {
    final store = Map<String, NoteDetailDto>.from(
      initialStore ??
          <String, NoteDetailDto>{
            'sermon_esperanza': const NoteDetailDto(
              summary: NoteSummaryDto(
                id: 'sermon_esperanza',
                title: 'La Esperanza Bienaventurada',
                noteType: 'sermon',
                filePath: '/tmp/sela-test/notes/sermon_esperanza.md',
                tags: ['esperanza'],
                updatedAt: '2026-11-29T10:00:00Z',
              ),
              markdownBody: '''
# La Esperanza Bienaventurada

## [slide] Introducción
Texto de introducción al sermón sobre [Tit 2:13](bible://ref/560/2/13).

> [slide] Aguardando la esperanza bienaventurada y la manifestación gloriosa.

## Desarrollo del mensaje
- Primer punto clave del bosquejo
- Segundo punto clave del bosquejo

## Llamado final [slide]
Invitación a la congregación.
''',
            ),
            'sermon_gracia': const NoteDetailDto(
              summary: NoteSummaryDto(
                id: 'sermon_gracia',
                title: 'Salvados por Gracia',
                noteType: 'sermon',
                filePath: '/tmp/sela-test/notes/sermon_gracia.md',
                tags: ['gracia'],
                updatedAt: '2026-11-28T10:00:00Z',
              ),
              markdownBody: '## Fundamento\n\nPor gracia sois salvos.',
            ),
          },
    );

    return NotesBridgeClient(
      listNotes: ({String? noteType}) async {
        final all = store.values.map((d) => d.summary).toList(growable: false);
        if (noteType == null) {
          return all;
        }
        return all.where((n) => n.noteType == noteType).toList(growable: false);
      },
      readNote: ({required String noteId}) async {
        final found = store[noteId];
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
            final id = noteId ?? 'nota_${store.length + 1}';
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
                contentMarkdown: '> Jn 3:16',
                sourceUri: 'bible://ref/430/3/16',
              ),
    );
  }

  Widget buildTestApp(Widget home) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: home,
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

  group('parsePulpitH2Sections y PulpitModeNotifier', () {
    test('parsePulpitH2Sections extrae solo ## H2 fuera de código y limpia [slide]', () {
      const markdown = '''
# Título H1
## [slide] Introducción
Párrafo inicial.
### Subtítulo H3 ignorado
```markdown
## Encabezado dentro de código ignorado
```
## Desarrollo Principal [slide]
Contenido.
##   Conclusión y llamado  
Fin.
''';

      final sections = parsePulpitH2Sections(markdown);
      expect(sections, hasLength(3));
      expect(
        sections[0],
        const PulpitSection(index: 0, title: 'Introducción', lineIndex: 1),
      );
      expect(
        sections[1],
        const PulpitSection(
          index: 1,
          title: 'Desarrollo Principal',
          lineIndex: 7,
        ),
      );
      expect(
        sections[2],
        const PulpitSection(
          index: 2,
          title: 'Conclusión y llamado',
          lineIndex: 9,
        ),
      );
    });

    test('PulpitModeNotifier valida límites de fuente (20..36) y temporizador (5..120)', () async {
      final fullScreenCalls = <bool>[];
      final container = ProviderContainer(
        overrides: [
          pulpitWindowControllerProvider.overrideWithValue(
            PulpitWindowController(
              onSetFullScreen: (value) async => fullScreenCalls.add(value),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(pulpitModeProvider.notifier);

      // Fuente: rango [20.0, 36.0] con paso 2.0 y defecto 26.0.
      expect(
        container.read(pulpitModeProvider).fontSize,
        PulpitModeState.defaultFontSize,
      );
      notifier.setFontSize(10.0);
      expect(container.read(pulpitModeProvider).fontSize, 20.0);
      notifier.decreaseFontSize();
      expect(container.read(pulpitModeProvider).fontSize, 20.0);

      notifier.setFontSize(48.0);
      expect(container.read(pulpitModeProvider).fontSize, 36.0);
      notifier.increaseFontSize();
      expect(container.read(pulpitModeProvider).fontSize, 36.0);

      // Temporizador: rango [5, 120] minutos y formato de tiempo restante/excedido.
      notifier.setTargetDurationMinutes(1);
      expect(container.read(pulpitModeProvider).targetDurationMinutes, 5);
      notifier.setTargetDurationMinutes(200);
      expect(container.read(pulpitModeProvider).targetDurationMinutes, 120);

      notifier.setTargetDurationMinutes(10);
      expect(container.read(pulpitModeProvider).formattedTimerText, '10:00');
      expect(container.read(pulpitModeProvider).isWarningZone, isFalse);

      notifier.tickForTest(6 * 60); // quedan 4 minutos
      expect(container.read(pulpitModeProvider).isWarningZone, isTrue);
      expect(container.read(pulpitModeProvider).formattedTimerText, '04:00');

      notifier.tickForTest(5 * 60 + 15); // 11m15s => +01:15 excedido
      expect(container.read(pulpitModeProvider).isOvertime, isTrue);
      expect(container.read(pulpitModeProvider).formattedTimerText, '+01:15');
      expect(container.read(pulpitModeProvider).suggestedDurationMins, 11);

      // Al salir de púlpito cancela el temporizador y restaura fullscreen=false.
      await notifier.enterPulpitMode();
      notifier.toggleTimer();
      expect(container.read(pulpitModeProvider).isTimerRunning, isTrue);

      await notifier.exitPulpitMode();
      expect(container.read(pulpitModeProvider).isActive, isFalse);
      expect(container.read(pulpitModeProvider).isTimerRunning, isFalse);
      expect(fullScreenCalls, <bool>[true, false]);
    });
  });

  group('PulpitModeView', () {
    testWidgets(
      'ajusta fuente 20px-36px, alterna alto contraste, controla temporizador y navega secciones H2',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final notesBridge = createFakeNotesBridge();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(notesBridge),
              pulpitWindowControllerProvider.overrideWithValue(
                PulpitWindowController(onSetFullScreen: (_) async {}),
              ),
            ],
            child: buildTestApp(
              Scaffold(
                body: PulpitModeView(
                  onPickSlideSavePath: ({required suggestedFileName}) async =>
                      null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PulpitModeView)),
        );
        await container
            .read(noteEditorControllerProvider.notifier)
            .openNote('sermon_esperanza');
        await tester.pumpAndSettle();

        expect(find.text('La Esperanza Bienaventurada'), findsWidgets);
        expect(find.text('26px'), findsOneWidget);

        // Ajuste de fuente con botones y atajo Ctrl++ / Ctrl+-.
        await tester.tap(
          find.byKey(const ValueKey('pulpit_font_increase_button')),
        );
        await tester.pump();
        expect(find.text('28px'), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.equal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.equal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(find.text('30px'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_font_decrease_button')),
        );
        await tester.pump();
        expect(find.text('28px'), findsOneWidget);

        // Verificar estilo de alto contraste oscuro (#000000) -> claro (#FFFFFF).
        Material pulpitMaterial() => tester.widget<Material>(
          find.byKey(const ValueKey('pulpit_mode_view')),
        );
        expect(pulpitMaterial().color, const Color(0xFF000000));

        await tester.tap(
          find.byKey(const ValueKey('pulpit_contrast_toggle_button')),
        );
        await tester.pump();
        expect(pulpitMaterial().color, const Color(0xFFFFFFFF));

        // Temporizador configurable: ajustar minutos, iniciar, avanzar, alternar vista, pausar y reiniciar.
        expect(find.text('35m'), findsOneWidget);
        expect(find.text('35:00'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_timer_plus_5_button')),
        );
        await tester.pump();
        expect(find.text('40m'), findsOneWidget);
        expect(find.text('40:00'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_timer_minus_5_button')),
        );
        await tester.pump();
        expect(find.text('35m'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_timer_toggle_button')),
        );
        await tester.pump();
        expect(container.read(pulpitModeProvider).isTimerRunning, isTrue);

        // Avanzar tiempo determinísticamente y alternar restante vs transcurrido.
        container.read(pulpitModeProvider.notifier).tickForTest(90);
        await tester.pump();
        expect(find.text('33:30'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('pulpit_timer_display')));
        await tester.pump();
        expect(find.text('01:30'), findsOneWidget);

        // Pausar con botón y reiniciar.
        await tester.tap(
          find.byKey(const ValueKey('pulpit_timer_toggle_button')),
        );
        await tester.pump();
        expect(container.read(pulpitModeProvider).isTimerRunning, isFalse);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_timer_reset_button')),
        );
        await tester.pump();
        expect(find.text('00:00'), findsOneWidget);

        // Barra de progreso H2: 3 secciones y actualización al pulsar cada chip.
        expect(find.text('Secciones (1/3)'), findsOneWidget);
        LinearProgressIndicator progressBar() =>
            tester.widget<LinearProgressIndicator>(
              find.byKey(const ValueKey('pulpit_section_progress_indicator')),
            );
        expect(progressBar().value, closeTo(1 / 3, 0.001));

        await tester.tap(find.byKey(const ValueKey('pulpit_h2_chip_1')));
        await tester.pumpAndSettle();
        expect(find.text('Secciones (2/3)'), findsOneWidget);
        expect(progressBar().value, closeTo(2 / 3, 0.001));

        await tester.tap(find.byKey(const ValueKey('pulpit_h2_chip_2')));
        await tester.pumpAndSettle();
        expect(find.text('Secciones (3/3)'), findsOneWidget);
        expect(progressBar().value, closeTo(1.0, 0.001));
      },
    );
  });

  group('Integración WorkspaceShell y F11', () {
    testWidgets(
      'F11 abre y cierra Modo Púlpito invocando setFullScreen(true) y setFullScreen(false)',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final fullScreenCalls = <bool>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              pulpitWindowControllerProvider.overrideWithValue(
                PulpitWindowController(
                  onSetFullScreen: (value) async => fullScreenCalls.add(value),
                ),
              ),
            ],
            child: buildTestApp(const WorkspaceShell()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsNothing);
        expect(
          find.byKey(const ValueKey('workspace_pulpit_mode_button')),
          findsOneWidget,
        );

        // Abrir con F11.
        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsOneWidget);
        expect(fullScreenCalls, <bool>[true]);

        // Cerrar con F11.
        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsNothing);
        expect(fullScreenCalls, <bool>[true, false]);

        // Abrir con botón y cerrar con Escape.
        await tester.tap(
          find.byKey(const ValueKey('workspace_pulpit_mode_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsOneWidget);
        expect(fullScreenCalls, <bool>[true, false, true]);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsNothing);
        expect(fullScreenCalls, <bool>[true, false, true, false]);
      },
    );
  });

  group('PreachingHistoryDialog', () {
    testWidgets('lista, crea, edita y elimina registros de predicación', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester);
      var nextId = 2;
      final records = <PreachingRecordDto>[
        const PreachingRecordDto(
          id: 1,
          noteId: 'sermon_esperanza',
          preachedDate: '2026-11-20',
          location: 'Iglesia Central',
          audienceNotes: 'Buena recepción en el llamado.',
          durationMins: 32,
        ),
      ];

      final pulpitBridge = PulpitBridgeClient(
        listPreachingHistory: ({String? noteId}) async {
          if (noteId == null) {
            return List<PreachingRecordDto>.of(records);
          }
          return records
              .where((r) => r.noteId == noteId)
              .toList(growable: false);
        },
        createPreachingRecord:
            ({
              required String noteId,
              required String preachedDate,
              required String location,
              String? audienceNotes,
              int? durationMins,
            }) async {
              final created = PreachingRecordDto(
                id: nextId++,
                noteId: noteId,
                preachedDate: preachedDate,
                location: location,
                audienceNotes: audienceNotes,
                durationMins: durationMins,
              );
              records.insert(0, created);
              return created;
            },
        updatePreachingRecord:
            ({
              required int id,
              required String preachedDate,
              required String location,
              String? audienceNotes,
              int? durationMins,
            }) async {
              final index = records.indexWhere((r) => r.id == id);
              final existing = records[index];
              final updated = PreachingRecordDto(
                id: id,
                noteId: existing.noteId,
                preachedDate: preachedDate,
                location: location,
                audienceNotes: audienceNotes,
                durationMins: durationMins,
              );
              records[index] = updated;
              return updated;
            },
        deletePreachingRecord: ({required int id}) async {
          records.removeWhere((r) => r.id == id);
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
            pulpitBridgeProvider.overrideWithValue(pulpitBridge),
          ],
          child: buildTestApp(
            const Scaffold(
              body: PreachingHistoryDialog(
                noteId: 'sermon_esperanza',
                noteTitle: 'La Esperanza Bienaventurada',
                suggestedDurationMins: 35,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Listado inicial y duración sugerida prellenada.
      expect(find.text('Iglesia Central'), findsOneWidget);
      expect(find.text('32 min'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('preaching_form_duration_field')),
            )
            .controller
            ?.text,
        '35',
      );

      // Validación de lugar requerido.
      await tester.tap(
        find.byKey(const ValueKey('preaching_form_submit_button')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('preaching_form_error_banner')),
        findsOneWidget,
      );

      // Crear nuevo registro.
      await tester.enterText(
        find.byKey(const ValueKey('preaching_form_date_field')),
        '2026-11-29',
      );
      await tester.enterText(
        find.byKey(const ValueKey('preaching_form_location_field')),
        'Capilla Norte',
      );
      await tester.enterText(
        find.byKey(const ValueKey('preaching_form_duration_field')),
        '40',
      );
      await tester.enterText(
        find.byKey(const ValueKey('preaching_form_notes_field')),
        'Énfasis en Tito 2:13',
      );
      await tester.tap(
        find.byKey(const ValueKey('preaching_form_submit_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Capilla Norte'), findsOneWidget);
      expect(find.text('40 min'), findsOneWidget);
      expect(find.text('Énfasis en Tito 2:13'), findsOneWidget);

      // Editar el registro creado (id = 2).
      await tester.tap(find.byKey(const ValueKey('preaching_record_edit_2')));
      await tester.pump();
      expect(find.text('Guardar cambios'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('preaching_form_location_field')),
        'Capilla Norte Renovada',
      );
      await tester.tap(
        find.byKey(const ValueKey('preaching_form_submit_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Capilla Norte Renovada'), findsOneWidget);
      expect(find.text('Capilla Norte'), findsNothing);

      // Eliminar el registro 1.
      await tester.tap(find.byKey(const ValueKey('preaching_record_delete_1')));
      await tester.pumpAndSettle();

      expect(find.text('Iglesia Central'), findsNothing);
      expect(find.text('Capilla Norte Renovada'), findsOneWidget);
    });
  });

  group('Exportación de diapositivas HTML', () {
    testWidgets(
      'exporta desde SermonEditorPanel y desde PulpitModeView agregando extensión .html y mostrando snackbar',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        final exportCalls = <_ExportSlideCall>[];

        final pulpitBridge = PulpitBridgeClient(
          exportSermonSlidesHtml:
              ({
                required String title,
                required String markdownBody,
                required String outputPath,
              }) async {
                exportCalls.add(
                  _ExportSlideCall(
                    title: title,
                    markdownBody: markdownBody,
                    outputPath: outputPath,
                  ),
                );
                return SlideDeckExportDto(
                  title: title,
                  slideCount: 4,
                  htmlDocument: '<html></html>',
                  outputPath: outputPath,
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
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              pulpitBridgeProvider.overrideWithValue(pulpitBridge),
              pulpitWindowControllerProvider.overrideWithValue(
                PulpitWindowController(onSetFullScreen: (_) async {}),
              ),
            ],
            child: buildTestApp(
              WorkspaceShell(
                onPickSlideSavePath: ({required suggestedFileName}) async =>
                    '/tmp/export/$suggestedFileName'.replaceFirst('.html', ''),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );
        container
            .read(workspacePanelsProvider.notifier)
            .openOrFocusNotesPanel();
        await tester.pumpAndSettle();

        await container
            .read(noteEditorControllerProvider.notifier)
            .openNote('sermon_esperanza');
        await tester.pumpAndSettle();

        // 1) Exportar desde SermonEditorPanel.
        await tester.tap(
          find.byKey(const ValueKey('sermon_editor_export_slides_button')),
        );
        await tester.pumpAndSettle();

        expect(exportCalls, hasLength(1));
        expect(exportCalls.first.title, 'La Esperanza Bienaventurada');
        expect(
          exportCalls.first.outputPath,
          '/tmp/export/la-esperanza-bienaventurada.html',
        );
        expect(
          find.textContaining('Exportadas 4 diapositivas'),
          findsOneWidget,
        );

        // 2) Abrir Modo Púlpito desde SermonEditorPanel y exportar desde PulpitModeView.
        await tester.tap(
          find.byKey(const ValueKey('sermon_editor_pulpit_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pulpit_mode_view')), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('pulpit_export_slides_button')),
        );
        await tester.pumpAndSettle();

        expect(exportCalls, hasLength(2));
        expect(exportCalls.last.title, 'La Esperanza Bienaventurada');
        expect(
          exportCalls.last.outputPath,
          '/tmp/export/la-esperanza-bienaventurada.html',
        );
        expect(
          find.textContaining('Exportadas 4 diapositivas'),
          findsOneWidget,
        );
      },
    );
  });
}
