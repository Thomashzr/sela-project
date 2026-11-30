import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/app/theme/theme_provider.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/notes_sermons/providers/notes_providers.dart';
import 'package:sela/features/settings/providers/settings_provider.dart';
import 'package:sela/features/settings/widgets/settings_view.dart';
import 'package:sela/features/workspace/providers/workspace_providers.dart';
import 'package:sela/l10n/app_localizations.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/study.dart';

void main() {
  const diagnosticsStub = AppDiagnosticsSummary(
    appVersion: '1.1.0',
    sqliteVersion: '3.47.2',
    fts5Enabled: true,
    dataDir: '/tmp/sela-settings-data',
    notesDir: '/tmp/sela-settings-data/notes',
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

  BibleBridgeClient createFakeBibleBridge() {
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
      }) async => rv1960,
      getBooks: ({required String moduleId}) async => const [
        BookInfo(
          bookNumber: 10,
          shortName: 'Gn',
          longName: 'Génesis',
          chapterCount: 50,
        ),
      ],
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
        bookNumber: 10,
        chapter: 1,
        normalizedLabel: 'Gn 1',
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

  group('AppSettingsState y SettingsNotifier', () {
    test(
      'fromJsonString parsea JSON válido y tolera campos parciales o inválidos',
      () {
        final parsed = AppSettingsState.fromJsonString(
          jsonEncode({
            'ui.theme_mode': 'dark',
            'ui.seed_color': '#4a7c59',
            'ui.locale': 'en',
            'reading.font_family': 'Merriweather',
            'reading.font_size': 22.0,
            'reading.line_height': 1.85,
            'reading.default_bible_id': 'nvi',
            'reading.commentary_scroll_sync': false,
            'dictionary.open_mode': 'both',
            'editor.autosave_ms': 1500,
          }),
        );

        expect(parsed.themeMode, ThemeMode.dark);
        expect(parsed.seedColorHex, '#4A7C59');
        expect(parsed.localeCode, 'en');
        expect(parsed.fontFamily, 'Merriweather');
        expect(parsed.fontSize, 22.0);
        expect(parsed.lineHeight, 1.85);
        expect(parsed.defaultBibleId, 'nvi');
        expect(parsed.commentaryScrollSync, isFalse);
        expect(parsed.dictionaryOpenMode, DictionaryOpenMode.both);
        expect(parsed.autosaveMs, 1500);
        expect(parsed.isLoaded, isTrue);

        final fallback = AppSettingsState.fromJsonString('{malformed-json');
        expect(fallback.themeMode, ThemeMode.system);
        expect(fallback.seedColorHex, '#3F51B5');
        expect(fallback.localeCode, 'es');
        expect(fallback.fontFamily, 'Literata');
        expect(fallback.fontSize, 17.0);
        expect(fallback.lineHeight, 1.65);
        expect(fallback.defaultBibleId, 'rv1909');
        expect(fallback.commentaryScrollSync, isTrue);
        expect(fallback.dictionaryOpenMode, DictionaryOpenMode.popover);
        expect(fallback.autosaveMs, 800);

        final clamped = AppSettingsState.fromJsonString(
          jsonEncode({
            'ui.theme_mode': 'unknown',
            'ui.seed_color': 'not-a-color',
            'ui.locale': 'fr',
            'reading.font_family': 'ComicSans',
            'reading.font_size': 99.0,
            'reading.line_height': 0.5,
            'dictionary.open_mode': 'invalid',
            'editor.autosave_ms': 999999,
          }),
        );

        expect(clamped.themeMode, ThemeMode.system);
        expect(clamped.seedColorHex, '#3F51B5');
        expect(clamped.localeCode, 'es');
        expect(clamped.fontFamily, 'Literata');
        expect(clamped.fontSize, 28.0);
        expect(clamped.lineHeight, 1.3);
        expect(clamped.dictionaryOpenMode, DictionaryOpenMode.popover);
        expect(clamped.autosaveMs, 30000);
      },
    );

    test('hidrata desde getAllSettings, sincroniza providers y persiste con setSetting', () async {
      final persistedCalls = <({String key, String valueJson})>[];

      final container = ProviderContainer(
        overrides: [
          appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
          settingsBridgeProvider.overrideWithValue(
            SettingsBridgeClient(
              getAllSettings: () async => jsonEncode({
                'ui.theme_mode': 'dark',
                'ui.seed_color': '#4A7C59',
                'ui.locale': 'en',
                'reading.font_family': 'Inter',
                'reading.font_size': 21.0,
                'reading.line_height': 1.8,
                'reading.default_bible_id': 'nvi',
                'reading.commentary_scroll_sync': false,
                'dictionary.open_mode': 'panel',
                'editor.autosave_ms': 1500,
              }),
              setSetting:
                  ({required String key, required String valueJson}) async {
                    persistedCalls.add((key: key, valueJson: valueJson));
                  },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Inicia lectura asíncrona.
      expect(container.read(settingsProvider).isLoaded, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final hydrated = container.read(settingsProvider);
      expect(hydrated.isLoaded, isTrue);
      expect(hydrated.themeMode, ThemeMode.dark);
      expect(hydrated.seedColorHex, '#4A7C59');
      expect(hydrated.localeCode, 'en');
      expect(hydrated.fontFamily, 'Inter');
      expect(hydrated.fontSize, 21.0);
      expect(hydrated.lineHeight, 1.8);
      expect(hydrated.defaultBibleId, 'nvi');
      expect(hydrated.commentaryScrollSync, isFalse);
      expect(hydrated.dictionaryOpenMode, DictionaryOpenMode.panel);
      expect(hydrated.autosaveMs, 1500);

      // Providers visuales sincronizados.
      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(container.read(seedColorProvider), SelaColorPreset.sage.color);
      expect(container.read(appLocaleProvider), const Locale('en'));
      expect(container.read(readingFontSizeProvider), 21.0);

      // Mutaciones tipadas persisten clave y valueJson exactos.
      final notifier = container.read(settingsProvider.notifier);
      await notifier.setThemeMode(ThemeMode.light);
      expect(await notifier.setSeedColorHex('#b45309'), isTrue);
      expect(await notifier.setSeedColorHex('bad-hex'), isFalse);
      await notifier.setLocaleCode('es');
      await notifier.setFontFamily('System');
      await notifier.setFontSize(24.0);
      await notifier.setLineHeight(1.55);
      await notifier.setDefaultBibleId('rv1960');
      await notifier.setCommentaryScrollSync(true);
      await notifier.setDictionaryOpenMode(DictionaryOpenMode.both);
      await notifier.setAutosaveMs(3000);

      expect(container.read(themeModeProvider), ThemeMode.light);
      expect(container.read(seedColorProvider), SelaColorPreset.amber.color);
      expect(container.read(appLocaleProvider), const Locale('es'));
      expect(container.read(readingFontSizeProvider), 24.0);

      expect(persistedCalls, [
        (key: 'ui.theme_mode', valueJson: '"light"'),
        (key: 'ui.seed_color', valueJson: '"#B45309"'),
        (key: 'ui.locale', valueJson: '"es"'),
        (key: 'reading.font_family', valueJson: '"System"'),
        (key: 'reading.font_size', valueJson: '24.0'),
        (key: 'reading.line_height', valueJson: '1.55'),
        (key: 'reading.default_bible_id', valueJson: '"rv1960"'),
        (key: 'reading.commentary_scroll_sync', valueJson: 'true'),
        (key: 'dictionary.open_mode', valueJson: '"both"'),
        (key: 'editor.autosave_ms', valueJson: '3000'),
      ]);
    });

    test(
      'tolera fallo de getAllSettings sin romper estado ni lanzar excepción',
      () async {
        final container = ProviderContainer(
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
            settingsBridgeProvider.overrideWithValue(
              SettingsBridgeClient(
                getAllSettings: () async => throw StateError('Bridge offline'),
                setSetting: ({
                  required String key,
                  required String valueJson,
                }) async {},
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final initial = container.read(settingsProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(container.read(settingsProvider), initial);
      },
    );

    test('hidratación parcial preserva mutaciones locales sin descartar otras claves y serializa escrituras', () async {
      final getCompleter = Completer<String>();
      final writeEvents = <String>[];
      final firstWriteGate = Completer<void>();

      final container = ProviderContainer(
        overrides: [
          appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
          settingsBridgeProvider.overrideWithValue(
            SettingsBridgeClient(
              getAllSettings: () => getCompleter.future,
              setSetting:
                  ({required String key, required String valueJson}) async {
                    writeEvents.add('start:$key=$valueJson');
                    if (writeEvents.length == 1) {
                      await firstWriteGate.future;
                    }
                    writeEvents.add('end:$key=$valueJson');
                  },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(settingsProvider.notifier);

      // Mutación local antes de que llegue la hidratación inicial.
      final firstFuture = notifier.setLocaleCode('en');
      final secondFuture = notifier.setAutosaveMs(1500);

      // La segunda escritura no debe iniciar hasta que termine la primera.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(writeEvents, ['start:ui.locale="en"']);

      firstWriteGate.complete();
      await Future.wait([firstFuture, secondFuture]);
      expect(writeEvents, [
        'start:ui.locale="en"',
        'end:ui.locale="en"',
        'start:editor.autosave_ms=1500',
        'end:editor.autosave_ms=1500',
      ]);

      // Llega hidratación con locale='es' y font_family='Merriweather':
      // debe conservar locale='en' y autosaveMs=1500, e hidratar fontFamily='Merriweather'.
      getCompleter.complete(
        jsonEncode({
          'ui.locale': 'es',
          'reading.font_family': 'Merriweather',
          'reading.default_bible_id': 'nvi',
          'editor.autosave_ms': 400,
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final merged = container.read(settingsProvider);
      expect(merged.localeCode, 'en');
      expect(merged.autosaveMs, 1500);
      expect(merged.fontFamily, 'Merriweather');
      expect(merged.defaultBibleId, 'nvi');
      expect(container.read(appLocaleProvider), const Locale('en'));
    });

    test('effectiveModuleIdProvider y panelEffectiveModuleIdProvider priorizan defaultBibleId', () async {
      final container = ProviderContainer(
        overrides: [
          appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
          bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
          settingsBridgeProvider.overrideWithValue(
            SettingsBridgeClient(
              getAllSettings: () async =>
                  jsonEncode({'reading.default_bible_id': 'nvi'}),
              setSetting: ({
                required String key,
                required String valueJson,
              }) async {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Activa settingsProvider y carga módulos.
      container.read(settingsProvider);
      final modules = await container.read(bibleModulesProvider.future);
      expect(modules.map((m) => m.id), ['rv1960', 'nvi']);

      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(effectiveModuleIdProvider), 'nvi');
      expect(
        container.read(
          panelEffectiveModuleIdProvider(
            WorkspacePanelsNotifier.defaultBiblePanelId,
          ),
        ),
        'nvi',
      );

      // Si defaultBibleId no existe entre los módulos instalados, cae al primero.
      await container
          .read(settingsProvider.notifier)
          .setDefaultBibleId('inexistente');
      expect(container.read(effectiveModuleIdProvider), 'rv1960');
      expect(
        container.read(
          panelEffectiveModuleIdProvider(
            WorkspacePanelsNotifier.defaultBiblePanelId,
          ),
        ),
        'rv1960',
      );
    });
  });

  group('SettingsView e integración UI', () {
    Widget buildSettingsTestApp({
      required List<({String key, String valueJson})> persistedCalls,
      String? initialSettingsJson,
    }) {
      return ProviderScope(
        overrides: [
          appDiagnosticsProvider.overrideWith((ref) async => diagnosticsStub),
          bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
          studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
          notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
          settingsBridgeProvider.overrideWithValue(
            SettingsBridgeClient(
              getAllSettings: () async =>
                  initialSettingsJson ??
                  jsonEncode({
                    'ui.theme_mode': 'light',
                    'ui.seed_color': '#3F51B5',
                    'ui.locale': 'es',
                    'reading.font_family': 'Literata',
                    'reading.font_size': 18.0,
                    'reading.line_height': 1.65,
                    'reading.default_bible_id': 'rv1960',
                    'reading.commentary_scroll_sync': true,
                    'dictionary.open_mode': 'popover',
                    'editor.autosave_ms': 800,
                  }),
              setSetting:
                  ({required String key, required String valueJson}) async {
                    persistedCalls.add((key: key, valueJson: valueJson));
                  },
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(settingsProvider);
            final themeMode = ref.watch(themeModeProvider);
            final seedColor = ref.watch(seedColorProvider);
            final locale = ref.watch(appLocaleProvider);

            return MaterialApp(
              localizationsDelegates: [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: locale,
              theme: AppTheme.light(seedColor: seedColor),
              darkTheme: AppTheme.dark(seedColor: seedColor),
              themeMode: themeMode,
              home: const Scaffold(body: SettingsView()),
            );
          },
        ),
      );
    }

    testWidgets(
      'renderiza las 6 secciones y persiste apariencia, lectura, diccionario, idioma, atajos y datos',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedClipboardText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall call) async {
            if (call.method == 'Clipboard.setData') {
              copiedClipboardText =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final persistedCalls = <({String key, String valueJson})>[];
        await tester.pumpWidget(
          buildSettingsTestApp(persistedCalls: persistedCalls),
        );
        await tester.pumpAndSettle();

        // 1. Verifica presencia de las 6 secciones.
        expect(
          find.byKey(const ValueKey('settings_section_appearance')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_section_reading')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_section_dictionary')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_section_language')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_section_shortcuts')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_section_data')),
          findsOneWidget,
        );

        // 1A. Apariencia: Tema oscuro, preset Salvia y hex personalizado + validación.
        await tester.tap(find.text('Modo oscuro'));
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'ui.theme_mode',
          valueJson: '"dark"',
        ));

        await tester.tap(
          find.byKey(const ValueKey('settings_seed_preset_sage')),
        );
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'ui.seed_color',
          valueJson: '"#4A7C59"',
        ));

        await tester.enterText(
          find.byKey(const ValueKey('settings_custom_hex_field')),
          'zzz',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_custom_hex_apply_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Ingresá un color válido en formato #RRGGBB'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('settings_custom_hex_field')),
          '#1e40af',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_custom_hex_apply_button')),
        );
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'ui.seed_color',
          valueJson: '"#1E40AF"',
        ));

        // 2. Lectura y Tipografía: fuente, slider, vista previa, Biblia por defecto y scroll-sync.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_font_chip_Merriweather')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_font_chip_Merriweather')),
        );
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'reading.font_family',
          valueJson: '"Merriweather"',
        ));

        final previewText = tester.widget<Text>(
          find
              .descendant(
                of: find.byKey(const ValueKey('settings_reading_preview')),
                matching: find.byType(Text),
              )
              .last,
        );
        expect(previewText.style?.fontFamily, 'Merriweather');

        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_default_bible_dropdown')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_default_bible_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('NVI').last);
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'reading.default_bible_id',
          valueJson: '"nvi"',
        ));

        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_scroll_sync_switch')),
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_scroll_sync_switch')),
        );
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'reading.commentary_scroll_sync',
          valueJson: 'false',
        ));

        // 3. Diccionario: Popover / Panel / Ambos.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_dictionary_mode_segment')),
        );
        await tester.tap(find.text('Ambos'));
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'dictionary.open_mode',
          valueJson: '"both"',
        ));

        // 4. Idioma de la Interfaz: cambio en vivo ES -> EN.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_locale_segment')),
        );
        await tester.tap(find.text('Inglés'));
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (key: 'ui.locale', valueJson: '"en"'));
        expect(find.text('Settings'), findsOneWidget);
        expect(find.text('Appearance & Colors'), findsOneWidget);

        // 5. Comandos y Atajos (solo lectura).
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_section_shortcuts')),
        );
        expect(find.text('Ctrl+K'), findsOneWidget);
        expect(find.text(r'Ctrl+\'), findsOneWidget);
        expect(find.text('/jn 3:16'), findsOneWidget);
        expect(find.text('/cba dn 8:14'), findsOneWidget);
        expect(find.text('/egw dn 8:14'), findsOneWidget);

        // 6. Datos y Almacenamiento: rutas, copiar al portapapeles y auto-guardado.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_section_data')),
        );
        expect(find.text('/tmp/sela-settings-data'), findsOneWidget);
        expect(find.text('/tmp/sela-settings-data/notes'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('settings_copy_data_dir_button')),
        );
        await tester.pumpAndSettle();
        expect(copiedClipboardText, '/tmp/sela-settings-data');
        expect(find.text('Path copied to clipboard'), findsOneWidget);

        await tester.tap(find.text('1500 ms'));
        await tester.pumpAndSettle();
        expect(persistedCalls.last, (
          key: 'editor.autosave_ms',
          valueJson: '1500',
        ));
      },
    );

    testWidgets(
      'slider persiste solo en onChangeEnd y dropdown de Biblia por defecto se actualiza tras hidratación asíncrona',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCompleter = Completer<String>();
        final persistedCalls = <({String key, String valueJson})>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              settingsBridgeProvider.overrideWithValue(
                SettingsBridgeClient(
                  getAllSettings: () => settingsCompleter.future,
                  setSetting:
                      ({required String key, required String valueJson}) async {
                        persistedCalls.add((key: key, valueJson: valueJson));
                      },
                ),
              ),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(settingsProvider);
                return MaterialApp(
                  localizationsDelegates: [
                    AppLocalizations.delegate,
                    ...GlobalMaterialLocalizations.delegates,
                  ],
                  supportedLocales: AppLocalizations.supportedLocales,
                  locale: const Locale('es'),
                  theme: AppTheme.light(),
                  home: const Scaffold(body: SettingsView()),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Completa hidratación después del primer render con defaultBibleId='nvi' y hex='#4A7C59'.
        settingsCompleter.complete(
          jsonEncode({
            'reading.default_bible_id': 'nvi',
            'ui.seed_color': '#4A7C59',
          }),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final dropdown = tester.widget<DropdownButton<String>>(
          find.byKey(const ValueKey('settings_default_bible_dropdown')),
        );
        expect(dropdown.value, 'nvi');

        final hexField = tester.widget<TextField>(
          find.byKey(const ValueKey('settings_custom_hex_field')),
        );
        expect(hexField.controller?.text, '#4A7C59');

        // Arrastrar slider dispara onChanged (sin persistir) y al soltar dispara onChangeEnd (persiste 1 vez).
        final sliderFinder = find.byKey(
          const ValueKey('settings_font_size_slider'),
        );
        await tester.ensureVisible(sliderFinder);
        await tester.pumpAndSettle();

        final slider = tester.widget<Slider>(sliderFinder);
        slider.onChanged?.call(23.0);
        await tester.pump();
        expect(
          persistedCalls.where((c) => c.key == 'reading.font_size'),
          isEmpty,
        );
        expect(find.text('23 px'), findsOneWidget);

        slider.onChangeEnd?.call(23.0);
        await tester.pumpAndSettle();
        expect(persistedCalls.where((c) => c.key == 'reading.font_size'), [
          (key: 'reading.font_size', valueJson: '23.0'),
        ]);
      },
    );

    testWidgets(
      'BibleChapterView aplica fontFamily y lineHeight desde settingsProvider y WorkspaceShell persiste tema/fuente',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final persistedCalls = <({String key, String valueJson})>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDiagnosticsProvider.overrideWith(
                (ref) async => diagnosticsStub,
              ),
              bibleBridgeProvider.overrideWithValue(createFakeBibleBridge()),
              studyBridgeProvider.overrideWithValue(createFakeStudyBridge()),
              notesBridgeProvider.overrideWithValue(createFakeNotesBridge()),
              settingsBridgeProvider.overrideWithValue(
                SettingsBridgeClient(
                  getAllSettings: () async => jsonEncode({
                    'ui.theme_mode': 'light',
                    'ui.seed_color': '#3F51B5',
                    'ui.locale': 'es',
                    'reading.font_family': 'Merriweather',
                    'reading.font_size': 19.0,
                    'reading.line_height': 1.85,
                    'reading.default_bible_id': 'rv1960',
                    'reading.commentary_scroll_sync': true,
                    'dictionary.open_mode': 'popover',
                    'editor.autosave_ms': 800,
                  }),
                  setSetting:
                      ({required String key, required String valueJson}) async {
                        persistedCalls.add((key: key, valueJson: valueJson));
                      },
                ),
              ),
            ],
            child: const SelaApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Verifica tipografía y lineHeight hidratados en BibleChapterView.
        final verseFinder = find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.textSpan != null &&
              w.textSpan!.toPlainText().contains('En el principio creó Dios'),
        );
        expect(verseFinder, findsOneWidget);
        final verseWidget = tester.widget<Text>(verseFinder);
        final bodySpan =
            (verseWidget.textSpan! as TextSpan).children![1] as TextSpan;
        expect(bodySpan.style?.fontFamily, 'Merriweather');
        expect(bodySpan.style?.height, 1.85);
        expect(bodySpan.style?.fontSize, 19.0);

        // Toggle rápido de tema en topbar persiste vía settingsProvider.
        await tester.tap(
          find.byKey(const ValueKey('workspace_theme_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(
          persistedCalls,
          contains((key: 'ui.theme_mode', valueJson: '"dark"')),
        );

        // A+ en topbar persiste reading.font_size vía settingsProvider.
        await tester.tap(find.text('A+'));
        await tester.pumpAndSettle();
        expect(
          persistedCalls,
          contains((key: 'reading.font_size', valueJson: '20.5')),
        );
      },
    );
  });
}
