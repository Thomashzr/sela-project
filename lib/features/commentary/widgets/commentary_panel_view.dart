import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/sela_html_content.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/bible_reference_detector.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../shared/widgets/dictionary_lookup_popover.dart';
import '../../../src/rust/api/bible.dart' show BookInfo, ModuleSummary;
import '../../../src/rust/api/study.dart' show CommentaryEntryDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../notes_sermons/widgets/verse_backlinks_section.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/commentary_providers.dart';

/// Callback opcional para seleccionar un archivo `.SQLite3` de comentarios desde disco.
typedef PickCommentaryFileFn = Future<String?> Function();

/// Abre el selector de archivos `.SQLite3` (o usa [onPickCommentaryFile]) e importa el módulo de comentarios.
Future<bool> pickAndImportCommentaryModule({
  required BuildContext context,
  required WidgetRef ref,
  PickCommentaryFileFn? onPickCommentaryFile,
  ValueChanged<String>? onModuleSelected,
}) async {
  try {
    final String? path;
    if (onPickCommentaryFile != null) {
      path = await onPickCommentaryFile();
    } else {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['SQLite3', 'sqlite3', 'sqlite', 'db'],
      );
      final files = picked?.files;
      path = (files == null || files.isEmpty) ? null : files.first.path;
    }

    if (!context.mounted) {
      return false;
    }
    if (path == null || path.trim().isEmpty) {
      return false;
    }

    final imported = await ref
        .read(commentaryModuleImporterProvider.notifier)
        .importCommentaryModule(path, onModuleSelected: onModuleSelected);

    if (!context.mounted) {
      return false;
    }
    showSelaSnackBar(
      context,
      message:
          'Comentario "${imported.title}" (${imported.shortName}) importado.',
    );
    return true;
  } catch (error) {
    if (!context.mounted) {
      return false;
    }
    showSelaSnackBar(
      context,
      message: formatBridgeErrorMessage(
        error,
        fallback: 'No se pudo importar el módulo de comentarios.',
      ),
      isError: true,
    );
    return false;
  }
}

/// Panel sincronizado de comentarios bíblicos (CBA / escritos de Elena de White).
class CommentaryPanelView extends ConsumerWidget {
  /// Identificador único del panel dentro del workspace.
  final String panelId;

  /// Grupo de sincronización actual asignado al panel.
  final LinkSetId linkSetId;

  /// Callback opcional para seleccionar un archivo `.SQLite3` en tests o escritorio.
  final PickCommentaryFileFn? onPickCommentaryFile;

  const CommentaryPanelView({
    super.key,
    required this.panelId,
    required this.linkSetId,
    this.onPickCommentaryFile,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commentaryScrollSync = ref.watch(
      settingsProvider.select((s) => s.commentaryScrollSync),
    );
    final syncedRef = ref.watch(
      panelReferenceProvider(panelId).select((reference) {
        final targetVerse = resolveCommentaryTargetVerse(
          reference,
          commentaryScrollSync: commentaryScrollSync,
        );
        return (
          bookNumber: reference.bookNumber,
          chapter: reference.chapter,
          selectedVerse: reference.selectedVerse,
          verseEnd: reference.selectedVerse != null ? reference.verseEnd : null,
          targetVerse: targetVerse,
          normalizedLabel: reference.selectedVerse != null
              ? reference.normalizedLabel
              : null,
        );
      }),
    );
    final targetReferenceKey = (
      bookNumber: syncedRef.bookNumber,
      chapter: syncedRef.chapter,
      verse: syncedRef.targetVerse,
    );

    final referenceLabel = _resolveReferenceLabel(
      ref,
      bookNumber: syncedRef.bookNumber,
      chapter: syncedRef.chapter,
      selectedVerse: syncedRef.selectedVerse,
      verseEnd: syncedRef.verseEnd,
      targetVerse: syncedRef.targetVerse,
      normalizedLabel: syncedRef.normalizedLabel,
    );
    final modulesAsync = ref.watch(commentaryModulesProvider);
    final modules = modulesAsync.value ?? const <ModuleSummary>[];
    final selectedModuleId = ref.watch(
      workspacePanelByIdProvider(panelId).select((panel) => panel?.moduleId),
    );
    final String? validSelectedModuleId =
        (selectedModuleId != null &&
            modules.any((module) => module.id == selectedModuleId))
        ? selectedModuleId
        : null;

    return Column(
      children: [
        _CommentarySubHeader(
          panelId: panelId,
          referenceLabel: referenceLabel,
          modules: modules,
          selectedModuleId: validSelectedModuleId,
          onPickCommentaryFile: onPickCommentaryFile,
        ),
        Expanded(
          child: _CommentaryBody(
            panelId: panelId,
            targetReferenceKey: targetReferenceKey,
            referenceLabel: referenceLabel,
            modulesAsync: modulesAsync,
            onPickCommentaryFile: onPickCommentaryFile,
          ),
        ),
        VerseBacklinksSection(panelId: panelId, referenceLabel: referenceLabel),
      ],
    );
  }

  String _resolveReferenceLabel(
    WidgetRef ref, {
    required int bookNumber,
    required int chapter,
    required int? selectedVerse,
    required int? verseEnd,
    required int targetVerse,
    required String? normalizedLabel,
  }) {
    final bibleModules =
        ref.watch(bibleModulesProvider).value ?? const <ModuleSummary>[];
    final List<BookInfo> books = bibleModules.isNotEmpty
        ? (ref.watch(bibleBooksByModuleProvider(bibleModules.first.id)).value ??
              const <BookInfo>[])
        : const <BookInfo>[];

    BookInfo? matchedBook;
    for (final book in books) {
      if (book.bookNumber == bookNumber) {
        matchedBook = book;
        break;
      }
    }

    final verseSuffix =
        selectedVerse != null && verseEnd != null && verseEnd > selectedVerse
        ? '$selectedVerse-$verseEnd'
        : '$targetVerse';

    if (matchedBook != null) {
      return '${matchedBook.longName} $chapter:$verseSuffix';
    }
    if (selectedVerse != null &&
        normalizedLabel != null &&
        normalizedLabel.trim().isNotEmpty) {
      return normalizedLabel;
    }
    return 'Libro $bookNumber $chapter:$verseSuffix';
  }
}

class _CommentarySubHeader extends ConsumerWidget {
  final String panelId;
  final String referenceLabel;
  final List<ModuleSummary> modules;
  final String? selectedModuleId;
  final PickCommentaryFileFn? onPickCommentaryFile;

  const _CommentarySubHeader({
    required this.panelId,
    required this.referenceLabel,
    required this.modules,
    required this.selectedModuleId,
    this.onPickCommentaryFile,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isImporting = ref.watch(
      commentaryModuleImporterProvider.select((v) => v.isLoading),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.bookmark_border_outlined,
                size: 14,
                color: colors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  referenceLabel,
                  key: ValueKey('commentary_synced_ref_$panelId'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 30,
                constraints: const BoxConstraints(minWidth: 108, maxWidth: 152),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: colors.bgCanvas,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    key: ValueKey('commentary_module_filter_$panelId'),
                    value: selectedModuleId,
                    isDense: true,
                    elevation: 0,
                    dropdownColor: colors.bgSurface,
                    borderRadius: BorderRadius.circular(8),
                    icon: Icon(
                      Icons.keyboard_arrow_down,
                      size: 16,
                      color: colors.textSecondary,
                    ),
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                    items: <DropdownMenuItem<String?>>[
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          'Todos',
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      for (final module in modules)
                        DropdownMenuItem<String?>(
                          value: module.id,
                          child: Text(
                            module.shortName,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                    onChanged: modules.isEmpty
                        ? null
                        : (String? moduleId) {
                            ref
                                .read(workspacePanelsProvider.notifier)
                                .setPanelModule(panelId, moduleId);
                          },
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.bgCanvas,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: IconButton(
                  key: ValueKey('commentary_import_button_$panelId'),
                  tooltip: isImporting
                      ? 'Importando comentario...'
                      : 'Importar comentario .SQLite3',
                  onPressed: isImporting
                      ? null
                      : () => pickAndImportCommentaryModule(
                          context: context,
                          ref: ref,
                          onPickCommentaryFile: onPickCommentaryFile,
                        ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  iconSize: 16,
                  color: colors.textPrimary,
                  disabledColor: colors.textSecondary.withValues(alpha: 0.4),
                  icon: isImporting
                      ? SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.accentNeutral,
                          ),
                        )
                      : const Icon(Icons.file_upload_outlined),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CommentaryBody extends ConsumerStatefulWidget {
  final String panelId;
  final ({int bookNumber, int chapter, int verse}) targetReferenceKey;
  final String referenceLabel;
  final AsyncValue<List<ModuleSummary>> modulesAsync;
  final PickCommentaryFileFn? onPickCommentaryFile;

  const _CommentaryBody({
    required this.panelId,
    required this.targetReferenceKey,
    required this.referenceLabel,
    required this.modulesAsync,
    this.onPickCommentaryFile,
  });

  @override
  ConsumerState<_CommentaryBody> createState() => _CommentaryBodyState();
}

class _CommentaryBodyState extends ConsumerState<_CommentaryBody> {
  final ScrollController _scrollController = ScrollController();
  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();
  Offset _lastPointerPosition = Offset.zero;
  bool _pendingScrollReset = false;
  bool _scrollResetScheduled = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleScrollReset() {
    if (_scrollResetScheduled) {
      return;
    }
    _scrollResetScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollResetScheduled = false;
      if (!mounted) {
        return;
      }
      if (_scrollController.hasClients) {
        _pendingScrollReset = false;
        if (_scrollController.offset != 0) {
          _scrollController.jumpTo(0);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant _CommentaryBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetReferenceKey != widget.targetReferenceKey) {
      _pendingScrollReset = true;
      _scheduleScrollReset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final modulesAsync = widget.modulesAsync;
    if (modulesAsync.isLoading && !modulesAsync.hasValue) {
      return const _CommentaryLoadingState(
        message: 'Cargando módulos de comentarios...',
      );
    }

    if (modulesAsync.hasError) {
      return _CommentaryErrorState(
        title: 'No se pudieron cargar los módulos de comentarios',
        message: formatBridgeErrorMessage(modulesAsync.error!),
        onRetry: () {
          ref.invalidate(appDiagnosticsProvider);
          ref.invalidate(commentaryModulesProvider);
        },
      );
    }

    final modules = modulesAsync.value ?? const <ModuleSummary>[];
    if (modules.isEmpty) {
      return _EmptyCommentaryModulesState(
        onPickCommentaryFile: widget.onPickCommentaryFile,
      );
    }

    final entriesAsync = ref.watch(
      panelCommentaryEntriesProvider(widget.panelId),
    );

    if (entriesAsync.hasError) {
      return _CommentaryErrorState(
        title: 'No se pudieron cargar los comentarios',
        message: formatBridgeErrorMessage(entriesAsync.error!),
        onRetry: () =>
            ref.invalidate(panelCommentaryEntriesProvider(widget.panelId)),
      );
    }

    if (entriesAsync.isLoading && !entriesAsync.hasValue) {
      return const _CommentaryLoadingState(message: 'Cargando comentarios...');
    }

    final entries = entriesAsync.value ?? const <CommentaryEntryDto>[];
    if (entries.isEmpty) {
      return _EmptyCommentaryForVerseState(
        referenceLabel: widget.referenceLabel,
      );
    }

    if (_pendingScrollReset) {
      _scheduleScrollReset();
    }

    final readingFontSize = ref.watch(readingFontSizeProvider);
    final bodyFontSize = (readingFontSize - 3).clamp(13.0, 20.0);

    return Listener(
      onPointerDown: (event) => _lastPointerPosition = event.position,
      child: SelectionArea(
        contextMenuBuilder: _selectionContextGuard.buildContextMenu,
        child: ListView.separated(
          controller: _scrollController,
          padding: const EdgeInsets.all(16),
          itemCount: entries.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            return _CommentaryEntryCard(
              panelId: widget.panelId,
              entry: entries[index],
              bodyFontSize: bodyFontSize,
              onSecondaryTapBibleUrl: (url, globalPosition, displayLabel) {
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
              onTapStrongUrl: (strongCode, anchorPosition) {
                unawaited(
                  openDictionaryLookup(
                    context: context,
                    ref: ref,
                    query: strongCode,
                    anchorPosition: anchorPosition ?? _lastPointerPosition,
                    panelId: widget.panelId,
                  ),
                );
              },
              onSecondaryTapStrongUrl: (url, globalPosition, displayLabel) {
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
            );
          },
        ),
      ),
    );
  }
}

class _CommentaryEntryCard extends ConsumerWidget {
  final String panelId;
  final CommentaryEntryDto entry;
  final double bodyFontSize;
  final HtmlBibleLinkSecondaryTapFn? onSecondaryTapBibleUrl;
  final void Function(String strongCode, Offset? anchorPosition)?
  onTapStrongUrl;
  final HtmlBibleLinkSecondaryTapFn? onSecondaryTapStrongUrl;

  const _CommentaryEntryCard({
    required this.panelId,
    required this.entry,
    required this.bodyFontSize,
    this.onSecondaryTapBibleUrl,
    this.onTapStrongUrl,
    this.onSecondaryTapStrongUrl,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final fontFamilySetting = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final resolvedFontFamily = resolveReadingFontFamily(fontFamilySetting);
    final resolvedFontFallback = resolveReadingFontFallback(fontFamilySetting);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgElevated,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.borderSubtle, width: 1),
                  ),
                  child: Text(
                    entry.moduleShortName,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.rangeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: colors.borderSubtle),
          const SizedBox(height: 10),
          SelaHtmlContent(
            html: entry.htmlContent,
            factoryBuilder: () => SelaBibleLinkHtmlWidgetFactory(
              onSecondaryTapBibleUrl: onSecondaryTapBibleUrl,
              onSecondaryTapStrongUrl: onSecondaryTapStrongUrl,
            ),
            textStyle: TextStyle(
              fontFamily: resolvedFontFamily,
              fontFamilyFallback: resolvedFontFallback,
              fontSize: bodyFontSize,
              height: 1.65,
              color: colors.textPrimary,
            ),
            onTapUrl: (url) {
              final parsed = parseBibleRefUriRange(url);
              if (parsed != null) {
                ref
                    .read(panelNavigationControllerProvider(panelId))
                    .goToReference(
                      bookNumber: parsed.bookNumber,
                      chapter: parsed.chapter,
                      verseStart: parsed.verseStart,
                      verseEnd: parsed.verseEnd ?? parsed.verseStart,
                    );
                return true;
              }
              final strong = normalizeStrongCode(url);
              if (strong != null) {
                onTapStrongUrl?.call(strong, null);
                return true;
              }
              return false;
            },
          ),
        ],
      ),
    );
  }
}

class _EmptyCommentaryModulesState extends ConsumerWidget {
  final PickCommentaryFileFn? onPickCommentaryFile;

  const _EmptyCommentaryModulesState({this.onPickCommentaryFile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isImporting = ref.watch(
      commentaryModuleImporterProvider.select((v) => v.isLoading),
    );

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
                      Icons.comment_outlined,
                      size: 20,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No hay módulos de comentarios instalados',
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Importá un módulo .SQLite3 de comentarios (CBA o escritos EGW) para estudiarlo sincronizado con la Biblia.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: isImporting
                        ? null
                        : () => pickAndImportCommentaryModule(
                            context: context,
                            ref: ref,
                            onPickCommentaryFile: onPickCommentaryFile,
                          ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isImporting)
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
                            isImporting
                                ? 'Importando comentario...'
                                : 'Importar archivo .SQLite3',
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

class _EmptyCommentaryForVerseState extends StatelessWidget {
  final String referenceLabel;

  const _EmptyCommentaryForVerseState({required this.referenceLabel});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.bgSurface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.notes_outlined,
                  size: 20,
                  color: colors.textSecondary,
                ),
                const SizedBox(height: 10),
                Text(
                  'Sin comentarios para $referenceLabel',
                  textAlign: TextAlign.center,
                  style: textTheme.titleMedium?.copyWith(fontSize: 14),
                ),
                const SizedBox(height: 6),
                Text(
                  'Seleccioná otro versículo o cambiá el filtro de módulo en la cabecera.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommentaryLoadingState extends StatelessWidget {
  final String message;

  const _CommentaryLoadingState({required this.message});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.accentNeutral,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentaryErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _CommentaryErrorState({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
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
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Reintentar'),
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
