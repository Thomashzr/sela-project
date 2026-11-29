import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/bible.dart' show ParsedReferenceDto;
import '../../../src/rust/api/study.dart' show SearchHitDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../providers/search_providers.dart';

/// Abre la paleta global de búsqueda y salto rápido (`Ctrl+K`).
Future<void> showCommandPaletteDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => const CommandPaletteDialog(),
  );
}

/// Diálogo modal minimalista estilo Spotlight/Raycast para salto rápido y búsqueda FTS5.
class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({super.key});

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
    _queryController = TextEditingController();
    _searchFocusNode = FocusNode(onKeyEvent: _handleSearchKeyEvent);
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
    final hits = state.results.valueOrNull ?? const <SearchHitDto>[];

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

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(searchPaletteProvider);
    final notifier = ref.read(searchPaletteProvider.notifier);

    return Dialog(
      elevation: 0,
      backgroundColor: colors.bgSurface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.borderSubtle, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 540),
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
            Divider(height: 1, thickness: 1, color: colors.borderSubtle),
            _PaletteFilterChipsBar(
              selectedFilter: state.filter,
              onSelected: notifier.setFilter,
            ),
            Divider(height: 1, thickness: 1, color: colors.borderSubtle),
            Flexible(
              child: _PaletteResultsBody(
                state: state,
                onTapQuickJump: _activateQuickJump,
                onTapHit: _activateSearchHit,
                onHoverIndex: notifier.setSelectedIndex,
              ),
            ),
            Divider(height: 1, thickness: 1, color: colors.borderSubtle),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Text(
                    '↑↓ navegar · Enter ir · Esc cerrar',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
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
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.search, size: 18, color: colors.textSecondary),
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
              style: textTheme.bodyLarge?.copyWith(color: colors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                hintText: 'Buscar en Biblias, comentarios o ir a cita (ej. Jn 3:16)...',
                hintStyle: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          ),
          if (hasText)
            IconButton(
              key: const ValueKey('command_palette_clear_button'),
              tooltip: 'Limpiar búsqueda',
              onPressed: onClear,
              icon: Icon(Icons.close, size: 16, color: colors.textSecondary),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.bgElevated,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: colors.borderSubtle, width: 1),
              ),
              child: Text(
                'Esc',
                style: textTheme.labelSmall?.copyWith(
                  color: colors.textSecondary,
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
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      color: colors.bgCanvas,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final category in SearchFilterCategory.values) ...[
              InkWell(
                key: ValueKey('command_palette_filter_${category.name}'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => onSelected(category),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: category == selectedFilter
                        ? colors.accentNeutral
                        : colors.bgSurface,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: category == selectedFilter
                          ? colors.accentNeutral
                          : colors.borderSubtle,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    category.label,
                    style: textTheme.labelMedium?.copyWith(
                      fontSize: 12,
                      color: category == selectedFilter
                          ? (isDark ? colors.bgCanvas : colors.bgSurface)
                          : colors.textPrimary,
                      fontWeight: category == selectedFilter
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
              if (category != SearchFilterCategory.values.last)
                const SizedBox(width: 6),
            ],
          ],
        ),
      ),
    );
  }
}

class _PaletteResultsBody extends StatelessWidget {
  final SearchPaletteState state;
  final ValueChanged<ParsedReferenceDto> onTapQuickJump;
  final ValueChanged<SearchHitDto> onTapHit;
  final ValueChanged<int> onHoverIndex;

  const _PaletteResultsBody({
    required this.state,
    required this.onTapQuickJump,
    required this.onTapHit,
    required this.onHoverIndex,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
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
              color: colors.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              'Escribí una cita bíblica (ej. Jn 3:16, Dan 8:14) o palabras clave',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    final hitsAsync = state.results;
    final hits = hitsAsync.valueOrNull ?? const <SearchHitDto>[];
    final hasQuickJump = quickJump != null;

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(10),
      children: [
        if (hasQuickJump) ...[
          _QuickJumpCard(
            reference: quickJump,
            isSelected: state.selectedIndex == 0,
            onTap: () => onTapQuickJump(quickJump),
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
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Buscando en índice FTS5...',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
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
              style: textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          )
        else if (hits.isEmpty && !hasQuickJump)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Sin coincidencias para "$trimmed".',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          )
        else if (hits.isEmpty && hasQuickJump)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(
              'Sin coincidencias adicionales de texto para "$trimmed".',
              style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
          )
        else
          for (var i = 0; i < hits.length; i++) ...[
            _SearchHitRow(
              hit: hits[i],
              index: i,
              isSelected: state.selectedIndex == (hasQuickJump ? i + 1 : i),
              onTap: () => onTapHit(hits[i]),
              onHover: () => onHoverIndex(hasQuickJump ? i + 1 : i),
            ),
            if (i < hits.length - 1) const SizedBox(height: 4),
          ],
      ],
    );
  }
}

class _QuickJumpCard extends StatelessWidget {
  final ParsedReferenceDto reference;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onHover;

  const _QuickJumpCard({
    required this.reference,
    required this.isSelected,
    required this.onTap,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: InkWell(
        key: const ValueKey('command_palette_quick_jump_tile'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? colors.bgElevated : colors.bgCanvas,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? colors.accentNeutral : colors.borderSubtle,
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
                  color: colors.bgSurface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: Icon(
                  Icons.arrow_forward,
                  size: 14,
                  color: colors.textPrimary,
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
                        color: colors.textSecondary,
                      ),
                    ),
                    Text(
                      'Ir a ${reference.normalizedLabel}',
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.bgSurface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: Text(
                  'Enter',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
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

class _SearchHitRow extends StatelessWidget {
  final SearchHitDto hit;
  final int index;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onHover;

  const _SearchHitRow({
    required this.hit,
    required this.index,
    required this.isSelected,
    required this.onTap,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    final baseSnippetStyle =
        textTheme.bodySmall?.copyWith(
          color: colors.textSecondary,
          height: 1.4,
        ) ??
        TextStyle(fontSize: 12, color: colors.textSecondary, height: 1.4);

    final highlightStyle = baseSnippetStyle.copyWith(
      color: colors.textPrimary,
      fontWeight: FontWeight.w600,
      backgroundColor: colors.highlightProphecy.withValues(alpha: 0.25),
    );

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: InkWell(
        key: ValueKey('command_palette_hit_$index'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? colors.bgElevated : colors.bgSurface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? colors.accentNeutral : colors.borderSubtle,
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
                        color: colors.textPrimary,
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
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String label;
  final String secondary;

  const _SourceBadge({required this.label, required this.secondary});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        secondary.isNotEmpty ? '$label · $secondary' : label,
        style: textTheme.labelSmall?.copyWith(
          fontSize: 10,
          color: colors.textSecondary,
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
