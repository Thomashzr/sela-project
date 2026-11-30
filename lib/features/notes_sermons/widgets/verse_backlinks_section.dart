import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/notes.dart' show BacklinkDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../../commentary/providers/commentary_providers.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart';
import '../providers/notes_providers.dart';

/// Sección colapsable de *backlinks* sincronizada con el versículo activo de [panelId].
///
/// Muestra las notas, sermones e ilustraciones que citan la referencia bíblica
/// actual y permite abrir cualquiera directamente en el panel del editor.
class VerseBacklinksSection extends ConsumerStatefulWidget {
  /// Identificador único del panel que aloja la sección.
  final String panelId;

  /// Etiqueta legible opcional del versículo sincronizado (ej. `"Jn 3:16"`).
  final String? referenceLabel;

  /// Callback opcional invocado al hacer clic sobre un backlink.
  final ValueChanged<String>? onOpenNote;

  /// Estado inicial de expansión de la sección (expandida por defecto).
  final bool initiallyExpanded;

  /// Altura máxima del cuerpo interno desplazable cuando está expandida.
  final double maxBodyHeight;

  const VerseBacklinksSection({
    super.key,
    required this.panelId,
    this.referenceLabel,
    this.onOpenNote,
    this.initiallyExpanded = true,
    this.maxBodyHeight = 200,
  });

  @override
  ConsumerState<VerseBacklinksSection> createState() =>
      _VerseBacklinksSectionState();
}

class _VerseBacklinksSectionState extends ConsumerState<VerseBacklinksSection> {
  late bool _isExpanded;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.initiallyExpanded;
  }

  void _toggleExpanded() {
    setState(() {
      _isExpanded = !_isExpanded;
    });
  }

  void _handleOpenNote(String noteId) {
    final customCallback = widget.onOpenNote;
    if (customCallback != null) {
      customCallback(noteId);
      return;
    }

    ref.read(workspacePanelsProvider.notifier).openOrFocusNotesPanel();
    unawaited(ref.read(noteEditorControllerProvider.notifier).openNote(noteId));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final commentaryScrollSync = ref.watch(
      settingsProvider.select((s) => s.commentaryScrollSync),
    );
    final verseKey = ref.watch(
      panelReferenceProvider(widget.panelId).select(
        (reference) => (
          bookNumber: reference.bookNumber,
          chapter: reference.chapter,
          verse: resolveCommentaryTargetVerse(
            reference,
            commentaryScrollSync: commentaryScrollSync,
          ),
        ),
      ),
    );
    final backlinksAsync = ref.watch(verseBacklinksProvider(verseKey));
    final count = backlinksAsync.hasError ? null : backlinksAsync.value?.length;

    return Container(
      key: ValueKey('verse_backlinks_section_${widget.panelId}'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        border: Border(top: BorderSide(color: colors.borderSubtle, width: 1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BacklinksHeader(
            panelId: widget.panelId,
            referenceLabel: widget.referenceLabel,
            isExpanded: _isExpanded,
            isLoading: backlinksAsync.isLoading,
            count: count,
            onToggle: _toggleExpanded,
          ),
          if (_isExpanded)
            _BacklinksBody(
              panelId: widget.panelId,
              maxBodyHeight: widget.maxBodyHeight,
              backlinksAsync: backlinksAsync,
              onRetry: () => ref.invalidate(verseBacklinksProvider(verseKey)),
              onOpenNote: _handleOpenNote,
            ),
        ],
      ),
    );
  }
}

class _BacklinksHeader extends StatelessWidget {
  final String panelId;
  final String? referenceLabel;
  final bool isExpanded;
  final bool isLoading;
  final int? count;
  final VoidCallback onToggle;

  const _BacklinksHeader({
    required this.panelId,
    required this.referenceLabel,
    required this.isExpanded,
    required this.isLoading,
    required this.count,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final trimmedRef = referenceLabel?.trim();
    final tooltipMessage = (trimmedRef != null && trimmedRef.isNotEmpty)
        ? 'Notas y sermones que citan $trimmedRef'
        : 'Notas y sermones que citan este versículo';

    return Tooltip(
      message: tooltipMessage,
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: colors.bgSurface,
        child: Container(
          decoration: BoxDecoration(
            border: isExpanded
                ? Border(
                    bottom: BorderSide(color: colors.borderSubtle, width: 1),
                  )
                : null,
          ),
          child: InkWell(
            key: ValueKey('verse_backlinks_header_$panelId'),
            onTap: onToggle,
            hoverColor: colors.bgElevated,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                children: [
                  Icon(
                    Icons.link_outlined,
                    size: 14,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Mis Notas y Sermones (Backlinks)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _BacklinksCountBadge(
                    panelId: panelId,
                    count: count,
                    isLoading: isLoading,
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: ValueKey('verse_backlinks_toggle_$panelId'),
                    tooltip: isExpanded
                        ? 'Colapsar backlinks'
                        : 'Expandir backlinks',
                    onPressed: onToggle,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    iconSize: 16,
                    color: colors.textSecondary,
                    icon: Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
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

class _BacklinksCountBadge extends StatelessWidget {
  final String panelId;
  final int? count;
  final bool isLoading;

  const _BacklinksCountBadge({
    required this.panelId,
    required this.count,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: ValueKey('verse_backlinks_count_$panelId'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      constraints: const BoxConstraints(minWidth: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: isLoading && count == null
          ? SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: colors.textSecondary,
              ),
            )
          : Text(
              count != null ? '$count' : '—',
              style: textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: colors.textSecondary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
    );
  }
}

class _BacklinksBody extends StatelessWidget {
  final String panelId;
  final double maxBodyHeight;
  final AsyncValue<List<BacklinkDto>> backlinksAsync;
  final VoidCallback onRetry;
  final ValueChanged<String> onOpenNote;

  const _BacklinksBody({
    required this.panelId,
    required this.maxBodyHeight,
    required this.backlinksAsync,
    required this.onRetry,
    required this.onOpenNote,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (backlinksAsync.isLoading && !backlinksAsync.hasValue) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.accentNeutral,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Buscando notas y sermones...',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (backlinksAsync.hasError) {
      final errorMessage = formatBridgeErrorMessage(
        backlinksAsync.error!,
        fallback: 'No se pudieron cargar los backlinks.',
      );
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.borderSubtle, width: 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  errorMessage,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                key: ValueKey('verse_backlinks_retry_$panelId'),
                onPressed: onRetry,
                style: OutlinedButton.styleFrom(
                  elevation: 0,
                  backgroundColor: colors.bgCanvas,
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: colors.borderSubtle, width: 1),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 28),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    final backlinks = backlinksAsync.value ?? const <BacklinkDto>[];
    if (backlinks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Text(
          'Ninguna nota o sermón cita este versículo todavía.',
          style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxBodyHeight),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.all(10),
        itemCount: backlinks.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final backlink = backlinks[index];
          return _BacklinkCard(
            panelId: panelId,
            backlink: backlink,
            onTap: () => onOpenNote(backlink.noteId),
          );
        },
      ),
    );
  }
}

class _BacklinkCard extends StatelessWidget {
  final String panelId;
  final BacklinkDto backlink;
  final VoidCallback onTap;

  const _BacklinkCard({
    required this.panelId,
    required this.backlink,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final title = backlink.noteTitle.trim().isEmpty
        ? 'Sin título'
        : backlink.noteTitle.trim();
    final excerpt = backlink.excerpt.trim();
    final normalizedType = NoteTypes.normalize(backlink.noteType);
    final typeLabel = NoteTypes.label(normalizedType);

    return Material(
      color: colors.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: colors.borderSubtle, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('verse_backlink_card_${panelId}_${backlink.noteId}'),
        onTap: onTap,
        hoverColor: colors.bgElevated,
        splashColor: colors.bgElevated,
        highlightColor: colors.bgElevated,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: Text(
                      typeLabel,
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              if (excerpt.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  excerpt,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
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
