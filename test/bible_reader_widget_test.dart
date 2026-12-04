import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/app/theme/theme_provider.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_helpers.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_screen.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_view.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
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

  const ntOnly = ModuleSummary(
    id: 'nt_grie',
    moduleType: 'bible',
    title: 'Nuevo Testamento',
    shortName: 'NT',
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
    bookNumber: 430,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  BibleBridgeClient createFakeBridge({
    List<ModuleSummary>? initialModules,
    Future<ModuleSummary> Function(String path)? onImport,
  }) {
    final modules = List<ModuleSummary>.from(initialModules ?? [rv1960, nvi]);

    return BibleBridgeClient(
      listModules: ({String? moduleType}) async {
        if (moduleType == 'commentary') {
          return const [];
        }
        return List.unmodifiable(modules);
      },
      importModule:
          ({required String sourceFilePath, required String moduleType}) async {
            if (onImport != null) {
              final imported = await onImport(sourceFilePath);
              modules.add(imported);
              return imported;
            }
            const imported = ntOnly;
            modules.add(imported);
            return imported;
          },
      getBooks: ({required String moduleId}) async {
        if (moduleId == ntOnly.id) {
          return const [john];
        }
        return const [genesis, john];
      },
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
                  highlightCategory: 'promise',
                  highlightColor: '#4ADE80',
                  isFavorite: false,
                ),
              ];
            }
            if (bookNumber == 10 && chapter == 2) {
              return [
                VerseDto(
                  bookNumber: 10,
                  chapter: 2,
                  verse: 1,
                  plainText:
                      '${prefix}Fueron, pues, acabados los cielos y la tierra.',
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
        if (input.trim().toLowerCase() == 'jn 3:16') {
          return const ParsedReferenceDto(
            bookNumber: 430,
            chapter: 3,
            verseStart: 16,
            verseEnd: 16,
            normalizedLabel: 'Jn 3:16',
          );
        }
        throw Exception('Referencia no reconocida: $input');
      },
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

  Widget buildTestApp({
    required BibleBridgeClient bridge,
    StudyBridgeClient? studyBridge,
    PickBibleFileFn? onPickBibleFile,
  }) {
    return ProviderScope(
      overrides: [
        appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
        bibleBridgeProvider.overrideWithValue(bridge),
        studyBridgeProvider.overrideWithValue(
          studyBridge ?? createFakeStudyBridge(),
        ),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          final themeMode = ref.watch(themeModeProvider);
          return MaterialApp(
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: themeMode,
            home: BibleReaderScreen(onPickBibleFile: onPickBibleFile),
          );
        },
      ),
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

  group('BibleReaderScreen', () {
    testWidgets('SelaApp monta WorkspaceShell con BibleReaderView al iniciar', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
            bibleBridgeProvider.overrideWithValue(createFakeBridge()),
            studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
          ],
          child: const SelaApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WorkspaceShell), findsOneWidget);
      expect(find.byType(BibleReaderView), findsOneWidget);
      expect(find.text('Génesis 1'), findsOneWidget);
    });

    testWidgets(
      'muestra estado vacío cuando no hay módulos e importa desde el botón',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        var pickCalled = false;

        await tester.pumpWidget(
          buildTestApp(
            bridge: createFakeBridge(initialModules: const []),
            onPickBibleFile: () async {
              pickCalled = true;
              return '/tmp/nt.SQLite3';
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No hay módulos bíblicos instalados'), findsOneWidget);
        expect(find.text('Importar archivo .SQLite3'), findsOneWidget);

        await tester.tap(find.text('Importar archivo .SQLite3'));
        await tester.pumpAndSettle();

        expect(pickCalled, isTrue);
        expect(
          find.text('Módulo "Nuevo Testamento" (NT) importado.'),
          findsOneWidget,
        );
        expect(find.text('NT'), findsWidgets);
      },
    );

    testWidgets(
      'renderiza capítulo con maxWidth 720, fuente serif height 1.65 y superíndice tabular',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
        await tester.pumpAndSettle();

        expect(find.text('Génesis 1'), findsOneWidget);
        expect(find.text('RV1960'), findsWidgets);
        expect(find.byType(SelectionArea), findsOneWidget);

        final constrainedFinder = find.byWidgetPredicate(
          (widget) =>
              widget is ConstrainedBox && widget.constraints.maxWidth == 720,
        );
        expect(constrainedFinder, findsOneWidget);

        final verseRichFinder = find.byWidgetPredicate((widget) {
          if (widget is! Text || widget.textSpan == null) {
            return false;
          }
          return widget.textSpan!.toPlainText().contains(
            'En el principio creó Dios los cielos y la tierra.',
          );
        });
        expect(verseRichFinder, findsOneWidget);

        final verseTextWidget = tester.widget<Text>(verseRichFinder);
        final spans = (verseTextWidget.textSpan! as TextSpan).children!;
        final bodySpan = spans[1] as TextSpan;
        expect(bodySpan.style?.fontFamily, 'Literata');
        expect(bodySpan.style?.height, 1.65);
        expect(bodySpan.style?.fontSize, ReadingFontSizeNotifier.defaultSize);

        final verseNumberWidget = tester.widget<Text>(find.text('1').last);
        expect(
          verseNumberWidget.style?.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
        expect(
          verseNumberWidget.style?.color,
          AppTheme.light().extension<AppColors>()!.textSecondary,
        );
      },
    );

    testWidgets(
      'salto rápido Jn 3:16 actualiza capítulo y muestra error en cita inválida',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
        await tester.pumpAndSettle();

        final jumpField = find.byKey(const ValueKey('bible_quick_jump_field'));
        await tester.enterText(jumpField, 'Jn 3:16');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(find.text('Juan 3'), findsOneWidget);
        expect(
          find.textContaining('Porque de tal manera amó Dios al mundo'),
          findsOneWidget,
        );

        await tester.enterText(jumpField, 'LibroInvalido 99:99');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(find.textContaining('Referencia no reconocida'), findsOneWidget);
        expect(find.text('Juan 3'), findsOneWidget);
      },
    );

    testWidgets('cambia versión sin errores cuando los libros difieren', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester);

      await tester.pumpWidget(
        buildTestApp(
          bridge: createFakeBridge(initialModules: const [rv1960, ntOnly]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Génesis 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bible_module_dropdown')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('NT').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('[NVI]'), findsNothing);
      expect(find.text('NT'), findsWidgets);
    });

    testWidgets('navega capítulos con botones de barra, pie y dropdowns', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester);

      await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
      await tester.pumpAndSettle();

      expect(find.text('Génesis 1'), findsOneWidget);

      await tester.tap(find.byTooltip('Capítulo siguiente'));
      await tester.pumpAndSettle();

      expect(find.text('Génesis 2'), findsOneWidget);
      expect(
        find.textContaining('Fueron, pues, acabados los cielos y la tierra.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Capítulo anterior'));
      await tester.pumpAndSettle();

      expect(find.text('Génesis 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bible_book_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Juan').last);
      await tester.pumpAndSettle();

      expect(find.text('Juan 1'), findsOneWidget);
    });

    testWidgets(
      'controles A- / A+ y atajos Ctrl++ / Ctrl+- / Ctrl+0 cambian el tamaño de fuente',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BibleReaderScreen)),
        );
        expect(
          container.read(readingFontSizeProvider),
          ReadingFontSizeNotifier.defaultSize,
        );

        await tester.tap(find.text('A+'));
        await tester.pumpAndSettle();
        expect(
          container.read(readingFontSizeProvider),
          ReadingFontSizeNotifier.defaultSize + ReadingFontSizeNotifier.step,
        );

        await tester.tap(find.text('A-'));
        await tester.pumpAndSettle();
        expect(
          container.read(readingFontSizeProvider),
          ReadingFontSizeNotifier.defaultSize,
        );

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
      },
    );

    testWidgets('alterna tema claro/oscuro desde la barra superior', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester);

      await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(BibleReaderScreen)),
      );
      expect(container.read(themeModeProvider), ThemeMode.light);

      await tester.tap(find.byTooltip('Modo oscuro'));
      await tester.pumpAndSettle();

      expect(container.read(themeModeProvider), ThemeMode.dark);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(
        scaffold.backgroundColor,
        AppTheme.dark().extension<AppColors>()!.bgCanvas,
      );
    });

    testWidgets(
      'importa módulo desde la barra superior e informa error si falla',
      (WidgetTester tester) async {
        setDesktopViewport(tester);
        var shouldFail = false;

        await tester.pumpWidget(
          buildTestApp(
            bridge: createFakeBridge(
              initialModules: const [rv1960],
              onImport: (path) async {
                if (shouldFail) {
                  throw Exception('Archivo corrupto');
                }
                return nvi;
              },
            ),
            onPickBibleFile: () async => '/tmp/nvi.SQLite3',
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Importar .SQLite3'));
        await tester.pumpAndSettle();

        expect(
          find.text('Módulo "Nueva Versión Internacional" (NVI) importado.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('[NVI] En el principio creó Dios'),
          findsOneWidget,
        );

        shouldFail = true;
        await tester.tap(find.text('Importar .SQLite3'));
        await tester.pumpAndSettle();

        expect(find.text('Archivo corrupto'), findsOneWidget);
      },
    );

    testWidgets('se adapta sin overflow al ancho mínimo de 960px', (
      WidgetTester tester,
    ) async {
      setDesktopViewport(tester, size: const Size(960, 640));

      await tester.pumpWidget(buildTestApp(bridge: createFakeBridge()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Génesis 1'), findsOneWidget);
    });

    testWidgets(
      'no muestra versículos viejos durante recarga asíncrona y hace scroll al versículo objetivo al llegar',
      (WidgetTester tester) async {
        setDesktopViewport(tester, size: const Size(1280, 640));
        final john3Completer = Completer<List<VerseDto>>();

        final asyncBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async => const [rv1960],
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
              }) {
                if (bookNumber == 430 && chapter == 3) {
                  return john3Completer.future;
                }
                return Future.value(const [
                  VerseDto(
                    bookNumber: 10,
                    chapter: 1,
                    verse: 1,
                    plainText:
                        'En el principio creó Dios los cielos y la tierra.',
                    richHtml: '',
                    isFavorite: false,
                  ),
                ]);
              },
          parseReference: ({required String input}) => const ParsedReferenceDto(
            bookNumber: 430,
            chapter: 3,
            verseStart: 16,
            verseEnd: 16,
            normalizedLabel: 'Jn 3:16',
          ),
        );

        await tester.pumpWidget(buildTestApp(bridge: asyncBridge));
        await tester.pumpAndSettle();

        expect(find.text('Génesis 1'), findsOneWidget);

        final jumpField = find.byKey(const ValueKey('bible_quick_jump_field'));
        await tester.enterText(jumpField, 'Jn 3:16');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();

        expect(find.text('Cargando capítulo...'), findsOneWidget);
        expect(find.text('Juan 3'), findsNothing);
        expect(
          find.textContaining('En el principio creó Dios los cielos'),
          findsNothing,
        );

        final john3Verses = List<VerseDto>.generate(20, (index) {
          final verseNumber = index + 1;
          return VerseDto(
            bookNumber: 430,
            chapter: 3,
            verse: verseNumber,
            plainText: verseNumber == 16
                ? 'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.'
                : 'Versículo largo de prueba número $verseNumber para asegurar desplazamiento en pantalla.',
            richHtml: '',
            isFavorite: false,
          );
        });

        john3Completer.complete(john3Verses);
        await tester.pumpAndSettle();

        expect(find.text('Juan 3', skipOffstage: false), findsOneWidget);
        final targetVerseFinder = find.byWidgetPredicate((widget) {
          return widget is Text &&
              widget.textSpan != null &&
              widget.textSpan!.toPlainText().contains(
                'Porque de tal manera amó Dios al mundo',
              );
        });
        expect(targetVerseFinder, findsOneWidget);

        final verseTopLeft = tester.getTopLeft(targetVerseFinder);
        expect(verseTopLeft.dy, greaterThan(0));
        expect(verseTopLeft.dy, lessThan(640));
      },
    );

    testWidgets(
      'renderiza versículos con número duplicado sin error de Duplicate GlobalKey',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final duplicateBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async => const [rv1960],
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
              }) async => const [
                VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 5,
                  plainText: 'Primera ocurrencia del versículo 5.',
                  richHtml: '',
                  isFavorite: false,
                ),
                VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 5,
                  plainText: 'Segunda ocurrencia duplicada del versículo 5.',
                  richHtml: '',
                  isFavorite: false,
                ),
              ],
          parseReference: ({required String input}) => const ParsedReferenceDto(
            bookNumber: 10,
            chapter: 1,
            normalizedLabel: 'Gn 1',
          ),
        );

        await tester.pumpWidget(buildTestApp(bridge: duplicateBridge));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('Primera ocurrencia del versículo 5.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Segunda ocurrencia duplicada del versículo 5.'),
          findsOneWidget,
        );
      },
    );
  });
}
