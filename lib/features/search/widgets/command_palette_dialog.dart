import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../src/rust/api/bible.dart'
    show ModuleSummary, ParsedReferenceDto;
import '../../../src/rust/api/study.dart' show SearchHitDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../providers/bible_books_catalog.dart';
import '../providers/search_providers.dart';

/// Abre la paleta global de búsqueda y salto rápido (`Ctrl+K`).
Future<void> showCommandPaletteDialog(
  BuildContext context, {
  String? initialQuery,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => CommandPaletteDialog(initialQuery: initialQuery),
  );
}

/// Diálogo modal Material Design 3 para salto rápido, autocompletado de libros y búsqueda FTS5.
class CommandPaletteDialog extends ConsumerStatefulWidget {
  final String? initialQuery;

  const CommandPaletteDialog({super.key, this.initialQuery});

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  late final TextEditingController _queryController;
  late final FocusNode _searchFocusNode;
  bool _didClose = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim() ?? '';
    _queryController = TextEditingController(text: initial);
    _searchFocusNode = FocusNode(onKeyEvent: _handleSearchKeyEvent);
    if (initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(searchPaletteProvider.notifier).setQuery(initial);
        }
      });
    }
  }

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _queryController.dispose();
    super.dispose();
  }

  KeyEventResult _handleSearchKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _closeDialog();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      ref.read(searchPaletteProvider.notifier).moveSelection(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      ref.read(searchPaletteProvider.notifier).moveSelection(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        _activateSelectedItem();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _closeDialog() {
    if (_didClose || !mounted) {
      return;
    }
    _didClose = true;
    Navigator.of(context).pop();
  }

  void _activateQuickJump(ParsedReferenceDto reference) {
    ref
        .read(searchPaletteProvider.notifier)
        .navigateToParsedReference(reference);
    _closeDialog();
  }

  void _activateSearchHit(SearchHitDto hit) {
    ref.read(searchPaletteProvider.notifier).navigateToSearchHit(hit);
    _closeDialog();
  }

  void _activateSelectedItem() {
    final state = ref.read(searchPaletteProvider);
    final quickJump = state.quickJumpReference;
    final hits = state.results.value ?? const <SearchHitDto>[];

    if (quickJump != null) {
      if (state.selectedIndex == 0) {
        _activateQuickJump(quickJump);
        return;
      }
      final hitIndex = state.selectedIndex - 1;
      if (hitIndex >= 0 && hitIndex < hits.length) {
        _activateSearchHit(hits[hitIndex]);
        return;
      }
      _activateQuickJump(quickJump);
      return;
    }

    if (hits.isNotEmpty) {
      final hitIndex = state.selectedIndex.clamp(0, hits.length - 1);
      _activateSearchHit(hits[hitIndex]);
    }
  }

  void _completeBookSuggestion(CanonicalBibleBook book) {
    final completed = '${book.name} ';
    _queryController.value = TextEditingValue(
      text: completed,
      selection: TextSelection.collapsed(offset: completed.length),
    );
    ref.read(searchPaletteProvider.notifier).setQuery(completed);
    _searchFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(searchPaletteProvider);
    final notifier = ref.read(searchPaletteProvider.notifier);
    final modules =
        ref.watch(availableSearchModulesProvider).value ??
        const <ModuleSummary>[];

    return Dialog(
      elevation: 0,
      backgroundColor: colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PaletteSearchHeader(
              controller: _queryController,
              focusNode: _searchFocusNode,
              onChanged: notifier.setQuery,
              onSubmitted: (_) => _activateSelectedItem(),
              onClear: () {
                _queryController.clear();
                notifier.setQuery('');
                _searchFocusNode.requestFocus();
              },
              hasText: state.query.isNotEmpty,
            ),
            Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
            _PaletteFilterChipsBar(
              selectedFilter: state.filter,
              onSelected: notifier.setFilter,
            ),
            Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
            _PaletteAdvancedFiltersBar(
              state: state,
              modules: modules,
              onTestamentChanged: notifier.setTestament,
              onBookChanged: notifier.setBookNumber,
              onModuleChanged: notifier.setModuleId,
              onExactPhraseChanged: notifier.setExactPhrase,
              onClearAdvanced: notifier.clearAdvancedFilters,
            ),
            if (state.bookSuggestions.isNotEmpty) ...[
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant,
              ),
              _BookAutocompleteBar(
                suggestions: state.bookSuggestions,
                onCompleteBook: _completeBookSuggestion,
                onFilterByBook: (book) {
                  notifier.setBookNumber(book.bookNumber);
                  _searchFocusNode.requestFocus();
                },
              ),
            ],
            Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
            Flexible(
              child: _PaletteResultsBody(
                state: state,
                onTapQuickJump: _activateQuickJump,
                onSecondaryTapQuickJump: (reference, details) {
                  final versePart = reference.verseStart != null
                      ? (reference.verseEnd != null &&
                                reference.verseEnd! > reference.verseStart!
                            ? '/${reference.verseStart}-${reference.verseEnd}'
                            : '/${reference.verseStart}')
                      : '';
                  final uri =
                      'bible://ref/${reference.bookNumber}/${reference.chapter}$versePart';
                  unawaited(
                    showBibleLinkContextMenu(
                      context: context,
                      ref: ref,
                      globalPosition: details.globalPosition,
                      uri: uri,
                      displayLabel: reference.normalizedLabel,
                      onAfterNavigate: _closeDialog,
                    ),
                  );
                },
                onTapHit: _activateSearchHit,
                onSecondaryTapHit: (hit, details) {
                  if (hit.sourceType == 'bible' ||
                      hit.sourceType == 'commentary') {
                    final parsed = parseSearchLocationKey(
                      hit.locationKey,
                      normalizedLabel: hit.titleLabel,
                    );
                    if (parsed == null) {
                      return;
                    }
                    final versePart = parsed.verse != null
                        ? (parsed.verseEnd != null &&
                                  parsed.verseEnd! > parsed.verse!
                              ? '/${parsed.verse}-${parsed.verseEnd}'
                              : '/${parsed.verse}')
                        : '';
                    final uri =
                        'bible://ref/${parsed.bookNumber}/${parsed.chapter}$versePart';
                    unawaited(
                      showBibleLinkContextMenu(
                        context: context,
                        ref: ref,
                        globalPosition: details.globalPosition,
                        uri: uri,
                        displayLabel: hit.titleLabel,
                        onAfterNavigate: _closeDialog,
                      ),
                    );
                    return;
                  }

                  showSelaContextMenu(
                    context: context,
                    globalPosition: details.globalPosition,
                    menuAnchorKey: ValueKey(
                      'command_palette_hit_menu_${hit.sourceType}_${hit.locationKey}',
                    ),
                    menuChildren: [
                      MenuItemButton(
                        leadingIcon: Icon(
                          hit.sourceType == 'dictionary'
                              ? Icons.find_in_page_outlined
                              : Icons.open_in_new_outlined,
                          size: 17,
                        ),
                        onPressed: () => _activateSearchHit(hit),
                        child: Text(
                          hit.sourceType == 'dictionary'
                              ? 'Abrir en Diccionario'
                              : 'Abrir resultado',
                        ),
                      ),
                      MenuItemButton(
                        leadingIcon: const Icon(
                          Icons.content_copy_outlined,
                          size: 17,
                        ),
                        onPressed: () => unawaited(
                          Clipboard.setData(
                            ClipboardData(text: hit.titleLabel),
                          ),
                        ),
                        child: const Text('Copiar título'),
                      ),
                    ],
                  );
                },
                onHoverIndex: notifier.setSelectedIndex,
              ),
            ),
            Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Text(
                    l10n.searchKeyboardHint,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaletteSearchHeader extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final bool hasText;

  const _PaletteSearchHeader({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.hasText,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.search, size: 19, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              key: const ValueKey('command_palette_search_field'),
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: TextInputAction.go,
              style: textTheme.bodyLarge?.copyWith(
                color: colorScheme.onSurface,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                hintText: l10n.searchHint,
                hintStyle: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          if (hasText)
            IconButton(
              key: const ValueKey('command_palette_clear_button'),
              tooltip: l10n.searchClearQueryTooltip,
              onPressed: onClear,
              icon: Icon(
                Icons.close,
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: colorScheme.outlineVariant, width: 1),
              ),
              child: Text(
                'Esc',
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PaletteFilterChipsBar extends StatelessWidget {
  final SearchFilterCategory selectedFilter;
  final ValueChanged<SearchFilterCategory> onSelected;

  const _PaletteFilterChipsBar({
    required this.selectedFilter,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final category in SearchFilterCategory.values)
            FilterChip(
              key: ValueKey('command_palette_filter_${category.name}'),
              selected: category == selectedFilter,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              label: Text(category.localizedLabel(l10n)),
              onSelected: (_) => onSelected(category),
            ),
        ],
      ),
    );
  }
}

class _PaletteAdvancedFiltersBar extends StatelessWidget {
  final SearchPaletteState state;
  final List<ModuleSummary> modules;
  final ValueChanged<String?> onTestamentChanged;
  final ValueChanged<int?> onBookChanged;
  final ValueChanged<String?> onModuleChanged;
  final ValueChanged<bool> onExactPhraseChanged;
  final VoidCallback onClearAdvanced;

  const _PaletteAdvancedFiltersBar({
    required this.state,
    required this.modules,
    required this.onTestamentChanged,
    required this.onBookChanged,
    required this.onModuleChanged,
    required this.onExactPhraseChanged,
    required this.onClearAdvanced,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final selectedBook = findCanonicalBookByNumber(state.bookNumber);
    final filteredBooks = [
      for (final book in canonicalBibleBooks)
        if (state.testament == null || book.testament == state.testament) book,
    ];

    ModuleSummary? selectedModule;
    if (state.moduleId != null) {
      for (final m in modules) {
        if (m.id == state.moduleId) {
          selectedModule = m;
          break;
        }
      }
    }

    return Container(
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<String?>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              textStyle: textTheme.labelMedium,
            ),
            segments: [
              ButtonSegment<String?>(
                value: null,
                label: Text(
                  l10n.searchTestamentAll,
                  key: const ValueKey('command_palette_testament_all'),
                ),
              ),
              ButtonSegment<String?>(
                value: 'AT',
                label: Text(
                  l10n.searchTestamentOld,
                  key: const ValueKey('command_palette_testament_AT'),
                ),
              ),
              ButtonSegment<String?>(
                value: 'NT',
                label: Text(
                  l10n.searchTestamentNew,
                  key: const ValueKey('command_palette_testament_NT'),
                ),
              ),
            ],
            selected: <String?>{state.testament},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) {
                onTestamentChanged(selection.first);
              }
            },
          ),
          PopupMenuButton<int>(
            key: const ValueKey('command_palette_book_filter_button'),
            tooltip: l10n.searchBookAll,
            elevation: 0,
            initialValue: state.bookNumber ?? 0,
            onSelected: (value) => onBookChanged(value == 0 ? null : value),
            itemBuilder: (context) => [
              PopupMenuItem<int>(
                value: 0,
                height: 36,
                child: Text(l10n.searchBookAll),
              ),
              for (final book in filteredBooks)
                PopupMenuItem<int>(
                  value: book.bookNumber,
                  height: 36,
                  child: Row(
                    children: [
                      Expanded(child: Text(book.name)),
                      Text(
                        book.testament,
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: _FilterPickerPill(
              icon: Icons.menu_book_outlined,
              label: selectedBook == null
                  ? l10n.searchBookAll
                  : l10n.searchBookSelected(selectedBook.name),
              isActive: selectedBook != null,
            ),
          ),
          if (modules.isNotEmpty)
            PopupMenuButton<String>(
              key: const ValueKey('command_palette_module_filter_button'),
              tooltip: l10n.searchModuleAll,
              elevation: 0,
              initialValue: state.moduleId ?? '',
              onSelected: (value) =>
                  onModuleChanged(value.isEmpty ? null : value),
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  value: '',
                  height: 36,
                  child: Text(l10n.searchModuleAll),
                ),
                for (final module in modules)
                  PopupMenuItem<String>(
                    value: module.id,
                    height: 36,
                    child: Text('${module.shortName} · ${module.title}'),
                  ),
              ],
              child: _FilterPickerPill(
                icon: Icons.layers_outlined,
                label: selectedModule == null
                    ? l10n.searchModuleAll
                    : l10n.searchModuleSelected(selectedModule.shortName),
                isActive: selectedModule != null,
              ),
            ),
          FilterChip(
            key: const ValueKey('command_palette_exact_phrase_chip'),
            selected: state.exactPhrase,
            visualDensity: VisualDensity.compact,
            label: Text(l10n.searchExactPhrase),
            onSelected: onExactPhraseChanged,
          ),
          if (state.hasActiveAdvancedFilters)
            TextButton.icon(
              key: const ValueKey('command_palette_clear_filters_button'),
              onPressed: onClearAdvanced,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.filter_alt_off_outlined, size: 14),
              label: Text(l10n.searchClearFilters),
            ),
        ],
      ),
    );
  }
}

class _FilterPickerPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;

  const _FilterPickerPill({
    required this.icon,
    required this.label,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isActive ? colorScheme.secondaryContainer : colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isActive ? colorScheme.primary : colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: isActive
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: textTheme.labelMedium?.copyWith(
              color: isActive
                  ? colorScheme.onSecondaryContainer
                  : colorScheme.onSurface,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.arrow_drop_down,
            size: 16,
            color: isActive
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _BookAutocompleteBar extends StatelessWidget {
  final List<CanonicalBibleBook> suggestions;
  final ValueChanged<CanonicalBibleBook> onCompleteBook;
  final ValueChanged<CanonicalBibleBook> onFilterByBook;

  const _BookAutocompleteBar({
    required this.suggestions,
    required this.onCompleteBook,
    required this.onFilterByBook,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const ValueKey('command_palette_book_suggestions_bar'),
      color: colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            l10n.searchBookSuggestionsLabel,
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final book in suggestions)
            InputChip(
              key: ValueKey(
                'command_palette_book_suggestion_${book.bookNumber}',
              ),
              visualDensity: VisualDensity.compact,
              label: Text('${book.name} · ${book.testament}'),
              onPressed: () => onCompleteBook(book),
              deleteIcon: Tooltip(
                message: l10n.searchBookSelected(book.name),
                child: Icon(
                  Icons.filter_alt_outlined,
                  key: ValueKey(
                    'command_palette_book_suggestion_filter_${book.bookNumber}',
                  ),
                  size: 14,
                ),
              ),
              onDeleted: () => onFilterByBook(book),
            ),
        ],
      ),
    );
  }
}

class _PaletteResultsBody extends StatelessWidget {
  final SearchPaletteState state;
  final ValueChanged<ParsedReferenceDto> onTapQuickJump;
  final void Function(ParsedReferenceDto reference, TapDownDetails details)
  onSecondaryTapQuickJump;
  final ValueChanged<SearchHitDto> onTapHit;
  final void Function(SearchHitDto hit, TapDownDetails details)
  onSecondaryTapHit;
  final ValueChanged<int> onHoverIndex;

  const _PaletteResultsBody({
    required this.state,
    required this.onTapQuickJump,
    required this.onSecondaryTapQuickJump,
    required this.onTapHit,
    required this.onSecondaryTapHit,
    required this.onHoverIndex,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final trimmed = state.query.trim();
    final quickJump = state.quickJumpReference;

    if (trimmed.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.manage_search_outlined,
              size: 28,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              l10n.searchEmptyPrompt,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    final hitsAsync = state.results;
    final hits = hitsAsync.value ?? const <SearchHitDto>[];
    final hasQuickJump = quickJump != null;

    if (hitsAsync.isLoading || hitsAsync.hasError || hits.isEmpty) {
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(10),
        children: [
          if (hasQuickJump) ...[
            _QuickJumpCard(
              reference: quickJump,
              isSelected: state.selectedIndex == 0,
              onTap: () => onTapQuickJump(quickJump),
              onSecondaryTapDown: (details) =>
                  onSecondaryTapQuickJump(quickJump, details),
              onHover: () => onHoverIndex(0),
            ),
            const SizedBox(height: 8),
          ],
          if (hitsAsync.isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Buscando en índice FTS5...',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (hitsAsync.hasError)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
              child: Text(
                formatBridgeErrorMessage(
                  hitsAsync.error!,
                  fallback: 'No se pudo completar la búsqueda.',
                ),
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            )
          else if (!hasQuickJump)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'Sin coincidencias para "$trimmed".',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Text(
                'Sin coincidencias adicionales de texto para "$trimmed".',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      );
    }

    final totalCount = (hasQuickJump ? 1 : 0) + hits.length;
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.all(10),
      itemCount: totalCount,
      itemBuilder: (context, index) {
        if (hasQuickJump && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _QuickJumpCard(
              reference: quickJump,
              isSelected: state.selectedIndex == 0,
              onTap: () => onTapQuickJump(quickJump),
              onSecondaryTapDown: (details) =>
                  onSecondaryTapQuickJump(quickJump, details),
              onHover: () => onHoverIndex(0),
            ),
          );
        }

        final hitIndex = hasQuickJump ? index - 1 : index;
        final hit = hits[hitIndex];
        final selectionIndex = hasQuickJump ? hitIndex + 1 : hitIndex;
        return Padding(
          padding: EdgeInsets.only(bottom: hitIndex < hits.length - 1 ? 4 : 0),
          child: _SearchHitRow(
            hit: hit,
            index: hitIndex,
            isSelected: state.selectedIndex == selectionIndex,
            onTap: () => onTapHit(hit),
            onSecondaryTapDown: (details) => onSecondaryTapHit(hit, details),
            onHover: () => onHoverIndex(selectionIndex),
          ),
        );
      },
    );
  }
}

class _QuickJumpCard extends StatelessWidget {
  final ParsedReferenceDto reference;
  final bool isSelected;
  final VoidCallback onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback onHover;

  const _QuickJumpCard({
    required this.reference,
    required this.isSelected,
    required this.onTap,
    this.onSecondaryTapDown,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: onSecondaryTapDown,
        child: InkWell(
          key: const ValueKey('command_palette_quick_jump_tile'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? colorScheme.primaryContainer.withValues(alpha: 0.55)
                  : colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    Icons.arrow_forward,
                    size: 14,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Salto rápido',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'Ir a ${reference.normalizedLabel}',
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    'Enter',
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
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

class _SearchHitRow extends StatelessWidget {
  final SearchHitDto hit;
  final int index;
  final bool isSelected;
  final VoidCallback onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback onHover;

  const _SearchHitRow({
    required this.hit,
    required this.index,
    required this.isSelected,
    required this.onTap,
    this.onSecondaryTapDown,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final baseSnippetStyle =
        textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
          height: 1.4,
        ) ??
        TextStyle(
          fontSize: 12,
          color: colorScheme.onSurfaceVariant,
          height: 1.4,
        );

    final highlightStyle = baseSnippetStyle.copyWith(
      color: colorScheme.onSurface,
      fontWeight: FontWeight.w600,
      backgroundColor: colors.highlightProphecy.withValues(alpha: 0.25),
    );

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: onSecondaryTapDown,
        child: InkWell(
          key: ValueKey('command_palette_hit_$index'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: isSelected
                  ? colorScheme.secondaryContainer.withValues(alpha: 0.55)
                  : colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        hit.titleLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _SourceBadge(
                      label: _formatSourceTypeLabel(hit.sourceType),
                      secondary: hit.sourceId,
                    ),
                  ],
                ),
                if (hit.snippetHtml.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  RichText(
                    key: ValueKey('command_palette_snippet_$index'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: baseSnippetStyle,
                      children: buildSnippetTextSpans(
                        snippetHtml: hit.snippetHtml,
                        baseStyle: baseSnippetStyle,
                        highlightStyle: highlightStyle,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String label;
  final String secondary;

  const _SourceBadge({required this.label, required this.secondary});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Text(
        secondary.isNotEmpty ? '$label · $secondary' : label,
        style: textTheme.labelSmall?.copyWith(
          fontSize: 10,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _formatSourceTypeLabel(String sourceType) {
  return switch (sourceType.trim().toLowerCase()) {
    'bible' => 'Biblia',
    'commentary' => 'Comentario',
    'pdf' => 'PDF',
    'epub' => 'EPUB',
    'note' => 'Nota',
    'dictionary' => 'Diccionario',
    'sabbath_school' => 'Esc. Sabática',
    _ => sourceType.toUpperCase(),
  };
}

/// Parsea `snippetHtml` con marcas `<mark>...</mark>` a una lista segura de [InlineSpan].
List<InlineSpan> buildSnippetTextSpans({
  required String snippetHtml,
  required TextStyle baseStyle,
  required TextStyle highlightStyle,
}) {
  if (snippetHtml.isEmpty) {
    return const <InlineSpan>[];
  }

  final spans = <InlineSpan>[];
  final markRegex = RegExp(
    r'<mark>(.*?)</mark>',
    caseSensitive: false,
    dotAll: true,
  );
  var lastEnd = 0;

  for (final match in markRegex.allMatches(snippetHtml)) {
    if (match.start > lastEnd) {
      final plainSegment = _unescapeBasicHtml(
        snippetHtml.substring(lastEnd, match.start),
      );
      if (plainSegment.isNotEmpty) {
        spans.add(TextSpan(text: plainSegment, style: baseStyle));
      }
    }
    final markedSegment = _unescapeBasicHtml(match.group(1) ?? '');
    if (markedSegment.isNotEmpty) {
      spans.add(TextSpan(text: markedSegment, style: highlightStyle));
    }
    lastEnd = match.end;
  }

  if (lastEnd < snippetHtml.length) {
    final trailing = _unescapeBasicHtml(snippetHtml.substring(lastEnd));
    if (trailing.isNotEmpty) {
      spans.add(TextSpan(text: trailing, style: baseStyle));
    }
  }

  if (spans.isEmpty) {
    return <InlineSpan>[
      TextSpan(text: _unescapeBasicHtml(snippetHtml), style: baseStyle),
    ];
  }

  return spans;
}

String _unescapeBasicHtml(String input) {
  return input
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'")
      .replaceAll('&amp;', '&');
}
