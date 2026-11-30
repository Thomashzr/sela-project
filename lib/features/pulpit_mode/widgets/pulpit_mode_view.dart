import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../src/rust/api/notes.dart' show NoteSummaryDto;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show bibleReadingSerifFallback, showSelaSnackBar;
import '../../notes_sermons/providers/notes_providers.dart';
import '../providers/pulpit_providers.dart';
import 'preaching_history_dialog.dart';

@immutable
class _PulpitPalette {
  final Color bgCanvas;
  final Color bgBar;
  final Color bgSurface;
  final Color bgElevated;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color onAccent;
  final Color warningAccent;
  final Color overtimeAccent;

  const _PulpitPalette({
    required this.bgCanvas,
    required this.bgBar,
    required this.bgSurface,
    required this.bgElevated,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.onAccent,
    required this.warningAccent,
    required this.overtimeAccent,
  });

  static const _PulpitPalette dark = _PulpitPalette(
    bgCanvas: Color(0xFF000000),
    bgBar: Color(0xFF0A0A0C),
    bgSurface: Color(0xFF111114),
    bgElevated: Color(0xFF1A1A1F),
    borderSubtle: Color(0xFF2E2E36),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFD4D4D8),
    accent: Color(0xFFFFFFFF),
    onAccent: Color(0xFF000000),
    warningAccent: Color(0xFFFBBF24),
    overtimeAccent: Color(0xFFFB7185),
  );

  static const _PulpitPalette light = _PulpitPalette(
    bgCanvas: Color(0xFFFFFFFF),
    bgBar: Color(0xFFF7F7F8),
    bgSurface: Color(0xFFF2F2F5),
    bgElevated: Color(0xFFE4E4E9),
    borderSubtle: Color(0xFFD4D4D8),
    textPrimary: Color(0xFF09090B),
    textSecondary: Color(0xFF3F3F46),
    accent: Color(0xFF09090B),
    onAccent: Color(0xFFFFFFFF),
    warningAccent: Color(0xFFB45309),
    overtimeAccent: Color(0xFFB91C1C),
  );
}

enum _PulpitBlockKind {
  heading1,
  heading2,
  heading3,
  paragraph,
  quote,
  bulletItem,
  orderedItem,
  divider,
  codeBlock,
}

@immutable
class _PulpitBlock {
  final _PulpitBlockKind kind;
  final String text;
  final String? marker;
  final int? sectionIndex;
  final bool hasSlideTag;

  const _PulpitBlock({
    required this.kind,
    required this.text,
    this.marker,
    this.sectionIndex,
    this.hasSlideTag = false,
  });
}

List<_PulpitBlock> _parsePulpitMarkdownBlocks(
  String markdownBody,
  List<PulpitSection> h2Sections,
) {
  final normalized = markdownBody
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final h2ByLine = <int, int>{
    for (final section in h2Sections) section.lineIndex: section.index,
  };

  final blocks = <_PulpitBlock>[];
  var index = 0;
  var pendingSlideTag = false;

  while (index < lines.length) {
    final rawLine = lines[index];
    final trimmed = rawLine.trim();

    if (trimmed.isEmpty) {
      index += 1;
      continue;
    }

    if (trimmed.toLowerCase() == '[slide]') {
      pendingSlideTag = true;
      index += 1;
      continue;
    }

    // Bloque de código con ``` o ~~~
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      final fence = trimmed.substring(0, 3);
      final codeLines = <String>[];
      index += 1;
      while (index < lines.length &&
          !lines[index].trimLeft().startsWith(fence)) {
        codeLines.add(lines[index]);
        index += 1;
      }
      if (index < lines.length) {
        index += 1;
      }
      blocks.add(
        _PulpitBlock(
          kind: _PulpitBlockKind.codeBlock,
          text: codeLines.join('\n'),
          hasSlideTag: pendingSlideTag,
        ),
      );
      pendingSlideTag = false;
      continue;
    }

    // Separador horizontal (---, ***, ___)
    if (RegExp(r'^([-*_])(\s*\1){2,}$').hasMatch(trimmed)) {
      blocks.add(const _PulpitBlock(kind: _PulpitBlockKind.divider, text: ''));
      pendingSlideTag = false;
      index += 1;
      continue;
    }

    // Encabezados # / ## / ###
    final headingMatch = RegExp(r'^(#{1,6})\s+(.+?)\s*$').firstMatch(trimmed);
    if (headingMatch != null) {
      final level = headingMatch.group(1)!.length;
      final rawHeading = headingMatch
          .group(2)!
          .replaceFirst(RegExp(r'\s+#+\s*$'), '');
      final marked = pendingSlideTag || hasSlideMarker(rawHeading);
      final cleanHeading = stripSlideMarker(rawHeading);
      if (cleanHeading.isNotEmpty) {
        final kind = switch (level) {
          1 => _PulpitBlockKind.heading1,
          2 => _PulpitBlockKind.heading2,
          _ => _PulpitBlockKind.heading3,
        };
        blocks.add(
          _PulpitBlock(
            kind: kind,
            text: cleanHeading,
            sectionIndex: level == 2 ? h2ByLine[index] : null,
            hasSlideTag: marked,
          ),
        );
      }
      pendingSlideTag = false;
      index += 1;
      continue;
    }

    // Blockquote (> ...)
    if (trimmed.startsWith('>')) {
      final quoteLines = <String>[];
      var marked = pendingSlideTag;
      while (index < lines.length) {
        final candidate = lines[index].trim();
        if (!candidate.startsWith('>')) {
          break;
        }
        final inner = candidate.substring(1).trimLeft();
        if (hasSlideMarker(inner)) {
          marked = true;
        }
        final cleaned = stripSlideMarker(inner);
        if (cleaned.isNotEmpty) {
          quoteLines.add(cleaned);
        }
        index += 1;
      }
      if (quoteLines.isNotEmpty) {
        blocks.add(
          _PulpitBlock(
            kind: _PulpitBlockKind.quote,
            text: quoteLines.join('\n'),
            hasSlideTag: marked,
          ),
        );
      }
      pendingSlideTag = false;
      continue;
    }

    // Lista con viñetas (- o *)
    final bulletMatch = RegExp(r'^[-*+]\s+(.+)$').firstMatch(trimmed);
    if (bulletMatch != null) {
      final rawItem = bulletMatch.group(1)!;
      final marked = pendingSlideTag || hasSlideMarker(rawItem);
      final cleaned = stripSlideMarker(rawItem);
      if (cleaned.isNotEmpty) {
        blocks.add(
          _PulpitBlock(
            kind: _PulpitBlockKind.bulletItem,
            text: cleaned,
            marker: '•',
            hasSlideTag: marked,
          ),
        );
      }
      pendingSlideTag = false;
      index += 1;
      continue;
    }

    // Lista numerada (1. ...)
    final orderedMatch = RegExp(r'^(\d+\.)\s+(.+)$').firstMatch(trimmed);
    if (orderedMatch != null) {
      final marker = orderedMatch.group(1)!;
      final rawItem = orderedMatch.group(2)!;
      final marked = pendingSlideTag || hasSlideMarker(rawItem);
      final cleaned = stripSlideMarker(rawItem);
      if (cleaned.isNotEmpty) {
        blocks.add(
          _PulpitBlock(
            kind: _PulpitBlockKind.orderedItem,
            text: cleaned,
            marker: marker,
            hasSlideTag: marked,
          ),
        );
      }
      pendingSlideTag = false;
      index += 1;
      continue;
    }

    // Párrafo continuo hasta línea vacía o inicio de otro bloque.
    final paragraphLines = <String>[];
    var marked = pendingSlideTag;
    while (index < lines.length) {
      final currentTrimmed = lines[index].trim();
      if (currentTrimmed.isEmpty ||
          currentTrimmed.toLowerCase() == '[slide]' ||
          currentTrimmed.startsWith('#') ||
          currentTrimmed.startsWith('>') ||
          currentTrimmed.startsWith('```') ||
          currentTrimmed.startsWith('~~~') ||
          RegExp(r'^([-*_])(\s*\1){2,}$').hasMatch(currentTrimmed) ||
          RegExp(r'^[-*+]\s+').hasMatch(currentTrimmed) ||
          RegExp(r'^\d+\.\s+').hasMatch(currentTrimmed)) {
        break;
      }
      if (hasSlideMarker(currentTrimmed)) {
        marked = true;
      }
      final cleaned = stripSlideMarker(currentTrimmed);
      if (cleaned.isNotEmpty) {
        paragraphLines.add(cleaned);
      }
      index += 1;
    }

    if (paragraphLines.isNotEmpty) {
      blocks.add(
        _PulpitBlock(
          kind: _PulpitBlockKind.paragraph,
          text: paragraphLines.join(' '),
          hasSlideTag: marked,
        ),
      );
    }
    pendingSlideTag = false;
  }

  return blocks;
}

/// Vista fullscreen de lectura de púlpito con alto contraste, temporizador configurable
/// y navegación por secciones `H2`.
class PulpitModeView extends ConsumerStatefulWidget {
  /// Callback opcional para seleccionar ruta al exportar diapositivas (útil en tests).
  final PickSlideSavePathFn? onPickSlideSavePath;

  const PulpitModeView({super.key, this.onPickSlideSavePath});

  @override
  ConsumerState<PulpitModeView> createState() => _PulpitModeViewState();
}

class _PulpitModeViewState extends ConsumerState<PulpitModeView> {
  late final FocusNode _rootFocusNode;
  late final ScrollController _scrollController;
  final Map<int, GlobalKey> _sectionKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _rootFocusNode = FocusNode(debugLabel: 'sela_pulpit_mode_root');
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _rootFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _rootFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  GlobalKey _keyForSection(int index) {
    return _sectionKeys.putIfAbsent(index, GlobalKey.new);
  }

  bool _isTextInputFocused() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) {
      return false;
    }
    if (focusContext.widget is EditableText) {
      return true;
    }
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final notifier = ref.read(pulpitModeProvider.notifier);

    if (key == LogicalKeyboardKey.f11 || key == LogicalKeyboardKey.escape) {
      unawaited(notifier.exitPulpitMode());
      return KeyEventResult.handled;
    }

    final isControlOrMeta =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    if (isControlOrMeta) {
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        notifier.increaseFontSize();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        notifier.decreaseFontSize();
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.space && !_isTextInputFocused()) {
      notifier.toggleTimer();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _jumpToSection(int index) {
    ref.read(pulpitModeProvider.notifier).setActiveSectionIndex(index);
    final sectionContext = _sectionKeys[index]?.currentContext;
    if (sectionContext != null) {
      unawaited(
        Scrollable.ensureVisible(
          sectionContext,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          alignment: 0.05,
        ),
      );
    }
  }

  Future<void> _openHistoryDialog() async {
    final noteState = ref.read(noteEditorControllerProvider);
    final pulpitState = ref.read(pulpitModeProvider);
    var noteId = noteState.noteId;
    var noteTitle = noteState.title;

    if (noteId == null) {
      if (noteState.isBlankDraft) {
        if (!mounted) {
          return;
        }
        showSelaSnackBar(
          context,
          message:
              'Escribí y guardá un sermón primero para registrar su historial.',
          isError: true,
        );
        return;
      }
      final saved = await ref
          .read(noteEditorControllerProvider.notifier)
          .saveNow();
      if (!mounted) {
        return;
      }
      if (saved == null) {
        showSelaSnackBar(
          context,
          message: 'Guardá el sermón antes de abrir su historial.',
          isError: true,
        );
        return;
      }
      noteId = saved.id;
      noteTitle = saved.title;
    }

    if (!mounted) {
      return;
    }
    await showPreachingHistoryDialog(
      context,
      noteId: noteId,
      noteTitle: noteTitle,
      suggestedDurationMins: pulpitState.suggestedDurationMins,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pulpitState = ref.watch(pulpitModeProvider);
    final noteTitle = ref.watch(
      noteEditorControllerProvider.select((s) => s.title),
    );
    final noteId = ref.watch(
      noteEditorControllerProvider.select((s) => s.noteId),
    );
    final markdownBody = ref.watch(
      noteEditorControllerProvider.select((s) => s.markdownBody),
    );
    final notesListAsync = ref.watch(notesListProvider);

    final palette = pulpitState.isHighContrastDark
        ? _PulpitPalette.dark
        : _PulpitPalette.light;
    final sections = parsePulpitH2Sections(markdownBody);
    final blocks = _parsePulpitMarkdownBlocks(markdownBody, sections);
    final safeActiveSectionIndex = sections.isEmpty
        ? 0
        : pulpitState.activeSectionIndex.clamp(0, sections.length - 1);

    return Focus(
      focusNode: _rootFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Material(
        key: const ValueKey('pulpit_mode_view'),
        color: palette.bgCanvas,
        child: Column(
          children: [
            _PulpitTopBar(
              palette: palette,
              pulpitState: pulpitState,
              noteId: noteId,
              noteTitle: noteTitle,
              notesAsync: notesListAsync,
              onSelectNote: (selectedId) {
                ref.read(pulpitModeProvider.notifier).setActiveSectionIndex(0);
                unawaited(
                  ref
                      .read(noteEditorControllerProvider.notifier)
                      .openNote(selectedId),
                );
              },
              onOpenHistory: () => unawaited(_openHistoryDialog()),
              onExportSlides: () => unawaited(
                exportActiveSermonSlides(
                  context: context,
                  ref: ref,
                  title: noteTitle,
                  markdownBody: markdownBody,
                  onPickSlideSavePath: widget.onPickSlideSavePath,
                ),
              ),
              onExit: () => unawaited(
                ref.read(pulpitModeProvider.notifier).exitPulpitMode(),
              ),
            ),
            if (sections.isNotEmpty)
              _PulpitSectionProgressBar(
                palette: palette,
                sections: sections,
                activeIndex: safeActiveSectionIndex,
                onSelectSection: _jumpToSection,
              ),
            Expanded(
              child: markdownBody.trim().isEmpty
                  ? _PulpitEmptyReadingState(palette: palette)
                  : SingleChildScrollView(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 36,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 820),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (noteTitle.trim().isNotEmpty) ...[
                                Text(
                                  noteTitle.trim(),
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: pulpitState.fontSize + 10,
                                    fontWeight: FontWeight.w700,
                                    color: palette.textPrimary,
                                    height: 1.25,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: palette.borderSubtle,
                                ),
                                const SizedBox(height: 22),
                              ],
                              for (final block in blocks)
                                _PulpitBlockWidget(
                                  key: block.sectionIndex != null
                                      ? _keyForSection(block.sectionIndex!)
                                      : null,
                                  block: block,
                                  palette: palette,
                                  fontSize: pulpitState.fontSize,
                                ),
                              const SizedBox(height: 120),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PulpitTopBar extends ConsumerWidget {
  final _PulpitPalette palette;
  final PulpitModeState pulpitState;
  final String? noteId;
  final String noteTitle;
  final AsyncValue<List<NoteSummaryDto>> notesAsync;
  final ValueChanged<String> onSelectNote;
  final VoidCallback onOpenHistory;
  final VoidCallback onExportSlides;
  final VoidCallback onExit;

  const _PulpitTopBar({
    required this.palette,
    required this.pulpitState,
    required this.noteId,
    required this.noteTitle,
    required this.notesAsync,
    required this.onSelectNote,
    required this.onOpenHistory,
    required this.onExportSlides,
    required this.onExit,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(pulpitModeProvider.notifier);
    final effectiveTitle = noteTitle.trim().isEmpty
        ? 'Sermón sin título'
        : noteTitle.trim();
    final notes = notesAsync.valueOrNull ?? const <NoteSummaryDto>[];
    final canDecreaseFont = pulpitState.fontSize > PulpitModeState.minFontSize;
    final canIncreaseFont = pulpitState.fontSize < PulpitModeState.maxFontSize;
    final canDecreaseTimer =
        pulpitState.targetDurationMinutes > PulpitModeState.minDurationMinutes;
    final canIncreaseTimer =
        pulpitState.targetDurationMinutes < PulpitModeState.maxDurationMinutes;

    final Color timerBorderColor;
    final Color timerTextColor;
    if (pulpitState.isOvertime) {
      timerBorderColor = palette.overtimeAccent;
      timerTextColor = palette.overtimeAccent;
    } else if (pulpitState.isWarningZone) {
      timerBorderColor = palette.warningAccent;
      timerTextColor = palette.warningAccent;
    } else {
      timerBorderColor = palette.borderSubtle;
      timerTextColor = palette.textPrimary;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: palette.bgBar,
        border: Border(
          bottom: BorderSide(color: palette.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            flex: 3,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.present_to_all_outlined,
                  size: 16,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    effectiveTitle,
                    key: const ValueKey('pulpit_sermon_title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    key: const ValueKey('pulpit_sermon_selector'),
                    tooltip: 'Cambiar sermón guardado',
                    color: palette.bgSurface,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: palette.borderSubtle, width: 1),
                    ),
                    onSelected: onSelectNote,
                    itemBuilder: (context) => [
                      for (final item in notes)
                        PopupMenuItem<String>(
                          value: item.id,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                item.id == noteId
                                    ? Icons.check
                                    : Icons.article_outlined,
                                size: 14,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  item.title.trim().isEmpty
                                      ? 'Sin título'
                                      : item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 13,
                                    color: palette.textPrimary,
                                    fontWeight: item.id == noteId
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    child: Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: palette.bgSurface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: palette.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Cambiar',
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              color: palette.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Icon(
                            Icons.expand_more,
                            size: 14,
                            color: palette.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 7,
            child: Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                children: [
                  // Grupo del temporizador
                  Container(
                    height: 30,
                    decoration: BoxDecoration(
                      color: palette.bgSurface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: timerBorderColor, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_timer_minus_5_button',
                          ),
                          tooltip: 'Restar 5 minutos al objetivo',
                          palette: palette,
                          onTap: canDecreaseTimer
                              ? () => notifier.adjustTargetDurationMinutes(-5)
                              : null,
                          child: const Text('-5m'),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          child: Text(
                            '${pulpitState.targetDurationMinutes}m',
                            key: const ValueKey('pulpit_timer_target_label'),
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 11,
                              color: palette.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_timer_plus_5_button',
                          ),
                          tooltip: 'Sumar 5 minutos al objetivo',
                          palette: palette,
                          onTap: canIncreaseTimer
                              ? () => notifier.adjustTargetDurationMinutes(5)
                              : null,
                          child: const Text('+5m'),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        Tooltip(
                          message: pulpitState.showRemaining
                              ? 'Tiempo restante (clic para ver transcurrido)'
                              : 'Tiempo transcurrido (clic para ver restante)',
                          child: InkWell(
                            key: const ValueKey('pulpit_timer_display'),
                            canRequestFocus: false,
                            onTap: notifier.toggleTimerDisplay,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: Text(
                                pulpitState.formattedTimerText,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: timerTextColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_timer_toggle_button',
                          ),
                          tooltip: pulpitState.isTimerRunning
                              ? 'Pausar temporizador (Espacio)'
                              : 'Iniciar temporizador (Espacio)',
                          palette: palette,
                          onTap: notifier.toggleTimer,
                          child: Icon(
                            pulpitState.isTimerRunning
                                ? Icons.pause
                                : Icons.play_arrow,
                            size: 15,
                            color: palette.textPrimary,
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_timer_reset_button',
                          ),
                          tooltip: 'Reiniciar temporizador',
                          palette: palette,
                          onTap: notifier.resetTimer,
                          child: Icon(
                            Icons.refresh,
                            size: 14,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Controles de tamaño de fuente (20px-36px)
                  Container(
                    height: 30,
                    decoration: BoxDecoration(
                      color: palette.bgSurface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: palette.borderSubtle, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_font_decrease_button',
                          ),
                          tooltip: 'Reducir fuente (Ctrl+-)',
                          palette: palette,
                          onTap: canDecreaseFont
                              ? notifier.decreaseFontSize
                              : null,
                          child: const Text('A-'),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '${pulpitState.fontSize.round()}px',
                            key: const ValueKey('pulpit_font_size_label'),
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 16,
                          color: palette.borderSubtle,
                        ),
                        _PulpitSegmentButton(
                          buttonKey: const ValueKey(
                            'pulpit_font_increase_button',
                          ),
                          tooltip: 'Aumentar fuente (Ctrl++)',
                          palette: palette,
                          onTap: canIncreaseFont
                              ? notifier.increaseFontSize
                              : null,
                          child: const Text('A+'),
                        ),
                      ],
                    ),
                  ),

                  // Alto contraste claro/oscuro
                  _PulpitBarButton(
                    buttonKey: const ValueKey('pulpit_contrast_toggle_button'),
                    tooltip: pulpitState.isHighContrastDark
                        ? 'Cambiar a alto contraste claro'
                        : 'Cambiar a alto contraste oscuro',
                    palette: palette,
                    icon: pulpitState.isHighContrastDark
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                    onTap: notifier.toggleContrast,
                  ),

                  // Historial de predicación
                  _PulpitBarButton(
                    buttonKey: const ValueKey('pulpit_history_button'),
                    tooltip: 'Historial de predicación del sermón',
                    palette: palette,
                    icon: Icons.history_outlined,
                    label: 'Historial',
                    onTap: onOpenHistory,
                  ),

                  // Exportar diapositivas HTML
                  _PulpitBarButton(
                    buttonKey: const ValueKey('pulpit_export_slides_button'),
                    tooltip: 'Exportar diapositivas HTML 16:9',
                    palette: palette,
                    icon: Icons.slideshow_outlined,
                    label: 'Exportar diapositivas',
                    onTap: onExportSlides,
                  ),

                  // Salir del Modo Púlpito
                  _PulpitBarButton(
                    buttonKey: const ValueKey('pulpit_exit_button'),
                    tooltip: 'Salir del Modo Púlpito (F11 / Esc)',
                    palette: palette,
                    icon: Icons.fullscreen_exit,
                    label: 'Salir',
                    isPrimary: true,
                    onTap: onExit,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PulpitSegmentButton extends StatelessWidget {
  final Key buttonKey;
  final String tooltip;
  final _PulpitPalette palette;
  final VoidCallback? onTap;
  final Widget child;

  const _PulpitSegmentButton({
    required this.buttonKey,
    required this.tooltip,
    required this.palette,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: buttonKey,
        canRequestFocus: false,
        onTap: onTap,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          child: DefaultTextStyle(
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: enabled
                  ? palette.textPrimary
                  : palette.textSecondary.withValues(alpha: 0.35),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _PulpitBarButton extends StatelessWidget {
  final Key buttonKey;
  final String tooltip;
  final _PulpitPalette palette;
  final IconData icon;
  final String? label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _PulpitBarButton({
    required this.buttonKey,
    required this.tooltip,
    required this.palette,
    required this.icon,
    this.label,
    this.isPrimary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isPrimary ? palette.accent : palette.bgSurface;
    final fg = isPrimary ? palette.onAccent : palette.textPrimary;
    final border = isPrimary ? palette.accent : palette.borderSubtle;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: buttonKey,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          height: 30,
          padding: EdgeInsets.symmetric(horizontal: label != null ? 10 : 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              if (label != null) ...[
                const SizedBox(width: 6),
                Text(
                  label!,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PulpitSectionProgressBar extends StatelessWidget {
  final _PulpitPalette palette;
  final List<PulpitSection> sections;
  final int activeIndex;
  final ValueChanged<int> onSelectSection;

  const _PulpitSectionProgressBar({
    required this.palette,
    required this.sections,
    required this.activeIndex,
    required this.onSelectSection,
  });

  @override
  Widget build(BuildContext context) {
    final progress = (activeIndex + 1) / sections.length;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.bgBar,
        border: Border(
          bottom: BorderSide(color: palette.borderSubtle, width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(
            key: const ValueKey('pulpit_section_progress_indicator'),
            value: progress,
            minHeight: 3,
            backgroundColor: palette.bgElevated,
            valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(
                  'Secciones (${activeIndex + 1}/${sections.length})',
                  key: const ValueKey('pulpit_section_counter_label'),
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < sections.length; i++) ...[
                          _H2SectionChip(
                            chipKey: ValueKey('pulpit_h2_chip_$i'),
                            section: sections[i],
                            isActive: i == activeIndex,
                            palette: palette,
                            onTap: () => onSelectSection(i),
                          ),
                          if (i < sections.length - 1) const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _H2SectionChip extends StatelessWidget {
  final Key chipKey;
  final PulpitSection section;
  final bool isActive;
  final _PulpitPalette palette;
  final VoidCallback onTap;

  const _H2SectionChip({
    required this.chipKey,
    required this.section,
    required this.isActive,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: chipKey,
      canRequestFocus: false,
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? palette.accent : palette.bgSurface,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: isActive ? palette.accent : palette.borderSubtle,
            width: 1,
          ),
        ),
        child: Text(
          '${section.index + 1}. ${section.title}',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
            color: isActive ? palette.onAccent : palette.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _PulpitEmptyReadingState extends StatelessWidget {
  final _PulpitPalette palette;

  const _PulpitEmptyReadingState({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.article_outlined,
                size: 28,
                color: palette.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                'Sermón sin contenido',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Escribí tu bosquejo en el editor o seleccioná otro sermón guardado desde la barra superior.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13,
                  color: palette.textSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PulpitBlockWidget extends StatelessWidget {
  final _PulpitBlock block;
  final _PulpitPalette palette;
  final double fontSize;

  const _PulpitBlockWidget({
    super.key,
    required this.block,
    required this.palette,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    switch (block.kind) {
      case _PulpitBlockKind.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(height: 1, thickness: 1, color: palette.borderSubtle),
        );

      case _PulpitBlockKind.heading1:
        return Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 10),
          child: _HeadingRow(
            text: block.text,
            hasSlideTag: block.hasSlideTag,
            palette: palette,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: fontSize + 7,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
              height: 1.3,
              letterSpacing: -0.3,
            ),
          ),
        );

      case _PulpitBlockKind.heading2:
        return Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 10),
          child: _HeadingRow(
            text: block.text,
            hasSlideTag: block.hasSlideTag,
            palette: palette,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: fontSize + 4,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
              height: 1.35,
              letterSpacing: -0.25,
            ),
          ),
        );

      case _PulpitBlockKind.heading3:
        return Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: _HeadingRow(
            text: block.text,
            hasSlideTag: block.hasSlideTag,
            palette: palette,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: fontSize + 1,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
              height: 1.4,
            ),
          ),
        );

      case _PulpitBlockKind.quote:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 12),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.bgSurface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: palette.borderSubtle, width: 1),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: palette.accent),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (block.hasSlideTag) ...[
                          _SlideBadge(palette: palette),
                          const SizedBox(height: 6),
                        ],
                        Text.rich(
                          _buildInlineSpan(
                            block.text,
                            baseStyle: TextStyle(
                              fontFamily: 'Literata',
                              fontFamilyFallback: bibleReadingSerifFallback,
                              fontSize: fontSize,
                              height: 1.65,
                              color: palette.textPrimary,
                            ),
                            palette: palette,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case _PulpitBlockKind.bulletItem:
      case _PulpitBlockKind.orderedItem:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  block.marker ?? '•',
                  style: TextStyle(
                    fontFamily: 'Literata',
                    fontFamilyFallback: bibleReadingSerifFallback,
                    fontSize: fontSize,
                    height: 1.65,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (block.hasSlideTag) ...[
                      _SlideBadge(palette: palette),
                      const SizedBox(height: 4),
                    ],
                    Text.rich(
                      _buildInlineSpan(
                        block.text,
                        baseStyle: TextStyle(
                          fontFamily: 'Literata',
                          fontFamilyFallback: bibleReadingSerifFallback,
                          fontSize: fontSize,
                          height: 1.65,
                          color: palette.textPrimary,
                        ),
                        palette: palette,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case _PulpitBlockKind.codeBlock:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.bgSurface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: palette.borderSubtle, width: 1),
          ),
          child: Text(
            block.text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (fontSize - 4).clamp(14.0, 24.0),
              height: 1.5,
              color: palette.textPrimary,
            ),
          ),
        );

      case _PulpitBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (block.hasSlideTag) ...[
                _SlideBadge(palette: palette),
                const SizedBox(height: 4),
              ],
              Text.rich(
                _buildInlineSpan(
                  block.text,
                  baseStyle: TextStyle(
                    fontFamily: 'Literata',
                    fontFamilyFallback: bibleReadingSerifFallback,
                    fontSize: fontSize,
                    height: 1.65,
                    color: palette.textPrimary,
                  ),
                  palette: palette,
                ),
              ),
            ],
          ),
        );
    }
  }
}

class _HeadingRow extends StatelessWidget {
  final String text;
  final bool hasSlideTag;
  final _PulpitPalette palette;
  final TextStyle style;

  const _HeadingRow({
    required this.text,
    required this.hasSlideTag,
    required this.palette,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: Text(text, style: style)),
        if (hasSlideTag) ...[
          const SizedBox(width: 10),
          _SlideBadge(palette: palette),
        ],
      ],
    );
  }
}

class _SlideBadge extends StatelessWidget {
  final _PulpitPalette palette;

  const _SlideBadge({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.bgElevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: palette.borderSubtle, width: 1),
      ),
      child: Text(
        'slide',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: palette.textSecondary,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

final RegExp _inlineTokenRegex = RegExp(
  r'\[([^\]]+)\]\([^)]+\)|\*\*([^*]+)\*\*|__([^_]+)__|\*([^*]+)\*|_([^_]+)_|`([^`]+)`',
);

TextSpan _buildInlineSpan(
  String rawText, {
  required TextStyle baseStyle,
  required _PulpitPalette palette,
}) {
  final spans = <InlineSpan>[];
  var cursor = 0;

  for (final match in _inlineTokenRegex.allMatches(rawText)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: rawText.substring(cursor, match.start)));
    }

    final linkLabel = match.group(1);
    final boldText = match.group(2) ?? match.group(3);
    final italicText = match.group(4) ?? match.group(5);
    final codeText = match.group(6);

    if (linkLabel != null) {
      spans.add(
        TextSpan(
          text: linkLabel,
          style: baseStyle.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: palette.textSecondary,
          ),
        ),
      );
    } else if (boldText != null) {
      spans.add(
        TextSpan(
          text: boldText,
          style: baseStyle.copyWith(fontWeight: FontWeight.w700),
        ),
      );
    } else if (italicText != null) {
      spans.add(
        TextSpan(
          text: italicText,
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ),
      );
    } else if (codeText != null) {
      spans.add(
        TextSpan(
          text: codeText,
          style: baseStyle.copyWith(
            fontFamily: 'monospace',
            backgroundColor: palette.bgElevated,
          ),
        ),
      );
    }

    cursor = match.end;
  }

  if (cursor < rawText.length) {
    spans.add(TextSpan(text: rawText.substring(cursor)));
  }

  return TextSpan(style: baseStyle, children: spans);
}
