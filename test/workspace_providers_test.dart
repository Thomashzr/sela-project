import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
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

  ProviderContainer createContainer({BibleBridgeClient? bridge}) {
    final container = ProviderContainer(
      overrides: [
        appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
        bibleBridgeProvider.overrideWithValue(
          bridge ?? const BibleBridgeClient(),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('LinkSetId y LinkSetReference', () {
    test('expone etiquetas limpias y helpers de enlace', () {
      expect(LinkSetId.none.badgeLabel, '—');
      expect(LinkSetId.a.badgeLabel, 'A');
      expect(LinkSetId.b.badgeLabel, 'B');
      expect(LinkSetId.c.badgeLabel, 'C');

      expect(LinkSetId.none.isLinked, isFalse);
      expect(LinkSetId.a.isLinked, isTrue);
      expect(LinkSetId.b.isLinked, isTrue);
      expect(LinkSetId.c.isLinked, isTrue);
    });

    test(
      'soporta effectiveVerse, copyWith con null y conversión a BiblePosition',
      () {
        const initial = LinkSetReference();
        expect(initial.bookNumber, 10);
        expect(initial.chapter, 1);
        expect(initial.verse, isNull);
        expect(initial.effectiveVerse, 1);

        final updated = initial.copyWith(
          bookNumber: 430,
          chapter: 3,
          verse: 16,
          verseEnd: 17,
          normalizedLabel: 'Jn 3:16-17',
        );
        expect(updated.effectiveVerse, 16);

        final biblePos = updated.toBiblePosition(moduleId: 'rv1960');
        expect(biblePos.moduleId, 'rv1960');
        expect(biblePos.bookNumber, 430);
        expect(biblePos.chapter, 3);
        expect(biblePos.verseStart, 16);
        expect(biblePos.verseEnd, 17);
        expect(LinkSetReference.fromBiblePosition(biblePos), updated);

        final cleared = updated.copyWith(
          verse: null,
          verseEnd: null,
          normalizedLabel: null,
        );
        expect(cleared.verse, isNull);
        expect(cleared.verseEnd, isNull);
        expect(cleared.normalizedLabel, isNull);
      },
    );

    test('linkSetProvider ignora mutaciones en none de forma segura', () {
      final container = createContainer();

      container
          .read(linkSetProvider(LinkSetId.none).notifier)
          .goToReference(bookNumber: 430, chapter: 3, verse: 16);

      expect(
        container.read(linkSetProvider(LinkSetId.none)),
        const LinkSetReference(),
      );
    });
  });

  group('workspacePanelsProvider y layout', () {
    test('inicia con Biblia (0.62) y Comentarios (0.38) en Link Set A', () {
      final container = createContainer();
      final panels = container.read(workspacePanelsProvider);

      expect(panels, hasLength(2));
      expect(panels[0].id, WorkspacePanelsNotifier.defaultBiblePanelId);
      expect(panels[0].type, WorkspacePanelType.bible);
      expect(panels[0].linkSetId, LinkSetId.a);
      expect(panels[0].weight, closeTo(0.62, 0.001));

      expect(panels[1].id, WorkspacePanelsNotifier.defaultCommentaryPanelId);
      expect(panels[1].type, WorkspacePanelType.commentary);
      expect(panels[1].linkSetId, LinkSetId.a);
      expect(panels[1].weight, closeTo(0.38, 0.001));
    });

    test(
      'permite agregar, cerrar paneles y mantiene siempre al menos 1 panel',
      () {
        final container = createContainer();
        final notifier = container.read(workspacePanelsProvider.notifier);

        final addedBible = notifier.addPanel(WorkspacePanelType.bible);
        expect(addedBible.type, WorkspacePanelType.bible);
        expect(addedBible.linkSetId, LinkSetId.a);

        final panelsAfterAdd = container.read(workspacePanelsProvider);
        expect(panelsAfterAdd, hasLength(3));
        final sumAfterAdd = panelsAfterAdd.fold<double>(
          0,
          (sum, p) => sum + p.weight,
        );
        expect(sumAfterAdd, closeTo(1.0, 0.0001));

        expect(notifier.removePanel(addedBible.id), isTrue);
        expect(container.read(workspacePanelsProvider), hasLength(2));

        expect(
          notifier.removePanel(
            WorkspacePanelsNotifier.defaultCommentaryPanelId,
          ),
          isTrue,
        );
        expect(container.read(workspacePanelsProvider), hasLength(1));

        // No se puede eliminar el último panel restante.
        expect(
          notifier.removePanel(WorkspacePanelsNotifier.defaultBiblePanelId),
          isFalse,
        );
        expect(container.read(workspacePanelsProvider), hasLength(1));
      },
    );

    test('updatePanelWeights normaliza los pesos a 1.0', () {
      final container = createContainer();
      final notifier = container.read(workspacePanelsProvider.notifier);

      notifier.updatePanelWeights({
        WorkspacePanelsNotifier.defaultBiblePanelId: 3.0,
        WorkspacePanelsNotifier.defaultCommentaryPanelId: 1.0,
      });

      final panels = container.read(workspacePanelsProvider);
      expect(panels[0].weight, closeTo(0.75, 0.0001));
      expect(panels[1].weight, closeTo(0.25, 0.0001));
    });
  });

  group('Sincronización y aislamiento de Link Sets', () {
    test('dos paneles en LinkSetId.a se sincronizan al navegar y seleccionar versículo', () {
      final container = createContainer(
        bridge: BibleBridgeClient(
          parseReference: ({required input}) => const ParsedReferenceDto(
            bookNumber: 430,
            chapter: 3,
            verseStart: 16,
            verseEnd: 16,
            normalizedLabel: 'Jn 3:16',
          ),
        ),
      );

      const bibleId = WorkspacePanelsNotifier.defaultBiblePanelId;
      const commentaryId = WorkspacePanelsNotifier.defaultCommentaryPanelId;

      final jumpResult = container
          .read(panelNavigationControllerProvider(bibleId))
          .jumpToQuery('Jn 3:16');
      expect(jumpResult.isSuccess, isTrue);

      final linkSetARef = container.read(linkSetProvider(LinkSetId.a));
      expect(linkSetARef.bookNumber, 430);
      expect(linkSetARef.chapter, 3);
      expect(linkSetARef.verse, 16);
      expect(container.read(panelReferenceProvider(bibleId)), linkSetARef);
      expect(container.read(panelReferenceProvider(commentaryId)), linkSetARef);

      // Seleccionar versículo 18 actualiza ambos paneles en Link Set A.
      container
          .read(panelNavigationControllerProvider(bibleId))
          .selectVerse(18, normalizedLabel: 'Jn 3:18');

      expect(container.read(linkSetProvider(LinkSetId.a)).verse, 18);
      expect(container.read(panelReferenceProvider(commentaryId)).verse, 18);
      expect(
        container.read(panelReferenceProvider(commentaryId)).effectiveVerse,
        18,
      );
    });

    test('aísla LinkSetId.a, LinkSetId.b y LinkSetId.none y adopta posición al cambiar', () {
      final container = createContainer();
      final panelsNotifier = container.read(workspacePanelsProvider.notifier);

      const panelA = WorkspacePanelsNotifier.defaultBiblePanelId;
      final panelB = panelsNotifier.addPanel(
        WorkspacePanelType.bible,
        linkSetId: LinkSetId.b,
      );
      final panelNone1 = panelsNotifier.addPanel(
        WorkspacePanelType.bible,
        linkSetId: LinkSetId.none,
      );
      final panelNone2 = panelsNotifier.addPanel(
        WorkspacePanelType.bible,
        linkSetId: LinkSetId.none,
      );

      // Navegar en A no afecta B ni ninguno de los none.
      container
          .read(panelNavigationControllerProvider(panelA))
          .goToReference(bookNumber: 430, chapter: 3, verseStart: 16);

      // Navegar en B no afecta A ni none.
      container
          .read(panelNavigationControllerProvider(panelB.id))
          .goToReference(bookNumber: 20, chapter: 20, verseStart: 8);

      // Navegar en none1 no afecta none2, A ni B.
      container
          .read(panelNavigationControllerProvider(panelNone1.id))
          .goToReference(bookNumber: 190, chapter: 23, verseStart: 1);

      expect(container.read(panelReferenceProvider(panelA)).bookNumber, 430);
      expect(container.read(panelReferenceProvider(panelB.id)).bookNumber, 20);
      expect(
        container.read(panelReferenceProvider(panelNone1.id)).bookNumber,
        190,
      );
      expect(
        container.read(panelReferenceProvider(panelNone2.id)).bookNumber,
        10,
      );

      // Cambiar panelNone1 desde none -> LinkSetId.a adopta inmediatamente la posición de A.
      panelsNotifier.setPanelLinkSet(panelNone1.id, LinkSetId.a);
      final adopted = container.read(panelReferenceProvider(panelNone1.id));
      expect(adopted.bookNumber, 430);
      expect(adopted.chapter, 3);
      expect(adopted.verse, 16);

      // Cambiar panelB desde LinkSetId.b -> none conserva su posición actual (20:20:8)
      // y queda independiente ante cambios posteriores en LinkSetId.b.
      panelsNotifier.setPanelLinkSet(panelB.id, LinkSetId.none);
      expect(container.read(panelReferenceProvider(panelB.id)).bookNumber, 20);
      expect(container.read(panelReferenceProvider(panelB.id)).chapter, 20);
      expect(container.read(panelReferenceProvider(panelB.id)).verse, 8);

      container
          .read(linkSetProvider(LinkSetId.b).notifier)
          .goToReference(bookNumber: 660, chapter: 22, verse: 21);

      // panelB sigue en 20:20:8 porque ya está en none.
      expect(container.read(panelReferenceProvider(panelB.id)).bookNumber, 20);
      expect(container.read(panelReferenceProvider(panelB.id)).chapter, 20);
    });

    test('permite estudio multi-versión paralelo sin recargar capítulo al elegir versículo', () async {
      final fetchCalls = <String>[];
      final container = createContainer(
        bridge: BibleBridgeClient(
          listModules: ({String? moduleType}) async => [rv1960, nvi],
          getBooks: ({required String moduleId}) async => [genesis, john],
          getChapter:
              ({
                required String moduleId,
                required int bookNumber,
                required int chapter,
              }) async {
                fetchCalls.add('$moduleId:$bookNumber:$chapter');
                return [
                  VerseDto(
                    bookNumber: bookNumber,
                    chapter: chapter,
                    verse: 1,
                    plainText: '[$moduleId] $bookNumber:$chapter:1',
                    richHtml: '',
                    isFavorite: false,
                  ),
                  VerseDto(
                    bookNumber: bookNumber,
                    chapter: chapter,
                    verse: 2,
                    plainText: '[$moduleId] $bookNumber:$chapter:2',
                    richHtml: '',
                    isFavorite: false,
                  ),
                ];
              },
        ),
      );

      final panelsNotifier = container.read(workspacePanelsProvider.notifier);
      const panel1 = WorkspacePanelsNotifier.defaultBiblePanelId;
      final panel2 = panelsNotifier.addPanel(
        WorkspacePanelType.bible,
        linkSetId: LinkSetId.a,
        moduleId: 'nvi',
      );

      final versesPanel1 = await container.read(
        panelCurrentChapterProvider(panel1).future,
      );
      final versesPanel2 = await container.read(
        panelCurrentChapterProvider(panel2.id).future,
      );

      expect(versesPanel1.first.plainText, '[rv1960] 10:1:1');
      expect(versesPanel2.first.plainText, '[nvi] 10:1:1');
      expect(fetchCalls, ['rv1960:10:1', 'nvi:10:1']);

      // Seleccionar versículo 2 en el mismo capítulo no dispara nuevo fetch FFI.
      container.read(panelNavigationControllerProvider(panel1)).selectVerse(2);
      await container.read(panelCurrentChapterProvider(panel1).future);
      await container.read(panelCurrentChapterProvider(panel2.id).future);
      expect(fetchCalls, ['rv1960:10:1', 'nvi:10:1']);

      // Cambiar a Juan 3 actualiza ambos paneles en sus respectivas versiones.
      container
          .read(panelNavigationControllerProvider(panel1))
          .selectBook(430, chapter: 3);

      final johnPanel1 = await container.read(
        panelCurrentChapterProvider(panel1).future,
      );
      final johnPanel2 = await container.read(
        panelCurrentChapterProvider(panel2.id).future,
      );
      expect(johnPanel1.first.plainText, '[rv1960] 430:3:1');
      expect(johnPanel2.first.plainText, '[nvi] 430:3:1');
      expect(container.read(panelEffectiveModuleIdProvider(panel1)), 'rv1960');
      expect(container.read(panelEffectiveModuleIdProvider(panel2.id)), 'nvi');
    });
  });
}
