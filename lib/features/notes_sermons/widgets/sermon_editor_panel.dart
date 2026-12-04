import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/bible_reference_detector.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../src/rust/api/notes.dart'
    show CitationResolutionDto, NoteSummaryDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../../commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import '../../library/providers/library_providers.dart'
    show docNavigationControllerProvider, isDocUri;
import '../../pulpit_mode/providers/pulpit_providers.dart';
import '../../pulpit_mode/widgets/preaching_history_dialog.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/notes_providers.dart';

/// Extrae un comando slash válido (`/jn 3:16`, `/rv1909 jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`)
/// a partir del texto de una línea, o devuelve `null` si la línea no es un comando slash.
String? extractSlashCommand(String lineText) {
  final trimmed = lineText.trim();
  if (trimmed.length < 2 || !trimmed.startsWith('/')) {
    return null;
  }
  if (trimmed.startsWith('//')) {
    return null;
  }
  if (trimmed.substring(1).trim().isEmpty) {
    return null;
  }
  return trimmed;
}

/// Garantiza que el Markdown resuelto por un comando slash (`/jn`, `/cba`, `/egw`)
/// incluya un enlace Markdown navegable `[referencia](bible://ref/...)` en su cabecera.
String ensureCitationMarkdownHasBibleLink(CitationResolutionDto citation) {
  final markdown = citation.contentMarkdown;
  final sourceUri = citation.sourceUri.trim();
  if (parseBibleRefUriRange(sourceUri) == null) {
    return markdown;
  }

  final header = citation.headerLabel.trim();
  if (header.isEmpty) {
    return markdown;
  }

  if (markdown.contains('[$header](')) {
    return markdown;
  }

  final boldHeader = '**$header**';
  if (markdown.contains(boldHeader)) {
    return markdown.replaceFirst(boldHeader, '**[$header]($sourceUri)**');
  }
  if (markdown.contains(header)) {
    return markdown.replaceFirst(header, '[$header]($sourceUri)');
  }

  final trimmed = markdown.trimRight();
  if (trimmed.isEmpty) {
    return '> **[$header]($sourceUri)**';
  }
  if (trimmed.trimLeft().startsWith('>')) {
    return '> **[$header]($sourceUri)**\n$trimmed';
  }
  return '$trimmed\n\n— [$header]($sourceUri)';
}

/// Convierte Markdown en un [Document] editable de `appflowy_editor`,
/// garantizando siempre al menos un párrafo inicial editable.
Document buildDocumentFromMarkdown(String markdown) {
  final trimmed = markdown.trim();
  if (trimmed.isEmpty) {
    return Document.blank(withInitialText: true);
  }
  final parsed = markdownToDocument(markdown);
  if (parsed.root.children.isEmpty) {
    return Document.blank(withInitialText: true);
  }
  return parsed;
}

/// Panel minimalista de edición de notas, sermones e ilustraciones con `appflowy_editor`
/// y soporte nativo de comandos slash (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`).
class SermonEditorPanel extends ConsumerStatefulWidget {
  /// Identificador único del panel dentro del workspace.
  final String panelId;

  /// Grupo de sincronización actual asignado al panel (usado al abrir enlaces `bible://ref/...`).
  final LinkSetId linkSetId;

  /// Callback opcional para seleccionar la ruta de exportación de diapositivas `.html`.
  final PickSlideSavePathFn? onPickSlideSavePath;

  const SermonEditorPanel({
    super.key,
    required this.panelId,
    required this.linkSetId,
    this.onPickSlideSavePath,
  });

  @override
  ConsumerState<SermonEditorPanel> createState() => _SermonEditorPanelState();
}

class _SermonEditorPanelState extends ConsumerState<SermonEditorPanel> {
  late EditorState _editorState;
  late final TextEditingController _titleController;
  late final TextEditingController _tagController;
  late final TextEditingController _quickCitationController;
  late final FocusNode _editorFocusNode;
  late final FocusNode _tagFocusNode;
  late final FocusNode _quickCitationFocusNode;

  StreamSubscription<EditorTransactionValue>? _transactionSub;
  final Map<String, TapGestureRecognizer> _linkRecognizers =
      <String, TapGestureRecognizer>{};
  int _loadedRevision = -1;
  bool _isApplyingExternalDocument = false;
  bool _isNotesListExpanded = false;
  bool _isQuickCitationOpen = false;
  bool _isResolvingSlashCommand = false;
  String? _activeSlashCommand;
  String? _slashErrorMessage;

  @override
  void initState() {
    super.initState();
    final initialState = ref.read(noteEditorControllerProvider);
    _loadedRevision = initialState.revision;
    _titleController = TextEditingController(text: initialState.title);
    _tagController = TextEditingController();
    _quickCitationController = TextEditingController();
    _editorFocusNode = FocusNode(debugLabel: 'sela_sermon_editor');
    _tagFocusNode = FocusNode(debugLabel: 'sela_note_tag_input');
    _quickCitationFocusNode = FocusNode(debugLabel: 'sela_quick_citation');
    _editorState = _createAndBindEditorState(initialState.markdownBody);
  }

  @override
  void dispose() {
    _unbindEditorState();
    _disposeLinkRecognizers();
    _editorState.dispose();
    _titleController.dispose();
    _tagController.dispose();
    _quickCitationController.dispose();
    _editorFocusNode.dispose();
    _tagFocusNode.dispose();
    _quickCitationFocusNode.dispose();
    super.dispose();
  }

  void _disposeLinkRecognizers() {
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
  }

  EditorState _createAndBindEditorState(String markdownBody) {
    final editorState = EditorState(
      document: buildDocumentFromMarkdown(markdownBody),
    );
    _transactionSub = editorState.transactionStream.listen(_onTransaction);
    editorState.selectionNotifier.addListener(_onSelectionChanged);
    return editorState;
  }

  void _unbindEditorState() {
    _transactionSub?.cancel();
    _transactionSub = null;
    _editorState.selectionNotifier.removeListener(_onSelectionChanged);
  }

  void _reloadEditorFromState(NoteEditorState nextState) {
    _loadedRevision = nextState.revision;
    _isApplyingExternalDocument = true;
    try {
      if (_titleController.text != nextState.title) {
        _titleController.value = TextEditingValue(
          text: nextState.title,
          selection: TextSelection.collapsed(offset: nextState.title.length),
        );
      }

      _unbindEditorState();
      _disposeLinkRecognizers();
      final previous = _editorState;
      _editorState = _createAndBindEditorState(nextState.markdownBody);
      previous.dispose();
    } finally {
      _isApplyingExternalDocument = false;
    }

    if (mounted) {
      setState(() {
        _activeSlashCommand = null;
        _slashErrorMessage = null;
      });
    }
  }

  void _onTransaction(EditorTransactionValue value) {
    final (time, _, _) = value;
    if (time != TransactionTime.after || _isApplyingExternalDocument) {
      return;
    }

    final markdown = documentToMarkdown(_editorState.document).trimRight();
    ref
        .read(noteEditorControllerProvider.notifier)
        .updateMarkdownBody(markdown);
    _refreshActiveSlashCommand();
  }

  void _onSelectionChanged() {
    _refreshActiveSlashCommand();
  }

  ({Node node, String command})? _currentSlashCommandTarget(
    EditorState editorState,
  ) {
    final selection = editorState.selection;
    if (selection == null || !selection.isCollapsed) {
      return null;
    }
    final node = editorState.getNodeAtPath(selection.start.path);
    final delta = node?.delta;
    if (node == null || delta == null) {
      return null;
    }
    final command = extractSlashCommand(delta.toPlainText());
    if (command == null) {
      return null;
    }
    return (node: node, command: command);
  }

  void _refreshActiveSlashCommand() {
    final detected = _currentSlashCommandTarget(_editorState)?.command;
    if (detected != _activeSlashCommand && mounted) {
      setState(() {
        _activeSlashCommand = detected;
        if (detected != null) {
          _slashErrorMessage = null;
        }
      });
    }
  }

  List<CommandShortcutEvent> _buildCommandShortcutEvents() {
    final slashEnterEvent = CommandShortcutEvent(
      key: 'sela_resolve_slash_command',
      getDescription: () => 'Resolver comando de cita bíblica o comentario',
      command: 'enter,numpad enter',
      handler: (editorState) {
        if (_isResolvingSlashCommand) {
          return KeyEventResult.handled;
        }
        final target = _currentSlashCommandTarget(editorState);
        if (target == null) {
          return KeyEventResult.ignored;
        }
        unawaited(
          _resolveAndReplaceSlashCommand(
            editorState: editorState,
            targetNode: target.node,
            command: target.command,
          ),
        );
        return KeyEventResult.handled;
      },
    );

    return <CommandShortcutEvent>[
      slashEnterEvent,
      ...standardCommandShortcutEvents,
    ];
  }

  List<CharacterShortcutEvent> _buildCharacterShortcutEvents() {
    final slashNewlineEvent = CharacterShortcutEvent(
      key: 'sela_resolve_slash_command_newline',
      character: '\n',
      handler: (editorState) async {
        if (_isResolvingSlashCommand) {
          return true;
        }
        final target = _currentSlashCommandTarget(editorState);
        if (target == null) {
          return false;
        }
        await _resolveAndReplaceSlashCommand(
          editorState: editorState,
          targetNode: target.node,
          command: target.command,
        );
        return true;
      },
    );

    // Excluimos el `slashCommand` genérico de AppFlowy para permitir escribir
    // comandos bíblicos de Sela (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`).
    final baseEvents = standardCharacterShortcutEvents
        .where((event) => event.key != slashCommand.key)
        .toList(growable: false);

    return <CharacterShortcutEvent>[slashNewlineEvent, ...baseEvents];
  }

  Future<void> _resolveAndReplaceSlashCommand({
    required EditorState editorState,
    required Node targetNode,
    required String command,
  }) async {
    if (_isResolvingSlashCommand) {
      return;
    }

    setState(() {
      _isResolvingSlashCommand = true;
      _slashErrorMessage = null;
    });

    try {
      final citation = await ref
          .read(noteEditorControllerProvider.notifier)
          .resolveSlashCommand(command);

      if (!mounted || !identical(editorState, _editorState)) {
        return;
      }

      final liveNode = _findLiveNode(editorState, targetNode);
      final insertedNodes = _buildNodesForCitationMarkdown(
        ensureCitationMarkdownHasBibleLink(citation),
      );
      final trailingParagraph = paragraphNode();

      final transaction = editorState.transaction;
      if (liveNode != null) {
        final targetPath = List<int>.from(liveNode.path);
        transaction.insertNodes(targetPath, <Node>[
          ...insertedNodes,
          trailingParagraph,
        ]);
        transaction.deleteNode(liveNode);
        transaction.afterSelection = Selection.collapsed(
          Position(
            path: <int>[
              ...targetPath.sublist(0, targetPath.length - 1),
              targetPath.last + insertedNodes.length,
            ],
            offset: 0,
          ),
        );
      } else {
        final insertIndex = editorState.document.root.children.length;
        transaction.insertNodes(
          <int>[insertIndex],
          <Node>[...insertedNodes, trailingParagraph],
        );
        transaction.afterSelection = Selection.collapsed(
          Position(path: <int>[insertIndex + insertedNodes.length], offset: 0),
        );
      }

      await editorState.apply(transaction);

      if (mounted) {
        setState(() {
          _activeSlashCommand = null;
          _slashErrorMessage = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _slashErrorMessage = formatBridgeErrorMessage(
            error,
            fallback: 'No se pudo resolver el comando "$command".',
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isResolvingSlashCommand = false;
        });
      }
    }
  }

  Future<void> _insertQuickCitation() async {
    final raw = _quickCitationController.text.trim();
    if (raw.isEmpty || _isResolvingSlashCommand) {
      return;
    }
    final command = raw.startsWith('/') ? raw : '/$raw';

    setState(() {
      _isResolvingSlashCommand = true;
      _slashErrorMessage = null;
    });

    final targetEditorState = _editorState;

    try {
      final citation = await ref
          .read(noteEditorControllerProvider.notifier)
          .resolveSlashCommand(command);

      if (!mounted || !identical(targetEditorState, _editorState)) {
        return;
      }

      final insertedNodes = _buildNodesForCitationMarkdown(
        ensureCitationMarkdownHasBibleLink(citation),
      );
      final trailingParagraph = paragraphNode();

      final selection = targetEditorState.selection;
      final rootChildren = targetEditorState.document.root.children;
      final transaction = targetEditorState.transaction;

      if (selection != null && selection.start.path.isNotEmpty) {
        final currentIndex = selection.start.path.first;
        final currentNode = targetEditorState.getNodeAtPath(<int>[
          currentIndex,
        ]);
        final isEmptyParagraph =
            currentNode != null &&
            currentNode.type == ParagraphBlockKeys.type &&
            (currentNode.delta?.toPlainText().trim().isEmpty ?? true);

        if (isEmptyParagraph) {
          transaction.insertNodes(
            <int>[currentIndex],
            <Node>[...insertedNodes, trailingParagraph],
          );
          transaction.deleteNode(currentNode);
          transaction.afterSelection = Selection.collapsed(
            Position(
              path: <int>[currentIndex + insertedNodes.length],
              offset: 0,
            ),
          );
        } else {
          final insertIndex = currentIndex + 1;
          transaction.insertNodes(
            <int>[insertIndex],
            <Node>[...insertedNodes, trailingParagraph],
          );
          transaction.afterSelection = Selection.collapsed(
            Position(
              path: <int>[insertIndex + insertedNodes.length],
              offset: 0,
            ),
          );
        }
      } else if (rootChildren.length == 1 &&
          rootChildren.first.type == ParagraphBlockKeys.type &&
          (rootChildren.first.delta?.toPlainText().trim().isEmpty ?? true)) {
        final onlyNode = rootChildren.first;
        transaction.insertNodes(
          <int>[0],
          <Node>[...insertedNodes, trailingParagraph],
        );
        transaction.deleteNode(onlyNode);
        transaction.afterSelection = Selection.collapsed(
          Position(path: <int>[insertedNodes.length], offset: 0),
        );
      } else {
        final insertIndex = rootChildren.length;
        transaction.insertNodes(
          <int>[insertIndex],
          <Node>[...insertedNodes, trailingParagraph],
        );
        transaction.afterSelection = Selection.collapsed(
          Position(path: <int>[insertIndex + insertedNodes.length], offset: 0),
        );
      }

      await targetEditorState.apply(transaction);

      if (mounted) {
        _quickCitationController.clear();
        setState(() {
          _isQuickCitationOpen = false;
          _slashErrorMessage = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _slashErrorMessage = formatBridgeErrorMessage(
            error,
            fallback: 'No se pudo resolver el comando "$command".',
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isResolvingSlashCommand = false;
        });
      }
    }
  }

  Node? _findLiveNode(EditorState editorState, Node originalNode) {
    final atSamePath = editorState.getNodeAtPath(originalNode.path);
    if (atSamePath != null && atSamePath.id == originalNode.id) {
      return atSamePath;
    }
    for (final node in editorState.document.root.children) {
      if (node.id == originalNode.id) {
        return node;
      }
    }
    return atSamePath;
  }

  List<Node> _buildNodesForCitationMarkdown(String contentMarkdown) {
    final parsedDoc = markdownToDocument(contentMarkdown);
    final nodes = parsedDoc.root.children
        .map((node) => node.copyWith())
        .toList(growable: false);
    if (nodes.isNotEmpty) {
      return nodes;
    }
    return <Node>[quoteNode(delta: Delta()..insert(contentMarkdown.trim()))];
  }

  void _submitTag() {
    final text = _tagController.text.trim();
    if (text.isEmpty) {
      return;
    }
    ref.read(noteEditorControllerProvider.notifier).addTag(text);
    _tagController.clear();
  }

  Future<void> _openDocUriFromEditor(String href) async {
    try {
      await ref.read(docNavigationControllerProvider).openDocUri(href.trim());
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo abrir la cita del documento.',
        ),
        isError: true,
      );
    }
  }

  Future<void> _openPreachingHistory() async {
    final editorState = ref.read(noteEditorControllerProvider);
    var noteId = editorState.noteId;
    var noteTitle = editorState.title;

    if (noteId == null) {
      if (editorState.isBlankDraft) {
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
    );
  }

  Future<void> _exportSlides() async {
    final editorState = ref.read(noteEditorControllerProvider);
    await exportActiveSermonSlides(
      context: context,
      ref: ref,
      title: editorState.title,
      markdownBody: editorState.markdownBody,
      onPickSlideSavePath: widget.onPickSlideSavePath,
    );
  }

  TapGestureRecognizer _obtainBibleLinkRecognizer(
    String recognizerKey, {
    required int bookNumber,
    required int chapter,
    int? verseStart,
    int? verseEnd,
    required String uri,
    String? displayLabel,
  }) {
    final recognizer = _linkRecognizers.putIfAbsent(
      recognizerKey,
      TapGestureRecognizer.new,
    );
    recognizer.onTap = () {
      openBibleRefNavigation(
        ref,
        bookNumber: bookNumber,
        chapter: chapter,
        verseStart: verseStart,
        verseEnd: verseEnd,
        normalizedLabel: displayLabel,
        sourceLinkSetId: widget.linkSetId,
        panelId: widget.panelId,
      );
    };
    recognizer.onSecondaryTapDown = (details) {
      unawaited(
        showBibleLinkContextMenu(
          context: context,
          ref: ref,
          globalPosition: details.globalPosition,
          uri: uri,
          sourceLinkSetId: widget.linkSetId,
          panelId: widget.panelId,
          displayLabel: displayLabel,
        ),
      );
    };
    return recognizer;
  }

  InlineSpan _decorateTextSpan(
    BuildContext context,
    Node node,
    int index,
    TextInsert text,
    TextSpan before,
    TextSpan after,
  ) {
    final attributes = text.attributes;
    final href = attributes?[AppFlowyRichTextKeys.href] as String?;
    if (href != null) {
      final parsedRef = parseBibleRefUriRange(href);
      if (parsedRef != null) {
        final recognizer = _obtainBibleLinkRecognizer(
          '${node.id}:$index:$href',
          bookNumber: parsedRef.bookNumber,
          chapter: parsedRef.chapter,
          verseStart: parsedRef.verseStart,
          verseEnd: parsedRef.verseEnd,
          uri: href,
          displayLabel: text.text.trim().isEmpty ? null : text.text.trim(),
        );
        return TextSpan(
          style: before.style,
          text: text.text,
          mouseCursor: SystemMouseCursors.click,
          recognizer: recognizer,
        );
      }
      if (isDocUri(href)) {
        final recognizerKey = '${node.id}:$index:$href';
        final recognizer = _linkRecognizers.putIfAbsent(
          recognizerKey,
          TapGestureRecognizer.new,
        );
        recognizer.onTap = () {
          unawaited(_openDocUriFromEditor(href));
        };
        return TextSpan(
          style: before.style,
          text: text.text,
          mouseCursor: SystemMouseCursors.click,
          recognizer: recognizer,
        );
      }
    }

    final isInlineCode = attributes?[AppFlowyRichTextKeys.code] == true;
    if (href == null && !isInlineCode && text.text.trim().isNotEmpty) {
      final detectedRefs = detectBibleReferencesInText(text.text);
      if (detectedRefs.isNotEmpty) {
        final linkColor = Theme.of(context).colorScheme.primary;
        final linkStyle = (before.style ?? const TextStyle()).copyWith(
          color: linkColor,
          decoration: TextDecoration.underline,
          decorationColor: linkColor.withValues(alpha: 0.65),
        );
        final children = <InlineSpan>[];
        var cursor = 0;
        for (final match in detectedRefs) {
          if (match.start > cursor) {
            children.add(
              TextSpan(
                text: text.text.substring(cursor, match.start),
                style: before.style,
              ),
            );
          }
          final recognizer = _obtainBibleLinkRecognizer(
            '${node.id}:$index:${match.start}:${match.uri}',
            bookNumber: match.bookNumber,
            chapter: match.chapter,
            verseStart: match.verseStart,
            verseEnd: match.verseEnd,
            uri: match.uri,
            displayLabel: match.normalizedLabel,
          );
          children.add(
            TextSpan(
              text: match.matchedText,
              style: linkStyle,
              mouseCursor: SystemMouseCursors.click,
              recognizer: recognizer,
            ),
          );
          cursor = match.end;
        }
        if (cursor < text.text.length) {
          children.add(
            TextSpan(
              text: text.text.substring(cursor),
              style: before.style,
            ),
          );
        }
        return TextSpan(style: before.style, children: children);
      }
    }

    return defaultTextSpanDecoratorForAttribute(
      context,
      node,
      index,
      text,
      before,
      after,
    );
  }

  EditorStyle _buildEditorStyle(AppColors colors, double fontSize) {
    final linkColor = Theme.of(context).colorScheme.primary;
    return EditorStyle.desktop(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      maxWidth: 720,
      cursorColor: colors.accentNeutral,
      cursorWidth: 1.8,
      selectionColor: colors.accentNeutral.withValues(alpha: 0.18),
      textSpanDecorator: _decorateTextSpan,
      textStyleConfiguration: TextStyleConfiguration(
        text: TextStyle(
          fontFamily: 'Literata',
          fontFamilyFallback: bibleReadingSerifFallback,
          fontSize: fontSize,
          height: 1.65,
          color: colors.textPrimary,
        ),
        bold: const TextStyle(fontWeight: FontWeight.w700),
        italic: const TextStyle(fontStyle: FontStyle.italic),
        underline: const TextStyle(decoration: TextDecoration.underline),
        strikethrough: const TextStyle(decoration: TextDecoration.lineThrough),
        href: TextStyle(
          color: linkColor,
          decoration: TextDecoration.underline,
          decorationColor: linkColor.withValues(alpha: 0.65),
        ),
        code: TextStyle(
          fontFamily: 'monospace',
          fontSize: (fontSize - 2).clamp(12, 20),
          color: colors.textPrimary,
          backgroundColor: colors.bgElevated,
        ),
      ),
    );
  }

  Map<String, BlockComponentBuilder> _buildBlockComponentBuilders(
    AppColors colors,
    double fontSize,
  ) {
    final placeholderStyle = TextStyle(
      color: colors.textSecondary.withValues(alpha: 0.55),
    );

    return <String, BlockComponentBuilder>{
      ...standardBlockComponentBuilderMap,
      ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
        configuration: standardBlockComponentConfiguration.copyWith(
          padding: (_) => const EdgeInsets.symmetric(vertical: 4),
          placeholderText: (_) =>
              'Escribí tu sermón o usá /jn 3:16, /cba dn 8:14, /egw dn 8:14…',
          placeholderTextStyle: (_, {textSpan}) => placeholderStyle,
        ),
      ),
      QuoteBlockKeys.type: QuoteBlockComponentBuilder(
        configuration: standardBlockComponentConfiguration.copyWith(
          padding: (_) => const EdgeInsets.symmetric(vertical: 6),
          placeholderText: (_) => 'Cita',
          placeholderTextStyle: (_, {textSpan}) => placeholderStyle,
          textStyle: (_, {textSpan}) =>
              TextStyle(color: colors.textPrimary, height: 1.6),
        ),
        iconBuilder: (context, node) => Container(
          alignment: Alignment.centerLeft,
          constraints: const BoxConstraints(minWidth: 16, minHeight: 20),
          padding: const EdgeInsets.only(right: 10),
          child: Container(
            width: 3,
            decoration: BoxDecoration(
              color: colors.textSecondary.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ),
      ),
      HeadingBlockKeys.type: HeadingBlockComponentBuilder(
        configuration: standardBlockComponentConfiguration.copyWith(
          padding: (_) => const EdgeInsets.only(top: 12, bottom: 4),
          placeholderText: (node) =>
              'Encabezado ${node.attributes[HeadingBlockKeys.level] ?? 1}',
          placeholderTextStyle: (_, {textSpan}) => placeholderStyle,
        ),
        textStyleBuilder: (level) {
          final size = switch (level) {
            1 => fontSize + 6,
            2 => fontSize + 3,
            3 => fontSize + 1,
            _ => fontSize,
          };
          return TextStyle(
            fontFamily: 'Inter',
            fontSize: size,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
            height: 1.35,
            letterSpacing: -0.2,
          );
        },
      ),
      DividerBlockKeys.type: DividerBlockComponentBuilder(
        configuration: standardBlockComponentConfiguration.copyWith(
          padding: (_) => const EdgeInsets.symmetric(vertical: 10),
        ),
        lineColor: colors.borderSubtle,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      noteEditorControllerProvider.select((state) => state.revision),
      (previous, next) {
        if (next != _loadedRevision) {
          _reloadEditorFromState(ref.read(noteEditorControllerProvider));
        }
      },
    );

    final colors = context.appColors;
    final fontSize = ref.watch(readingFontSizeProvider);
    final isLoading = ref.watch(
      noteEditorControllerProvider.select((state) => state.isLoading),
    );

    return ColoredBox(
      color: colors.bgSurface,
      child: Column(
        children: [
          _NotesToolbarBar(
            isNotesListExpanded: _isNotesListExpanded,
            isQuickCitationOpen: _isQuickCitationOpen,
            onToggleNotesList: () {
              setState(() {
                _isNotesListExpanded = !_isNotesListExpanded;
              });
            },
            onToggleQuickCitation: () {
              setState(() {
                _isQuickCitationOpen = !_isQuickCitationOpen;
                _slashErrorMessage = null;
              });
              if (_isQuickCitationOpen) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    _quickCitationFocusNode.requestFocus();
                  }
                });
              }
            },
            onCreateNew: () {
              final filter = ref.read(notesTypeFilterProvider);
              unawaited(
                ref
                    .read(noteEditorControllerProvider.notifier)
                    .createNewNote(noteType: filter ?? NoteTypes.sermon),
              );
              if (_isNotesListExpanded) {
                setState(() {
                  _isNotesListExpanded = false;
                });
              }
            },
            onOpenPulpitMode: () => unawaited(
              ref.read(pulpitModeProvider.notifier).enterPulpitMode(),
            ),
            onOpenHistory: () => unawaited(_openPreachingHistory()),
            onExportSlides: () => unawaited(_exportSlides()),
          ),
          if (_isNotesListExpanded)
            _CollapsibleNotesList(
              onNoteSelected: (noteId) {
                unawaited(
                  ref
                      .read(noteEditorControllerProvider.notifier)
                      .openNote(noteId),
                );
                setState(() {
                  _isNotesListExpanded = false;
                });
              },
            ),
          if (_isQuickCitationOpen)
            _QuickCitationBar(
              controller: _quickCitationController,
              focusNode: _quickCitationFocusNode,
              isResolving: _isResolvingSlashCommand,
              onSubmit: _insertQuickCitation,
              onClose: () {
                setState(() {
                  _isQuickCitationOpen = false;
                });
              },
            ),
          _NoteMetadataHeader(
            titleController: _titleController,
            tagController: _tagController,
            tagFocusNode: _tagFocusNode,
            onTitleChanged: (value) => ref
                .read(noteEditorControllerProvider.notifier)
                .updateTitle(value),
            onSubmitTag: _submitTag,
          ),
          if (_activeSlashCommand != null || _isResolvingSlashCommand)
            _ActiveSlashCommandPill(
              command: _activeSlashCommand ?? '',
              isResolving: _isResolvingSlashCommand,
              onResolve: () {
                final target = _currentSlashCommandTarget(_editorState);
                if (target != null) {
                  unawaited(
                    _resolveAndReplaceSlashCommand(
                      editorState: _editorState,
                      targetNode: target.node,
                      command: target.command,
                    ),
                  );
                }
              },
            ),
          if (_slashErrorMessage != null)
            _SlashErrorBanner(
              message: _slashErrorMessage!,
              onDismiss: () {
                setState(() {
                  _slashErrorMessage = null;
                });
              },
            ),
          Expanded(
            child: isLoading
                ? Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: colors.textSecondary,
                      ),
                    ),
                  )
                : AppFlowyEditor(
                    key: ValueKey('sela_appflowy_editor_$_loadedRevision'),
                    editorState: _editorState,
                    focusNode: _editorFocusNode,
                    editorStyle: _buildEditorStyle(colors, fontSize),
                    blockComponentBuilders: _buildBlockComponentBuilders(
                      colors,
                      fontSize,
                    ),
                    characterShortcutEvents: _buildCharacterShortcutEvents(),
                    commandShortcutEvents: _buildCommandShortcutEvents(),
                  ),
          ),
        ],
      ),
    );
  }
}

class _NotesToolbarBar extends ConsumerWidget {
  final bool isNotesListExpanded;
  final bool isQuickCitationOpen;
  final VoidCallback onToggleNotesList;
  final VoidCallback onToggleQuickCitation;
  final VoidCallback onCreateNew;
  final VoidCallback onOpenPulpitMode;
  final VoidCallback onOpenHistory;
  final VoidCallback onExportSlides;

  const _NotesToolbarBar({
    required this.isNotesListExpanded,
    required this.isQuickCitationOpen,
    required this.onToggleNotesList,
    required this.onToggleQuickCitation,
    required this.onCreateNew,
    required this.onOpenPulpitMode,
    required this.onOpenHistory,
    required this.onExportSlides,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final notesAsync = ref.watch(notesListProvider);
    final notesCount = notesAsync.value?.length ?? 0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 5,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InkWell(
            key: const ValueKey('notes_list_toggle_button'),
            borderRadius: BorderRadius.circular(5),
            onTap: onToggleNotesList,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: isNotesListExpanded
                    ? colors.bgElevated
                    : colors.bgSurface,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: colors.borderSubtle, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_outlined,
                    size: 13,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Notas',
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.textPrimary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '($notesCount)',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    isNotesListExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 14,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ToolbarChipButton(
                buttonKey: const ValueKey('notes_quick_citation_button'),
                tooltip: 'Insertar cita con comando slash (/jn, /cba, /egw)',
                icon: Icons.format_quote_outlined,
                label: '/ Cita',
                isActive: isQuickCitationOpen,
                onTap: onToggleQuickCitation,
              ),
              _ToolbarChipButton(
                buttonKey: const ValueKey('notes_new_button'),
                tooltip: 'Crear nueva nota o sermón',
                icon: Icons.add,
                label: 'Nueva',
                onTap: onCreateNew,
              ),
              _ToolbarChipButton(
                buttonKey: const ValueKey('sermon_editor_pulpit_button'),
                tooltip: 'Abrir en Modo Púlpito (F11)',
                icon: Icons.present_to_all_outlined,
                label: 'Púlpito',
                onTap: onOpenPulpitMode,
              ),
              _ToolbarChipButton(
                buttonKey: const ValueKey('sermon_editor_history_button'),
                tooltip: 'Historial de predicación del sermón',
                icon: Icons.history_outlined,
                label: 'Historial',
                onTap: onOpenHistory,
              ),
              _ToolbarChipButton(
                buttonKey: const ValueKey('sermon_editor_export_slides_button'),
                tooltip: 'Exportar diapositivas HTML 16:9',
                icon: Icons.slideshow_outlined,
                label: 'Exportar diapositivas',
                onTap: onExportSlides,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolbarChipButton extends StatelessWidget {
  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _ToolbarChipButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.label,
    this.isActive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: isActive ? colors.bgElevated : colors.bgSurface,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: colors.borderSubtle, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: colors.textSecondary),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.textPrimary,
                    fontSize: 12,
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

class _CollapsibleNotesList extends ConsumerWidget {
  final ValueChanged<String> onNoteSelected;

  const _CollapsibleNotesList({required this.onNoteSelected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final activeFilter = ref.watch(notesTypeFilterProvider);
    final activeNoteId = ref.watch(activeNoteIdProvider);
    final notesAsync = ref.watch(notesListProvider);

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 210),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _FilterChipButton(
                    key: const ValueKey('notes_filter_all'),
                    label: 'Todos',
                    selected: activeFilter == null,
                    onTap: () => ref
                        .read(notesTypeFilterProvider.notifier)
                        .setFilter(null),
                  ),
                  const SizedBox(width: 6),
                  for (final type in NoteTypes.values) ...[
                    _FilterChipButton(
                      key: ValueKey('notes_filter_$type'),
                      label: NoteTypes.label(type),
                      selected: activeFilter == type,
                      onTap: () => ref
                          .read(notesTypeFilterProvider.notifier)
                          .setFilter(type),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          Flexible(
            child: notesAsync.when(
              loading: () => Padding(
                padding: const EdgeInsets.all(14),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.textSecondary,
                  ),
                ),
              ),
              error: (error, _) => Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  formatBridgeErrorMessage(
                    error,
                    fallback: 'No se pudieron cargar las notas.',
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
              data: (notes) {
                if (notes.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Sin notas en esta categoría.',
                        style: textTheme.bodySmall,
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  itemCount: notes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final note = notes[index];
                    final isSelected = note.id == activeNoteId;
                    return _NoteListRow(
                      note: note,
                      isSelected: isSelected,
                      onTap: () => onNoteSelected(note.id),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteListRow extends StatelessWidget {
  final NoteSummaryDto note;
  final bool isSelected;
  final VoidCallback onTap;

  const _NoteListRow({
    required this.note,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      key: ValueKey('notes_list_item_${note.id}'),
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? colors.bgElevated : colors.bgSurface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? colors.accentNeutral : colors.borderSubtle,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                note.title.trim().isEmpty ? 'Sin título' : note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.bgCanvas,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: colors.borderSubtle, width: 1),
              ),
              child: Text(
                NoteTypes.label(note.noteType),
                style: textTheme.labelSmall?.copyWith(fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? colors.accentNeutral : colors.bgSurface,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: selected ? colors.accentNeutral : colors.borderSubtle,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            fontSize: 11,
            color: selected
                ? (isDark ? colors.bgCanvas : colors.bgSurface)
                : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _QuickCitationBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isResolving;
  final Future<void> Function() onSubmit;
  final VoidCallback onClose;

  const _QuickCitationBar({
    required this.controller,
    required this.focusNode,
    required this.isResolving,
    required this.onSubmit,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.format_quote_outlined,
            size: 15,
            color: colors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 30,
              child: TextField(
                key: const ValueKey('notes_quick_citation_field'),
                controller: controller,
                focusNode: focusNode,
                enabled: !isResolving,
                onSubmitted: (_) => unawaited(onSubmit()),
                style: textTheme.bodyMedium,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: colors.bgSurface,
                  hintText: '/jn 3:16 · /rv1909 jn 3:16 · /cba dn 8:14 · /egw dn 8:14',
                  hintStyle: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary.withValues(alpha: 0.75),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(5),
                    borderSide: BorderSide(
                      color: colors.borderSubtle,
                      width: 1,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(5),
                    borderSide: BorderSide(
                      color: colors.accentNeutral,
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            height: 30,
            child: OutlinedButton(
              key: const ValueKey('notes_quick_citation_submit'),
              onPressed: isResolving ? null : () => unawaited(onSubmit()),
              style: OutlinedButton.styleFrom(
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 30),
              ),
              child: isResolving
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: colors.textSecondary,
                      ),
                    )
                  : const Text('Insertar'),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onClose,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 14, color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteMetadataHeader extends ConsumerWidget {
  final TextEditingController titleController;
  final TextEditingController tagController;
  final FocusNode tagFocusNode;
  final ValueChanged<String> onTitleChanged;
  final VoidCallback onSubmitTag;

  const _NoteMetadataHeader({
    required this.titleController,
    required this.tagController,
    required this.tagFocusNode,
    required this.onTitleChanged,
    required this.onSubmitTag,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final noteType = ref.watch(
      noteEditorControllerProvider.select((state) => state.noteType),
    );
    final tags = ref.watch(
      noteEditorControllerProvider.select((state) => state.tags),
    );
    final saveStatus = ref.watch(
      noteEditorControllerProvider.select((state) => state.saveStatus),
    );
    final errorMessage = ref.watch(
      noteEditorControllerProvider.select((state) => state.errorMessage),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('notes_title_field'),
                  controller: titleController,
                  onChanged: onTitleChanged,
                  style: textTheme.titleLarge?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: 'Título del sermón o nota…',
                    hintStyle: textTheme.titleLarge?.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      color: colors.textSecondary.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _SaveStatusBadge(
                status: saveStatus,
                errorMessage: errorMessage,
                onRetry: () => unawaited(
                  ref.read(noteEditorControllerProvider.notifier).saveNow(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _NoteTypeSegmentedControl(
                selectedType: noteType,
                onSelect: (type) => ref
                    .read(noteEditorControllerProvider.notifier)
                    .updateNoteType(type),
              ),
              for (final tag in tags)
                _NoteTagChip(
                  tag: tag,
                  onRemove: () => ref
                      .read(noteEditorControllerProvider.notifier)
                      .removeTag(tag),
                ),
              _InlineTagInput(
                controller: tagController,
                focusNode: tagFocusNode,
                onSubmit: onSubmitTag,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NoteTypeSegmentedControl extends StatelessWidget {
  final String selectedType;
  final ValueChanged<String> onSelect;

  const _NoteTypeSegmentedControl({
    required this.selectedType,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const ValueKey('notes_type_selector'),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      padding: const EdgeInsets.all(2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final type in NoteTypes.values)
              InkWell(
                key: ValueKey('notes_type_option_$type'),
                borderRadius: BorderRadius.circular(4),
                onTap: () => onSelect(type),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: selectedType == type
                        ? colors.accentNeutral
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    NoteTypes.label(type),
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: selectedType == type
                          ? (isDark ? colors.bgCanvas : colors.bgSurface)
                          : colors.textSecondary,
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

class _NoteTagChip extends StatelessWidget {
  final String tag;
  final VoidCallback onRemove;

  const _NoteTagChip({required this.tag, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: ValueKey('notes_tag_chip_$tag'),
      padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '#$tag',
            style: textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            key: ValueKey('notes_remove_tag_$tag'),
            borderRadius: BorderRadius.circular(4),
            onTap: onRemove,
            child: Padding(
              padding: const EdgeInsets.all(1),
              child: Icon(Icons.close, size: 12, color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineTagInput extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSubmit;

  const _InlineTagInput({
    required this.controller,
    required this.focusNode,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: 24,
      width: 132,
      padding: const EdgeInsets.only(left: 7, right: 3),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('notes_add_tag_field'),
              controller: controller,
              focusNode: focusNode,
              onSubmitted: (_) => onSubmit(),
              style: textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: colors.textPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                hintText: '+ Etiqueta',
                hintStyle: textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: colors.textSecondary.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
          InkWell(
            key: const ValueKey('notes_add_tag_button'),
            borderRadius: BorderRadius.circular(4),
            onTap: onSubmit,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(Icons.add, size: 13, color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveStatusBadge extends StatelessWidget {
  final NoteSaveStatus status;
  final String? errorMessage;
  final VoidCallback onRetry;

  const _SaveStatusBadge({
    required this.status,
    required this.errorMessage,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final errorColor = Theme.of(context).colorScheme.error;
    final textTheme = Theme.of(context).textTheme;

    final (String label, IconData icon, Color iconColor) = switch (status) {
      NoteSaveStatus.idle => (
        'Borrador',
        Icons.edit_note_outlined,
        colors.textSecondary,
      ),
      NoteSaveStatus.dirty => (
        'Sin guardar',
        Icons.circle,
        colors.textSecondary,
      ),
      NoteSaveStatus.saving => ('Guardando…', Icons.sync, colors.textSecondary),
      NoteSaveStatus.saved => ('Guardado', Icons.check, colors.textSecondary),
      NoteSaveStatus.error => ('Error', Icons.error_outline, errorColor),
    };

    final child = Container(
      key: const ValueKey('notes_save_status'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: status == NoteSaveStatus.error
              ? errorColor
              : colors.borderSubtle,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: status == NoteSaveStatus.dirty ? 7 : 12,
            color: iconColor,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: status == NoteSaveStatus.error
                  ? errorColor
                  : colors.textSecondary,
            ),
          ),
        ],
      ),
    );

    if (status == NoteSaveStatus.error) {
      return Tooltip(
        message: errorMessage ?? 'Error al guardar. Clic para reintentar.',
        child: InkWell(
          borderRadius: BorderRadius.circular(5),
          onTap: onRetry,
          child: child,
        ),
      );
    }

    return child;
  }
}

class _ActiveSlashCommandPill extends StatelessWidget {
  final String command;
  final bool isResolving;
  final VoidCallback onResolve;

  const _ActiveSlashCommandPill({
    required this.command,
    required this.isResolving,
    required this.onResolve,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const ValueKey('notes_slash_command_pill'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.format_quote_outlined,
            size: 14,
            color: colors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isResolving
                  ? 'Resolviendo cita $command…'
                  : 'Comando detectado: $command',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: colors.textPrimary),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: colors.bgSurface,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: Text(
              'Enter',
              style: textTheme.labelSmall?.copyWith(fontSize: 10),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 24,
            child: OutlinedButton(
              key: const ValueKey('notes_slash_resolve_button'),
              onPressed: isResolving ? null : onResolve,
              style: OutlinedButton.styleFrom(
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 24),
                textStyle: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              child: const Text('Insertar'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SlashErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  const _SlashErrorBanner({required this.message, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final errorColor = Theme.of(context).colorScheme.error;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const ValueKey('notes_slash_error_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        border: Border(
          bottom: BorderSide(
            color: errorColor.withValues(alpha: 0.45),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 15, color: errorColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(color: colors.textPrimary),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onDismiss,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(Icons.close, size: 14, color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
