import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/sela_html_content.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/bible_reference_detector.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../shared/widgets/dictionary_lookup_popover.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage, readingFontSizeProvider;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show resolveReadingFontFallback, resolveReadingFontFamily, showSelaSnackBar;
import '../../commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart'
    show panelNavigationControllerProvider;
import '../providers/library_providers.dart';
import 'library_reader_helpers.dart';

/// Visor de libros EPUB con soporte de códigos EGW (`{CS 423.1}`), enlaces
/// internos `bible://ref/...` / `doc://...` y citas vivas Markdown.
class EpubReaderPanel extends ConsumerStatefulWidget {
  final String panelId;
  final List<ModuleSummary> modules;
  final ModuleSummary activeModule;
  final PickDocumentFileFn? onPickDocumentFile;

  const EpubReaderPanel({
    super.key,
    required this.panelId,
    required this.modules,
    required this.activeModule,
    this.onPickDocumentFile,
  });

  @override
  ConsumerState<EpubReaderPanel> createState() => _EpubReaderPanelState();
}

class _EpubReaderPanelState extends ConsumerState<EpubReaderPanel> {
  late final ScrollController _scrollController;
  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();
  Offset _lastPointerPosition = Offset.zero;
  String _selectedText = '';
  bool _isImporting = false;
  bool _recentlyCopied = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
  }

  @override
  void didUpdateWidget(covariant EpubReaderPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeModule.id != widget.activeModule.id) {
      _selectedText = '';
      _recentlyCopied = false;
      _scrollToTop();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _goToChapter(int targetChapterIndex) {
    final safeIndex = targetChapterIndex < 0 ? 0 : targetChapterIndex;
    setState(() {
      _selectedText = '';
      _recentlyCopied = false;
    });
    ref
        .read(panelDocumentStateProvider(widget.panelId).notifier)
        .setChapterIndex(safeIndex, clearEgwRefCode: true);
    _scrollToTop();
  }

  Future<void> _handleImport() async {
    if (_isImporting) {
      return;
    }
    setState(() {
      _isImporting = true;
    });
    try {
      await pickAndImportLibraryDocument(
        context: context,
        ref: ref,
        onPickDocumentFile: widget.onPickDocumentFile,
        panelId: widget.panelId,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isImporting = false;
        });
      }
    }
  }

  Future<void> _copyLiveCitation() async {
    final docState = ref.read(panelDocumentStateProvider(widget.panelId));
    final chapterNumber = docState.chapterIndex + 1;
    final chapterHtml = ref
        .read(
          epubChapterHtmlProvider((
            moduleId: widget.activeModule.id,
            chapterIndex: docState.chapterIndex,
          )),
        )
        .value;
    final detectedEgwCode = chapterHtml != null
        ? extractFirstEgwCode(chapterHtml)
        : null;
    final selectedEgwCode = extractFirstEgwCode(_selectedText);
    final effectiveEgwCode =
        selectedEgwCode ?? docState.activeEgwRefCode ?? detectedEgwCode;

    final citation = formatLiveDocumentCitation(
      quoteText: _selectedText,
      moduleId: widget.activeModule.id,
      moduleTitle: widget.activeModule.title,
      locator: 'chapter=$chapterNumber',
      locatorLabel: 'Cap. $chapterNumber',
      egwRefCode: effectiveEgwCode,
    );

    await Clipboard.setData(ClipboardData(text: citation));
    if (!mounted) {
      return;
    }
    setState(() {
      _recentlyCopied = true;
    });
    showSelaSnackBar(context, message: 'Cita viva copiada al portapapeles.');
  }

  Future<void> _openNestedDocUri(String url) async {
    try {
      await ref.read(docNavigationControllerProvider).openDocUri(url);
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

  @override
  Widget build(BuildContext context) {
    ref.listen<PanelDocumentState>(panelDocumentStateProvider(widget.panelId), (
      previous,
      next,
    ) {
      if (previous?.navigationTick != next.navigationTick ||
          previous?.chapterIndex != next.chapterIndex) {
        _selectedText = '';
        if (_recentlyCopied) {
          setState(() {
            _recentlyCopied = false;
          });
        }
        _scrollToTop();
      }
    });

    final colors = context.appColors;
    final fontSize = ref.watch(readingFontSizeProvider);
    final readingFontFamily = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final docState = ref.watch(panelDocumentStateProvider(widget.panelId));
    final chapterIndex = docState.chapterIndex;
    final chapterNumber = chapterIndex + 1;

    final htmlAsync = ref.watch(
      epubChapterHtmlProvider((
        moduleId: widget.activeModule.id,
        chapterIndex: chapterIndex,
      )),
    );

    final chapterHtml = htmlAsync.value;
    final detectedEgwCode = chapterHtml != null
        ? extractFirstEgwCode(chapterHtml)
        : null;
    final selectedEgwCode = extractFirstEgwCode(_selectedText);
    final effectiveEgwCode =
        selectedEgwCode ?? docState.activeEgwRefCode ?? detectedEgwCode;

    return Column(
      children: [
        LibraryReaderToolbar(
          panelId: widget.panelId,
          modules: widget.modules,
          activeModule: widget.activeModule,
          isImporting: _isImporting,
          onImportPressed: _handleImport,
          egwRefCode: effectiveEgwCode,
          egwBadgeKey: const ValueKey('epub_egw_badge'),
          copyCitationButtonKey: const ValueKey(
            'epub_copy_live_citation_button',
          ),
          recentlyCopied: _recentlyCopied,
          onCopyCitationPressed: _copyLiveCitation,
          navigationControls: [
            LibraryToolbarIconButton(
              key: const ValueKey('epub_prev_chapter_button'),
              tooltip: 'Capítulo anterior',
              icon: Icons.chevron_left,
              onPressed: chapterIndex > 0
                  ? () => _goToChapter(chapterIndex - 1)
                  : null,
            ),
            LibraryLocatorChip(
              key: const ValueKey('epub_chapter_indicator'),
              label: 'Cap. $chapterNumber',
            ),
            LibraryToolbarIconButton(
              key: const ValueKey('epub_next_chapter_button'),
              tooltip: 'Capítulo siguiente',
              icon: Icons.chevron_right,
              onPressed: () => _goToChapter(chapterIndex + 1),
            ),
          ],
        ),
        Expanded(
          child: ColoredBox(
            color: colors.bgCanvas,
            child: htmlAsync.when(
              loading: () => const LibraryLoadingState(
                message: 'Cargando capítulo EPUB...',
              ),
              error: (error, _) => LibraryErrorState(
                title: 'No se pudo cargar el capítulo $chapterNumber',
                message: formatBridgeErrorMessage(error),
                onRetry: () => ref.invalidate(
                  epubChapterHtmlProvider((
                    moduleId: widget.activeModule.id,
                    chapterIndex: chapterIndex,
                  )),
                ),
                secondaryAction: chapterIndex > 0
                    ? OutlinedButton(
                        onPressed: () => _goToChapter(chapterIndex - 1),
                        child: const Text('Volver al capítulo anterior'),
                      )
                    : null,
              ),
              data: (html) {
                if (html.trim().isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Este capítulo no contiene texto visible.',
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: colors.textSecondary),
                      ),
                    ),
                  );
                }

                return Listener(
                  onPointerDown: (e) => _lastPointerPosition = e.position,
                  child: SelectionArea(
                    contextMenuBuilder: _selectionContextGuard.buildContextMenu,
                    onSelectionChanged: (SelectedContent? content) {
                      final nextSelectedText = content?.plainText ?? '';
                      final previousEgw = extractFirstEgwCode(_selectedText);
                      final nextEgw = extractFirstEgwCode(nextSelectedText);
                      _selectedText = nextSelectedText;
                      if (previousEgw != nextEgw && mounted) {
                        setState(() {});
                      }
                    },
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 24,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 24,
                            ),
                            decoration: BoxDecoration(
                              color: colors.bgSurface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: colors.borderSubtle,
                                width: 1,
                              ),
                            ),
                            child: SelaHtmlContent(
                              html: html,
                              factoryBuilder: () =>
                                  SelaBibleLinkHtmlWidgetFactory(
                                    onSecondaryTapBibleUrl:
                                        (url, globalPosition, displayLabel) {
                                          _selectionContextGuard.suppressOnce();
                                          unawaited(
                                            showBibleLinkContextMenu(
                                              context: context,
                                              ref: ref,
                                              globalPosition: globalPosition,
                                              uri: url,
                                              panelId: widget.panelId,
                                              displayLabel: displayLabel,
                                            ),
                                          );
                                        },
                                    onSecondaryTapStrongUrl:
                                        (url, globalPosition, displayLabel) {
                                          _selectionContextGuard.suppressOnce();
                                          unawaited(
                                            openDictionaryLookup(
                                              context: context,
                                              ref: ref,
                                              query: url,
                                              anchorPosition: globalPosition,
                                              panelId: widget.panelId,
                                            ),
                                          );
                                        },
                                  ),
                              textStyle: TextStyle(
                                fontFamily: resolveReadingFontFamily(
                                  readingFontFamily,
                                ),
                                fontFamilyFallback: resolveReadingFontFallback(
                                  readingFontFamily,
                                ),
                                fontSize: fontSize,
                                height: 1.65,
                                color: colors.textPrimary,
                              ),
                              onTapUrl: (url) {
                                final parsedBible = parseBibleRefUriRange(url);
                                if (parsedBible != null) {
                                  ref
                                      .read(
                                        panelNavigationControllerProvider(
                                          widget.panelId,
                                        ),
                                      )
                                      .goToReference(
                                        bookNumber: parsedBible.bookNumber,
                                        chapter: parsedBible.chapter,
                                        verseStart: parsedBible.verseStart,
                                        verseEnd:
                                            parsedBible.verseEnd ??
                                            parsedBible.verseStart,
                                      );
                                  return true;
                                }
                                final strong = normalizeStrongCode(url);
                                if (strong != null) {
                                  unawaited(
                                    openDictionaryLookup(
                                      context: context,
                                      ref: ref,
                                      query: strong,
                                      anchorPosition: _lastPointerPosition,
                                      panelId: widget.panelId,
                                    ),
                                  );
                                  return true;
                                }
                                if (isDocUri(url)) {
                                  unawaited(_openNestedDocUri(url));
                                  return true;
                                }
                                return false;
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
