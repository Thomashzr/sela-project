import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/providers/highlight_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_chapter_view.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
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

  void setDesktopViewport(
    WidgetTester tester, {
    Size size = const Size(1024, 768),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('Subrayado semántico en BibleChapterView', () {
    testWidgets(
      'muestra las 5 categorías al seleccionar un versículo, aplica upsertHighlight y limpia con Quitar',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        String? storedCategory;
        String? storedColorHex;
        final upsertCalls =
            <
              ({
                int book,
                int chapter,
                int verse,
                String category,
                String colorHex,
              })
            >[];
        final removeCalls = <({int book, int chapter, int verse})>[];

        final bibleBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async =>
              moduleType == 'commentary' ? const [] : const [rv1960],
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
              }) async {
                return [
                  VerseDto(
                    bookNumber: 10,
                    chapter: 1,
                    verse: 1,
                    plainText:
                        'En el principio creó Dios los cielos y la tierra.',
                    richHtml: '',
                    highlightCategory: storedCategory,
                    highlightColor: storedColorHex,
                    isFavorite: false,
                  ),
                  const VerseDto(
                    bookNumber: 10,
                    chapter: 1,
                    verse: 2,
                    plainText: 'Y la tierra estaba desordenada y vacía.',
                    richHtml: '',
                    highlightCategory: 'doctrina',
                    highlightColor: '#60F',
                    isFavorite: false,
                  ),
                ];
              },
          parseReference: ({required String input}) => const ParsedReferenceDto(
            bookNumber: 10,
            chapter: 1,
            normalizedLabel: 'Gn 1',
          ),
        );

        final studyBridge = StudyBridgeClient(
          getCommentariesForVerse: ({
            required List<String> moduleIds,
            required int bookNumber,
            required int chapter,
            required int verse,
          }) async => const [],
          upsertHighlight:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
                required String category,
                required String colorHex,
                String? shortNote,
              }) async {
                upsertCalls.add((
                  book: bookNumber,
                  chapter: chapter,
                  verse: verse,
                  category: category,
                  colorHex: colorHex,
                ));
                storedCategory = category;
                storedColorHex = colorHex;
              },
          removeHighlight:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
              }) async {
                removeCalls.add((
                  book: bookNumber,
                  chapter: chapter,
                  verse: verse,
                ));
                storedCategory = null;
                storedColorHex = null;
              },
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
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: BibleChapterView(
                  verseAccessoryBuilder: (context, verse, isSelected) {
                    if (!isSelected) {
                      return null;
                    }
                    return Text('Accessory:${verse.verse}');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Inicialmente sin versículo seleccionado no se muestra el selector.
        expect(find.byKey(const ValueKey('highlight_bar_1')), findsNothing);
        // El versículo 2 con hex corto #60F se renderiza como #6600FF sin errores.
        final verse2Badge = find.byKey(const ValueKey('highlight_badge_2'));
        expect(verse2Badge, findsOneWidget);
        final verse2Container = tester.widget<Container>(
          find.descendant(
            of: find.byKey(const ValueKey('bible_verse_default_10_1_2')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).color ==
                      const Color(0xFF6600FF).withValues(alpha: 0.18),
            ),
          ),
        );
        expect(verse2Container, isNotNull);

        // Seleccionar el versículo 1 muestra la barra con las 5 categorías y sin botón Quitar aún.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_1')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('highlight_bar_1')), findsOneWidget);
        expect(find.text('Accessory:1'), findsOneWidget);
        for (final category in SemanticHighlightCategory.values) {
          expect(
            find.byKey(ValueKey('highlight_category_1_${category.key}')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('highlight_bar_1')),
              matching: find.text(category.label),
            ),
            findsOneWidget,
          );
        }
        expect(find.byKey(const ValueKey('highlight_remove_1')), findsNothing);

        // Pulsar "Promesa" invoca upsertHighlight y refresca el capítulo.
        await tester.tap(
          find.byKey(const ValueKey('highlight_category_1_promesa')),
        );
        await tester.pumpAndSettle();

        expect(upsertCalls, hasLength(1));
        expect(upsertCalls.single.book, 10);
        expect(upsertCalls.single.chapter, 1);
        expect(upsertCalls.single.verse, 1);
        expect(upsertCalls.single.category, 'promesa');
        expect(upsertCalls.single.colorHex, '#4ADE80');
        expect(
          SemanticHighlightCategory.promesa.color,
          AppColors.light.highlightPromise,
        );
        expect(
          SemanticHighlightCategory.profecia.color,
          AppColors.light.highlightProphecy,
        );
        expect(
          SemanticHighlightCategory.doctrina.color,
          AppColors.light.highlightDoctrine,
        );
        expect(
          SemanticHighlightCategory.aplicacion.color,
          AppColors.light.highlightApplication,
        );
        expect(
          SemanticHighlightCategory.investigar.color,
          AppColors.light.highlightInvestigate,
        );
        expect(
          find.byKey(const ValueKey('highlight_remove_1')),
          findsOneWidget,
        );

        // Al seleccionar el versículo 2, el versículo 1 muestra la píldora discreta de su categoría.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_2')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('highlight_badge_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('highlight_bar_2')), findsOneWidget);

        // Volver al versículo 1 y pulsar "Quitar" invoca removeHighlight y limpia el subrayado.
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_1')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('highlight_remove_1')));
        await tester.pumpAndSettle();

        expect(removeCalls, hasLength(1));
        expect(removeCalls.single.book, 10);
        expect(removeCalls.single.chapter, 1);
        expect(removeCalls.single.verse, 1);
        expect(find.byKey(const ValueKey('highlight_remove_1')), findsNothing);
        expect(find.byKey(const ValueKey('highlight_badge_1')), findsNothing);
      },
    );

    testWidgets(
      'muestra categorías personalizadas dinámicas y alterna Favorito (★) desde la barra de versículo',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        var verse1Favorite = false;
        String? verse1CategoryId;
        String? verse1Color;

        final bibleBridge = BibleBridgeClient(
          listModules: ({String? moduleType}) async =>
              moduleType == 'commentary' ? const [] : const [rv1960],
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
                VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 1,
                  plainText:
                      'En el principio creó Dios los cielos y la tierra.',
                  richHtml: '',
                  highlightCategory: verse1CategoryId,
                  highlightCategoryId: verse1CategoryId,
                  highlightColor: verse1Color,
                  isFavorite: verse1Favorite,
                ),
                const VerseDto(
                  bookNumber: 10,
                  chapter: 1,
                  verse: 2,
                  plainText: 'Y la tierra estaba desordenada y vacía.',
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

        final studyBridge = StudyBridgeClient(
          listHighlightCategories: () async => const [
            HighlightCategoryDto(
              id: 'promesa',
              name: 'Promesa',
              colorHex: '#4ADE80',
              sortOrder: 0,
              isDefault: true,
            ),
            HighlightCategoryDto(
              id: 'cristologia',
              name: 'Cristología',
              colorHex: '#2DD4BF',
              sortOrder: 1,
              isDefault: false,
            ),
          ],
          upsertHighlight:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
                required String category,
                required String colorHex,
                String? shortNote,
              }) async {
                verse1CategoryId = category;
                verse1Color = colorHex;
              },
          toggleFavoriteVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
                String? shortNote,
              }) async {
                verse1Favorite = !verse1Favorite;
                return verse1Favorite;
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
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(body: BibleChapterView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Seleccionar versículo 1
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_1')),
        );
        await tester.pumpAndSettle();

        // Categoría personalizada aparece en la barra y se puede aplicar.
        expect(
          find.byKey(const ValueKey('highlight_category_1_cristologia')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('highlight_category_1_cristologia')),
        );
        await tester.pumpAndSettle();
        expect(verse1CategoryId, 'cristologia');

        // Toggle de favorito (★)
        await tester.tap(find.byKey(const ValueKey('favorite_toggle_1')));
        await tester.pumpAndSettle();
        expect(verse1Favorite, isTrue);

        // Deseleccionar versículo 1 -> muestra píldora de favorito y de categoría personalizada
        await tester.tap(
          find.byKey(const ValueKey('bible_verse_default_10_1_2')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('favorite_badge_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('highlight_badge_1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('highlight_badge_1')),
            matching: find.text('Cristología'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
