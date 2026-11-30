import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:multi_split_view/multi_split_view.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../../bible_reader/widgets/bible_reader_view.dart';
import '../../commentary/widgets/commentary_panel_view.dart';
import '../../library/providers/library_providers.dart';
import '../../library/widgets/library_panel_view.dart';
import '../../library/widgets/library_reader_helpers.dart';
import '../../library/widgets/pdf_reader_panel.dart';
import '../../module_store/widgets/module_store_dialog.dart';
import '../../notes_sermons/widgets/sermon_editor_panel.dart';
import '../../pulpit_mode/providers/pulpit_providers.dart';
import '../../pulpit_mode/widgets/pulpit_mode_view.dart';
import '../../sabbath_school/widgets/sabbath_school_panel.dart';
import '../../search/widgets/command_palette_dialog.dart';
import '../providers/workspace_providers.dart';

/// Builder inyectable para el panel de comentarios.
typedef CommentaryPanelBuilder = Widget Function(
  BuildContext context,
  String panelId,
  LinkSetId linkSetId,
);

/// Contenedor principal del workspace multi-panel con sincronización por Link Sets.
class WorkspaceShell extends ConsumerStatefulWidget {
  /// Callback opcional para seleccionar un archivo `.SQLite3` en tests o escritorio.
  final PickBibleFileFn? onPickBibleFile;

  /// Callback opcional para seleccionar un archivo `.SQLite3` de comentarios.
  final PickCommentaryFileFn? onPickCommentaryFile;

  /// Builder opcional para reemplazar el visor por defecto del panel de comentarios.
  final CommentaryPanelBuilder? commentaryPanelBuilder;

  /// Callback opcional para seleccionar un archivo `.pdf` o `.epub` en tests o escritorio.
  final PickDocumentFileFn? onPickDocumentFile;

  /// Builder opcional para reemplazar el canvas `PdfViewer.file` en tests.
  final PdfViewerCanvasBuilder? pdfCanvasBuilder;

  /// Callback opcional para seleccionar la ruta de exportación de diapositivas `.html`.
  final PickSlideSavePathFn? onPickSlideSavePath;

  const WorkspaceShell({
    super.key,
    this.onPickBibleFile,
    this.onPickCommentaryFile,
    this.commentaryPanelBuilder,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
    this.onPickSlideSavePath,
  });

  @override
  ConsumerState<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends ConsumerState<WorkspaceShell> {
  late final MultiSplitViewController _splitController;
  bool _isSyncingWeightsFromDrag = false;
  bool _isCommandPaletteOpen = false;

  @override
  void initState() {
    super.initState();
    final initialPanels = ref.read(workspacePanelsProvider);
    _splitController = MultiSplitViewController(
      areas: _buildAreas(initialPanels),
    );
  }

  @override
  void dispose() {
    _splitController.dispose();
    super.dispose();
  }

  List<Area> _buildAreas(List<WorkspacePanelConfig> panels) {
    final minFlex = panels.length <= 1
        ? null
        : math.min(0.12, 0.5 / panels.length);

    return [
      for (final panel in panels)
        Area(
          id: panel.id,
          data: panel.id,
          flex: panel.weight > 0 ? panel.weight : 1.0 / panels.length,
          min: minFlex,
        ),
    ];
  }

  bool _shouldRebuildControllerAreas(List<WorkspacePanelConfig> nextPanels) {
    final currentAreas = _splitController.areas;
    if (currentAreas.length != nextPanels.length) {
      return true;
    }

    for (var i = 0; i < nextPanels.length; i++) {
      if (currentAreas[i].id != nextPanels[i].id) {
        return true;
      }
      final currentFlex = currentAreas[i].flex ?? 0;
      if ((currentFlex - nextPanels[i].weight).abs() > 0.005) {
        return true;
      }
    }
    return false;
  }

  void _syncWeightsToProvider() {
    final weightsByPanelId = <String, double>{};
    for (final area in _splitController.areas) {
      final id = area.id;
      final flex = area.flex;
      if (id is String && flex != null && flex.isFinite && flex > 0) {
        weightsByPanelId[id] = flex;
      }
    }
    if (weightsByPanelId.isEmpty) {
      return;
    }

    _isSyncingWeightsFromDrag = true;
    try {
      ref
          .read(workspacePanelsProvider.notifier)
          .updatePanelWeights(weightsByPanelId);
    } finally {
      _isSyncingWeightsFromDrag = false;
    }
  }

  Future<void> _openCommandPalette() async {
    if (_isCommandPaletteOpen || !mounted) {
      return;
    }
    _isCommandPaletteOpen = true;
    try {
      await showCommandPaletteDialog(context);
    } finally {
      _isCommandPaletteOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<List<WorkspacePanelConfig>>(workspacePanelsProvider, (
      previous,
      next,
    ) {
      if (_isSyncingWeightsFromDrag) {
        return;
      }
      if (_shouldRebuildControllerAreas(next)) {
        _splitController.areas = _buildAreas(next);
      }
    });

    final colors = context.appColors;
    final panels = ref.watch(workspacePanelsProvider);
    final isPulpitActive = ref.watch(
      pulpitModeProvider.select((s) => s.isActive),
    );
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);
    final panelsNotifier = ref.read(workspacePanelsProvider.notifier);
    final pulpitNotifier = ref.read(pulpitModeProvider.notifier);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f11): () =>
            unawaited(pulpitNotifier.togglePulpitMode()),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.equal, control: true):
            fontNotifier.increase,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          control: true,
          shift: true,
        ): fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.add, control: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.equal, meta: true):
            fontNotifier.increase,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          meta: true,
          shift: true,
        ): fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.add, meta: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.minus, control: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.minus, meta: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.digit0, control: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.numpad0, meta: true):
            fontNotifier.reset,
        const SingleActivator(
          LogicalKeyboardKey.backslash,
          control: true,
        ): () =>
            panelsNotifier.addPanel(WorkspacePanelType.bible),
        const SingleActivator(LogicalKeyboardKey.backslash, meta: true): () =>
            panelsNotifier.addPanel(WorkspacePanelType.bible),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: colors.bgCanvas,
          body: Stack(
            children: [
              ExcludeFocus(
                excluding: isPulpitActive,
                child: IgnorePointer(
                  ignoring: isPulpitActive,
                  child: Column(
                    children: [
                      _WorkspaceTopBar(
                        onOpenCommandPalette: _openCommandPalette,
                      ),
                      Expanded(
                        child: MultiSplitViewTheme(
                          data: MultiSplitViewThemeData(
                            dividerThickness: 1.0,
                            dividerHandleBuffer: 3.0,
                            dividerPainter: DividerPainters.background(
                              color: colors.borderSubtle,
                              highlightedColor: colors.accentNeutral,
                              animationEnabled: false,
                            ),
                          ),
                          child: MultiSplitView(
                            axis: Axis.horizontal,
                            controller: _splitController,
                            onDividerDragEnd: (_) => _syncWeightsToProvider(),
                            builder: (context, area) {
                              final panelId = area.data as String;
                              return _WorkspacePanelContainer(
                                key: ValueKey('workspace_panel_$panelId'),
                                panelId: panelId,
                                canClose: panels.length > 1,
                                onPickBibleFile: widget.onPickBibleFile,
                                onPickCommentaryFile:
                                    widget.onPickCommentaryFile,
                                commentaryPanelBuilder:
                                    widget.commentaryPanelBuilder,
                                onPickDocumentFile: widget.onPickDocumentFile,
                                pdfCanvasBuilder: widget.pdfCanvasBuilder,
                                onPickSlideSavePath: widget.onPickSlideSavePath,
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (isPulpitActive)
                Positioned.fill(
                  child: PulpitModeView(
                    onPickSlideSavePath: widget.onPickSlideSavePath,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTopBar extends ConsumerWidget {
  final VoidCallback onOpenCommandPalette;

  const _WorkspaceTopBar({required this.onOpenCommandPalette});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final themeMode = ref.watch(themeModeProvider);
    final isDark = themeMode == ThemeMode.dark;
    final fontSize = ref.watch(readingFontSizeProvider);
    final panelCount = ref.watch(
      workspacePanelsProvider.select((panels) => panels.length),
    );

    final canDecreaseFont = fontSize > ReadingFontSizeNotifier.minSize;
    final canIncreaseFont = fontSize < ReadingFontSizeNotifier.maxSize;
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);
    final panelsNotifier = ref.read(workspacePanelsProvider.notifier);

    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'Sela',
            style: textTheme.titleMedium?.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: Text(
              panelCount == 1 ? '1 panel' : '$panelCount paneles',
              style: textTheme.labelSmall?.copyWith(
                color: colors.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _TopBarCommandPaletteButton(onPressed: onOpenCommandPalette),
                _TopBarActionButton(
                  key: const ValueKey('workspace_module_store_button'),
                  tooltip: 'Gestor de descargas de módulos y repositorios',
                  icon: Icons.download_outlined,
                  label: 'Módulos',
                  onPressed: () => showModuleStoreDialog(context),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_bible_button'),
                  tooltip: 'Agregar panel de Biblia paralela (Ctrl+\\)',
                  icon: Icons.add,
                  label: 'Biblia',
                  onPressed: () =>
                      panelsNotifier.addPanel(WorkspacePanelType.bible),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_commentary_button'),
                  tooltip: 'Agregar panel de Comentarios',
                  icon: Icons.add,
                  label: 'Comentarios',
                  onPressed: () =>
                      panelsNotifier.addPanel(WorkspacePanelType.commentary),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_notes_button'),
                  tooltip: 'Abrir panel de Notas y Sermones',
                  icon: Icons.add,
                  label: 'Notas',
                  onPressed: () => panelsNotifier.openOrFocusNotesPanel(),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_library_button'),
                  tooltip: 'Abrir panel de Biblioteca (PDF / EPUB)',
                  icon: Icons.add,
                  label: 'Biblioteca',
                  onPressed: () => panelsNotifier.openOrFocusLibraryPanel(),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_sabbath_school_button'),
                  tooltip: 'Abrir panel de Escuela Sabática',
                  icon: Icons.add,
                  label: 'Esc. Sabática',
                  onPressed: () =>
                      panelsNotifier.openOrFocusSabbathSchoolPanel(),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_pulpit_mode_button'),
                  tooltip: 'Modo Púlpito (F11)',
                  icon: Icons.present_to_all_outlined,
                  label: 'Púlpito',
                  onPressed: () => unawaited(
                    ref.read(pulpitModeProvider.notifier).enterPulpitMode(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _WorkspaceFontSizeGroup(
            canDecrease: canDecreaseFont,
            canIncrease: canIncreaseFont,
            onDecrease: fontNotifier.decrease,
            onIncrease: fontNotifier.increase,
          ),
          const SizedBox(width: 8),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: colors.bgSurface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: IconButton(
              key: const ValueKey('workspace_theme_toggle_button'),
              tooltip: isDark ? 'Modo claro' : 'Modo oscuro',
              onPressed: () => ref.read(themeModeProvider.notifier).toggle(),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              iconSize: 16,
              color: colors.textPrimary,
              icon: Icon(
                isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBarCommandPaletteButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _TopBarCommandPaletteButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: 'Buscar o ir a cita bíblica (Ctrl+K)',
      child: SizedBox(
        height: 30,
        child: OutlinedButton(
          key: const ValueKey('workspace_command_palette_button'),
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            elevation: 0,
            backgroundColor: colors.bgSurface,
            foregroundColor: colors.textPrimary,
            side: BorderSide(color: colors.borderSubtle, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 30),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: 14, color: colors.textSecondary),
              const SizedBox(width: 6),
              Text(
                'Buscar',
                style: textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.bgElevated,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: Text(
                  'Ctrl+K',
                  style: textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBarActionButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _TopBarActionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: 30,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            elevation: 0,
            backgroundColor: colors.bgSurface,
            foregroundColor: colors.textPrimary,
            side: BorderSide(color: colors.borderSubtle, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 7),
            minimumSize: const Size(0, 30),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: colors.textSecondary),
              const SizedBox(width: 4),
              Text(label),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceFontSizeGroup extends StatelessWidget {
  final bool canDecrease;
  final bool canIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  const _WorkspaceFontSizeGroup({
    required this.canDecrease,
    required this.canIncrease,
    required this.onDecrease,
    required this.onIncrease,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(32, 28),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: const RoundedRectangleBorder(),
      foregroundColor: colors.textPrimary,
      disabledForegroundColor: colors.textSecondary.withValues(alpha: 0.4),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'Reducir tamaño de fuente (Ctrl+-)',
            child: TextButton(
              onPressed: canDecrease ? onDecrease : null,
              style: buttonStyle,
              child: const Text('A-'),
            ),
          ),
          Container(width: 1, height: 16, color: colors.borderSubtle),
          Tooltip(
            message: 'Aumentar tamaño de fuente (Ctrl++)',
            child: TextButton(
              onPressed: canIncrease ? onIncrease : null,
              style: buttonStyle,
              child: const Text('A+'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkspacePanelContainer extends ConsumerWidget {
  final String panelId;
  final bool canClose;
  final PickBibleFileFn? onPickBibleFile;
  final PickCommentaryFileFn? onPickCommentaryFile;
  final CommentaryPanelBuilder? commentaryPanelBuilder;
  final PickDocumentFileFn? onPickDocumentFile;
  final PdfViewerCanvasBuilder? pdfCanvasBuilder;
  final PickSlideSavePathFn? onPickSlideSavePath;

  const _WorkspacePanelContainer({
    super.key,
    required this.panelId,
    required this.canClose,
    this.onPickBibleFile,
    this.onPickCommentaryFile,
    this.commentaryPanelBuilder,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
    this.onPickSlideSavePath,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final panel = ref.watch(workspacePanelByIdProvider(panelId));
    if (panel == null) {
      return const SizedBox.shrink();
    }

    final colors = context.appColors;

    return ColoredBox(
      color: colors.bgCanvas,
      child: Column(
        children: [
          _WorkspacePanelHeader(panel: panel, canClose: canClose),
          Expanded(
            child: switch (panel.type) {
              WorkspacePanelType.bible => BibleReaderView(
                panelId: panel.id,
                onPickBibleFile: onPickBibleFile,
              ),
              WorkspacePanelType.commentary =>
                commentaryPanelBuilder != null
                    ? commentaryPanelBuilder!(
                        context,
                        panel.id,
                        panel.linkSetId,
                      )
                    : CommentaryPanelView(
                        panelId: panel.id,
                        linkSetId: panel.linkSetId,
                        onPickCommentaryFile: onPickCommentaryFile,
                      ),
              WorkspacePanelType.notes => SermonEditorPanel(
                panelId: panel.id,
                linkSetId: panel.linkSetId,
                onPickSlideSavePath: onPickSlideSavePath,
              ),
              WorkspacePanelType.library => LibraryPanelView(
                panelId: panel.id,
                linkSetId: panel.linkSetId,
                onPickDocumentFile: onPickDocumentFile,
                pdfCanvasBuilder: pdfCanvasBuilder,
              ),
              WorkspacePanelType.sabbathSchool => SabbathSchoolPanel(
                panelId: panel.id,
                linkSetId: panel.linkSetId,
              ),
            },
          ),
        ],
      ),
    );
  }
}

class _WorkspacePanelHeader extends ConsumerWidget {
  final WorkspacePanelConfig panel;
  final bool canClose;

  const _WorkspacePanelHeader({required this.panel, required this.canClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    String? moduleShortName;
    if (panel.type == WorkspacePanelType.bible) {
      final effectiveModuleId = ref.watch(
        panelEffectiveModuleIdProvider(panel.id),
      );
      final modules =
          ref.watch(bibleModulesProvider).valueOrNull ??
          const <ModuleSummary>[];
      for (final module in modules) {
        if (module.id == effectiveModuleId) {
          moduleShortName = module.shortName;
          break;
        }
      }
    } else if (panel.type == WorkspacePanelType.library) {
      final effectiveModuleId = ref.watch(
        panelEffectiveLibraryModuleIdProvider(panel.id),
      );
      final modules =
          ref.watch(libraryModulesProvider).valueOrNull ??
          const <ModuleSummary>[];
      for (final module in modules) {
        if (module.id == effectiveModuleId) {
          moduleShortName = module.shortName;
          break;
        }
      }
    }

    final title = moduleShortName != null
        ? '${panel.type.defaultTitle} · $moduleShortName'
        : panel.type.defaultTitle;

    final icon = switch (panel.type) {
      WorkspacePanelType.bible => Icons.menu_book_outlined,
      WorkspacePanelType.commentary => Icons.comment_outlined,
      WorkspacePanelType.notes => Icons.edit_note_outlined,
      WorkspacePanelType.library => Icons.local_library_outlined,
      WorkspacePanelType.sabbathSchool => Icons.auto_stories_outlined,
    };

    return Container(
      height: 36,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 14, color: colors.textSecondary),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _LinkSetBadgeMenu(panelId: panel.id, currentLinkSet: panel.linkSetId),
          if (canClose) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: 'Cerrar panel',
              child: InkWell(
                key: ValueKey('panel_close_button_${panel.id}'),
                borderRadius: BorderRadius.circular(4),
                onTap: () => ref
                    .read(workspacePanelsProvider.notifier)
                    .removePanel(panel.id),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkSetBadgeMenu extends ConsumerWidget {
  final String panelId;
  final LinkSetId currentLinkSet;

  const _LinkSetBadgeMenu({
    required this.panelId,
    required this.currentLinkSet,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return PopupMenuButton<LinkSetId>(
      key: ValueKey('panel_link_set_badge_$panelId'),
      tooltip: 'Enlace de panel: ${currentLinkSet.displayLabel}',
      initialValue: currentLinkSet,
      padding: EdgeInsets.zero,
      elevation: 0,
      onSelected: (selected) {
        ref
            .read(workspacePanelsProvider.notifier)
            .setPanelLinkSet(panelId, selected);
      },
      itemBuilder: (context) => [
        for (final linkSet in LinkSetId.values)
          PopupMenuItem<LinkSetId>(
            value: linkSet,
            height: 36,
            child: Row(
              children: [
                _LinkSetCircleBadge(linkSetId: linkSet),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    linkSet.displayLabel,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: linkSet == currentLinkSet
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (linkSet == currentLinkSet)
                  Icon(Icons.check, size: 15, color: colors.accentNeutral),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: _LinkSetCircleBadge(linkSetId: currentLinkSet),
      ),
    );
  }
}

class _LinkSetCircleBadge extends StatelessWidget {
  final LinkSetId linkSetId;

  const _LinkSetCircleBadge({required this.linkSetId});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isLinked = linkSetId.isLinked;

    final backgroundColor = switch (linkSetId) {
      LinkSetId.none => colors.bgElevated,
      LinkSetId.a => colors.accentNeutral,
      LinkSetId.b => colors.textSecondary,
      LinkSetId.c => colors.bgSurface,
    };

    final foregroundColor = switch (linkSetId) {
      LinkSetId.none => colors.textSecondary,
      LinkSetId.a => isDark ? colors.bgCanvas : colors.bgSurface,
      LinkSetId.b => isDark ? colors.bgCanvas : colors.bgSurface,
      LinkSetId.c => colors.textPrimary,
    };

    final borderColor = switch (linkSetId) {
      LinkSetId.c => colors.accentNeutral,
      _ => isLinked ? backgroundColor : colors.borderSubtle,
    };

    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backgroundColor,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Text(
        linkSetId.badgeLabel,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 10,
          height: 1.0,
          fontWeight: FontWeight.w600,
          color: foregroundColor,
        ),
      ),
    );
  }
}
