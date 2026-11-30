import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/src/rust/api/bible.dart';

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
    isIndexed: false,
  );

  const genesis = BookInfo(
    bookNumber: 10,
    shortName: 'Gn',
    longName: 'Génesis',
    chapterCount: 50,
  );

  const exodus = BookInfo(
    bookNumber: 20,
    shortName: 'Éx',
    longName: 'Éxodo',
    chapterCount: 40,
  );

  const john = BookInfo(
    bookNumber: 430,
    shortName: 'Jn',
    longName: 'Juan',
    chapterCount: 21,
  );

  ProviderContainer createTestContainer({required BibleBridgeClient bridge}) {
    final container = ProviderContainer(
      overrides: [
        appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
        bibleBridgeProvider.overrideWithValue(bridge),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('BiblePosition', () {
    test('soporta valores por defecto, copyWith con null y equidad', () {
      const initial = BiblePosition();
      expect(initial.moduleId, isNull);
      expect(initial.bookNumber, 10);
      expect(initial.chapter, 1);
      expect(initial.verseStart, isNull);
      expect(initial.verseEnd, isNull);
      expect(initial.normalizedLabel, isNull);

      final withVerse = initial.copyWith(
        moduleId: 'rv1960',
        bookNumber: 430,
        chapter: 3,
        verseStart: 16,
        verseEnd: 17,
        normalizedLabel: 'Jn 3:16-17',
      );
      expect(withVerse.moduleId, 'rv1960');
      expect(withVerse.bookNumber, 430);
      expect(withVerse.chapter, 3);
      expect(withVerse.verseStart, 16);
      expect(withVerse.verseEnd, 17);
      expect(withVerse.normalizedLabel, 'Jn 3:16-17');

      final cleared = withVerse.copyWith(
        verseStart: null,
        verseEnd: null,
        normalizedLabel: null,
      );
      expect(cleared.moduleId, 'rv1960');
      expect(cleared.verseStart, isNull);
      expect(cleared.verseEnd, isNull);
      expect(cleared.normalizedLabel, isNull);
      expect(
        cleared,
        const BiblePosition(moduleId: 'rv1960', bookNumber: 430, chapter: 3),
      );
      expect(
        cleared.hashCode,
        const BiblePosition(
          moduleId: 'rv1960',
          bookNumber: 430,
          chapter: 3,
        ).hashCode,
      );
    });
  });

  group('Módulos y auto-selección', () {
    test(
      'devuelve listas vacías cuando no hay módulos bíblicos instalados',
      () async {
        final container = createTestContainer(
          bridge: BibleBridgeClient(listModules: ({moduleType}) async => []),
        );

        final modules = await container.read(bibleModulesProvider.future);
        expect(modules, isEmpty);
        expect(container.read(effectiveModuleIdProvider), isNull);
        expect(await container.read(bibleBooksProvider.future), isEmpty);
        expect(await container.read(currentChapterProvider.future), isEmpty);
      },
    );

    test('auto-selecciona el primer módulo disponible y permite cambiar con selectModule', () async {
      final requestedModules = <String>[];
      final container = createTestContainer(
        bridge: BibleBridgeClient(
          listModules: ({moduleType}) async {
            expect(moduleType, 'bible');
            return [rv1960, nvi];
          },
          getBooks: ({required moduleId}) async {
            requestedModules.add(moduleId);
            return moduleId == 'rv1960' ? [genesis, exodus] : [genesis, john];
          },
        ),
      );

      final modules = await container.read(bibleModulesProvider.future);
      expect(modules, [rv1960, nvi]);
      expect(container.read(activeBiblePositionProvider).moduleId, isNull);
      expect(container.read(effectiveModuleIdProvider), 'rv1960');

      final booksRv = await container.read(bibleBooksProvider.future);
      expect(booksRv, [genesis, exodus]);
      expect(requestedModules, ['rv1960']);

      container.read(activeBiblePositionProvider.notifier).selectModule('nvi');
      expect(container.read(activeBiblePositionProvider).moduleId, 'nvi');
      expect(container.read(effectiveModuleIdProvider), 'nvi');

      final booksNvi = await container.read(bibleBooksProvider.future);
      expect(booksNvi, [genesis, john]);
      expect(requestedModules, ['rv1960', 'nvi']);
    });
  });

  group('Navegación de libro y capítulo', () {
    test('selectBook y selectChapter actualizan posición y limpian rango de versículos', () {
      final container = createTestContainer(bridge: const BibleBridgeClient());
      final notifier = container.read(activeBiblePositionProvider.notifier);

      notifier.goToReference(
        bookNumber: 430,
        chapter: 3,
        verseStart: 16,
        verseEnd: 18,
        normalizedLabel: 'Jn 3:16-18',
      );
      expect(container.read(activeBiblePositionProvider).verseStart, 16);

      notifier.selectChapter(4);
      var pos = container.read(activeBiblePositionProvider);
      expect(pos.bookNumber, 430);
      expect(pos.chapter, 4);
      expect(pos.verseStart, isNull);
      expect(pos.verseEnd, isNull);
      expect(pos.normalizedLabel, isNull);

      notifier.goToReference(
        bookNumber: 430,
        chapter: 4,
        verseStart: 24,
        normalizedLabel: 'Jn 4:24',
      );

      notifier.selectBook(20, chapter: 2);
      pos = container.read(activeBiblePositionProvider);
      expect(pos.bookNumber, 20);
      expect(pos.chapter, 2);
      expect(pos.verseStart, isNull);
      expect(pos.verseEnd, isNull);
      expect(pos.normalizedLabel, isNull);
    });

    test('previousChapter y nextChapter navegan entre capítulos y límites de libros', () {
      const books = [
        BookInfo(
          bookNumber: 10,
          shortName: 'Gn',
          longName: 'Génesis',
          chapterCount: 2,
        ),
        BookInfo(
          bookNumber: 20,
          shortName: 'Éx',
          longName: 'Éxodo',
          chapterCount: 2,
        ),
      ];

      final container = createTestContainer(bridge: const BibleBridgeClient());
      final notifier = container.read(activeBiblePositionProvider.notifier);

      // Inicio en Génesis 1: no puede retroceder.
      expect(notifier.previousChapter(books), isFalse);
      expect(
        container.read(activeBiblePositionProvider),
        const BiblePosition(bookNumber: 10, chapter: 1),
      );

      // Avanza Gn 1 -> Gn 2 -> Éx 1 -> Éx 2.
      expect(notifier.nextChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).chapter, 2);

      expect(notifier.nextChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).bookNumber, 20);
      expect(container.read(activeBiblePositionProvider).chapter, 1);

      expect(notifier.nextChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).bookNumber, 20);
      expect(container.read(activeBiblePositionProvider).chapter, 2);

      // Final en Éxodo 2: no puede avanzar más.
      expect(notifier.nextChapter(books), isFalse);
      expect(container.read(activeBiblePositionProvider).bookNumber, 20);
      expect(container.read(activeBiblePositionProvider).chapter, 2);

      // Retrocede Éx 2 -> Éx 1 -> Gn 2 (último cap. del libro previo) -> Gn 1.
      expect(notifier.previousChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).bookNumber, 20);
      expect(container.read(activeBiblePositionProvider).chapter, 1);

      expect(notifier.previousChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).bookNumber, 10);
      expect(container.read(activeBiblePositionProvider).chapter, 2);

      expect(notifier.previousChapter(books), isTrue);
      expect(container.read(activeBiblePositionProvider).bookNumber, 10);
      expect(container.read(activeBiblePositionProvider).chapter, 1);

      // Lista vacía o libro ausente devuelven false sin corromper el estado.
      expect(notifier.nextChapter(const []), isFalse);
      expect(notifier.previousChapter(const [john]), isFalse);
    });
  });

  group('jumpToQuery', () {
    test('actualiza la posición con citas válidas y recorta espacios', () {
      String? capturedInput;
      final container = createTestContainer(
        bridge: BibleBridgeClient(
          parseReference: ({required input}) {
            capturedInput = input;
            return const ParsedReferenceDto(
              bookNumber: 430,
              chapter: 3,
              verseStart: 16,
              verseEnd: 17,
              normalizedLabel: 'Jn 3:16-17',
            );
          },
        ),
      );
      final notifier = container.read(activeBiblePositionProvider.notifier);
      notifier.selectModule('rv1960');

      final result = notifier.jumpToQuery('  Jn 3:16-17  ');

      expect(capturedInput, 'Jn 3:16-17');
      expect(result.isSuccess, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.reference?.normalizedLabel, 'Jn 3:16-17');

      final pos = container.read(activeBiblePositionProvider);
      expect(pos.moduleId, 'rv1960');
      expect(pos.bookNumber, 430);
      expect(pos.chapter, 3);
      expect(pos.verseStart, 16);
      expect(pos.verseEnd, 17);
      expect(pos.normalizedLabel, 'Jn 3:16-17');
    });

    test('devuelve error en entrada vacía o inválida sin corromper la posición actual', () {
      var parseCalls = 0;
      final container = createTestContainer(
        bridge: BibleBridgeClient(
          parseReference: ({required input}) {
            parseCalls += 1;
            throw Exception('Libro desconocido: $input');
          },
        ),
      );
      final notifier = container.read(activeBiblePositionProvider.notifier);
      notifier.selectModule('rv1960');
      notifier.goToReference(
        bookNumber: 430,
        chapter: 3,
        verseStart: 16,
        normalizedLabel: 'Jn 3:16',
      );
      final expectedBefore = container.read(activeBiblePositionProvider);

      final emptyResult = notifier.jumpToQuery('   ');
      expect(emptyResult.isSuccess, isFalse);
      expect(emptyResult.errorMessage, isNotEmpty);
      expect(parseCalls, 0);
      expect(container.read(activeBiblePositionProvider), expectedBefore);

      final invalidResult = notifier.jumpToQuery('LibroInexistente 99');
      expect(invalidResult.isSuccess, isFalse);
      expect(invalidResult.reference, isNull);
      expect(
        invalidResult.errorMessage,
        'Libro desconocido: LibroInexistente 99',
      );
      expect(parseCalls, 1);
      expect(container.read(activeBiblePositionProvider), expectedBefore);
    });
  });

  group('currentChapterProvider', () {
    test('carga versículos al cambiar módulo/libro/capítulo y evita recargas si solo cambia el versículo', () async {
      final fetchCalls = <String>[];
      final container = createTestContainer(
        bridge: BibleBridgeClient(
          listModules: ({moduleType}) async => [rv1960, nvi],
          getChapter:
              ({
                required moduleId,
                required bookNumber,
                required int chapter,
              }) async {
                fetchCalls.add('$moduleId:$bookNumber:$chapter');
                return [
                  VerseDto(
                    bookNumber: bookNumber,
                    chapter: chapter,
                    verse: 1,
                    plainText: '$moduleId $bookNumber:$chapter:1',
                    richHtml: '<p>$moduleId $bookNumber:$chapter:1</p>',
                    isFavorite: false,
                  ),
                ];
              },
        ),
      );

      final initialVerses = await container.read(currentChapterProvider.future);
      expect(initialVerses, hasLength(1));
      expect(initialVerses.first.plainText, 'rv1960 10:1:1');
      expect(fetchCalls, ['rv1960:10:1']);

      // Cambiar únicamente verseStart/verseEnd en el mismo capítulo no debe refetch.
      final notifier = container.read(activeBiblePositionProvider.notifier);
      notifier.goToReference(
        bookNumber: 10,
        chapter: 1,
        verseStart: 3,
        normalizedLabel: 'Gn 1:3',
      );
      await container.read(currentChapterProvider.future);
      expect(fetchCalls, ['rv1960:10:1']);

      // Cambiar capítulo dispara nueva carga.
      notifier.selectChapter(2);
      final ch2 = await container.read(currentChapterProvider.future);
      expect(ch2.first.plainText, 'rv1960 10:2:1');
      expect(fetchCalls, ['rv1960:10:1', 'rv1960:10:2']);

      // Cambiar libro y módulo dispara nueva carga.
      notifier.selectBook(430, chapter: 3);
      notifier.selectModule('nvi');
      final johnNvi = await container.read(currentChapterProvider.future);
      expect(johnNvi.first.plainText, 'nvi 430:3:1');
      expect(fetchCalls.last, 'nvi:430:3');
    });
  });

  group('readingFontSizeProvider', () {
    test('respeta límites mínimo y máximo, paso y reset', () {
      final container = createTestContainer(bridge: const BibleBridgeClient());
      final notifier = container.read(readingFontSizeProvider.notifier);

      expect(
        container.read(readingFontSizeProvider),
        ReadingFontSizeNotifier.defaultSize,
      );
      expect(notifier.canIncrease, isTrue);
      expect(notifier.canDecrease, isTrue);

      // Subir hasta el tope máximo (30.0).
      for (var i = 0; i < 20; i++) {
        notifier.increase();
      }
      expect(
        container.read(readingFontSizeProvider),
        ReadingFontSizeNotifier.maxSize,
      );
      expect(notifier.canIncrease, isFalse);
      expect(notifier.canDecrease, isTrue);

      // Reset vuelve al valor por defecto.
      notifier.reset();
      expect(
        container.read(readingFontSizeProvider),
        ReadingFontSizeNotifier.defaultSize,
      );

      // Bajar hasta el límite mínimo (13.0).
      for (var i = 0; i < 20; i++) {
        notifier.decrease();
      }
      expect(
        container.read(readingFontSizeProvider),
        ReadingFontSizeNotifier.minSize,
      );
      expect(notifier.canDecrease, isFalse);
      expect(notifier.canIncrease, isTrue);
    });
  });

  group('bibleModuleImporterProvider', () {
    test('importa módulo, invalida bibleModulesProvider y lo selecciona como activo', () async {
      final storedModules = <ModuleSummary>[rv1960];
      String? importedPath;
      String? importedType;

      final container = createTestContainer(
        bridge: BibleBridgeClient(
          listModules: ({moduleType}) async => List.of(storedModules),
          importModule: ({required sourceFilePath, required moduleType}) async {
            importedPath = sourceFilePath;
            importedType = moduleType;
            storedModules.add(nvi);
            return nvi;
          },
        ),
      );

      // Carga inicial: solo rv1960.
      final beforeImport = await container.read(bibleModulesProvider.future);
      expect(beforeImport, [rv1960]);
      expect(container.read(effectiveModuleIdProvider), 'rv1960');

      // Importa nvi.
      final imported = await container
          .read(bibleModuleImporterProvider.notifier)
          .importBibleModule('/tmp/nvi.SQLite3');

      expect(imported, nvi);
      expect(importedPath, '/tmp/nvi.SQLite3');
      expect(importedType, 'bible');
      expect(container.read(bibleModuleImporterProvider).value, nvi);

      // El módulo nuevo quedó seleccionado y la lista fue invalidada/actualizada.
      expect(container.read(activeBiblePositionProvider).moduleId, 'nvi');
      expect(container.read(effectiveModuleIdProvider), 'nvi');

      final afterImport = await container.read(bibleModulesProvider.future);
      expect(afterImport, [rv1960, nvi]);
    });

    test('propaga errores de importación y guarda AsyncError', () async {
      final container = createTestContainer(
        bridge: BibleBridgeClient(
          listModules: ({moduleType}) async => [rv1960],
          importModule: ({required sourceFilePath, required moduleType}) async {
            throw Exception('Archivo corrupto');
          },
        ),
      );

      await expectLater(
        container
            .read(bibleModuleImporterProvider.notifier)
            .importBibleModule('/tmp/bad.SQLite3'),
        throwsException,
      );

      final importerState = container.read(bibleModuleImporterProvider);
      expect(importerState.hasError, isTrue);
      expect(container.read(activeBiblePositionProvider).moduleId, isNull);
    });
  });
}
