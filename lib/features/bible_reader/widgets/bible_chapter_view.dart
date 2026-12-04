import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/utils/bible_reference_detector.dart';
import '../../../shared/utils/verse_rich_html_parser.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../shared/widgets/dictionary_lookup_popover.dart';
import '../../../src/rust/api/bible.dart'
    show BookInfo, ModuleSummary, VerseDto;
import '../../../src/rust/api/study.dart' show HighlightCategoryDto;
import '../../commentary/providers/commentary_providers.dart'
    show commentaryModulesProvider, parseBibleRefUriRange;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../favorites/providers/favorites_providers.dart';
import '../../notes_sermons/providers/notes_providers.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/bible_providers.dart';
import '../providers/highlight_providers.dart';
import 'bible_reader_helpers.dart';

/// Builder opcional para renderizar controles contextuales por versículo
/// (ej. selector de subrayado semántico en Prompt 2.5).
typedef BibleVerseAccessoryBuilder = Widget? Function(
  BuildContext context,
  VerseDto verse,
  bool isSelected,
);

/// Vista principal de lectura bíblica por capítulo con tipografía serif.
class BibleChapterView extends ConsumerStatefulWidget {
  /// Identificador opcional del panel en el workspace.
  ///
  /// Cuando es `null`, lee y actualiza [activeBiblePositionProvider].
  final String? panelId;

  /// Callback opcional para seleccionar un archivo `.SQLite3` desde el estado vacío.
  final PickBibleFileFn? onPickBibleFile;

  /// Callback adicional opcional invocado al hacer clic en un versículo.
  final ValueChanged<VerseDto>? onVerseSelected;

  /// Hook opcional para inyectar controles por versículo (ej. subrayado semántico).
  final BibleVerseAccessoryBuilder? verseAccessoryBuilder;

  const BibleChapterView({
    super.key,
    this.panelId,
    this.onPickBibleFile,
    this.onVerseSelected,
    this.verseAccessoryBuilder,
  });

  @override
  ConsumerState<BibleChapterView> createState() => _BibleChapterViewState();
}

class _BibleChapterViewState extends ConsumerState<BibleChapterView>
    with SingleTickerProviderStateMixin {
  static const Duration _scrollSyncDebounceDuration = Duration(
    milliseconds: 180,
  );
  static const Duration _versePulseDuration = Duration(milliseconds: 1200);
  static const Duration _maxPendingPulseAge = Duration(seconds: 3);

  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final FocusNode _focusNode = FocusNode(debugLabel: 'BibleChapterView');
  final Map<int, GlobalKey> _verseKeys = <int, GlobalKey>{};
  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();
  String _selectedText = '';

  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  Timer? _scrollSyncDebounceTimer;
  int _scrollSyncGeneration = 0;
  List<int> _orderedVerseNumbers = const <int>[];
  String? _activeChapterKey;
  int _programmaticScrollCount = 0;

  String? _lastScrolledTargetKey;
  String? _locallyTappedTargetKey;
  String? _lastChapterKey;
  bool _isUpdatingHighlight = false;
  int? _lastHandledPulseTick;
  ({int bookNumber, int chapter, int verse})? _pulsingVerse;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: _versePulseDuration,
    );
    _pulseAnimation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.0,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 18,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 82,
      ),
    ]).animate(_pulseController);
    _pulseController.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _pulsingVerse != null) {
        setState(() => _pulsingVerse = null);
      }
    });
  }

  @override
  void dispose() {
    _cancelScrollSyncTimer();
    _pulseController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _cancelScrollSyncTimer() {
    _scrollSyncDebounceTimer?.cancel();
    _scrollSyncDebounceTimer = null;
    _scrollSyncGeneration += 1;
  }

  void _decrementProgrammaticScrollCount() {
    if (_programmaticScrollCount > 0) {
      _programmaticScrollCount -= 1;
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    if (isTextInputFocused()) {
      return KeyEventResult.ignored;
    }

    final panelId = widget.panelId;
    if (panelId != null) {
      final reference = ref.read(panelReferenceProvider(panelId));
      if (reference.selectedVerse == null) {
        return KeyEventResult.ignored;
      }
      _locallyTappedTargetKey = null;
      ref
          .read(panelNavigationControllerProvider(panelId))
          .clearVerseSelection();
      return KeyEventResult.handled;
    }

    final position = ref.read(activeBiblePositionProvider);
    if (position.selectedVerse == null) {
      return KeyEventResult.ignored;
    }
    _locallyTappedTargetKey = null;
    ref.read(activeBiblePositionProvider.notifier).clearVerseSelection();
    return KeyEventResult.handled;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (_programmaticScrollCount > 0 ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is! ScrollUpdateNotification &&
        notification is! ScrollEndNotification) {
      return false;
    }
    if (!ref.read(settingsProvider).commentaryScrollSync) {
      _cancelScrollSyncTimer();
      return false;
    }

    final expectedChapterKey = _activeChapterKey;
    if (expectedChapterKey == null || _orderedVerseNumbers.isEmpty) {
      return false;
    }

    _scrollSyncDebounceTimer?.cancel();
    final generation = ++_scrollSyncGeneration;
    _scrollSyncDebounceTimer = Timer(_scrollSyncDebounceDuration, () {
      _scrollSyncDebounceTimer = null;
      if (!mounted || generation != _scrollSyncGeneration) {
        return;
      }
      if (WidgetsBinding.instance.hasScheduledFrame) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || generation != _scrollSyncGeneration) {
            return;
          }
          _publishViewportVerseForChapter(expectedChapterKey);
        });
      } else {
        _publishViewportVerseForChapter(expectedChapterKey);
      }
    });
    return false;
  }

  bool _isKeptAliveOffscreen(RenderObject obj, RenderObject viewportObject) {
    RenderObject? current = obj;
    while (current != null && current != viewportObject) {
      final parentData = current.parentData;
      if (parentData is SliverMultiBoxAdaptorParentData &&
          parentData.keptAlive) {
        return true;
      }
      current = current.parent;
    }
    return false;
  }

  int? _detectTopVisibleVerse() {
    if (_orderedVerseNumbers.isEmpty) {
      return null;
    }
    if (_scrollController.hasClients && _scrollController.offset <= 0.5) {
      return _orderedVerseNumbers.first;
    }

    final viewportObject = _viewportKey.currentContext?.findRenderObject();
    if (viewportObject is! RenderBox ||
        !viewportObject.hasSize ||
        !viewportObject.attached) {
      return null;
    }

    final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObject.size.height;
    final thresholdTop = viewportTop + 8.0;

    int? lastAboveViewport;
    for (final verseNumber in _orderedVerseNumbers) {
      final verseObject = _verseKeys[verseNumber]?.currentContext
          ?.findRenderObject();
      if (verseObject is! RenderBox ||
          !verseObject.hasSize ||
          !verseObject.attached ||
          _isKeptAliveOffscreen(verseObject, viewportObject)) {
        continue;
      }
      final transform = verseObject.getTransformTo(viewportObject);
      if (transform.isZero()) {
        continue;
      }
      final top = verseObject.localToGlobal(Offset.zero).dy;
      final bottom = top + verseObject.size.height;

      if (bottom > thresholdTop && top < viewportBottom) {
        return verseNumber;
      }
      if (bottom <= thresholdTop) {
        lastAboveViewport = verseNumber;
      }
    }

    return lastAboveViewport ?? _orderedVerseNumbers.first;
  }

  void _publishViewportVerseForChapter(String expectedChapterKey) {
    if (!mounted) {
      return;
    }
    if (!ref.read(settingsProvider).commentaryScrollSync) {
      return;
    }
    if (_activeChapterKey != expectedChapterKey) {
      return;
    }

    final detectedVerse = _detectTopVisibleVerse();
    if (detectedVerse == null) {
      return;
    }

    final panelId = widget.panelId;
    if (panelId != null) {
      final currentViewportVerse = ref
          .read(panelReferenceProvider(panelId))
          .viewportVerse;
      if (currentViewportVerse == detectedVerse) {
        return;
      }
      ref
          .read(panelNavigationControllerProvider(panelId))
          .setViewportVerse(detectedVerse);
    } else {
      final currentViewportVerse = ref
          .read(activeBiblePositionProvider)
          .viewportVerse;
      if (currentViewportVerse == detectedVerse) {
        return;
      }
      ref
          .read(activeBiblePositionProvider.notifier)
          .setViewportVerse(detectedVerse);
    }
  }

  void _maybeTriggerPendingPulse({
    required VersePulseTarget? pulse,
    required LinkSetId? panelLinkSetId,
    required int activeBookNumber,
    required int activeChapter,
    required bool versesReady,
  }) {
    if (pulse == null || !versesReady) {
      return;
    }
    if (pulse.tick == _lastHandledPulseTick) {
      return;
    }
    if (pulse.linkSetId != null) {
      if (!pulse.linkSetId!.isLinked || panelLinkSetId != pulse.linkSetId) {
        return;
      }
    } else if (panelLinkSetId != null) {
      return;
    }
    if (pulse.bookNumber != activeBookNumber ||
        pulse.chapter != activeChapter) {
      return;
    }
    if (DateTime.now().difference(pulse.triggeredAt) > _maxPendingPulseAge) {
      _lastHandledPulseTick = pulse.tick;
      return;
    }
    _lastHandledPulseTick = pulse.tick;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _pulsingVerse = (
          bookNumber: pulse.bookNumber,
          chapter: pulse.chapter,
          verse: pulse.verse,
        );
      });
      _pulseController.forward(from: 0.0);
    });
  }

  Future<void> _handleSelectHighlightCategory(
    VerseDto verse,
    HighlightCategoryDto category,
  ) async {
    if (_isUpdatingHighlight) {
      return;
    }
    setState(() => _isUpdatingHighlight = true);
    try {
      final controller = ref.read(highlightControllerProvider);
      final currentCategory =
          (verse.highlightCategoryId ?? verse.highlightCategory)
              ?.trim()
              .toLowerCase();
      if (currentCategory == category.id.trim().toLowerCase()) {
        await controller.clearHighlight(
          bookNumber: verse.bookNumber,
          chapter: verse.chapter,
          verse: verse.verse,
        );
      } else {
        await controller.applyCategoryHighlight(
          bookNumber: verse.bookNumber,
          chapter: verse.chapter,
          verse: verse.verse,
          category: category,
        );
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      final l10n = context.l10n;
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: l10n.highlightUpdateErrorFallback,
        ),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _isUpdatingHighlight = false);
      }
    }
  }

  Future<void> _handleToggleFavorite(VerseDto verse) async {
    if (_isUpdatingHighlight) {
      return;
    }
    setState(() => _isUpdatingHighlight = true);
    try {
      await ref
          .read(highlightControllerProvider)
          .toggleFavorite(
            bookNumber: verse.bookNumber,
            chapter: verse.chapter,
            verse: verse.verse,
          );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final l10n = context.l10n;
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: l10n.favoriteUpdateErrorFallback,
        ),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _isUpdatingHighlight = false);
      }
    }
  }

  Future<void> _handleClearHighlight(VerseDto verse) async {
    if (_isUpdatingHighlight) {
      return;
    }
    setState(() => _isUpdatingHighlight = true);
    try {
      await ref
          .read(highlightControllerProvider)
          .clearHighlight(
            bookNumber: verse.bookNumber,
            chapter: verse.chapter,
            verse: verse.verse,
          );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final l10n = context.l10n;
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: l10n.highlightRemoveErrorFallback,
        ),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _isUpdatingHighlight = false);
      }
    }
  }

  Future<void> _copyVersePlainText({
    required VerseDto verse,
    required String referenceLabel,
  }) async {
    await Clipboard.setData(ClipboardData(text: verse.plainText.trim()));
    if (!mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: context.l10n.bibleVerseTextCopied(referenceLabel),
    );
  }

  Future<void> _handleCreateLinkedNote({
    required VerseDto verse,
    required String referenceLabel,
    required String moduleShortName,
    required LinkSetId? panelLinkSetId,
  }) async {
    try {
      await ref
          .read(noteEditorControllerProvider.notifier)
          .createNoteForVerse(
            bookNumber: verse.bookNumber,
            chapter: verse.chapter,
            verse: verse.verse,
            referenceLabel: referenceLabel,
            verseText: verse.plainText,
            moduleShortName: moduleShortName,
          );
      final targetLinkSet = resolveTargetBibleLinkSet(
        ref,
        sourceLinkSetId: panelLinkSetId,
        panelId: widget.panelId,
      );
      ref
          .read(workspacePanelsProvider.notifier)
          .openOrFocusNotesPanel(linkSetId: targetLinkSet);
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: context.l10n.bibleLinkedNoteCreated(referenceLabel),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: context.l10n.bibleLinkedNoteError,
        ),
        isError: true,
      );
    }
  }

  DetectedWordTarget? _resolveWordTargetForVerse({
    required VerseDto verse,
    required DetectedWordTarget? cursorWord,
  }) {
    final selected = _selectedText.trim();
    if (selected.isNotEmpty) {
      final selectedTarget = buildWordTargetFromRaw(selected);
      if (selectedTarget != null) {
        final lowerSelected = selected.toLowerCase();
        final parsedRich = parseVerseRichHtml(
          richHtml: verse.richHtml,
          fallbackPlainText: verse.plainText,
        );
        final matchesVerse =
            verse.plainText.toLowerCase().contains(lowerSelected) ||
            parsedRich.renderedText.toLowerCase().contains(lowerSelected);
        if (matchesVerse) {
          return selectedTarget;
        }
      }
    }
    return cursorWord;
  }

  Future<void> _handleVerseSecondaryTapDown({
    required TapDownDetails details,
    required VerseDto verse,
    required DetectedWordTarget? cursorWord,
    required List<HighlightCategoryDto> categories,
    required List<ModuleSummary> bibleModules,
    required ModuleSummary activeModule,
    required BookInfo? currentBook,
    required LinkSetId? panelLinkSetId,
  }) async {
    _selectionContextGuard.suppressOnce();

    final wordTarget = _resolveWordTargetForVerse(
      verse: verse,
      cursorWord: cursorWord,
    );

    final referenceLabel = formatBibleReferenceLabel(
      bookNumber: verse.bookNumber,
      chapter: verse.chapter,
      verseStart: verse.verse,
      fallbackLabel: currentBook != null
          ? '${currentBook.longName} ${verse.chapter}:${verse.verse}'
          : null,
    );

    List<ModuleSummary> commentaryModules;
    final cachedCommentaries = ref.read(commentaryModulesProvider).value;
    if (cachedCommentaries != null) {
      commentaryModules = cachedCommentaries;
    } else {
      try {
        commentaryModules = await ref
            .read(bibleBridgeProvider)
            .listModules(moduleType: 'commentary');
      } on Object {
        commentaryModules = const <ModuleSummary>[];
      }
    }

    if (!mounted) {
      return;
    }

    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final activeHighlightKey =
        (verse.highlightCategoryId ?? verse.highlightCategory)
            ?.trim()
            .toLowerCase();
    final hasHighlight =
        activeHighlightKey != null && activeHighlightKey.isNotEmpty;

    showSelaContextMenu(
      context: context,
      globalPosition: details.globalPosition,
      menuAnchorKey: ValueKey('bible_verse_context_menu_${verse.verse}'),
      menuChildren: [
        MenuItemButton(
          key: ValueKey('verse_menu_lookup_dictionary_${verse.verse}'),
          leadingIcon: const Icon(Icons.manage_search_outlined, size: 17),
          onPressed: wordTarget == null
              ? null
              : () => unawaited(
                  openDictionaryLookup(
                    context: context,
                    ref: ref,
                    query: wordTarget.normalizedQuery,
                    anchorPosition: details.globalPosition,
                    sourceLinkSetId: panelLinkSetId,
                    panelId: widget.panelId,
                  ),
                ),
          child: Text(
            wordTarget == null
                ? l10n.verseMenuLookupDictionary
                : l10n.verseMenuLookupWordDictionary(wordTarget.displayWord),
          ),
        ),
        MenuItemButton(
          key: ValueKey('verse_menu_toggle_favorite_${verse.verse}'),
          leadingIcon: Icon(
            verse.isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 17,
            color: verse.isFavorite ? colorScheme.primary : null,
          ),
          onPressed: () => unawaited(_handleToggleFavorite(verse)),
          child: Text(
            verse.isFavorite
                ? l10n.verseMenuRemoveFavorite
                : l10n.verseMenuAddFavorite,
          ),
        ),
        SubmenuButton(
          key: ValueKey('verse_menu_highlight_submenu_${verse.verse}'),
          leadingIcon: const Icon(Icons.border_color_outlined, size: 17),
          menuChildren: [
            for (final category in categories)
              MenuItemButton(
                key: ValueKey(
                  'verse_menu_highlight_cat_${verse.verse}_${category.id}',
                ),
                leadingIcon: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color:
                        parseHighlightColorHex(category.colorHex) ??
                        colorScheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colorScheme.outlineVariant,
                      width: 0.75,
                    ),
                  ),
                ),
                trailingIcon:
                    activeHighlightKey == category.id.trim().toLowerCase()
                    ? Icon(Icons.check, size: 16, color: colorScheme.primary)
                    : null,
                onPressed: () =>
                    unawaited(_handleSelectHighlightCategory(verse, category)),
                child: Text(category.name),
              ),
            if (hasHighlight) ...[
              const Divider(height: 1),
              MenuItemButton(
                key: ValueKey('verse_menu_clear_highlight_${verse.verse}'),
                leadingIcon: const Icon(
                  Icons.format_color_reset_outlined,
                  size: 16,
                ),
                onPressed: () => unawaited(_handleClearHighlight(verse)),
                child: Text(l10n.verseMenuClearHighlight),
              ),
            ],
          ],
          child: Text(l10n.verseMenuHighlightWithCategory),
        ),
        const Divider(height: 1),
        buildOpenInCommentarySubmenu(
          l10n: l10n,
          commentaryModules: commentaryModules,
          label: l10n.verseMenuOpenCommentary,
          onSelectCommentary: (commentaryModuleId) {
            openBibleRefInCommentary(
              ref,
              commentaryModuleId: commentaryModuleId,
              bookNumber: verse.bookNumber,
              chapter: verse.chapter,
              verseStart: verse.verse,
              verseEnd: verse.verse,
              normalizedLabel: referenceLabel,
              sourceLinkSetId: panelLinkSetId,
              panelId: widget.panelId,
            );
          },
        ),
        buildOpenInNewBiblePanelSubmenu(
          l10n: l10n,
          bibleModules: bibleModules,
          label: l10n.verseMenuOpenOtherVersion,
          onSelectBible: (module) {
            openBibleRefInNewPanel(
              ref,
              moduleId: module.id,
              bookNumber: verse.bookNumber,
              chapter: verse.chapter,
              verseStart: verse.verse,
              verseEnd: verse.verse,
              normalizedLabel: referenceLabel,
            );
          },
        ),
        MenuItemButton(
          key: ValueKey('verse_menu_create_note_${verse.verse}'),
          leadingIcon: const Icon(Icons.note_add_outlined, size: 17),
          onPressed: () => unawaited(
            _handleCreateLinkedNote(
              verse: verse,
              referenceLabel: referenceLabel,
              moduleShortName: activeModule.shortName,
              panelLinkSetId: panelLinkSetId,
            ),
          ),
          child: Text(l10n.verseMenuCreateLinkedNote),
        ),
        const Divider(height: 1),
        MenuItemButton(
          key: ValueKey('verse_menu_copy_verse_text_${verse.verse}'),
          leadingIcon: const Icon(Icons.content_copy_outlined, size: 17),
          onPressed: () => unawaited(
            _copyVersePlainText(verse: verse, referenceLabel: referenceLabel),
          ),
          child: Text(l10n.verseMenuCopyVerseText),
        ),
        MenuItemButton(
          key: ValueKey('verse_menu_copy_reference_${verse.verse}'),
          leadingIcon: const Icon(Icons.link_outlined, size: 17),
          onPressed: () => unawaited(
            copyBibleReferenceToClipboard(
              context,
              referenceLabel: referenceLabel,
            ),
          ),
          child: Text(l10n.contextMenuCopyReference),
        ),
      ],
    );
  }

  void _scrollToTargetVerse({
    required String chapterKey,
    required String targetKey,
    required int targetVerse,
    int attempt = 0,
  }) {
    if (!mounted || _activeChapterKey != chapterKey) {
      return;
    }

    final targetContext = _verseKeys[targetVerse]?.currentContext;
    if (targetContext != null) {
      _lastScrolledTargetKey = targetKey;
      _cancelScrollSyncTimer();
      _programmaticScrollCount += 1;
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.15,
      ).whenComplete(() {
        if (!mounted) {
          return;
        }
        _decrementProgrammaticScrollCount();
      });
      return;
    }

    if (attempt >= 5 || !_scrollController.hasClients) {
      return;
    }
    final targetIdx = _orderedVerseNumbers.indexOf(targetVerse);
    if (targetIdx < 0) {
      return;
    }

    final maxExtent = _scrollController.position.maxScrollExtent;
    final currentOffset = _scrollController.offset;
    final double nextOffset;
    if (attempt == 0) {
      final ratio = _orderedVerseNumbers.length <= 1
          ? 0.0
          : (targetIdx / (_orderedVerseNumbers.length - 1)).clamp(0.0, 1.0);
      nextOffset = (maxExtent * ratio).clamp(0.0, maxExtent);
    } else {
      int? minMountedIdx;
      int? maxMountedIdx;
      for (var i = 0; i < _orderedVerseNumbers.length; i++) {
        if (_verseKeys[_orderedVerseNumbers[i]]?.currentContext != null) {
          minMountedIdx ??= i;
          maxMountedIdx = i;
        }
      }
      final step = _scrollController.position.viewportDimension * 0.75;
      if (maxMountedIdx != null && targetIdx > maxMountedIdx) {
        nextOffset = (currentOffset + step).clamp(0.0, maxExtent);
      } else if (minMountedIdx != null && targetIdx < minMountedIdx) {
        nextOffset = (currentOffset - step).clamp(0.0, maxExtent);
      } else {
        final ratio = _orderedVerseNumbers.length <= 1
            ? 0.0
            : (targetIdx / (_orderedVerseNumbers.length - 1)).clamp(0.0, 1.0);
        nextOffset = (maxExtent * ratio).clamp(0.0, maxExtent);
      }
    }

    _cancelScrollSyncTimer();
    _programmaticScrollCount += 1;
    try {
      _scrollController.jumpTo(nextOffset);
    } finally {
      _decrementProgrammaticScrollCount();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToTargetVerse(
        chapterKey: chapterKey,
        targetKey: targetKey,
        targetVerse: targetVerse,
        attempt: attempt + 1,
      );
    });
  }

  void _scheduleAutoScroll({
    required String chapterKey,
    required int? targetVerse,
  }) {
    final chapterChanged =
        _lastChapterKey != null && _lastChapterKey != chapterKey;
    if (chapterChanged) {
      _cancelScrollSyncTimer();
    }

    if (targetVerse != null) {
      final targetKey = '$chapterKey:$targetVerse';
      if (targetKey == _locallyTappedTargetKey) {
        _lastChapterKey = chapterKey;
        _lastScrolledTargetKey = targetKey;
        return;
      }
      if (targetKey == _lastScrolledTargetKey) {
        return;
      }
      _locallyTappedTargetKey = null;
      _lastChapterKey = chapterKey;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToTargetVerse(
          chapterKey: chapterKey,
          targetKey: targetKey,
          targetVerse: targetVerse,
        );
      });
      return;
    }

    _lastScrolledTargetKey = null;
    _locallyTappedTargetKey = null;
    if (chapterChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) {
          return;
        }
        _cancelScrollSyncTimer();
        _programmaticScrollCount += 1;
        try {
          _scrollController.jumpTo(0);
        } finally {
          _decrementProgrammaticScrollCount();
        }
      });
    }
    _lastChapterKey = chapterKey;
  }

  void _handleVerseTap({
    required String chapterKey,
    required VerseDto verse,
    required BookInfo? currentBook,
  }) {
    final panelId = widget.panelId;
    final (int? currentStart, int? currentEnd) = panelId != null
        ? (() {
            final reference = ref.read(panelReferenceProvider(panelId));
            return (reference.verse, reference.verseEnd);
          })()
        : (() {
            final position = ref.read(activeBiblePositionProvider);
            return (position.verseStart, position.verseEnd);
          })();

    final isAlreadySelectedSingle =
        currentStart == verse.verse &&
        (currentEnd == null || currentEnd == verse.verse);

    if (isAlreadySelectedSingle) {
      _locallyTappedTargetKey = null;
      if (panelId != null) {
        ref
            .read(panelNavigationControllerProvider(panelId))
            .clearVerseSelection();
      } else {
        ref.read(activeBiblePositionProvider.notifier).clearVerseSelection();
      }
      return;
    }

    _locallyTappedTargetKey = '$chapterKey:${verse.verse}';
    final normalizedLabel = currentBook != null
        ? '${currentBook.shortName} ${verse.chapter}:${verse.verse}'
        : null;

    if (panelId != null) {
      ref
          .read(panelNavigationControllerProvider(panelId))
          .selectVerse(verse.verse, normalizedLabel: normalizedLabel);
    } else {
      ref
          .read(activeBiblePositionProvider.notifier)
          .selectVerse(verse.verse, normalizedLabel: normalizedLabel);
    }

    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }

    widget.onVerseSelected?.call(verse);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(settingsProvider.select((s) => s.commentaryScrollSync), (
      previous,
      next,
    ) {
      if (!next) {
        _cancelScrollSyncTimer();
      }
    });

    final l10n = context.l10n;
    final panelId = widget.panelId;
    final modulesAsync = ref.watch(bibleModulesProvider);

    if (modulesAsync.isLoading && !modulesAsync.hasValue) {
      _cancelScrollSyncTimer();
      return _LoadingState(message: l10n.bibleLoadingModules);
    }

    if (modulesAsync.hasError && !modulesAsync.hasValue) {
      _cancelScrollSyncTimer();
      return _ErrorState(
        title: l10n.bibleLoadModulesError,
        message: formatBridgeErrorMessage(modulesAsync.error!),
        onRetry: () {
          ref.invalidate(appDiagnosticsProvider);
          ref.invalidate(bibleModulesProvider);
        },
      );
    }

    final modules = modulesAsync.value ?? const <ModuleSummary>[];
    if (modules.isEmpty) {
      _cancelScrollSyncTimer();
      return _EmptyModulesState(
        onPickBibleFile: widget.onPickBibleFile,
        onModuleSelected: panelId != null
            ? (moduleId) => ref
                  .read(panelNavigationControllerProvider(panelId))
                  .selectModule(moduleId)
            : null,
      );
    }

    final effectiveModuleId = panelId != null
        ? ref.watch(panelEffectiveModuleIdProvider(panelId))
        : ref.watch(effectiveModuleIdProvider);
    final activeModule = modules.firstWhere(
      (m) => m.id == effectiveModuleId,
      orElse: () => modules.first,
    );

    final booksAsync = panelId != null
        ? ref.watch(panelBibleBooksProvider(panelId))
        : ref.watch(bibleBooksProvider);
    final chapterAsync = panelId != null
        ? ref.watch(panelCurrentChapterProvider(panelId))
        : ref.watch(currentChapterProvider);

    final currentVerses = chapterAsync.value;
    if ((chapterAsync.isLoading &&
            (currentVerses == null || currentVerses.isEmpty)) ||
        (booksAsync.isLoading && !booksAsync.hasValue)) {
      _cancelScrollSyncTimer();
      return _LoadingState(message: l10n.bibleLoadingChapter);
    }

    if (chapterAsync.hasError) {
      _cancelScrollSyncTimer();
      return _ErrorState(
        title: l10n.bibleLoadChapterError,
        message: formatBridgeErrorMessage(chapterAsync.error!),
        onRetry: () {
          if (panelId != null) {
            ref.invalidate(panelBibleBooksProvider(panelId));
            ref.invalidate(panelCurrentChapterProvider(panelId));
          } else {
            ref.invalidate(bibleBooksProvider);
            ref.invalidate(currentChapterProvider);
          }
        },
      );
    }

    if (booksAsync.hasError) {
      _cancelScrollSyncTimer();
      return _ErrorState(
        title: l10n.bibleLoadBooksError,
        message: formatBridgeErrorMessage(booksAsync.error!),
        onRetry: () {
          if (panelId != null) {
            ref.invalidate(panelBibleBooksProvider(panelId));
            ref.invalidate(panelCurrentChapterProvider(panelId));
          } else {
            ref.invalidate(bibleBooksProvider);
            ref.invalidate(currentChapterProvider);
          }
        },
      );
    }

    final books = booksAsync.value ?? const <BookInfo>[];
    final verses = chapterAsync.value ?? const <VerseDto>[];
    final position = panelId != null
        ? ref.watch(
            panelBiblePositionProvider(panelId).select(
              (pos) => (
                bookNumber: pos.bookNumber,
                chapter: pos.chapter,
                verseStart: pos.verseStart,
                verseEnd: pos.verseEnd,
              ),
            ),
          )
        : ref.watch(
            activeBiblePositionProvider.select(
              (pos) => (
                bookNumber: pos.bookNumber,
                chapter: pos.chapter,
                verseStart: pos.verseStart,
                verseEnd: pos.verseEnd,
              ),
            ),
          );
    final versesMatchPosition = verses.every(
      (v) =>
          v.bookNumber == position.bookNumber && v.chapter == position.chapter,
    );
    if (!versesMatchPosition) {
      _cancelScrollSyncTimer();
      return _LoadingState(message: l10n.bibleLoadingChapter);
    }

    final fontSize = ref.watch(readingFontSizeProvider);
    final fontFamilySetting = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final lineHeight = ref.watch(settingsProvider.select((s) => s.lineHeight));
    final categories = resolveHighlightCategories(
      ref.watch(highlightCategoriesProvider),
    );
    final LinkSetId? panelLinkSetId = panelId != null
        ? ref.watch(
            workspacePanelByIdProvider(panelId)
                .select((panel) => panel?.linkSetId ?? LinkSetId.none),
          )
        : null;
    final pendingPulse = ref.watch(versePulseProvider);
    _maybeTriggerPendingPulse(
      pulse: pendingPulse,
      panelLinkSetId: panelLinkSetId,
      activeBookNumber: position.bookNumber,
      activeChapter: position.chapter,
      versesReady: versesMatchPosition && verses.isNotEmpty,
    );
    final resolvedFontFamily = resolveReadingFontFamily(fontFamilySetting);
    final resolvedFontFallback = resolveReadingFontFallback(fontFamilySetting);
    final colors = context.appColors;

    final bookIndex = books.indexWhere(
      (b) => b.bookNumber == position.bookNumber,
    );
    final BookInfo? currentBook = bookIndex >= 0 ? books[bookIndex] : null;
    final bookTitle = currentBook?.longName ?? 'Libro ${position.bookNumber}';

    final canGoPrevious =
        currentBook != null && (position.chapter > 1 || bookIndex > 0);
    final canGoNext =
        currentBook != null &&
        (position.chapter < currentBook.chapterCount ||
            (bookIndex >= 0 && bookIndex + 1 < books.length));

    final orderedVerseNumbers = <int>[];
    final presentVerseNumbers = <int>{};
    for (final verse in verses) {
      if (presentVerseNumbers.add(verse.verse)) {
        orderedVerseNumbers.add(verse.verse);
      }
      _verseKeys.putIfAbsent(verse.verse, GlobalKey.new);
    }
    _verseKeys.removeWhere(
      (verseNumber, _) => !presentVerseNumbers.contains(verseNumber),
    );
    _orderedVerseNumbers = orderedVerseNumbers;

    final chapterKey =
        '${activeModule.id}:${position.bookNumber}:${position.chapter}';
    _activeChapterKey = chapterKey;
    _scheduleAutoScroll(
      chapterKey: chapterKey,
      targetVerse: position.verseStart,
    );

    final seenVerseNumbers = <int>{};
    final isFirstOccurrenceByIndex = List<bool>.generate(
      verses.length,
      (i) => seenVerseNumbers.add(verses[i].verse),
      growable: false,
    );

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: SelectionArea(
        contextMenuBuilder: _selectionContextGuard.buildContextMenu,
        onSelectionChanged: (content) {
          _selectedText = content?.plainText ?? '';
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: CustomScrollView(
                  key: _viewportKey,
                  controller: _scrollController,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.only(top: 32, bottom: 20),
                      sliver: SliverToBoxAdapter(
                        child: _ChapterHeader(
                          bookTitle: bookTitle,
                          chapter: position.chapter,
                          moduleShortName: activeModule.shortName,
                          fontSize: fontSize,
                          fontFamily: resolvedFontFamily,
                          fontFamilyFallback: resolvedFontFallback,
                        ),
                      ),
                    ),
                    if (verses.isEmpty)
                      const SliverToBoxAdapter(child: _EmptyChapterNotice())
                    else
                      SliverList.builder(
                        itemCount: verses.length,
                        itemBuilder: (context, index) {
                          final verse = verses[index];
                          final isFirstOccurrence =
                              isFirstOccurrenceByIndex[index];
                          final isTargeted = _isVerseInTargetRange(
                            verse.verse,
                            verseStart: position.verseStart,
                            verseEnd: position.verseEnd,
                          );
                          final accessory = widget.verseAccessoryBuilder?.call(
                            context,
                            verse,
                            isTargeted,
                          );
                          final isPulsing =
                              isFirstOccurrence &&
                              _pulsingVerse != null &&
                              _pulsingVerse!.bookNumber == verse.bookNumber &&
                              _pulsingVerse!.chapter == verse.chapter &&
                              _pulsingVerse!.verse == verse.verse;

                          Widget buildTile(double pulseIntensity) {
                            return _VerseTile(
                              key: isFirstOccurrence
                                  ? _verseKeys[verse.verse]
                                  : null,
                              tapKey: isFirstOccurrence
                                  ? ValueKey(
                                      'bible_verse_${panelId ?? 'default'}_${verse.bookNumber}_${verse.chapter}_${verse.verse}',
                                    )
                                  : null,
                              verse: verse,
                              categories: categories,
                              fontSize: fontSize,
                              fontFamily: resolvedFontFamily,
                              fontFamilyFallback: resolvedFontFallback,
                              lineHeight: lineHeight,
                              isTargeted: isTargeted,
                              pulseIntensity: pulseIntensity,
                              showHighlightSelector:
                                  isFirstOccurrence && isTargeted,
                              isHighlightBusy: _isUpdatingHighlight,
                              accessory: accessory,
                              onSelectHighlightCategory: (category) =>
                                  _handleSelectHighlightCategory(
                                    verse,
                                    category,
                                  ),
                              onClearHighlight: () =>
                                  _handleClearHighlight(verse),
                              onToggleFavorite: () =>
                                  _handleToggleFavorite(verse),
                              onTap: () => _handleVerseTap(
                                chapterKey: chapterKey,
                                verse: verse,
                                currentBook: currentBook,
                              ),
                              onTapStrongCode: (strongCode, anchorPosition) =>
                                  unawaited(
                                    openDictionaryLookup(
                                      context: context,
                                      ref: ref,
                                      query: strongCode,
                                      anchorPosition: anchorPosition,
                                      sourceLinkSetId: panelLinkSetId,
                                      panelId: widget.panelId,
                                    ),
                                  ),
                              onTapBibleUri: (uri, label) {
                                final parsed = parseBibleRefUriRange(uri);
                                if (parsed == null) {
                                  return;
                                }
                                openBibleRefNavigation(
                                  ref,
                                  bookNumber: parsed.bookNumber,
                                  chapter: parsed.chapter,
                                  verseStart: parsed.verseStart,
                                  verseEnd: parsed.verseEnd,
                                  normalizedLabel: label,
                                  sourceLinkSetId: panelLinkSetId,
                                  panelId: widget.panelId,
                                );
                              },
                              onSecondaryTapBibleUri:
                                  (uri, globalPosition, label) {
                                    _selectionContextGuard.suppressOnce();
                                    unawaited(
                                      showBibleLinkContextMenu(
                                        context: context,
                                        ref: ref,
                                        globalPosition: globalPosition,
                                        uri: uri,
                                        sourceLinkSetId: panelLinkSetId,
                                        panelId: widget.panelId,
                                        displayLabel: label,
                                      ),
                                    );
                                  },
                              onSecondaryTapDown: (details, cursorWord) =>
                                  unawaited(
                                    _handleVerseSecondaryTapDown(
                                      details: details,
                                      verse: verse,
                                      cursorWord: cursorWord,
                                      categories: categories,
                                      bibleModules: modules,
                                      activeModule: activeModule,
                                      currentBook: currentBook,
                                      panelLinkSetId: panelLinkSetId,
                                    ),
                                  ),
                            );
                          }

                          if (!isPulsing) {
                            return buildTile(0.0);
                          }
                          return AnimatedBuilder(
                            animation: _pulseAnimation,
                            builder: (context, _) =>
                                buildTile(_pulseAnimation.value),
                          );
                        },
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.only(top: 28, bottom: 32),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Divider(color: colors.borderSubtle, height: 1),
                            const SizedBox(height: 20),
                            _ChapterFooterNavigation(
                              canGoPrevious: canGoPrevious,
                              canGoNext: canGoNext,
                              onPrevious: () {
                                if (panelId != null) {
                                  ref
                                      .read(
                                        panelNavigationControllerProvider(
                                          panelId,
                                        ),
                                      )
                                      .previousChapter(books);
                                } else {
                                  ref
                                      .read(
                                        activeBiblePositionProvider.notifier,
                                      )
                                      .previousChapter(books);
                                }
                              },
                              onNext: () {
                                if (panelId != null) {
                                  ref
                                      .read(
                                        panelNavigationControllerProvider(
                                          panelId,
                                        ),
                                      )
                                      .nextChapter(books);
                                } else {
                                  ref
                                      .read(
                                        activeBiblePositionProvider.notifier,
                                      )
                                      .nextChapter(books);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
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

bool _isVerseInTargetRange(
  int verseNumber, {
  required int? verseStart,
  required int? verseEnd,
}) {
  if (verseStart == null) {
    return false;
  }
  final end = verseEnd ?? verseStart;
  return verseNumber >= verseStart && verseNumber <= end;
}

class _ChapterHeader extends StatelessWidget {
  final String bookTitle;
  final int chapter;
  final String moduleShortName;
  final double fontSize;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  const _ChapterHeader({
    required this.bookTitle,
    required this.chapter,
    required this.moduleShortName,
    required this.fontSize,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              '$bookTitle $chapter',
              style: TextStyle(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFamilyFallback,
                fontSize: (fontSize + 8).clamp(22.0, 38.0),
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
                letterSpacing: -0.3,
                height: 1.25,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: Text(
              moduleShortName,
              style: textTheme.labelMedium?.copyWith(
                color: colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

typedef _VerseSecondaryTapCallback = void Function(
  TapDownDetails details,
  DetectedWordTarget? cursorWord,
);

typedef _VerseStrongTapCallback = void Function(
  String strongCode,
  Offset anchorPosition,
);

typedef _VerseBibleUriTapCallback = void Function(String uri, String? label);

class _VerseTile extends StatefulWidget {
  final Key? tapKey;
  final VerseDto verse;
  final List<HighlightCategoryDto> categories;
  final double fontSize;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final double lineHeight;
  final bool isTargeted;
  final double pulseIntensity;
  final bool showHighlightSelector;
  final bool isHighlightBusy;
  final VoidCallback onTap;
  final _VerseStrongTapCallback? onTapStrongCode;
  final _VerseBibleUriTapCallback? onTapBibleUri;
  final HtmlBibleLinkSecondaryTapFn? onSecondaryTapBibleUri;
  final _VerseSecondaryTapCallback? onSecondaryTapDown;
  final ValueChanged<HighlightCategoryDto> onSelectHighlightCategory;
  final VoidCallback onClearHighlight;
  final VoidCallback onToggleFavorite;
  final Widget? accessory;

  const _VerseTile({
    super.key,
    this.tapKey,
    required this.verse,
    required this.categories,
    required this.fontSize,
    this.fontFamily,
    this.fontFamilyFallback,
    required this.lineHeight,
    required this.isTargeted,
    this.pulseIntensity = 0.0,
    required this.showHighlightSelector,
    required this.isHighlightBusy,
    required this.onTap,
    this.onTapStrongCode,
    this.onTapBibleUri,
    this.onSecondaryTapBibleUri,
    this.onSecondaryTapDown,
    required this.onSelectHighlightCategory,
    required this.onClearHighlight,
    required this.onToggleFavorite,
    this.accessory,
  });

  @override
  State<_VerseTile> createState() => _VerseTileState();
}

class _VerseTileState extends State<_VerseTile> {
  final GlobalKey _verseTextKey = GlobalKey();
  final Map<String, TapGestureRecognizer> _spanRecognizers =
      <String, TapGestureRecognizer>{};
  final Map<String, Offset> _spanTapDownPositions = <String, Offset>{};
  late ParsedVerseRichHtml _parsedRich;

  @override
  void initState() {
    super.initState();
    _parsedRich = parseVerseRichHtml(
      richHtml: widget.verse.richHtml,
      fallbackPlainText: widget.verse.plainText,
    );
  }

  @override
  void didUpdateWidget(covariant _VerseTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verse.richHtml != widget.verse.richHtml ||
        oldWidget.verse.plainText != widget.verse.plainText) {
      _parsedRich = parseVerseRichHtml(
        richHtml: widget.verse.richHtml,
        fallbackPlainText: widget.verse.plainText,
      );
      _disposeSpanRecognizers();
    }
  }

  @override
  void dispose() {
    _disposeSpanRecognizers();
    super.dispose();
  }

  void _disposeSpanRecognizers() {
    for (final recognizer in _spanRecognizers.values) {
      recognizer.dispose();
    }
    _spanRecognizers.clear();
    _spanTapDownPositions.clear();
  }

  TapGestureRecognizer _obtainStrongRecognizer(String key, String strongCode) {
    final recognizer = _spanRecognizers.putIfAbsent(
      key,
      TapGestureRecognizer.new,
    );
    recognizer.onTapDown = (details) {
      _spanTapDownPositions[key] = details.globalPosition;
    };
    recognizer.onTap = () {
      final anchor = _spanTapDownPositions[key] ?? Offset.zero;
      widget.onTapStrongCode?.call(strongCode, anchor);
    };
    return recognizer;
  }

  TapGestureRecognizer _obtainBibleUriRecognizer(
    String key,
    String uri,
    String label,
  ) {
    final recognizer = _spanRecognizers.putIfAbsent(
      key,
      TapGestureRecognizer.new,
    );
    recognizer.onTap = () {
      widget.onTapBibleUri?.call(uri, label);
    };
    recognizer.onSecondaryTapDown = widget.onSecondaryTapBibleUri == null
        ? null
        : (details) {
            widget.onSecondaryTapBibleUri!(
              uri,
              details.globalPosition,
              label.trim().isEmpty ? null : label.trim(),
            );
          };
    return recognizer;
  }

  RenderParagraph? _findRenderParagraph(BuildContext? rootContext) {
    if (rootContext is! Element) {
      return null;
    }
    RenderParagraph? result;
    void visit(Element element) {
      if (result != null) {
        return;
      }
      final renderObject = element.renderObject;
      if (renderObject is RenderParagraph) {
        result = renderObject;
        return;
      }
      element.visitChildren(visit);
    }

    visit(rootContext);
    return result;
  }

  DetectedWordTarget? _detectWordAtGlobalPosition(Offset globalPosition) {
    final renderParagraph = _findRenderParagraph(_verseTextKey.currentContext);
    final renderedText = _parsedRich.renderedText;
    if (renderParagraph == null ||
        !renderParagraph.hasSize ||
        renderedText.isEmpty) {
      return null;
    }

    final localOffset = renderParagraph.globalToLocal(globalPosition);
    if (localOffset.dx < 0 ||
        localOffset.dy < 0 ||
        localOffset.dx > renderParagraph.size.width ||
        localOffset.dy > renderParagraph.size.height) {
      return null;
    }

    final textPosition = renderParagraph.getPositionForOffset(localOffset);
    // El índice 0 corresponde al WidgetSpan del número de versículo.
    var plainOffset = textPosition.offset - 1;
    if (plainOffset < 0) {
      return null;
    }
    if (plainOffset >= renderedText.length) {
      plainOffset = renderedText.length - 1;
    }

    // 1. Verificar si el cursor cae sobre un enlace Strong (<a class="strong">).
    final interactiveSeg =
        _parsedRich.findInteractiveSegmentAtOffset(plainOffset) ??
        (plainOffset > 0
            ? _parsedRich.findInteractiveSegmentAtOffset(plainOffset - 1)
            : null);
    if (interactiveSeg != null &&
        interactiveSeg.kind == VerseSegmentKind.strongLink &&
        interactiveSeg.strongCode != null) {
      final boxes = renderParagraph.getBoxesForSelection(
        TextSelection(
          baseOffset: interactiveSeg.start + 1,
          extentOffset: interactiveSeg.end + 1,
        ),
      );
      final hitsBox = boxes.any(
        (box) => box.toRect().inflate(4.0).contains(localOffset),
      );
      if (hitsBox) {
        return buildWordTargetFromRaw(interactiveSeg.strongCode!);
      }
    }

    // 2. En caso contrario, detectar la palabra bajo el cursor en el texto renderizado.
    final wordRange =
        extractWordRangeAtOffset(renderedText, plainOffset) ??
        (plainOffset > 0
            ? extractWordRangeAtOffset(renderedText, plainOffset - 1)
            : null);
    if (wordRange == null) {
      return null;
    }

    final boxes = renderParagraph.getBoxesForSelection(
      TextSelection(
        baseOffset: wordRange.start + 1,
        extentOffset: wordRange.end + 1,
      ),
    );
    final hitsWordBox = boxes.any(
      (box) => box.toRect().inflate(4.0).contains(localOffset),
    );
    if (!hitsWordBox) {
      return null;
    }

    return buildWordTargetFromRaw(wordRange.word);
  }

  List<InlineSpan> _buildVerseTextSpans({
    required AppColors colors,
    required ColorScheme colorScheme,
    required bool isDark,
  }) {
    final baseStyle = TextStyle(
      fontFamily: widget.fontFamily,
      fontFamilyFallback: widget.fontFamilyFallback,
      fontSize: widget.fontSize,
      height: widget.lineHeight,
      color: colors.textPrimary,
    );
    final jesusColor = isDark
        ? const Color(0xFFFCA5A5)
        : const Color(0xFF991B1B);

    final spans = <InlineSpan>[];
    for (var i = 0; i < _parsedRich.segments.length; i++) {
      final seg = _parsedRich.segments[i];
      switch (seg.kind) {
        case VerseSegmentKind.strongLink:
          final strongCode = seg.strongCode ?? seg.text;
          spans.add(
            TextSpan(
              text: seg.text,
              mouseCursor: SystemMouseCursors.click,
              recognizer: _obtainStrongRecognizer(
                'strong_${seg.start}_$strongCode',
                strongCode,
              ),
              style: baseStyle.copyWith(
                fontFamily: 'Inter',
                fontSize: (widget.fontSize * 0.68).clamp(10.0, 14.0),
                fontWeight: FontWeight.w600,
                color: colorScheme.primary.withValues(alpha: 0.9),
              ),
            ),
          );
        case VerseSegmentKind.bibleLink:
          final uri = seg.bibleUri ?? '';
          spans.add(
            TextSpan(
              text: seg.text,
              mouseCursor: SystemMouseCursors.click,
              recognizer: _obtainBibleUriRecognizer(
                'bible_${seg.start}_$uri',
                uri,
                seg.text,
              ),
              style: baseStyle.copyWith(
                color: colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: colorScheme.primary.withValues(alpha: 0.65),
              ),
            ),
          );
        case VerseSegmentKind.footnote:
          spans.add(
            TextSpan(
              text: seg.text,
              style: baseStyle.copyWith(
                fontFamily: 'Inter',
                fontSize: (widget.fontSize * 0.68).clamp(10.0, 13.0),
                color: colors.textSecondary,
              ),
            ),
          );
        case VerseSegmentKind.text:
          spans.add(
            TextSpan(
              text: seg.text,
              style: baseStyle.copyWith(
                color: seg.isJesusWords ? jesusColor : colors.textPrimary,
                fontStyle: seg.isItalic ? FontStyle.italic : null,
                fontWeight: (seg.isBold || seg.isHeading)
                    ? FontWeight.w700
                    : null,
              ),
            ),
          );
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final verse = widget.verse;
    final categories = widget.categories;
    final colors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;
    final userHighlight = parseHighlightColorHex(verse.highlightColor);
    final hasHighlightCategory =
        (verse.highlightCategory != null &&
            verse.highlightCategory!.trim().isNotEmpty) ||
        (verse.highlightCategoryId != null &&
            verse.highlightCategoryId!.trim().isNotEmpty);

    Color? backgroundColor;
    Border? border;

    if (userHighlight != null && widget.isTargeted) {
      backgroundColor = userHighlight.withValues(alpha: 0.24);
      border = Border.all(
        color: colors.accentNeutral.withValues(alpha: 0.45),
        width: 1,
      );
    } else if (userHighlight != null) {
      backgroundColor = userHighlight.withValues(alpha: 0.18);
    } else if (widget.isTargeted) {
      backgroundColor = colors.accentNeutral.withValues(alpha: 0.08);
      border = Border.all(color: colors.borderSubtle, width: 1);
    }

    if (widget.pulseIntensity > 0.0) {
      final pulseColor = colorScheme.primaryContainer.withValues(
        alpha: (0.75 * widget.pulseIntensity).clamp(0.0, 1.0),
      );
      backgroundColor = backgroundColor == null
          ? pulseColor
          : Color.lerp(
              backgroundColor,
              colorScheme.primaryContainer,
              (0.65 * widget.pulseIntensity).clamp(0.0, 1.0),
            );
      border = Border.all(
        color: colorScheme.primary.withValues(
          alpha: (0.55 * widget.pulseIntensity).clamp(0.0, 1.0),
        ),
        width: 1,
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: widget.tapKey,
        behavior: HitTestBehavior.translucent,
        onTap: widget.onTap,
        onSecondaryTapDown: widget.onSecondaryTapDown == null
            ? null
            : (details) => widget.onSecondaryTapDown!(
                details,
                _detectWordAtGlobalPosition(details.globalPosition),
              ),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: EdgeInsets.symmetric(
            horizontal: (backgroundColor != null) ? 10 : 2,
            vertical: (backgroundColor != null) ? 6 : 2,
          ),
          decoration: backgroundColor == null
              ? null
              : BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(6),
                  border: border,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.top,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6, top: 2),
                        child: Text(
                          '${verse.verse}',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: (widget.fontSize * 0.65).clamp(
                              10.0,
                              18.0,
                            ),
                            fontWeight: FontWeight.w600,
                            color: colors.textSecondary,
                            height: 1.0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    ..._buildVerseTextSpans(
                      colors: colors,
                      colorScheme: colorScheme,
                      isDark: Theme.of(context).brightness == Brightness.dark,
                    ),
                  ],
                ),
                key: _verseTextKey,
              ),
              if ((hasHighlightCategory || verse.isFavorite) &&
                  !widget.showHighlightSelector) ...[
                const SizedBox(height: 4),
                SelectionContainer.disabled(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (verse.isFavorite)
                        _FavoriteVerseBadge(verseNumber: verse.verse),
                      if (hasHighlightCategory)
                        _HighlightCategoryBadge(
                          verse: verse,
                          categories: categories,
                          parsedColor: userHighlight,
                        ),
                    ],
                  ),
                ),
              ],
              if (widget.showHighlightSelector) ...[
                const SizedBox(height: 8),
                SelectionContainer.disabled(
                  child: _SemanticHighlightBar(
                    verse: verse,
                    categories: categories,
                    isBusy: widget.isHighlightBusy,
                    onSelectCategory: widget.onSelectHighlightCategory,
                    onClearHighlight: widget.onClearHighlight,
                    onToggleFavorite: widget.onToggleFavorite,
                  ),
                ),
              ],
              if (widget.accessory != null) ...[
                const SizedBox(height: 6),
                widget.accessory!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FavoriteVerseBadge extends StatelessWidget {
  final int verseNumber;

  const _FavoriteVerseBadge({required this.verseNumber});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = context.l10n;

    return Container(
      key: ValueKey('favorite_badge_$verseNumber'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 12, color: colorScheme.primary),
          const SizedBox(width: 3),
          Text(
            l10n.favoriteActionLabel,
            style: textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightCategoryBadge extends StatelessWidget {
  final VerseDto verse;
  final List<HighlightCategoryDto> categories;
  final Color? parsedColor;

  const _HighlightCategoryBadge({
    required this.verse,
    required this.categories,
    required this.parsedColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final categoryId = (verse.highlightCategoryId ?? verse.highlightCategory)
        ?.trim()
        .toLowerCase();
    HighlightCategoryDto? matchedDto;
    if (categoryId != null && categoryId.isNotEmpty) {
      for (final category in categories) {
        if (category.id.trim().toLowerCase() == categoryId) {
          matchedDto = category;
          break;
        }
      }
    }
    final matchedStatic = SemanticHighlightCategory.fromKey(
      verse.highlightCategory,
    );
    final label =
        matchedDto?.name ??
        matchedStatic?.label ??
        (verse.highlightCategory?.trim().isNotEmpty == true
            ? verse.highlightCategory!.trim()
            : (verse.highlightCategoryId?.trim() ?? ''));
    final dotColor =
        parsedColor ??
        parseHighlightColorHex(matchedDto?.colorHex) ??
        matchedStatic?.color ??
        colors.accentNeutral;

    return Container(
      key: ValueKey('highlight_badge_${verse.verse}'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colors.bgSurface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: colors.accentNeutral.withValues(alpha: 0.25),
                width: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _SemanticHighlightBar extends StatelessWidget {
  final VerseDto verse;
  final List<HighlightCategoryDto> categories;
  final bool isBusy;
  final ValueChanged<HighlightCategoryDto> onSelectCategory;
  final VoidCallback onClearHighlight;
  final VoidCallback onToggleFavorite;

  const _SemanticHighlightBar({
    required this.verse,
    required this.categories,
    required this.isBusy,
    required this.onSelectCategory,
    required this.onClearHighlight,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeKey = (verse.highlightCategoryId ?? verse.highlightCategory)
        ?.trim()
        .toLowerCase();
    final hasHighlight = activeKey != null && activeKey.isNotEmpty;

    return Container(
      key: ValueKey('highlight_bar_${verse.verse}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: verse.isFavorite
                ? l10n.favoriteRemoveTooltip
                : l10n.favoriteAddTooltip,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('favorite_toggle_${verse.verse}'),
                borderRadius: BorderRadius.circular(5),
                onTap: isBusy ? null : onToggleFavorite,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: verse.isFavorite
                        ? colorScheme.primaryContainer
                        : colors.bgCanvas,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: verse.isFavorite
                          ? colorScheme.primary
                          : colors.borderSubtle,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        verse.isFavorite
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 13,
                        color: verse.isFavorite
                            ? colorScheme.primary
                            : colors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.favoriteActionLabel,
                        style: textTheme.labelSmall?.copyWith(
                          color: verse.isFavorite
                              ? colorScheme.onPrimaryContainer
                              : colors.textPrimary,
                          fontWeight: verse.isFavorite
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          for (final category in categories)
            _HighlightCategoryChip(
              key: ValueKey('highlight_category_${verse.verse}_${category.id}'),
              category: category,
              isActive: activeKey == category.id.trim().toLowerCase(),
              isBusy: isBusy,
              onTap: () => onSelectCategory(category),
            ),
          if (hasHighlight)
            Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('highlight_remove_${verse.verse}'),
                borderRadius: BorderRadius.circular(5),
                onTap: isBusy ? null : onClearHighlight,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgCanvas,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: colors.borderSubtle, width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.close, size: 12, color: colors.textSecondary),
                      const SizedBox(width: 4),
                      Text(
                        l10n.highlightRemoveAction,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HighlightCategoryChip extends StatelessWidget {
  final HighlightCategoryDto category;
  final bool isActive;
  final bool isBusy;
  final VoidCallback onTap;

  const _HighlightCategoryChip({
    super.key,
    required this.category,
    required this.isActive,
    required this.isBusy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final categoryColor =
        parseHighlightColorHex(category.colorHex) ?? colors.accentNeutral;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: isBusy ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: isActive
                ? categoryColor.withValues(alpha: 0.35)
                : colors.bgCanvas,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: isActive ? colors.accentNeutral : colors.borderSubtle,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: categoryColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colors.accentNeutral.withValues(alpha: 0.25),
                    width: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                category.name,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChapterFooterNavigation extends StatelessWidget {
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _ChapterFooterNavigation({
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: canGoPrevious ? onPrevious : null,
          icon: const Icon(Icons.chevron_left, size: 18),
          label: Text(l10n.biblePreviousChapter),
        ),
        OutlinedButton(
          onPressed: canGoNext ? onNext : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.bibleNextChapter),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyModulesState extends ConsumerWidget {
  final PickBibleFileFn? onPickBibleFile;
  final ValueChanged<String>? onModuleSelected;

  const _EmptyModulesState({this.onPickBibleFile, this.onModuleSelected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isImporting = ref.watch(
      bibleModuleImporterProvider.select((v) => v.isLoading),
    );

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: Icon(
                      Icons.menu_book_outlined,
                      size: 22,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.bibleEmptyModulesTitle,
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.bibleEmptyModulesSubtitle,
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: isImporting
                        ? null
                        : () => pickAndImportBibleModule(
                            context: context,
                            ref: ref,
                            onPickBibleFile: onPickBibleFile,
                            onModuleSelected: onModuleSelected,
                          ),
                    icon: isImporting
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgSurface,
                            ),
                          )
                        : const Icon(Icons.file_upload_outlined, size: 17),
                    label: Text(
                      isImporting
                          ? l10n.bibleImportingModule
                          : l10n.bibleImportSqliteAction,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyChapterNotice extends StatelessWidget {
  const _EmptyChapterNotice();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        context.l10n.bibleEmptyChapterNotice,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colors.textSecondary),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  final String message;

  const _LoadingState({required this.message});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accentNeutral,
            ),
          ),
          const SizedBox(width: 12),
          Text(message, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: SelectableText(
                      message,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: onRetry,
                    child: Text(context.l10n.retryAction),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
