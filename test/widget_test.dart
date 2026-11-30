import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sela/app/sela_app.dart';
import 'package:sela/app/theme/app_theme.dart';
import 'package:sela/app/theme/theme_provider.dart';
import 'package:sela/l10n/app_localizations_en.dart';
import 'package:sela/l10n/app_localizations_es.dart';
import 'package:sela/features/bible_reader/providers/bible_providers.dart';
import 'package:sela/features/bible_reader/widgets/bible_reader_view.dart';
import 'package:sela/features/commentary/providers/commentary_providers.dart';
import 'package:sela/features/diagnostics/providers/app_diagnostics_provider.dart';
import 'package:sela/features/diagnostics/widgets/diagnostics_screen.dart';
import 'package:sela/features/workspace/widgets/workspace_shell.dart';
import 'package:sela/src/rust/api/bible.dart';
import 'package:sela/src/rust/api/study.dart';

void main() {
  group('AppColors y AppTheme', () {
    test('define los tokens exactos de modo claro y oscuro', () {
      expect(AppColors.light.bgCanvas, const Color(0xFFF7F7F8));
      expect(AppColors.light.bgSurface, const Color(0xFFFFFFFF));
      expect(AppColors.light.bgElevated, const Color(0xFFF0F0F2));
      expect(AppColors.light.borderSubtle, const Color(0xFFE4E4E7));
      expect(AppColors.light.textPrimary, const Color(0xFF18181B));
      expect(AppColors.light.textSecondary, const Color(0xFF63636E));
      expect(AppColors.light.accentNeutral, const Color(0xFF3F3F46));

      expect(AppColors.dark.bgCanvas, const Color(0xFF121214));
      expect(AppColors.dark.bgSurface, const Color(0xFF1A1A1D));
      expect(AppColors.dark.bgElevated, const Color(0xFF232327));
      expect(AppColors.dark.borderSubtle, const Color(0xFF2C2C32));
      expect(AppColors.dark.textPrimary, const Color(0xFFECECEF));
      expect(AppColors.dark.textSecondary, const Color(0xFF9A9AA6));
      expect(AppColors.dark.accentNeutral, const Color(0xFFD4D4D8));

      expect(AppColors.light.highlightPromise, const Color(0xFF4ADE80));
      expect(AppColors.light.highlightProphecy, const Color(0xFFFBBF24));
      expect(AppColors.light.highlightDoctrine, const Color(0xFF60A5FA));
      expect(AppColors.light.highlightApplication, const Color(0xFFA78BFA));
      expect(AppColors.light.highlightInvestigate, const Color(0xFFFB7185));
    });

    test('copyWith y lerp interpolan correctamente', () {
      const customColor = Color(0xFF111111);
      final copied = AppColors.light.copyWith(bgCanvas: customColor);
      expect(copied.bgCanvas, customColor);
      expect(copied.bgSurface, AppColors.light.bgSurface);

      final atZero = AppColors.light.lerp(AppColors.dark, 0);
      final atOne = AppColors.light.lerp(AppColors.dark, 1);
      final atHalf = AppColors.light.lerp(AppColors.dark, 0.5);

      expect(atZero.bgCanvas, AppColors.light.bgCanvas);
      expect(atOne.bgCanvas, AppColors.dark.bgCanvas);
      expect(
        atHalf.bgCanvas,
        Color.lerp(AppColors.light.bgCanvas, AppColors.dark.bgCanvas, 0.5),
      );
    });

    test(
      'AppTheme.light() y dark() usan Material 3 con ColorScheme.fromSeed y elevation 0',
      () {
        final lightTheme = AppTheme.light();
        final darkTheme = AppTheme.dark();

        expect(lightTheme.useMaterial3, isTrue);
        expect(darkTheme.useMaterial3, isTrue);
        expect(lightTheme.brightness, Brightness.light);
        expect(darkTheme.brightness, Brightness.dark);

        expect(lightTheme.appBarTheme.elevation, 0);
        expect(lightTheme.cardTheme.elevation, 0);
        expect(lightTheme.dialogTheme.elevation, 0);
        expect(lightTheme.popupMenuTheme.elevation, 0);
        expect(lightTheme.navigationRailTheme.elevation, 0);

        expect(darkTheme.appBarTheme.elevation, 0);
        expect(darkTheme.cardTheme.elevation, 0);
        expect(darkTheme.dialogTheme.elevation, 0);
        expect(darkTheme.popupMenuTheme.elevation, 0);
        expect(darkTheme.navigationRailTheme.elevation, 0);

        expect(
          lightTheme.navigationRailTheme.backgroundColor,
          lightTheme.colorScheme.surfaceContainerLow,
        );
        expect(
          lightTheme.navigationRailTheme.indicatorColor,
          lightTheme.colorScheme.secondaryContainer,
        );
        expect(
          lightTheme.cardTheme.color,
          lightTheme.colorScheme.surfaceContainerHigh,
        );
        expect(
          lightTheme.dialogTheme.backgroundColor,
          lightTheme.colorScheme.surfaceContainerHigh,
        );

        expect(
          lightTheme.extension<AppColors>(),
          AppColors.fromColorScheme(lightTheme.colorScheme),
        );
        expect(
          darkTheme.extension<AppColors>(),
          AppColors.fromColorScheme(darkTheme.colorScheme),
        );

        final sageTheme = AppTheme.light(seedColor: SelaColorPreset.sage.color);
        expect(
          sageTheme.colorScheme.primary,
          isNot(lightTheme.colorScheme.primary),
        );
      },
    );

    test('SelaColorPreset define los 7 presets sobrios y parseSeedColor funciona', () {
      expect(SelaColorPreset.values, hasLength(7));
      expect(SelaColorPreset.indigo.hex, '#3F51B5');
      expect(SelaColorPreset.indigo.color, defaultSeedColor);
      expect(SelaColorPreset.sage.hex, '#4A7C59');
      expect(SelaColorPreset.terracotta.hex, '#B85D43');
      expect(SelaColorPreset.slate.hex, '#475569');
      expect(SelaColorPreset.deepBlue.hex, '#1E40AF');
      expect(SelaColorPreset.amber.hex, '#B45309');
      expect(SelaColorPreset.graphite.hex, '#52525B');

      expect(parseSeedColor('#4A7C59'), const Color(0xFF4A7C59));
      expect(parseSeedColor('b85d43'), const Color(0xFFB85D43));
      expect(parseSeedColor('0xFF1E40AF'), const Color(0xFF1E40AF));
      expect(parseSeedColor('invalid-hex'), defaultSeedColor);

      final es = AppLocalizationsEs();
      final en = AppLocalizationsEn();
      expect(SelaColorPreset.indigo.localizedLabel(es), 'Índigo');
      expect(SelaColorPreset.indigo.localizedLabel(en), 'Indigo');
      expect(SelaColorPreset.sage.localizedLabel(es), 'Salvia');
      expect(SelaColorPreset.sage.localizedLabel(en), 'Sage');
    });
  });

  group('DiagnosticsScreen', () {
    const sampleSummary = AppDiagnosticsSummary(
      appVersion: '0.1.0',
      sqliteVersion: '3.47.2',
      fts5Enabled: true,
      dataDir: '/tmp/sela-test',
      notesDir: '/tmp/sela-test/notes',
    );

    Widget buildDiagnosticsHost() {
      return Consumer(
        builder: (context, ref, _) {
          final themeMode = ref.watch(themeModeProvider);
          return MaterialApp(
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: themeMode,
            home: const DiagnosticsScreen(),
          );
        },
      );
    }

    testWidgets('muestra diagnóstico del motor y alterna modo claro/oscuro', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) async => sampleSummary),
          ],
          child: buildDiagnosticsHost(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Sela — Diagnóstico del Motor'), findsOneWidget);
      expect(find.text('0.1.0'), findsOneWidget);
      expect(find.text('3.47.2'), findsOneWidget);
      expect(find.text('FTS5 Habilitado'), findsOneWidget);
      expect(find.text('Habilitado'), findsOneWidget);
      expect(find.text('/tmp/sela-test'), findsOneWidget);
      expect(find.text('/tmp/sela-test/notes'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DiagnosticsScreen)),
      );
      expect(container.read(themeModeProvider), ThemeMode.light);

      await tester.tap(find.text('Modo oscuro'));
      await tester.pumpAndSettle();

      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(find.text('Modo claro'), findsOneWidget);

      final scaffoldTheme = Theme.of(tester.element(find.byType(Scaffold)));
      expect(scaffoldTheme.brightness, Brightness.dark);
      expect(
        scaffoldTheme.extension<AppColors>(),
        AppColors.fromColorScheme(scaffoldTheme.colorScheme),
      );
    });

    testWidgets('maneja estado de carga y error con reintento', (
      WidgetTester tester,
    ) async {
      var attempt = 0;
      final completer = Completer<AppDiagnosticsSummary>();

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            appDiagnosticsProvider.overrideWith((ref) {
              attempt += 1;
              if (attempt == 1) {
                return completer.future;
              }
              return Future.value(sampleSummary);
            }),
          ],
          child: buildDiagnosticsHost(),
        ),
      );

      expect(
        find.text('Inicializando motor SQLite y directorios...'),
        findsOneWidget,
      );

      completer.completeError(Exception('Fallo simulado'));
      await tester.pumpAndSettle();

      expect(find.text('No se pudo inicializar el motor'), findsOneWidget);
      expect(find.textContaining('Fallo simulado'), findsOneWidget);

      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();

      expect(find.text('3.47.2'), findsOneWidget);
    });
  });

  group('SelaApp', () {
    testWidgets('renderiza WorkspaceShell como pantalla inicial', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            appDiagnosticsProvider.overrideWith(
              (ref) async => const AppDiagnosticsSummary(
                appVersion: '0.1.0',
                sqliteVersion: '3.47.2',
                fts5Enabled: true,
                dataDir: '/tmp/sela-test',
                notesDir: '/tmp/sela-test/notes',
              ),
            ),
            studyBridgeProvider.overrideWithValue(
              StudyBridgeClient(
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
              ),
            ),
            bibleBridgeProvider.overrideWithValue(
              BibleBridgeClient(
                listModules: ({String? moduleType}) async => const [],
                importModule: ({
                  required String sourceFilePath,
                  required String moduleType,
                }) async => throw UnimplementedError(),
                getBooks: ({required String moduleId}) async => const [],
                getChapter: ({
                  required String moduleId,
                  required int bookNumber,
                  required int chapter,
                }) async => const [],
                parseReference: ({required String input}) =>
                    const ParsedReferenceDto(
                      bookNumber: 10,
                      chapter: 1,
                      normalizedLabel: 'Gn 1',
                    ),
              ),
            ),
          ],
          child: const SelaApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byType(WorkspaceShell), findsOneWidget);
      expect(find.byType(BibleReaderView), findsOneWidget);
      expect(find.byType(DiagnosticsScreen), findsNothing);
    });
  });
}
