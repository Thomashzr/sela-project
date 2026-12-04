import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/providers/highlight_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/favorites/widgets/favorites_and_highlights_view.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/l10n/l10n.dart';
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
    bookNumber: 500,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  void setDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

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
          }) async {
            if (bookNumber == 500 && chapter == 3) {
              return const [
                VerseDto(
                  bookNumber: 500,
                  chapter: 3,
                  verse: 16,
                  plainText: 'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.',
                  richHtml: '',
                  highlightCategory: 'promesa',
                  highlightCategoryId: 'promesa',
                  highlightColor: '#4ADE80',
                  isFavorite: true,
                ),
              ];
            }
            return [
              VerseDto(
                bookNumber: bookNumber,
                chapter: chapter,
                verse: 1,
                plainText: 'Texto $bookNumber:$chapter:1',
                richHtml: '',
                isFavorite: false,
              ),
            ];
          },
      parseReference: ({required String input}) => const ParsedReferenceDto(
        bookNumber: 500,
        chapter: 3,
        verseStart: 16,
        verseEnd: 16,
        normalizedLabel: 'Jn 3:16',
      ),
    );
  }

  group('FavoritesAndHighlightsView y CategoryManagerDialog', () {
    testWidgets(
      'filtra por Todos/Solo Favoritos, categorías, orden y buscador rápido',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final listCalls =
            <({bool onlyFavorites, String? categoryId, String sortBy})>[];
        final toggledRefs = <({int book, int chapter, int verse})>[];

        final categories = <HighlightCategoryDto>[
          const HighlightCategoryDto(
            id: 'promesa',
            name: 'Promesa',
            colorHex: '#4ADE80',
            sortOrder: 0,
            isDefault: true,
          ),
          const HighlightCategoryDto(
            id: 'cristologia',
            name: 'Cristología',
            colorHex: '#2DD4BF',
            sortOrder: 1,
            isDefault: false,
          ),
        ];

        var items = <SavedVerseItemDto>[
          const SavedVerseItemDto(
            bookNumber: 500,
            chapter: 3,
            verse: 16,
            referenceLabel: 'Juan 3:16',
            verseText: 'Porque de tal manera amó Dios al mundo.',
            isFavorite: true,
            categoryId: 'promesa',
            categoryName: 'Promesa',
            colorHex: '#4ADE80',
            shortNote: 'Amor eterno del Padre',
            updatedAt: '2026-11-30 12:00:00',
          ),
          const SavedVerseItemDto(
            bookNumber: 10,
            chapter: 1,
            verse: 1,
            referenceLabel: 'Génesis 1:1',
            verseText: 'En el principio creó Dios los cielos y la tierra.',
            isFavorite: false,
            categoryId: 'cristologia',
            categoryName: 'Cristología',
            colorHex: '#2DD4BF',
            shortNote: 'Creación',
            updatedAt: '2026-11-29 10:00:00',
          ),
        ];

        final studyBridge = StudyBridgeClient(
          listHighlightCategories: () async => List.unmodifiable(categories),
          toggleFavoriteVerse:
              ({
                required int bookNumber,
                required int chapter,
                required int verse,
                String? shortNote,
              }) async {
                toggledRefs.add((
                  book: bookNumber,
                  chapter: chapter,
                  verse: verse,
                ));
                items = [
                  for (final item in items)
                    if (item.bookNumber == bookNumber &&
                        item.chapter == chapter &&
                        item.verse == verse)
                      SavedVerseItemDto(
                        bookNumber: item.bookNumber,
                        chapter: item.chapter,
                        verse: item.verse,
                        referenceLabel: item.referenceLabel,
                        verseText: item.verseText,
                        isFavorite: !item.isFavorite,
                        categoryId: item.categoryId,
                        categoryName: item.categoryName,
                        colorHex: item.colorHex,
                        shortNote: item.shortNote,
                        updatedAt: item.updatedAt,
                      )
                    else
                      item,
                ];
                return true;
              },
          listSavedVerses:
              ({
                required String bibleModuleId,
                required bool onlyFavorites,
                String? categoryId,
                required String sortBy,
              }) async {
                listCalls.add((
                  onlyFavorites: onlyFavorites,
                  categoryId: categoryId,
                  sortBy: sortBy,
                ));
                var filtered = items.where((item) {
                  if (onlyFavorites && !item.isFavorite) {
                    return false;
                  }
                  if (categoryId != null && item.categoryId != categoryId) {
                    return false;
                  }
                  return true;
                }).toList();
                if (sortBy == 'canonical') {
                  filtered.sort((a, b) => a.bookNumber.compareTo(b.bookNumber));
                }
                return filtered;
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
            child: MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('es'),
              theme: AppTheme.light(),
              home: const Scaffold(body: FavoritesAndHighlightsView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Muestra ambos versículos y sus notas breves.
        expect(find.text('Juan 3:16'), findsOneWidget);
        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(find.text('Amor eterno del Padre'), findsOneWidget);
        expect(find.text('Creación'), findsOneWidget);
        expect(listCalls.last.onlyFavorites, isFalse);
        expect(listCalls.last.sortBy, 'recent');

        // Filtro "Solo Favoritos"
        await tester.tap(
          find.byKey(const ValueKey('favorites_mode_favoritesOnly')),
        );
        await tester.pumpAndSettle();
        expect(listCalls.last.onlyFavorites, isTrue);
        expect(find.text('Juan 3:16'), findsOneWidget);
        expect(find.text('Génesis 1:1'), findsNothing);

        // Volver a "Todos los marcados" y filtrar por categoría personalizada
        await tester.tap(find.byKey(const ValueKey('favorites_mode_all')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('favorites_category_chip_cristologia')),
        );
        await tester.pumpAndSettle();
        expect(listCalls.last.categoryId, 'cristologia');
        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(find.text('Juan 3:16'), findsNothing);

        // Quitar filtro de categoría
        await tester.tap(
          find.byKey(const ValueKey('favorites_category_chip_cristologia')),
        );
        await tester.pumpAndSettle();
        expect(listCalls.last.categoryId, isNull);

        // Ordenar por Orden bíblico
        await tester.tap(
          find.byKey(const ValueKey('favorites_sort_canonical')),
        );
        await tester.pumpAndSettle();
        expect(listCalls.last.sortBy, 'canonical');

        // Búsqueda rápida interna sin sensibilidad a tildes
        await tester.enterText(
          find.byKey(const ValueKey('favorites_search_field')),
          'creacion',
        );
        await tester.pumpAndSettle();
        expect(find.text('Génesis 1:1'), findsOneWidget);
        expect(find.text('Juan 3:16'), findsNothing);

        // Limpiar búsqueda y alternar favorito en Génesis 1:1
        await tester.tap(
          find.byKey(const ValueKey('favorites_search_clear_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('saved_verse_favorite_toggle_10_1_1')),
        );
        await tester.pumpAndSettle();
        expect(toggledRefs, hasLength(1));
        expect(toggledRefs.single, (book: 10, chapter: 1, verse: 1));
      },
    );

    testWidgets(
      'permite crear, renombrar/recolorear y eliminar con reasignación categorías en CategoryManagerDialog',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final categories = <HighlightCategoryDto>[
          const HighlightCategoryDto(
            id: 'promesa',
            name: 'Promesa',
            colorHex: '#4ADE80',
            sortOrder: 0,
            isDefault: true,
          ),
        ];
        final deleteCalls = <({String id, String? reassignToId})>[];

        final studyBridge = StudyBridgeClient(
          listHighlightCategories: () async => List.unmodifiable(categories),
          upsertHighlightCategory:
              ({
                String? id,
                required String name,
                required String colorHex,
                required int sortOrder,
              }) async {
                final effectiveId = id ?? 'cat_${categories.length + 1}';
                final dto = HighlightCategoryDto(
                  id: effectiveId,
                  name: name,
                  colorHex: colorHex,
                  sortOrder: sortOrder,
                  isDefault: false,
                );
                final existingIndex = categories.indexWhere(
                  (c) => c.id == effectiveId,
                );
                if (existingIndex >= 0) {
                  categories[existingIndex] = dto;
                } else {
                  categories.add(dto);
                }
                return dto;
              },
          deleteHighlightCategory:
              ({required String id, String? reassignToId}) async {
                deleteCalls.add((id: id, reassignToId: reassignToId));
                categories.removeWhere((c) => c.id == id);
              },
          listSavedVerses: ({
            required String bibleModuleId,
            required bool onlyFavorites,
            String? categoryId,
            required String sortBy,
          }) async => const [],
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
              home: const Scaffold(body: FavoritesAndHighlightsView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Abrir gestor de categorías desde el botón "+"
        await tester.tap(
          find.byKey(const ValueKey('favorites_manage_categories_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('category_manager_dialog')),
          findsOneWidget,
        );

        // Las categorías predefinidas también se pueden eliminar.
        expect(
          find.byKey(const ValueKey('category_delete_promesa')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('category_edit_promesa')),
          findsOneWidget,
        );

        // 1) Crear categoría "Escatología" con color #2DD4BF
        await tester.enterText(
          find.byKey(const ValueKey('category_name_field')),
          'Escatología',
        );
        await tester.tap(
          find.byKey(const ValueKey('category_color_swatch_#2DD4BF')),
        );
        await tester.tap(find.byKey(const ValueKey('category_save_button')));
        await tester.pumpAndSettle();

        expect(categories.any((c) => c.name == 'Escatología'), isTrue);
        expect(find.text('Escatología'), findsWidgets);

        // 2) Editar categoría recién creada -> renombrar a "Santuario"
        final createdCat = categories.firstWhere(
          (c) => c.name == 'Escatología',
        );
        await tester.tap(
          find.byKey(ValueKey('category_edit_${createdCat.id}')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('category_name_field')),
          'Santuario',
        );
        await tester.tap(find.byKey(const ValueKey('category_save_button')));
        await tester.pumpAndSettle();

        expect(categories.any((c) => c.name == 'Santuario'), isTrue);

        // 3) Abrir confirmación de eliminación, verificar advertencia de pérdida de datos y reasignar a "promesa"
        await tester.tap(
          find.byKey(ValueKey('category_delete_${createdCat.id}')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('category_delete_confirm_dialog')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('category_delete_data_loss_hint')),
          findsOneWidget,
        );

        // Al elegir "Eliminar también sus subrayados", aparece la advertencia explícita de pérdida de datos.
        await tester.tap(
          find.byKey(const ValueKey('category_reassign_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Eliminar también sus subrayados').last);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('category_delete_data_loss_warning')),
          findsOneWidget,
        );

        // Volver a seleccionar "Promesa" como destino de reasignación y confirmar.
        await tester.tap(
          find.byKey(const ValueKey('category_reassign_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Promesa').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('category_delete_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(deleteCalls, hasLength(1));
        expect(deleteCalls.single.id, createdCat.id);
        expect(deleteCalls.single.reassignToId, 'promesa');
        expect(
          find.byKey(ValueKey('category_row_${createdCat.id}')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'hacer clic en una tarjeta desde NavigationRail navega en LinkSet A, vuelve a Estudio y dispara pulso',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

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
          listHighlightCategories: () async => const [
            HighlightCategoryDto(
              id: 'promesa',
              name: 'Promesa',
              colorHex: '#4ADE80',
              sortOrder: 0,
              isDefault: true,
            ),
          ],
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
                  categoryId: 'promesa',
                  categoryName: 'Promesa',
                  colorHex: '#4ADE80',
                  shortNote: null,
                  updatedAt: '2026-11-30 12:00:00',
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
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(WorkspaceShell)),
        );

        // Ir a Favoritos y Resaltados desde NavigationRail
        await tester.tap(find.byKey(const ValueKey('workspace_nav_bookmarks')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('favorites_and_highlights_view')),
          findsOneWidget,
        );
        expect(find.text('Juan 3:16'), findsOneWidget);

        // Tocar la tarjeta de Juan 3:16
        await tester.tap(
          find.byKey(const ValueKey('saved_verse_card_500_3_16')),
        );
        await tester.pump();

        // Verifica navegación en LinkSet A y pulso disparado
        final refA = container.read(linkSetProvider(LinkSetId.a));
        expect(refA.bookNumber, 500);
        expect(refA.chapter, 3);
        expect(refA.verse, 16);

        final pulse = container.read(versePulseProvider);
        expect(pulse, isNotNull);
        expect(pulse!.linkSetId, LinkSetId.a);
        expect(pulse.bookNumber, 500);
        expect(pulse.chapter, 3);
        expect(pulse.verse, 16);

        await tester.pumpAndSettle();

        // Volvió automáticamente a la vista de Estudio mostrando Juan 3
        expect(find.text('Juan 3'), findsOneWidget);
      },
    );

    test('resolveHighlightCategories usa fallback solo en carga/error y respeta lista cargada sin categorías por defecto', () {
      const customOnly = [
        HighlightCategoryDto(
          id: 'cristologia',
          name: 'Cristología',
          colorHex: '#2DD4BF',
          sortOrder: 0,
          isDefault: false,
        ),
      ];

      expect(
        resolveHighlightCategories(const AsyncLoading()),
        defaultHighlightCategories,
      );
      expect(
        resolveHighlightCategories(
          AsyncError<List<HighlightCategoryDto>>(
            Exception('error'),
            StackTrace.empty,
          ),
        ),
        defaultHighlightCategories,
      );
      expect(
        resolveHighlightCategories(
          const AsyncData<List<HighlightCategoryDto>>([]),
        ),
        isEmpty,
      );
      expect(
        resolveHighlightCategories(
          const AsyncData<List<HighlightCategoryDto>>(customOnly),
        ),
        customOnly,
      );
    });

    testWidgets(
      'muestra textos localizados en inglés (Retry) y no reintroduce categorías ausentes tras cargar',
      (WidgetTester tester) async {
        setDesktopViewport(tester);

        final studyBridge = StudyBridgeClient(
          listHighlightCategories: () async => const [
            HighlightCategoryDto(
              id: 'cristologia',
              name: 'Cristología',
              colorHex: '#2DD4BF',
              sortOrder: 0,
              isDefault: false,
            ),
          ],
          listSavedVerses: ({
            required String bibleModuleId,
            required bool onlyFavorites,
            String? categoryId,
            required String sortBy,
          }) async => throw Exception('Database unavailable'),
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
              locale: const Locale('en'),
              theme: AppTheme.light(),
              home: const Scaffold(body: FavoritesAndHighlightsView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Cristología'), findsOneWidget);
        expect(find.text('Promesa'), findsNothing);
      },
    );
  });
}
