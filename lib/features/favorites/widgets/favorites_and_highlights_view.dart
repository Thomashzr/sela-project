import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../src/rust/api/study.dart'
    show HighlightCategoryDto, SavedVerseItemDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../bible_reader/providers/highlight_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/favorites_providers.dart';
import 'category_manager_dialog.dart';

/// Sección Material Design 3 de "Favoritos y Resaltados" (pantalla completa o panel).
class FavoritesAndHighlightsView extends ConsumerStatefulWidget {
  /// Identificador del panel cuando está embebido dentro del `MultiSplitView`.
  final String? panelId;

  /// Link Set asignado al panel cuando está embebido (`null` en vista de sección).
  final LinkSetId? linkSetId;

  /// Callback opcional para regresar al workspace de Estudio al navegar a un versículo.
  final VoidCallback? onBackToStudy;

  /// Callback opcional para abrir esta vista como un panel dentro del workspace.
  final VoidCallback? onOpenAsPanel;

  const FavoritesAndHighlightsView({
    super.key,
    this.panelId,
    this.linkSetId,
    this.onBackToStudy,
    this.onOpenAsPanel,
  });

  @override
  ConsumerState<FavoritesAndHighlightsView> createState() =>
      _FavoritesAndHighlightsViewState();
}

class _FavoritesAndHighlightsViewState
    extends ConsumerState<FavoritesAndHighlightsView> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(favoritesFilterProvider).searchQuery,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _toggleFavorite(SavedVerseItemDto item) async {
    try {
      await ref
          .read(favoritesControllerProvider)
          .toggleFavorite(
            bookNumber: item.bookNumber,
            chapter: item.chapter,
            verse: item.verse,
            shortNote: item.shortNote,
          );
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(error),
        isError: true,
      );
    }
  }

  void _navigateToVerse(SavedVerseItemDto item) {
    ref
        .read(favoritesControllerProvider)
        .navigateToSavedVerse(item, targetLinkSetId: widget.linkSetId);
    widget.onBackToStudy?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isEmbeddedPanel = widget.panelId != null;

    final filterState = ref.watch(favoritesFilterProvider);
    final filterNotifier = ref.read(favoritesFilterProvider.notifier);
    final categoriesAsync = ref.watch(highlightCategoriesProvider);
    final categories = resolveHighlightCategories(categoriesAsync);
    final savedAsync = ref.watch(filteredSavedVersesProvider);
    final savedItems = savedAsync.value ?? const <SavedVerseItemDto>[];

    ref.listen<String>(favoritesFilterProvider.select((s) => s.searchQuery), (
      previous,
      next,
    ) {
      if (_searchController.text != next) {
        _searchController.text = next;
      }
    });

    return ColoredBox(
      key: const ValueKey('favorites_and_highlights_view'),
      color: isEmbeddedPanel
          ? colorScheme.surface
          : colorScheme.surfaceContainer,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isEmbeddedPanel ? double.infinity : 940,
          ),
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  isEmbeddedPanel ? 14 : 24,
                  isEmbeddedPanel ? 12 : 20,
                  isEmbeddedPanel ? 14 : 24,
                  12,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!isEmbeddedPanel)
                        _SectionHeader(
                          itemCount: savedItems.length,
                          onBackToStudy: widget.onBackToStudy,
                          onOpenAsPanel: widget.onOpenAsPanel,
                          onManageCategories: () =>
                              showCategoryManagerDialog(context),
                        ),
                      _FiltersToolbar(
                        isCompact: isEmbeddedPanel,
                        filterState: filterState,
                        categories: categories,
                        searchController: _searchController,
                        onModeChanged: filterNotifier.setMode,
                        onToggleCategory: filterNotifier.toggleCategory,
                        onSortChanged: filterNotifier.setSortBy,
                        onSearchChanged: filterNotifier.setSearchQuery,
                        onClearSearch: () {
                          _searchController.clear();
                          filterNotifier.setSearchQuery('');
                        },
                        onManageCategories: () =>
                            showCategoryManagerDialog(context),
                      ),
                    ],
                  ),
                ),
              ),
              ..._buildSavedVersesSlivers(
                context: context,
                horizontalPadding: isEmbeddedPanel ? 14 : 24,
                bottomPadding: isEmbeddedPanel ? 12 : 20,
                savedAsync: savedAsync,
                hasActiveFilters: filterState.hasActiveFilters,
                onClearFilters: () {
                  _searchController.clear();
                  filterNotifier.clearFilters();
                },
                onRetry: () => ref.invalidate(savedVersesProvider),
                onTapItem: _navigateToVerse,
                onSecondaryTapItem: (item, details) {
                  unawaited(
                    showBibleLinkContextMenu(
                      context: context,
                      ref: ref,
                      globalPosition: details.globalPosition,
                      uri:
                          'bible://ref/${item.bookNumber}/${item.chapter}/${item.verse}',
                      sourceLinkSetId: widget.linkSetId,
                      panelId: widget.panelId,
                      displayLabel: item.referenceLabel,
                      preloadedVerseText: item.verseText,
                      onAfterNavigate: widget.onBackToStudy,
                    ),
                  );
                },
                onToggleFavorite: _toggleFavorite,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSavedVersesSlivers({
    required BuildContext context,
    required double horizontalPadding,
    required double bottomPadding,
    required AsyncValue<List<SavedVerseItemDto>> savedAsync,
    required bool hasActiveFilters,
    required VoidCallback onClearFilters,
    required VoidCallback onRetry,
    required ValueChanged<SavedVerseItemDto> onTapItem,
    required void Function(SavedVerseItemDto item, TapDownDetails details)
    onSecondaryTapItem,
    required ValueChanged<SavedVerseItemDto> onToggleFavorite,
  }) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (savedAsync.isLoading && !savedAsync.hasValue) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              40,
              horizontalPadding,
              bottomPadding,
            ),
            child: const Center(
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ];
    }

    if (savedAsync.hasError && !savedAsync.hasValue) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              16,
              horizontalPadding,
              bottomPadding,
            ),
            child: Center(
              child: Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colorScheme.outlineVariant, width: 1),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatBridgeErrorMessage(savedAsync.error!),
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: onRetry,
                        child: Text(l10n.retryAction),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }

    final items = savedAsync.value ?? const <SavedVerseItemDto>[];
    if (items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              16,
              horizontalPadding,
              bottomPadding,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Card(
                  elevation: 0,
                  color: colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          hasActiveFilters
                              ? Icons.filter_list_off_outlined
                              : Icons.bookmarks_outlined,
                          size: 30,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          hasActiveFilters
                              ? l10n.favoritesNoMatchesTitle
                              : l10n.favoritesEmptyTitle,
                          textAlign: TextAlign.center,
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          l10n.favoritesEmptySubtitle,
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (hasActiveFilters) ...[
                          const SizedBox(height: 16),
                          FilledButton.tonal(
                            key: const ValueKey(
                              'favorites_clear_filters_button',
                            ),
                            onPressed: onClearFilters,
                            child: Text(l10n.favoritesClearFilters),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          0,
          horizontalPadding,
          bottomPadding,
        ),
        sliver: SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return Padding(
              padding: EdgeInsets.only(
                bottom: index < items.length - 1 ? 8 : 0,
              ),
              child: _SavedVerseCard(
                item: item,
                onTap: () => onTapItem(item),
                onSecondaryTapDown: (details) =>
                    onSecondaryTapItem(item, details),
                onToggleFavorite: () => onToggleFavorite(item),
              ),
            );
          },
        ),
      ),
    ];
  }
}

class _SectionHeader extends StatelessWidget {
  final int itemCount;
  final VoidCallback? onBackToStudy;
  final VoidCallback? onOpenAsPanel;
  final VoidCallback onManageCategories;

  const _SectionHeader({
    required this.itemCount,
    this.onBackToStudy,
    this.onOpenAsPanel,
    required this.onManageCategories,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.navBookmarksFull,
                    style: textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: colorScheme.outlineVariant,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      l10n.favoritesCountLabel(itemCount),
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                l10n.favoritesSubtitle,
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
              FilledButton.tonalIcon(
                key: const ValueKey('favorites_manage_categories_button'),
                onPressed: onManageCategories,
                icon: const Icon(Icons.add, size: 17),
                label: Text(l10n.favoritesManageCategories),
              ),
              if (onOpenAsPanel != null)
                OutlinedButton.icon(
                  key: const ValueKey('favorites_open_as_panel_button'),
                  onPressed: onOpenAsPanel,
                  icon: const Icon(Icons.view_sidebar_outlined, size: 16),
                  label: Text(l10n.favoritesOpenAsPanel),
                ),
              if (onBackToStudy != null)
                OutlinedButton.icon(
                  key: const ValueKey('favorites_back_to_study_button'),
                  onPressed: onBackToStudy,
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: Text(l10n.backToStudy),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FiltersToolbar extends StatelessWidget {
  final bool isCompact;
  final FavoritesFilterState filterState;
  final List<HighlightCategoryDto> categories;
  final TextEditingController searchController;
  final ValueChanged<FavoritesFilterMode> onModeChanged;
  final ValueChanged<String> onToggleCategory;
  final ValueChanged<SavedVersesSortOrder> onSortChanged;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onManageCategories;

  const _FiltersToolbar({
    required this.isCompact,
    required this.filterState,
    required this.categories,
    required this.searchController,
    required this.onModeChanged,
    required this.onToggleCategory,
    required this.onSortChanged,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onManageCategories,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                SegmentedButton<FavoritesFilterMode>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment<FavoritesFilterMode>(
                      value: FavoritesFilterMode.all,
                      label: Text(
                        l10n.favoritesFilterAll,
                        key: const ValueKey('favorites_mode_all'),
                      ),
                      icon: const Icon(Icons.bookmarks_outlined, size: 16),
                    ),
                    ButtonSegment<FavoritesFilterMode>(
                      value: FavoritesFilterMode.favoritesOnly,
                      label: Text(
                        l10n.favoritesFilterOnly,
                        key: const ValueKey('favorites_mode_favoritesOnly'),
                      ),
                      icon: const Icon(Icons.star_rounded, size: 16),
                    ),
                  ],
                  selected: <FavoritesFilterMode>{filterState.mode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      onModeChanged(selection.first);
                    }
                  },
                ),
                SegmentedButton<SavedVersesSortOrder>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment<SavedVersesSortOrder>(
                      value: SavedVersesSortOrder.recent,
                      label: Text(
                        l10n.favoritesSortRecent,
                        key: const ValueKey('favorites_sort_recent'),
                      ),
                      icon: const Icon(Icons.schedule, size: 15),
                    ),
                    ButtonSegment<SavedVersesSortOrder>(
                      value: SavedVersesSortOrder.canonical,
                      label: Text(
                        l10n.favoritesSortCanonical,
                        key: const ValueKey('favorites_sort_canonical'),
                      ),
                      icon: const Icon(Icons.format_list_numbered, size: 15),
                    ),
                  ],
                  selected: <SavedVersesSortOrder>{filterState.sortBy},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      onSortChanged(selection.first);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('favorites_search_field'),
              controller: searchController,
              onChanged: onSearchChanged,
              decoration: InputDecoration(
                isDense: true,
                hintText: l10n.favoritesSearchHint,
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: filterState.searchQuery.isNotEmpty
                    ? IconButton(
                        key: const ValueKey('favorites_search_clear_button'),
                        onPressed: onClearSearch,
                        icon: const Icon(Icons.close, size: 16),
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final category in categories)
                  _CategoryFilterChip(
                    category: category,
                    isSelected: filterState.selectedCategoryId == category.id,
                    onSelected: () => onToggleCategory(category.id),
                  ),
                if (isCompact)
                  ActionChip(
                    key: const ValueKey('favorites_manage_categories_button'),
                    avatar: const Icon(Icons.add, size: 15),
                    label: Text(l10n.favoritesManageCategories),
                    onPressed: onManageCategories,
                  )
                else
                  ActionChip(
                    key: const ValueKey('favorites_add_category_chip'),
                    avatar: const Icon(Icons.add, size: 15),
                    label: Text(l10n.favoritesNewCategory),
                    onPressed: onManageCategories,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryFilterChip extends StatelessWidget {
  final HighlightCategoryDto category;
  final bool isSelected;
  final VoidCallback onSelected;

  const _CategoryFilterChip({
    required this.category,
    required this.isSelected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final dotColor =
        parseHighlightColorHex(category.colorHex) ?? colorScheme.primary;

    return FilterChip(
      key: ValueKey('favorites_category_chip_${category.id}'),
      selected: isSelected,
      showCheckmark: false,
      avatar: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: dotColor,
          shape: BoxShape.circle,
          border: Border.all(color: colorScheme.outlineVariant, width: 0.75),
        ),
      ),
      label: Text(category.name),
      onSelected: (_) => onSelected(),
    );
  }
}

class _SavedVerseCard extends StatelessWidget {
  final SavedVerseItemDto item;
  final VoidCallback onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback onToggleFavorite;

  const _SavedVerseCard({
    required this.item,
    required this.onTap,
    this.onSecondaryTapDown,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final categoryColor = parseHighlightColorHex(item.colorHex);
    final hasCategory =
        item.categoryName != null && item.categoryName!.trim().isNotEmpty;
    final hasNote = item.shortNote != null && item.shortNote!.trim().isNotEmpty;

    return Card(
      key: ValueKey(
        'saved_verse_card_${item.bookNumber}_${item.chapter}_${item.verse}',
      ),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: onSecondaryTapDown,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    item.referenceLabel,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (hasCategory) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (categoryColor ?? colorScheme.primary)
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colorScheme.outlineVariant,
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
                              color: categoryColor ?? colorScheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            item.categoryName!,
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurface,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  IconButton(
                    key: ValueKey(
                      'saved_verse_favorite_toggle_${item.bookNumber}_${item.chapter}_${item.verse}',
                    ),
                    tooltip: item.isFavorite
                        ? l10n.favoriteRemoveTooltip
                        : l10n.favoriteAddTooltip,
                    visualDensity: VisualDensity.compact,
                    onPressed: onToggleFavorite,
                    icon: Icon(
                      item.isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 19,
                      color: item.isFavorite
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (item.verseText.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  item.verseText,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                    height: 1.45,
                  ),
                ),
              ],
              if (hasNote) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.notes_outlined,
                        size: 14,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          item.shortNote!,
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ],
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
