import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show showSelaSnackBar;
import '../providers/library_providers.dart';
import 'library_reader_helpers.dart';

/// Configuración entregada a un [PdfViewerCanvasBuilder] personalizado o de tests.
class PdfViewerCanvasConfig {
  final String filePath;
  final PdfViewerController controller;
  final int pageNumber;
  final ValueChanged<int> onPageNumberChanged;
  final ValueChanged<int?> onPageCountChanged;
  final ValueChanged<String> onSelectedTextChanged;

  const PdfViewerCanvasConfig({
    required this.filePath,
    required this.controller,
    required this.pageNumber,
    required this.onPageNumberChanged,
    required this.onPageCountChanged,
    required this.onSelectedTextChanged,
  });
}

/// Builder opcional para reemplazar el canvas nativo `PdfViewer.file` en tests.
typedef PdfViewerCanvasBuilder = Widget Function(
  BuildContext context,
  PdfViewerCanvasConfig config,
);

/// Visor de documentos PDF basado en `pdfrx` con soporte de citas vivas `doc://`.
class PdfReaderPanel extends ConsumerStatefulWidget {
  final String panelId;
  final List<ModuleSummary> modules;
  final ModuleSummary activeModule;
  final PickDocumentFileFn? onPickDocumentFile;
  final PdfViewerCanvasBuilder? pdfCanvasBuilder;

  const PdfReaderPanel({
    super.key,
    required this.panelId,
    required this.modules,
    required this.activeModule,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
  });

  @override
  ConsumerState<PdfReaderPanel> createState() => _PdfReaderPanelState();
}

class _PdfReaderPanelState extends ConsumerState<PdfReaderPanel> {
  late final PdfViewerController _pdfController;
  int? _pageCount;
  String _selectedText = '';
  bool _isImporting = false;
  bool _recentlyCopied = false;
  String? _lastLookedUpKey;

  @override
  void initState() {
    super.initState();
    _pdfController = PdfViewerController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final docState = ref.read(panelDocumentStateProvider(widget.panelId));
      if (docState.activeEgwRefCode == null) {
        unawaited(
          _lookupEgwForPage(widget.activeModule.id, docState.pageNumber),
        );
      }
    });
  }

  @override
  void didUpdateWidget(covariant PdfReaderPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeModule.id != widget.activeModule.id) {
      _pageCount = null;
      _selectedText = '';
      _recentlyCopied = false;
      _lastLookedUpKey = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final docState = ref.read(panelDocumentStateProvider(widget.panelId));
        if (docState.activeEgwRefCode == null) {
          unawaited(
            _lookupEgwForPage(widget.activeModule.id, docState.pageNumber),
          );
        }
      });
    }
  }

  Future<void> _lookupEgwForPage(String moduleId, int pageNumber) async {
    final lookupKey = '$moduleId:$pageNumber';
    if (_lastLookedUpKey == lookupKey) {
      return;
    }
    _lastLookedUpKey = lookupKey;

    try {
      final location = await ref.read(
        docLocationProvider('doc://$moduleId#page=$pageNumber').future,
      );
      if (!mounted || widget.activeModule.id != moduleId) {
        return;
      }
      final currentPage = ref
          .read(panelDocumentStateProvider(widget.panelId))
          .pageNumber;
      if (currentPage != pageNumber) {
        return;
      }
      ref
          .read(panelDocumentStateProvider(widget.panelId).notifier)
          .setActiveEgwRefCode(location.egwRefCode);
    } catch (_) {
      // Silencioso: no todos los PDF tienen índice o código EGW por página.
    }
  }

  void _handleCanvasPageChanged(int nextPage) {
    if (!mounted) {
      return;
    }
    final currentState = ref.read(panelDocumentStateProvider(widget.panelId));
    if (nextPage == currentState.pageNumber) {
      if (currentState.activeEgwRefCode == null) {
        unawaited(_lookupEgwForPage(widget.activeModule.id, nextPage));
      }
      return;
    }

    if (_recentlyCopied) {
      setState(() {
        _recentlyCopied = false;
      });
    }
    ref
        .read(panelDocumentStateProvider(widget.panelId).notifier)
        .setPageNumber(nextPage, clearEgwRefCode: true);
    unawaited(_lookupEgwForPage(widget.activeModule.id, nextPage));
  }

  void _goToPage(int targetPage) {
    final maxPage = _pageCount;
    final clamped = maxPage != null
        ? targetPage.clamp(1, maxPage)
        : (targetPage < 1 ? 1 : targetPage);

    final currentState = ref.read(panelDocumentStateProvider(widget.panelId));
    if (clamped == currentState.pageNumber) {
      if (_pdfController.isReady) {
        unawaited(_pdfController.goToPage(pageNumber: clamped));
      }
      if (currentState.activeEgwRefCode == null) {
        unawaited(_lookupEgwForPage(widget.activeModule.id, clamped));
      }
      return;
    }

    setState(() {
      _recentlyCopied = false;
    });

    ref
        .read(panelDocumentStateProvider(widget.panelId).notifier)
        .setPageNumber(clamped, clearEgwRefCode: true);

    if (_pdfController.isReady) {
      unawaited(_pdfController.goToPage(pageNumber: clamped));
    }

    unawaited(_lookupEgwForPage(widget.activeModule.id, clamped));
  }

  Future<void> _copyLiveCitation() async {
    final docState = ref.read(panelDocumentStateProvider(widget.panelId));
    final page = docState.pageNumber;
    final citation = formatLiveDocumentCitation(
      quoteText: _selectedText,
      moduleId: widget.activeModule.id,
      moduleTitle: widget.activeModule.title,
      locator: 'page=$page',
      locatorLabel: 'Pág. $page',
      egwRefCode: docState.activeEgwRefCode,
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

  @override
  Widget build(BuildContext context) {
    ref.listen<PanelDocumentState>(panelDocumentStateProvider(widget.panelId), (
      previous,
      next,
    ) {
      if (previous?.navigationTick != next.navigationTick) {
        if (_recentlyCopied) {
          setState(() {
            _recentlyCopied = false;
          });
        }
        if (_pdfController.isReady &&
            _pdfController.pageNumber != next.pageNumber) {
          unawaited(_pdfController.goToPage(pageNumber: next.pageNumber));
        }
        if (next.activeEgwRefCode == null) {
          unawaited(_lookupEgwForPage(widget.activeModule.id, next.pageNumber));
        }
      }
    });

    final docState = ref.watch(panelDocumentStateProvider(widget.panelId));
    final pageNumber = docState.pageNumber;
    final canGoPrev = pageNumber > 1;
    final canGoNext = _pageCount == null || pageNumber < _pageCount!;
    final pageLabel = _pageCount != null
        ? 'Pág. $pageNumber / $_pageCount'
        : 'Pág. $pageNumber';

    final pathAsync = ref.watch(documentPathProvider(widget.activeModule.id));

    return Column(
      children: [
        LibraryReaderToolbar(
          panelId: widget.panelId,
          modules: widget.modules,
          activeModule: widget.activeModule,
          isImporting: _isImporting,
          onImportPressed: _handleImport,
          egwRefCode: docState.activeEgwRefCode,
          egwBadgeKey: const ValueKey('pdf_egw_badge'),
          copyCitationButtonKey: const ValueKey(
            'pdf_copy_live_citation_button',
          ),
          recentlyCopied: _recentlyCopied,
          onCopyCitationPressed: _copyLiveCitation,
          navigationControls: [
            LibraryToolbarIconButton(
              key: const ValueKey('pdf_prev_page_button'),
              tooltip: 'Página anterior',
              icon: Icons.chevron_left,
              onPressed: canGoPrev ? () => _goToPage(pageNumber - 1) : null,
            ),
            LibraryLocatorChip(
              key: const ValueKey('pdf_page_indicator'),
              label: pageLabel,
            ),
            LibraryToolbarIconButton(
              key: const ValueKey('pdf_next_page_button'),
              tooltip: 'Página siguiente',
              icon: Icons.chevron_right,
              onPressed: canGoNext ? () => _goToPage(pageNumber + 1) : null,
            ),
            LibraryToolbarIconButton(
              key: const ValueKey('pdf_zoom_out_button'),
              tooltip: 'Reducir zoom',
              icon: Icons.zoom_out_outlined,
              onPressed: () {
                if (_pdfController.isReady) {
                  unawaited(_pdfController.zoomDown());
                }
              },
            ),
            LibraryToolbarIconButton(
              key: const ValueKey('pdf_zoom_in_button'),
              tooltip: 'Aumentar zoom',
              icon: Icons.zoom_in_outlined,
              onPressed: () {
                if (_pdfController.isReady) {
                  unawaited(_pdfController.zoomUp());
                }
              },
            ),
          ],
        ),
        Expanded(
          child: pathAsync.when(
            loading: () =>
                const LibraryLoadingState(message: 'Cargando documento PDF...'),
            error: (error, _) => LibraryErrorState(
              title: 'No se pudo abrir el documento PDF',
              message: formatBridgeErrorMessage(error),
              onRetry: () =>
                  ref.invalidate(documentPathProvider(widget.activeModule.id)),
            ),
            data: (filePath) {
              if (widget.pdfCanvasBuilder != null) {
                return widget.pdfCanvasBuilder!(
                  context,
                  PdfViewerCanvasConfig(
                    filePath: filePath,
                    controller: _pdfController,
                    pageNumber: pageNumber,
                    onPageNumberChanged: _handleCanvasPageChanged,
                    onPageCountChanged: (count) {
                      if (!mounted || count == _pageCount) {
                        return;
                      }
                      setState(() {
                        _pageCount = count;
                      });
                    },
                    onSelectedTextChanged: (text) {
                      _selectedText = text;
                    },
                  ),
                );
              }

              return _NativePdfCanvas(
                moduleId: widget.activeModule.id,
                filePath: filePath,
                controller: _pdfController,
                initialPageNumber: pageNumber,
                onPageCountResolved: (count) {
                  if (!mounted || count == _pageCount) {
                    return;
                  }
                  setState(() {
                    _pageCount = count;
                  });
                },
                onPageChanged: _handleCanvasPageChanged,
                onSelectedTextChanged: (text) {
                  _selectedText = text;
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _NativePdfCanvas extends StatefulWidget {
  final String moduleId;
  final String filePath;
  final PdfViewerController controller;
  final int initialPageNumber;
  final ValueChanged<int> onPageCountResolved;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<String> onSelectedTextChanged;

  const _NativePdfCanvas({
    required this.moduleId,
    required this.filePath,
    required this.controller,
    required this.initialPageNumber,
    required this.onPageCountResolved,
    required this.onPageChanged,
    required this.onSelectedTextChanged,
  });

  @override
  State<_NativePdfCanvas> createState() => _NativePdfCanvasState();
}

class _NativePdfCanvasState extends State<_NativePdfCanvas> {
  int _selectionSeq = 0;

  @override
  void didUpdateWidget(covariant _NativePdfCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.moduleId != widget.moduleId) {
      _selectionSeq += 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return PdfViewer.file(
      widget.filePath,
      key: ValueKey('pdf_native_viewer_${widget.moduleId}'),
      controller: widget.controller,
      initialPageNumber: widget.initialPageNumber,
      params: PdfViewerParams(
        backgroundColor: colors.bgCanvas,
        pageDropShadow: null,
        onViewerReady: (document, pdfController) {
          widget.onPageCountResolved(document.pages.length);
          if (widget.initialPageNumber > 1 &&
              pdfController.pageNumber != widget.initialPageNumber) {
            unawaited(
              pdfController.goToPage(pageNumber: widget.initialPageNumber),
            );
          }
        },
        onPageChanged: (pageNumber) {
          if (pageNumber != null && pageNumber >= 1) {
            widget.onPageChanged(pageNumber);
          }
        },
        textSelectionParams: PdfTextSelectionParams(
          enabled: true,
          onTextSelectionChange: (selection) async {
            final seq = ++_selectionSeq;
            final capturedModuleId = widget.moduleId;
            if (!selection.hasSelectedText) {
              widget.onSelectedTextChanged('');
              return;
            }
            final cached = selection.selectedTextIfLoaded;
            if (cached != null) {
              widget.onSelectedTextChanged(cached);
              return;
            }
            final loaded = await selection.getSelectedText();
            if (!mounted ||
                seq != _selectionSeq ||
                widget.moduleId != capturedModuleId) {
              return;
            }
            widget.onSelectedTextChanged(loaded);
          },
        ),
        loadingBannerBuilder: (_, _, _) =>
            const LibraryLoadingState(message: 'Renderizando páginas PDF...'),
        errorBannerBuilder: (_, error, _, _) => LibraryErrorState(
          title: 'Error al renderizar el PDF',
          message: formatBridgeErrorMessage(error),
          onRetry: widget.controller.invalidate,
        ),
      ),
    );
  }
}
