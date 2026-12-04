import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/sela_html_content.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/utils/bible_reference_detector.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../../src/rust/api/dictionary.dart' show DictionaryEntryDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage, readingFontSizeProvider;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show resolveReadingFontFallback, resolveReadingFontFamily, showSelaSnackBar;
import '../../commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import '../../module_store/widgets/module_store_dialog.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/dictionary_providers.dart';

/// Callback opcional para seleccionar un archivo `.dictionary.SQLite3` en tests o escritorio.
typedef PickDictionaryFileFn = Future<String?> Function();

/// Panel y sección Material Design 3 de Diccionario Bíblico y Códigos Strong.
///
/// Puede montarse en pantalla completa desde el `NavigationRail` (`panelId == null`)
/// o como panel lateral dentro de `MultiSplitView` (`panelId != null`).
class DictionaryPanelView extends ConsumerStatefulWidget {
  final String? panelId;
  final LinkSetId? linkSetId;
  final VoidCallback? onBackToStudy;
  final VoidCallback? onOpenAsPanel;
  final PickDictionaryFileFn? onPickDictionaryFile;

  const DictionaryPanelView({
    super.key,
    this.panelId,
    this.linkSetId,
    this.onBackToStudy,
    this.onOpenAsPanel,
    this.onPickDictionaryFile,
  });

  @override
  ConsumerState<DictionaryPanelView> createState() =>
      _DictionaryPanelViewState();
}

class _DictionaryPanelViewState extends ConsumerState<DictionaryPanelView> {
  late final TextEditingController _searchController;
  final FocusNode _searchFocusNode = FocusNode(
    debugLabel: 'DictionarySearchField',
  );
  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();
  int _syncedRevision = -1;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(dictionaryControllerProvider);
    _syncedRevision = initial.externalQueryRevision;
    _searchController = TextEditingController(text: initial.query);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _pickAndImportDictionary() async {
    String? path;
    if (widget.onPickDictionaryFile != null) {
      path = await widget.onPickDictionaryFile!();
    } else {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: context.l10n.dictionaryImportDialogTitle,
        type: FileType.custom,
        allowedExtensions: const ['sqlite3', 'SQLite3', 'db', 'sqlite'],
      );
      path = result?.files.single.path;
    }

    if (path == null || path.trim().isEmpty || !mounted) {
      return;
    }

    try {
      final imported = await ref
          .read(dictionaryImporterProvider.notifier)
          .importDictionaryFile(path);
      if (!mounted) {
        return;
      }
      if (imported != null) {
        showSelaSnackBar(
          context,
          message: context.l10n.dictionaryImportedSuccess(imported.shortName),
        );
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: context.l10n.dictionaryImportError,
        ),
        isError: true,
      );
    }
  }

  void _submitSearch() {
    final text = _searchController.text.trim();
    unawaited(
      ref
          .read(dictionaryControllerProvider.notifier)
          .lookup(text, updateInputField: false),
    );
  }

  Future<void> _copyEntry(DictionaryEntryDto entry) async {
    final plain = _stripHtmlForClipboard(entry.definitionHtml);
    final payload = '${entry.topic} (${entry.moduleShortName})\n$plain';
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: context.l10n.dictionaryDefinitionCopied(entry.topic),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isEmbeddedPanel = widget.panelId != null;

    ref.listen<DictionaryState>(dictionaryControllerProvider, (previous, next) {
      if (next.externalQueryRevision != _syncedRevision &&
          _searchController.text != next.query) {
        _syncedRevision = next.externalQueryRevision;
        _searchController.value = TextEditingValue(
          text: next.query,
          selection: TextSelection.collapsed(offset: next.query.length),
        );
      } else {
        _syncedRevision = next.externalQueryRevision;
      }
    });

    final dictState = ref.watch(dictionaryControllerProvider);
    final dictNotifier = ref.read(dictionaryControllerProvider.notifier);
    final modulesAsync = ref.watch(dictionaryModulesProvider);
    final isImporting = ref.watch(
      dictionaryImporterProvider.select((v) => v.isLoading),
    );

    final installedModules = modulesAsync.value ?? const <ModuleSummary>[];
    final effectiveModuleId =
        dictState.selectedModuleId != null &&
            installedModules.any((m) => m.id == dictState.selectedModuleId)
        ? dictState.selectedModuleId
        : null;

    return ColoredBox(
      key: const ValueKey('dictionary_panel_view'),
      color: isEmbeddedPanel
          ? colorScheme.surface
          : colorScheme.surfaceContainer,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isEmbeddedPanel ? double.infinity : 920,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isEmbeddedPanel)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                  child: _DictionarySectionHeader(
                    onBackToStudy: widget.onBackToStudy,
                    onOpenAsPanel: widget.onOpenAsPanel,
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isEmbeddedPanel ? 12 : 24,
                  isEmbeddedPanel ? 10 : 0,
                  isEmbeddedPanel ? 12 : 24,
                  10,
                ),
                child: _DictionarySearchControls(
                  searchController: _searchController,
                  searchFocusNode: _searchFocusNode,
                  installedModules: installedModules,
                  selectedModuleId: effectiveModuleId,
                  dictState: dictState,
                  isImporting: isImporting,
                  onModuleSelected: (id) {
                    if (widget.panelId != null) {
                      ref
                          .read(workspacePanelsProvider.notifier)
                          .setPanelModule(widget.panelId!, id);
                    }
                    dictNotifier.selectModule(id);
                  },
                  onQueryChanged: dictNotifier.setQueryInput,
                  onSubmitted: _submitSearch,
                  onClear: () {
                    _searchController.clear();
                    dictNotifier.clear();
                    _searchFocusNode.requestFocus();
                  },
                  onSelectSuggestion: (topic) {
                    unawaited(dictNotifier.selectSuggestion(topic));
                  },
                  onImportDictionary: _pickAndImportDictionary,
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant,
              ),
              Expanded(
                child: _buildBody(
                  context: context,
                  l10n: l10n,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                  isEmbeddedPanel: isEmbeddedPanel,
                  modulesAsync: modulesAsync,
                  installedModules: installedModules,
                  dictState: dictState,
                  isImporting: isImporting,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required AppLocalizations l10n,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required bool isEmbeddedPanel,
    required AsyncValue<List<ModuleSummary>> modulesAsync,
    required List<ModuleSummary> installedModules,
    required DictionaryState dictState,
    required bool isImporting,
  }) {
    if (modulesAsync.isLoading && !modulesAsync.hasValue) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (modulesAsync.hasError && !modulesAsync.hasValue) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                formatBridgeErrorMessage(
                  modulesAsync.error!,
                  fallback: l10n.dictionaryLoadModulesError,
                ),
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
              ),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => ref.invalidate(dictionaryModulesProvider),
                child: Text(l10n.retryAction),
              ),
            ],
          ),
        ),
      );
    }

    if (installedModules.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              key: const ValueKey('dictionary_empty_modules_card'),
              elevation: 0,
              color: colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant, width: 1),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.find_in_page_outlined,
                        size: 22,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      l10n.dictionaryEmptyModulesTitle,
                      textAlign: TextAlign.center,
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.dictionaryEmptyModulesSubtitle,
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('dictionary_import_button'),
                          onPressed: isImporting
                              ? null
                              : _pickAndImportDictionary,
                          icon: isImporting
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.file_upload_outlined,
                                  size: 16,
                                ),
                          label: Text(l10n.dictionaryImportAction),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('dictionary_open_store_button'),
                          onPressed: () => showModuleStoreDialog(context),
                          icon: const Icon(Icons.extension_outlined, size: 16),
                          label: Text(l10n.dictionaryOpenStoreAction),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final activeQuery = dictState.lastLookedUpQuery?.trim() ?? '';
    final entriesAsync = dictState.entries;

    if (entriesAsync.isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (entriesAsync.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                formatBridgeErrorMessage(
                  entriesAsync.error!,
                  fallback: l10n.dictionaryQueryError,
                ),
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
              ),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: _submitSearch,
                child: Text(l10n.retryAction),
              ),
            ],
          ),
        ),
      );
    }

    if (activeQuery.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.menu_book_outlined,
                  size: 32,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.dictionaryEmptyPrompt,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final entries = entriesAsync.value ?? const <DictionaryEntryDto>[];
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            l10n.dictionaryNoMatches(activeQuery),
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final readingFontSize = ref.watch(readingFontSizeProvider);
    final bodyFontSize = (readingFontSize - 2).clamp(13.0, 20.0);
    final fontFamilySetting = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final resolvedFontFamily = resolveReadingFontFamily(fontFamilySetting);
    final resolvedFontFallback = resolveReadingFontFallback(fontFamilySetting);

    return SelectionArea(
      contextMenuBuilder: _selectionContextGuard.buildContextMenu,
      child: ListView.separated(
        padding: EdgeInsets.all(isEmbeddedPanel ? 14 : 24),
        itemCount: entries.length,
        separatorBuilder: (context, index) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return _DictionaryEntryCard(
            key: ValueKey(
              'dictionary_entry_card_${entry.moduleId}_${entry.topic}_$index',
            ),
            entry: entry,
            bodyFontSize: bodyFontSize,
            fontFamily: resolvedFontFamily,
            fontFamilyFallback: resolvedFontFallback,
            onCopy: () => unawaited(_copyEntry(entry)),
            onTapBibleUrl: (url) {
              final parsed = parseBibleRefUriRange(url);
              if (parsed == null) {
                return false;
              }
              openBibleRefNavigation(
                ref,
                bookNumber: parsed.bookNumber,
                chapter: parsed.chapter,
                verseStart: parsed.verseStart,
                verseEnd: parsed.verseEnd,
                sourceLinkSetId: widget.linkSetId,
                panelId: widget.panelId,
              );
              widget.onBackToStudy?.call();
              return true;
            },
            onTapStrongOrDictUrl: (url) {
              final target = buildWordTargetFromRaw(url);
              final cleaned =
                  target?.normalizedQuery ??
                  url.replaceFirst(RegExp(r'^(strong|dict)://'), '').trim();
              if (cleaned.isEmpty) {
                return false;
              }
              unawaited(
                ref.read(dictionaryControllerProvider.notifier).lookup(cleaned),
              );
              return true;
            },
            onSecondaryTapBibleUrl: (url, globalPosition, displayLabel) {
              _selectionContextGuard.suppressOnce();
              unawaited(
                showBibleLinkContextMenu(
                  context: context,
                  ref: ref,
                  globalPosition: globalPosition,
                  uri: url,
                  sourceLinkSetId: widget.linkSetId,
                  panelId: widget.panelId,
                  displayLabel: displayLabel,
                  onAfterNavigate: widget.onBackToStudy,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _DictionarySectionHeader extends StatelessWidget {
  final VoidCallback? onBackToStudy;
  final VoidCallback? onOpenAsPanel;

  const _DictionarySectionHeader({this.onBackToStudy, this.onOpenAsPanel});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Wrap(
      spacing: 12,
      runSpacing: 10,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.panelDictionaryTitle,
              style: textTheme.titleLarge?.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.dictionarySubtitle,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onOpenAsPanel != null)
              OutlinedButton.icon(
                key: const ValueKey('dictionary_open_as_panel_button'),
                onPressed: onOpenAsPanel,
                icon: const Icon(Icons.view_sidebar_outlined, size: 16),
                label: Text(l10n.dictionaryOpenAsPanel),
              ),
            if (onBackToStudy != null)
              OutlinedButton.icon(
                key: const ValueKey('dictionary_back_to_study_button'),
                onPressed: onBackToStudy,
                icon: const Icon(Icons.arrow_back, size: 16),
                label: Text(l10n.backToStudy),
              ),
          ],
        ),
      ],
    );
  }
}

class _DictionarySearchControls extends StatelessWidget {
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final List<ModuleSummary> installedModules;
  final String? selectedModuleId;
  final DictionaryState dictState;
  final bool isImporting;
  final ValueChanged<String?> onModuleSelected;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onClear;
  final ValueChanged<String> onSelectSuggestion;
  final VoidCallback onImportDictionary;

  const _DictionarySearchControls({
    required this.searchController,
    required this.searchFocusNode,
    required this.installedModules,
    required this.selectedModuleId,
    required this.dictState,
    required this.isImporting,
    required this.onModuleSelected,
    required this.onQueryChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onSelectSuggestion,
    required this.onImportDictionary,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final suggestions = dictState.suggestions.value ?? const <String>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 160, maxWidth: 260),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    width: 1,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    key: const ValueKey('dictionary_module_selector'),
                    value: selectedModuleId,
                    isDense: true,
                    isExpanded: true,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          l10n.dictionaryAllModules,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final mod in installedModules)
                        DropdownMenuItem<String?>(
                          value: mod.id,
                          child: Text(
                            '${mod.shortName} · ${mod.title}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: installedModules.isEmpty
                        ? null
                        : onModuleSelected,
                  ),
                ),
              ),
            ),
            Tooltip(
              message: l10n.dictionaryImportAction,
              child: IconButton.filledTonal(
                key: const ValueKey('dictionary_toolbar_import_button'),
                onPressed: isImporting ? null : onImportDictionary,
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  fixedSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                ),
                iconSize: 17,
                icon: const Icon(Icons.file_upload_outlined),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('dictionary_search_field'),
                controller: searchController,
                focusNode: searchFocusNode,
                onChanged: onQueryChanged,
                onSubmitted: (_) => onSubmitted(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: l10n.dictionarySearchHint,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: dictState.query.isNotEmpty
                      ? IconButton(
                          key: const ValueKey('dictionary_search_clear_button'),
                          onPressed: onClear,
                          icon: const Icon(Icons.close, size: 16),
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              key: const ValueKey('dictionary_search_submit_button'),
              onPressed: onSubmitted,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(l10n.searchAction),
            ),
          ],
        ),
        if (dictState.showSuggestions && suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('dictionary_autocomplete_suggestions'),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colorScheme.outlineVariant, width: 1),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < suggestions.length; i++)
                  ActionChip(
                    key: ValueKey('dictionary_suggestion_$i'),
                    visualDensity: VisualDensity.compact,
                    label: Text(suggestions[i]),
                    onPressed: () => onSelectSuggestion(suggestions[i]),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _DictionaryEntryCard extends StatelessWidget {
  final DictionaryEntryDto entry;
  final double bodyFontSize;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final VoidCallback onCopy;
  final bool Function(String url) onTapBibleUrl;
  final bool Function(String url) onTapStrongOrDictUrl;
  final HtmlBibleLinkSecondaryTapFn onSecondaryTapBibleUrl;

  const _DictionaryEntryCard({
    super.key,
    required this.entry,
    required this.bodyFontSize,
    required this.fontFamily,
    required this.fontFamilyFallback,
    required this.onCopy,
    required this.onTapBibleUrl,
    required this.onTapStrongOrDictUrl,
    required this.onSecondaryTapBibleUrl,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final linkColorHex = _colorToCssHex(colorScheme.primary);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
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
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    entry.moduleShortName,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.topic,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey(
                    'dictionary_copy_entry_${entry.moduleId}_${entry.topic}',
                  ),
                  tooltip: context.l10n.dictionaryCopyDefinitionTooltip,
                  onPressed: onCopy,
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  icon: Icon(
                    Icons.content_copy_outlined,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: colorScheme.outlineVariant),
          const SizedBox(height: 10),
          SelaHtmlContent(
            html: entry.definitionHtml,
            factoryBuilder: () => SelaBibleLinkHtmlWidgetFactory(
              onSecondaryTapBibleUrl: onSecondaryTapBibleUrl,
            ),
            textStyle: TextStyle(
              fontFamily: fontFamily,
              fontFamilyFallback: fontFamilyFallback,
              fontSize: bodyFontSize,
              height: 1.6,
              color: colorScheme.onSurface,
            ),
            customStylesBuilder: (element) {
              if (element.localName == 'a') {
                return <String, String>{
                  'color': linkColorHex,
                  'text-decoration': 'underline',
                  'font-weight': '500',
                };
              }
              return null;
            },
            onTapUrl: (url) {
              if (onTapBibleUrl(url)) {
                return true;
              }
              final lower = url.trim().toLowerCase();
              if (lower.startsWith('strong://') ||
                  lower.startsWith('dict://')) {
                return onTapStrongOrDictUrl(url);
              }
              return false;
            },
          ),
        ],
      ),
    );
  }
}

String _colorToCssHex(Color color) {
  final r = (color.r * 255.0).round().clamp(0, 255);
  final g = (color.g * 255.0).round().clamp(0, 255);
  final b = (color.b * 255.0).round().clamp(0, 255);
  return '#${r.toRadixString(16).padLeft(2, '0')}'
      '${g.toRadixString(16).padLeft(2, '0')}'
      '${b.toRadixString(16).padLeft(2, '0')}';
}

String _stripHtmlForClipboard(String html) {
  return html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&')
      .trim();
}
