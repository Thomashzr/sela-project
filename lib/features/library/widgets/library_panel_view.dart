import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/library_providers.dart';
import 'epub_reader_panel.dart';
import 'library_reader_helpers.dart';
import 'pdf_reader_panel.dart';

/// Panel contenedor de Biblioteca para leer documentos PDF y EPUB instalados.
class LibraryPanelView extends ConsumerWidget {
  final String panelId;
  final LinkSetId linkSetId;
  final PickDocumentFileFn? onPickDocumentFile;
  final PdfViewerCanvasBuilder? pdfCanvasBuilder;

  const LibraryPanelView({
    super.key,
    required this.panelId,
    required this.linkSetId,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modulesAsync = ref.watch(libraryModulesProvider);

    if (modulesAsync.isLoading && !modulesAsync.hasValue) {
      return const LibraryLoadingState(
        message: 'Cargando documentos de la biblioteca...',
      );
    }

    if (modulesAsync.hasError) {
      return LibraryErrorState(
        title: 'No se pudieron cargar los documentos',
        message: formatBridgeErrorMessage(modulesAsync.error!),
        onRetry: () {
          ref.invalidate(appDiagnosticsProvider);
          ref.invalidate(libraryModulesProvider);
        },
      );
    }

    final modules = modulesAsync.valueOrNull ?? const <ModuleSummary>[];
    if (modules.isEmpty) {
      return _EmptyLibraryState(
        panelId: panelId,
        onPickDocumentFile: onPickDocumentFile,
      );
    }

    final effectiveModuleId = ref.watch(
      panelEffectiveLibraryModuleIdProvider(panelId),
    );
    ModuleSummary activeModule = modules.first;
    if (effectiveModuleId != null) {
      for (final module in modules) {
        if (module.id == effectiveModuleId) {
          activeModule = module;
          break;
        }
      }
    }

    if (activeModule.moduleType.toLowerCase() == 'pdf') {
      return PdfReaderPanel(
        panelId: panelId,
        modules: modules,
        activeModule: activeModule,
        onPickDocumentFile: onPickDocumentFile,
        pdfCanvasBuilder: pdfCanvasBuilder,
      );
    }

    return EpubReaderPanel(
      panelId: panelId,
      modules: modules,
      activeModule: activeModule,
      onPickDocumentFile: onPickDocumentFile,
    );
  }
}

class _EmptyLibraryState extends ConsumerStatefulWidget {
  final String panelId;
  final PickDocumentFileFn? onPickDocumentFile;

  const _EmptyLibraryState({required this.panelId, this.onPickDocumentFile});

  @override
  ConsumerState<_EmptyLibraryState> createState() => _EmptyLibraryStateState();
}

class _EmptyLibraryStateState extends ConsumerState<_EmptyLibraryState> {
  bool _isImporting = false;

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
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: Icon(
                      Icons.local_library_outlined,
                      size: 20,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No hay documentos en la biblioteca',
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Importá libros en PDF o EPUB (incluidos escritos de Elena de White con códigos {CS 423.1}) para leerlos y copiar citas vivas.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('library_empty_import_button'),
                    onPressed: _isImporting ? null : _handleImport,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isImporting)
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgSurface,
                            ),
                          )
                        else
                          const Icon(Icons.file_upload_outlined, size: 16),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _isImporting
                                ? 'Importando documento...'
                                : 'Importar PDF / EPUB',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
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
