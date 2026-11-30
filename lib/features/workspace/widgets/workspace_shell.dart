import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:multi_split_view/multi_split_view.dart';

import '../../../l10n/l10n.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../../bible_reader/widgets/bible_reader_view.dart';
import '../../commentary/widgets/commentary_panel_view.dart';
import '../../favorites/widgets/favorites_and_highlights_view.dart';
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
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/settings_view.dart';
import '../providers/workspace_providers.dart';

/// Builder inyectable para el panel de comentarios.
typedef CommentaryPanelBuilder = Widget Function(
  BuildContext context,
  String panelId,
  LinkSetId linkSetId,
);

/// Secciones principales visibles desde el [NavigationRail] de Sela.
enum WorkspaceSection { study, bookmarks, dictionary, settings }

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

  /// Builder opcional para inyectar la vista de Configuración completa.
  final WidgetBuilder? settingsViewBuilder;

  const WorkspaceShell({
    super.key,
    this.onPickBibleFile,
    this.onPickCommentaryFile,
    this.commentaryPanelBuilder,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
    this.onPickSlideSavePath,
    this.settingsViewBuilder,
  });

  @override
  ConsumerState<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends ConsumerState<WorkspaceShell> {
  late final MultiSplitViewController _splitController;
  final FocusNode _workspaceFocusNode = FocusNode(
    debugLabel: 'WorkspaceShellBody',
  );
  bool _isSyncingWeightsFromDrag = false;
  bool _isCommandPaletteOpen = false;
  bool _isRailExpanded = false;
  WorkspaceSection _activeSection = WorkspaceSection.study;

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
    _workspaceFocusNode.dispose();
    _splitController.dispose();
    super.dispose();
  }

  bool _clearSelectedVerses() {
    var clearedAny = false;

    for (final linkSetId in const <LinkSetId>[
      LinkSetId.a,
      LinkSetId.b,
      LinkSetId.c,
    ]) {
      final reference = ref.read(linkSetProvider(linkSetId));
      if (reference.selectedVerse != null) {
        ref.read(linkSetProvider(linkSetId).notifier).clearVerseSelection();
        clearedAny = true;
      }
    }

    final panels = ref.read(workspacePanelsProvider);
    for (final panel in panels) {
      if (panel.type == WorkspacePanelType.bible && !panel.linkSetId.isLinked) {
        final localRef = ref.read(panelLocalReferenceProvider(panel.id));
        if (localRef.selectedVerse != null) {
          ref
              .read(panelLocalReferenceProvider(panel.id).notifier)
              .clearVerseSelection();
          clearedAny = true;
        }
      }
    }

    if (ref.read(activeBiblePositionProvider).selectedVerse != null) {
      ref.read(activeBiblePositionProvider.notifier).clearVerseSelection();
      clearedAny = true;
    }

    return clearedAny;
  }

  KeyEventResult _handleWorkspaceKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_activeSection != WorkspaceSection.study) {
      return KeyEventResult.ignored;
    }
    final isPulpitActive = ref.read(pulpitModeProvider).isActive;
    if (isPulpitActive || _isCommandPaletteOpen) {
      return KeyEventResult.ignored;
    }
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    if (isTextInputFocused()) {
      return KeyEventResult.ignored;
    }
    if (_clearSelectedVerses()) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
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

  void _selectSection(WorkspaceSection section) {
    if (_activeSection == section) {
      return;
    }
    setState(() => _activeSection = section);
  }

  int get _railSelectedIndex => switch (_activeSection) {
    WorkspaceSection.study => 0,
    WorkspaceSection.bookmarks => 1,
    WorkspaceSection.dictionary => 3,
    WorkspaceSection.settings => 6,
  };

  void _onRailDestinationSelected(int index) {
    final panelsNotifier = ref.read(workspacePanelsProvider.notifier);
    switch (index) {
      case 0:
        _selectSection(WorkspaceSection.study);
      case 1:
        _selectSection(WorkspaceSection.bookmarks);
      case 2:
        panelsNotifier.openOrFocusNotesPanel();
        _selectSection(WorkspaceSection.study);
      case 3:
        _selectSection(WorkspaceSection.dictionary);
      case 4:
        panelsNotifier.openOrFocusSabbathSchoolPanel();
        _selectSection(WorkspaceSection.study);
      case 5:
        unawaited(showModuleStoreDialog(context));
      case 6:
        _selectSection(WorkspaceSection.settings);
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
    ref.listen<bool>(pulpitModeProvider.select((s) => s.isActive), (
      previous,
      next,
    ) {
      if (previous == true && !next) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_workspaceFocusNode.hasFocus) {
            _workspaceFocusNode.requestFocus();
          }
        });
      }
    });

    final colorScheme = Theme.of(context).colorScheme;
    final panels = ref.watch(workspacePanelsProvider);
    final isPulpitActive = ref.watch(
      pulpitModeProvider.select((s) => s.isActive),
    );
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final panelsNotifier = ref.read(workspacePanelsProvider.notifier);
    final pulpitNotifier = ref.read(pulpitModeProvider.notifier);

    void increaseFontAndPersist() {
      fontNotifier.increase();
      unawaited(
        settingsNotifier.setFontSize(
          ref.read(readingFontSizeProvider),
          syncReadingProvider: false,
        ),
      );
    }

    void decreaseFontAndPersist() {
      fontNotifier.decrease();
      unawaited(
        settingsNotifier.setFontSize(
          ref.read(readingFontSizeProvider),
          syncReadingProvider: false,
        ),
      );
    }

    void resetFontAndPersist() {
      fontNotifier.reset();
      unawaited(
        settingsNotifier.setFontSize(
          ref.read(readingFontSizeProvider),
          syncReadingProvider: false,
        ),
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f11): () =>
            unawaited(pulpitNotifier.togglePulpitMode()),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.equal, control: true):
            increaseFontAndPersist,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          control: true,
          shift: true,
        ): increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.add, control: true):
            increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
            increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.equal, meta: true):
            increaseFontAndPersist,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          meta: true,
          shift: true,
        ): increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.add, meta: true):
            increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true):
            increaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.minus, control: true):
            decreaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            decreaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.minus, meta: true):
            decreaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
            decreaseFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.digit0, control: true):
            resetFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
            resetFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            resetFontAndPersist,
        const SingleActivator(LogicalKeyboardKey.numpad0, meta: true):
            resetFontAndPersist,
        const SingleActivator(
          LogicalKeyboardKey.backslash,
          control: true,
        ): () =>
            panelsNotifier.addPanel(WorkspacePanelType.bible),
        const SingleActivator(LogicalKeyboardKey.backslash, meta: true): () =>
            panelsNotifier.addPanel(WorkspacePanelType.bible),
      },
      child: Scaffold(
        backgroundColor: colorScheme.surfaceContainer,
        body: Stack(
          children: [
            ExcludeFocus(
              excluding: isPulpitActive,
              child: Focus(
                focusNode: _workspaceFocusNode,
                autofocus: true,
                onKeyEvent: _handleWorkspaceKeyEvent,
                child: IgnorePointer(
                  ignoring: isPulpitActive,
                  child: Column(
                    children: [
                      _WorkspaceTopBar(
                        onOpenCommandPalette: _openCommandPalette,
                        onEnsureStudySection: () =>
                            _selectSection(WorkspaceSection.study),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            _WorkspaceNavigationRail(
                              isExpanded: _isRailExpanded,
                              selectedIndex: _railSelectedIndex,
                              onToggleExpand: () => setState(
                                () => _isRailExpanded = !_isRailExpanded,
                              ),
                              onDestinationSelected: _onRailDestinationSelected,
                            ),
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: colorScheme.outlineVariant,
                            ),
                            Expanded(child: _buildSectionBody(context, panels)),
                          ],
                        ),
                      ),
                    ],
                  ),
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
    );
  }

  Widget _buildSectionBody(
    BuildContext context,
    List<WorkspacePanelConfig> panels,
  ) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return switch (_activeSection) {
      WorkspaceSection.study => MultiSplitViewTheme(
        data: MultiSplitViewThemeData(
          dividerThickness: 1.0,
          dividerHandleBuffer: 3.0,
          dividerPainter: DividerPainters.background(
            color: colorScheme.outlineVariant,
            highlightedColor: colorScheme.primary,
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
              onPickCommentaryFile: widget.onPickCommentaryFile,
              commentaryPanelBuilder: widget.commentaryPanelBuilder,
              onPickDocumentFile: widget.onPickDocumentFile,
              pdfCanvasBuilder: widget.pdfCanvasBuilder,
              onPickSlideSavePath: widget.onPickSlideSavePath,
            );
          },
        ),
      ),
      WorkspaceSection.bookmarks => FavoritesAndHighlightsView(
        onBackToStudy: () => _selectSection(WorkspaceSection.study),
        onOpenAsPanel: () {
          ref
              .read(workspacePanelsProvider.notifier)
              .openOrFocusBookmarksPanel();
          _selectSection(WorkspaceSection.study);
        },
      ),
      WorkspaceSection.dictionary => _WorkspacePlaceholderView(
        key: const ValueKey('workspace_dictionary_placeholder'),
        icon: Icons.find_in_page_outlined,
        title: l10n.dictionaryPlaceholderTitle,
        subtitle: l10n.dictionaryPlaceholderSubtitle,
        badgeText: l10n.dictionaryPlaceholderBadge,
        onBackToStudy: () => _selectSection(WorkspaceSection.study),
      ),
      WorkspaceSection.settings =>
        widget.settingsViewBuilder != null
            ? widget.settingsViewBuilder!(context)
            : const SettingsView(),
    };
  }
}

class _WorkspaceNavigationRail extends StatelessWidget {
  final bool isExpanded;
  final int selectedIndex;
  final VoidCallback onToggleExpand;
  final ValueChanged<int> onDestinationSelected;

  const _WorkspaceNavigationRail({
    required this.isExpanded,
    required this.selectedIndex,
    required this.onToggleExpand,
    required this.onDestinationSelected,
  });

  NavigationRailDestination _buildDestination({
    required String keyName,
    required IconData icon,
    required IconData selectedIcon,
    required String label,
  }) {
    Widget wrapIcon(IconData iconData) {
      final iconWidget = KeyedSubtree(
        key: ValueKey(keyName),
        child: Icon(iconData, size: 20),
      );
      if (isExpanded) {
        return iconWidget;
      }
      return Tooltip(message: label, child: iconWidget);
    }

    return NavigationRailDestination(
      icon: wrapIcon(icon),
      selectedIcon: wrapIcon(selectedIcon),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return ColoredBox(
      color: colorScheme.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: NavigationRail(
                  key: const ValueKey('workspace_navigation_rail'),
                  extended: isExpanded,
                  minWidth: 64,
                  minExtendedWidth: 196,
                  selectedIndex: selectedIndex,
                  labelType: NavigationRailLabelType.none,
                  backgroundColor: colorScheme.surfaceContainerLow,
                  indicatorColor: colorScheme.secondaryContainer,
                  onDestinationSelected: onDestinationSelected,
                  leading: Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Align(
                      alignment: isExpanded
                          ? Alignment.centerLeft
                          : Alignment.center,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isExpanded ? 12 : 0,
                        ),
                        child: IconButton(
                          key: const ValueKey('workspace_rail_toggle_button'),
                          tooltip: isExpanded
                              ? l10n.railToggleCollapse
                              : l10n.railToggleExpand,
                          onPressed: onToggleExpand,
                          icon: Icon(
                            isExpanded ? Icons.menu_open : Icons.menu,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
                  destinations: [
                    _buildDestination(
                      keyName: 'workspace_nav_study',
                      icon: Icons.menu_book_outlined,
                      selectedIcon: Icons.menu_book,
                      label: l10n.navStudy,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_bookmarks',
                      icon: Icons.bookmarks_outlined,
                      selectedIcon: Icons.bookmarks,
                      label: l10n.navBookmarks,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_sermons',
                      icon: Icons.edit_note_outlined,
                      selectedIcon: Icons.edit_note,
                      label: l10n.navSermons,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_dictionary',
                      icon: Icons.find_in_page_outlined,
                      selectedIcon: Icons.find_in_page,
                      label: l10n.navDictionary,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_sabbath_school',
                      icon: Icons.auto_stories_outlined,
                      selectedIcon: Icons.auto_stories,
                      label: l10n.navSabbathSchool,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_modules',
                      icon: Icons.extension_outlined,
                      selectedIcon: Icons.extension,
                      label: l10n.navModules,
                    ),
                    _buildDestination(
                      keyName: 'workspace_nav_settings',
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings,
                      label: l10n.navSettings,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WorkspaceTopBar extends ConsumerWidget {
  final VoidCallback onOpenCommandPalette;
  final VoidCallback onEnsureStudySection;

  const _WorkspaceTopBar({
    required this.onOpenCommandPalette,
    required this.onEnsureStudySection,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fontSize = ref.watch(readingFontSizeProvider);
    final panelCount = ref.watch(
      workspacePanelsProvider.select((panels) => panels.length),
    );

    final canDecreaseFont = fontSize > ReadingFontSizeNotifier.minSize;
    final canIncreaseFont = fontSize < ReadingFontSizeNotifier.maxSize;
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);
    final panelsNotifier = ref.read(workspacePanelsProvider.notifier);

    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            l10n.appName,
            style: textTheme.titleMedium?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colorScheme.outlineVariant, width: 1),
            ),
            child: Text(
              l10n.workspacePanelCount(panelCount),
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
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
                  tooltip: l10n.modulesTooltip,
                  icon: Icons.download_outlined,
                  label: l10n.modulesAction,
                  onPressed: () => showModuleStoreDialog(context),
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_bible_button'),
                  tooltip: l10n.addBibleTooltip,
                  icon: Icons.add,
                  label: l10n.bibleAction,
                  onPressed: () {
                    panelsNotifier.addPanel(WorkspacePanelType.bible);
                    onEnsureStudySection();
                  },
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_commentary_button'),
                  tooltip: l10n.addCommentaryTooltip,
                  icon: Icons.add,
                  label: l10n.commentariesAction,
                  onPressed: () {
                    panelsNotifier.addPanel(WorkspacePanelType.commentary);
                    onEnsureStudySection();
                  },
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_notes_button'),
                  tooltip: l10n.openNotesTooltip,
                  icon: Icons.add,
                  label: l10n.notesAction,
                  onPressed: () {
                    panelsNotifier.openOrFocusNotesPanel();
                    onEnsureStudySection();
                  },
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_library_button'),
                  tooltip: l10n.openLibraryTooltip,
                  icon: Icons.add,
                  label: l10n.libraryAction,
                  onPressed: () {
                    panelsNotifier.openOrFocusLibraryPanel();
                    onEnsureStudySection();
                  },
                ),
                _TopBarActionButton(
                  key: const ValueKey('workspace_add_sabbath_school_button'),
                  tooltip: l10n.openSabbathSchoolTooltip,
                  icon: Icons.add,
                  label: l10n.sabbathSchoolShortAction,
                  onPressed: () {
                    panelsNotifier.openOrFocusSabbathSchoolPanel();
                    onEnsureStudySection();
                  },
                ),
                _TopBarTonalActionButton(
                  key: const ValueKey('workspace_pulpit_mode_button'),
                  tooltip: l10n.pulpitTooltip,
                  icon: Icons.present_to_all_outlined,
                  label: l10n.pulpitAction,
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
            onDecrease: () {
              fontNotifier.decrease();
              unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .setFontSize(
                      ref.read(readingFontSizeProvider),
                      syncReadingProvider: false,
                    ),
              );
            },
            onIncrease: () {
              fontNotifier.increase();
              unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .setFontSize(
                      ref.read(readingFontSizeProvider),
                      syncReadingProvider: false,
                    ),
              );
            },
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            key: const ValueKey('workspace_theme_toggle_button'),
            tooltip: isDark ? l10n.themeLightMode : l10n.themeDarkMode,
            onPressed: () {
              final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;
              unawaited(
                ref.read(settingsProvider.notifier).setThemeMode(nextMode),
              );
            },
            style: IconButton.styleFrom(
              minimumSize: const Size(32, 32),
              fixedSize: const Size(32, 32),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: colorScheme.outlineVariant, width: 1),
              ),
            ),
            iconSize: 16,
            icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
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
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: l10n.searchTooltip,
      child: SizedBox(
        height: 32,
        child: FilledButton.tonal(
          key: const ValueKey('workspace_command_palette_button'),
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            elevation: 0,
            backgroundColor: colorScheme.surfaceContainerHigh,
            foregroundColor: colorScheme.onSurface,
            side: BorderSide(color: colorScheme.outlineVariant, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: 15, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                l10n.searchAction,
                style: textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    width: 1,
                  ),
                ),
                child: Text(
                  l10n.searchShortcut,
                  style: textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: colorScheme.onSurfaceVariant,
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
    final colorScheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: 32,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            elevation: 0,
            backgroundColor: colorScheme.surface,
            foregroundColor: colorScheme.onSurface,
            side: BorderSide(color: colorScheme.outlineVariant, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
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
              Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(label),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBarTonalActionButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _TopBarTonalActionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: 32,
        child: FilledButton.tonal(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            elevation: 0,
            backgroundColor: colorScheme.secondaryContainer,
            foregroundColor: colorScheme.onSecondaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14),
              const SizedBox(width: 5),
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
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(32, 30),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: const RoundedRectangleBorder(),
      foregroundColor: colorScheme.onSurface,
      disabledForegroundColor: colorScheme.onSurfaceVariant.withValues(
        alpha: 0.4,
      ),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: l10n.fontDecreaseTooltip,
            child: TextButton(
              onPressed: canDecrease ? onDecrease : null,
              style: buttonStyle,
              child: const Text('A-'),
            ),
          ),
          Container(width: 1, height: 18, color: colorScheme.outlineVariant),
          Tooltip(
            message: l10n.fontIncreaseTooltip,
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

    final colorScheme = Theme.of(context).colorScheme;

    return ColoredBox(
      color: colorScheme.surface,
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
              WorkspacePanelType.bookmarks => FavoritesAndHighlightsView(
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
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    String? moduleShortName;
    if (panel.type == WorkspacePanelType.bible) {
      final effectiveModuleId = ref.watch(
        panelEffectiveModuleIdProvider(panel.id),
      );
      final modules =
          ref.watch(bibleModulesProvider).value ?? const <ModuleSummary>[];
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
          ref.watch(libraryModulesProvider).value ?? const <ModuleSummary>[];
      for (final module in modules) {
        if (module.id == effectiveModuleId) {
          moduleShortName = module.shortName;
          break;
        }
      }
    }

    final baseTitle = switch (panel.type) {
      WorkspacePanelType.bible => l10n.panelBibleTitle,
      WorkspacePanelType.commentary => l10n.panelCommentaryTitle,
      WorkspacePanelType.notes => l10n.panelNotesTitle,
      WorkspacePanelType.library => l10n.panelLibraryTitle,
      WorkspacePanelType.sabbathSchool => l10n.panelSabbathSchoolTitle,
      WorkspacePanelType.bookmarks => l10n.panelBookmarksTitle,
    };

    final title = moduleShortName != null
        ? '$baseTitle · $moduleShortName'
        : baseTitle;

    final icon = switch (panel.type) {
      WorkspacePanelType.bible => Icons.menu_book_outlined,
      WorkspacePanelType.commentary => Icons.comment_outlined,
      WorkspacePanelType.notes => Icons.edit_note_outlined,
      WorkspacePanelType.library => Icons.local_library_outlined,
      WorkspacePanelType.sabbathSchool => Icons.auto_stories_outlined,
      WorkspacePanelType.bookmarks => Icons.bookmarks_outlined,
    };

    return Container(
      height: 36,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _LinkSetBadgeMenu(panelId: panel.id, currentLinkSet: panel.linkSetId),
          if (canClose) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: l10n.closePanelTooltip,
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
                    color: colorScheme.onSurfaceVariant,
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

  String _localizedLinkSetLabel(AppLocalizations l10n, LinkSetId linkSet) =>
      switch (linkSet) {
        LinkSetId.none => l10n.linkSetNone,
        LinkSetId.a => l10n.linkSetA,
        LinkSetId.b => l10n.linkSetB,
        LinkSetId.c => l10n.linkSetC,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PopupMenuButton<LinkSetId>(
      key: ValueKey('panel_link_set_badge_$panelId'),
      tooltip: l10n.panelLinkTooltip(
        _localizedLinkSetLabel(l10n, currentLinkSet),
      ),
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
                    _localizedLinkSetLabel(l10n, linkSet),
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: linkSet == currentLinkSet
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (linkSet == currentLinkSet)
                  Icon(Icons.check, size: 15, color: colorScheme.primary),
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
    final colorScheme = Theme.of(context).colorScheme;
    final isLinked = linkSetId.isLinked;

    final backgroundColor = switch (linkSetId) {
      LinkSetId.none => colorScheme.surfaceContainerHigh,
      LinkSetId.a => colorScheme.primary,
      LinkSetId.b => colorScheme.secondary,
      LinkSetId.c => colorScheme.surface,
    };

    final foregroundColor = switch (linkSetId) {
      LinkSetId.none => colorScheme.onSurfaceVariant,
      LinkSetId.a => colorScheme.onPrimary,
      LinkSetId.b => colorScheme.onSecondary,
      LinkSetId.c => colorScheme.primary,
    };

    final borderColor = switch (linkSetId) {
      LinkSetId.c => colorScheme.primary,
      _ => isLinked ? backgroundColor : colorScheme.outlineVariant,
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

class _WorkspacePlaceholderView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String badgeText;
  final VoidCallback onBackToStudy;

  const _WorkspacePlaceholderView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.onBackToStudy,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ColoredBox(
      color: colorScheme.surfaceContainer,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            icon,
                            size: 22,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: textTheme.titleLarge),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: colorScheme.outlineVariant,
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  badgeText,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      subtitle,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.tonalIcon(
                      onPressed: onBackToStudy,
                      icon: const Icon(Icons.arrow_back, size: 16),
                      label: Text(l10n.backToStudy),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
