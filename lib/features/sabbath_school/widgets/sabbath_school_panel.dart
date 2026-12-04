import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/sela_html_content.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/bible_link_context_menu.dart';
import '../../../src/rust/api/sabbath_school.dart'
    show LessonDayDto, QuarterlySummaryDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage, readingFontSizeProvider;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show resolveReadingFontFallback, resolveReadingFontFamily, showSelaSnackBar;
import '../../commentary/providers/commentary_providers.dart'
    show parseBibleRefUri;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../workspace/providers/workspace_providers.dart'
    show LinkSetId, workspacePanelsProvider;
import '../providers/sabbath_school_providers.dart';

/// Panel de lectura offline de Escuela Sabática con sincronización de citas al Link Set.
class SabbathSchoolPanel extends ConsumerStatefulWidget {
  /// Identificador único del panel dentro del workspace.
  final String panelId;

  /// Grupo de sincronización actual asignado al panel.
  final LinkSetId linkSetId;

  const SabbathSchoolPanel({
    super.key,
    required this.panelId,
    required this.linkSetId,
  });

  @override
  ConsumerState<SabbathSchoolPanel> createState() => _SabbathSchoolPanelState();
}

class _SabbathSchoolPanelState extends ConsumerState<SabbathSchoolPanel> {
  late final ScrollController _scrollController;
  bool _isRefreshingCatalog = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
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

  Future<void> _refreshCatalog() async {
    if (_isRefreshingCatalog) {
      return;
    }
    setState(() {
      _isRefreshingCatalog = true;
    });
    try {
      final quarterlies = await ref
          .read(sabbathSchoolQuarterliesProvider.notifier)
          .refreshRemoteCatalog();
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: quarterlies.isEmpty
            ? 'Catálogo actualizado: no se encontraron trimestres.'
            : 'Catálogo actualizado (${quarterlies.length} trimestres).',
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo actualizar el catálogo de Escuela Sabática.',
        ),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshingCatalog = false;
        });
      }
    }
  }

  Future<void> _downloadQuarterly(QuarterlySummaryDto quarterly) async {
    final result = await ref
        .read(sabbathSchoolDownloadControllerProvider.notifier)
        .downloadQuarterly(quarterly.id);
    if (!mounted) {
      return;
    }

    if (result.errorMessage != null) {
      showSelaSnackBar(context, message: result.errorMessage!, isError: true);
      return;
    }

    if (result.isCompleted) {
      ref
          .read(panelSabbathSchoolStateProvider(widget.panelId).notifier)
          .selectQuarterly(quarterly.id);
      ref
          .read(workspacePanelsProvider.notifier)
          .setPanelModule(widget.panelId, quarterly.id);
      showSelaSnackBar(
        context,
        message:
            'Trimestre "${quarterly.title}" descargado para lectura offline.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PanelSabbathSchoolState>(
      panelSabbathSchoolStateProvider(widget.panelId),
      (previous, next) {
        if (previous != null && previous != next) {
          _scrollToTop();
        }
      },
    );

    final colors = context.appColors;
    final quarterliesAsync = ref.watch(sabbathSchoolQuarterliesProvider);
    final quarterlies = quarterliesAsync.value ?? const <QuarterlySummaryDto>[];
    final activeQuarterly = ref.watch(
      panelEffectiveQuarterlyProvider(widget.panelId),
    );
    final panelState = ref.watch(
      panelSabbathSchoolStateProvider(widget.panelId),
    );
    final activeDownload = activeQuarterly != null
        ? ref.watch(
            sabbathSchoolDownloadControllerProvider.select(
              (map) => map[activeQuarterly.id],
            ),
          )
        : null;

    return Column(
      children: [
        _SabbathSchoolHeader(
          panelId: widget.panelId,
          quarterlies: quarterlies,
          activeQuarterly: activeQuarterly,
          panelState: panelState,
          isRefreshingCatalog: _isRefreshingCatalog,
          downloadEntry: activeDownload,
          onRefreshCatalog: _refreshCatalog,
          onDownloadQuarterly: activeQuarterly == null
              ? null
              : () => unawaited(_downloadQuarterly(activeQuarterly)),
        ),
        Expanded(
          child: ColoredBox(
            color: colors.bgCanvas,
            child: _buildBody(
              context: context,
              quarterliesAsync: quarterliesAsync,
              quarterlies: quarterlies,
              activeQuarterly: activeQuarterly,
              panelState: panelState,
              downloadEntry: activeDownload,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required AsyncValue<List<QuarterlySummaryDto>> quarterliesAsync,
    required List<QuarterlySummaryDto> quarterlies,
    required QuarterlySummaryDto? activeQuarterly,
    required PanelSabbathSchoolState panelState,
    required SabbathSchoolDownloadEntry? downloadEntry,
  }) {
    if (quarterliesAsync.isLoading && !quarterliesAsync.hasValue) {
      return const _SabbathSchoolLoadingState(
        message: 'Cargando trimestres de Escuela Sabática...',
      );
    }

    if (quarterliesAsync.hasError && !quarterliesAsync.hasValue) {
      return _SabbathSchoolErrorState(
        title: 'No se pudo cargar Escuela Sabática',
        message: formatBridgeErrorMessage(quarterliesAsync.error!),
        onRetry: () {
          ref.invalidate(appDiagnosticsProvider);
          ref.invalidate(sabbathSchoolQuarterliesProvider);
        },
      );
    }

    if (quarterlies.isEmpty || activeQuarterly == null) {
      return _EmptyQuarterliesState(
        panelId: widget.panelId,
        isRefreshing: _isRefreshingCatalog,
        onRefreshCatalog: _refreshCatalog,
      );
    }

    if (!activeQuarterly.isDownloaded) {
      return _QuarterlyNotDownloadedCard(
        panelId: widget.panelId,
        quarterly: activeQuarterly,
        downloadEntry: downloadEntry,
        onDownloadPressed: () => unawaited(_downloadQuarterly(activeQuarterly)),
      );
    }

    final dayKey = (
      quarterlyId: activeQuarterly.id,
      lessonIndex: panelState.lessonIndex,
      dayIndex: panelState.dayIndex,
    );
    final dayAsync = ref.watch(sabbathSchoolDayLessonProvider(dayKey));

    return dayAsync.when(
      loading: () =>
          const _SabbathSchoolLoadingState(message: 'Cargando lección...'),
      error: (error, _) => _SabbathSchoolErrorState(
        title:
            'No se pudo cargar la Lección ${panelState.lessonIndex} (${sabbathSchoolDayLabel(panelState.dayIndex)})',
        message: formatBridgeErrorMessage(error),
        onRetry: () => ref.invalidate(sabbathSchoolDayLessonProvider(dayKey)),
      ),
      data: (lesson) => _LessonReadingView(
        panelId: widget.panelId,
        linkSetId: widget.linkSetId,
        lessonIndex: panelState.lessonIndex,
        lesson: lesson,
        scrollController: _scrollController,
      ),
    );
  }
}

class _SabbathSchoolHeader extends ConsumerWidget {
  final String panelId;
  final List<QuarterlySummaryDto> quarterlies;
  final QuarterlySummaryDto? activeQuarterly;
  final PanelSabbathSchoolState panelState;
  final bool isRefreshingCatalog;
  final SabbathSchoolDownloadEntry? downloadEntry;
  final VoidCallback onRefreshCatalog;
  final VoidCallback? onDownloadQuarterly;

  const _SabbathSchoolHeader({
    required this.panelId,
    required this.quarterlies,
    required this.activeQuarterly,
    required this.panelState,
    required this.isRefreshingCatalog,
    required this.downloadEntry,
    required this.onRefreshCatalog,
    required this.onDownloadQuarterly,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final stateNotifier = ref.read(
      panelSabbathSchoolStateProvider(panelId).notifier,
    );
    final isDownloading = downloadEntry?.isDownloading ?? false;
    final showLessonControls =
        activeQuarterly != null && activeQuarterly!.isDownloaded;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 180, maxWidth: 340),
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: colors.bgCanvas,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colors.borderSubtle, width: 1),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: ValueKey(
                        'sabbath_school_quarterly_dropdown_$panelId',
                      ),
                      value: activeQuarterly?.id,
                      isExpanded: true,
                      isDense: true,
                      elevation: 0,
                      dropdownColor: colors.bgSurface,
                      borderRadius: BorderRadius.circular(8),
                      hint: Text(
                        'Sin trimestres',
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                      icon: Icon(
                        Icons.keyboard_arrow_down,
                        size: 16,
                        color: colors.textSecondary,
                      ),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                      items: [
                        for (final quarterly in quarterlies)
                          DropdownMenuItem<String>(
                            value: quarterly.id,
                            child: Row(
                              children: [
                                Icon(
                                  quarterly.isDownloaded
                                      ? Icons.offline_pin_outlined
                                      : Icons.cloud_download_outlined,
                                  size: 14,
                                  color: quarterly.isDownloaded
                                      ? colors.textPrimary
                                      : colors.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${quarterly.title} · ${quarterly.humanDate}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.textPrimary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      onChanged: quarterlies.isEmpty
                          ? null
                          : (String? quarterlyId) {
                              if (quarterlyId == null) {
                                return;
                              }
                              stateNotifier.selectQuarterly(quarterlyId);
                              ref
                                  .read(workspacePanelsProvider.notifier)
                                  .setPanelModule(panelId, quarterlyId);
                            },
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _ToolbarCompactButton(
                    key: ValueKey(
                      'sabbath_school_refresh_catalog_button_$panelId',
                    ),
                    tooltip: 'Consultar trimestres disponibles en línea',
                    icon: Icons.refresh,
                    label: 'Actualizar catálogo',
                    isLoading: isRefreshingCatalog,
                    onPressed: isRefreshingCatalog ? null : onRefreshCatalog,
                  ),
                  if (activeQuarterly != null && !activeQuarterly!.isDownloaded)
                    _ToolbarCompactButton(
                      key: ValueKey('sabbath_school_download_button_$panelId'),
                      tooltip: 'Descargar trimestre para lectura offline',
                      icon: Icons.download_outlined,
                      label: isDownloading
                          ? 'Descargando...'
                          : 'Descargar offline',
                      isLoading: isDownloading,
                      isPrimary: true,
                      onPressed: isDownloading ? null : onDownloadQuarterly,
                    )
                  else if (activeQuarterly != null &&
                      activeQuarterly!.isDownloaded) ...[
                    Container(
                      key: ValueKey('sabbath_school_offline_badge_$panelId'),
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: colors.bgElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colors.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.offline_pin_outlined,
                            size: 13,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Offline',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: isDownloading
                          ? 'Re-descargando trimestre...'
                          : 'Re-descargar trimestre offline',
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: colors.bgCanvas,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: colors.borderSubtle,
                            width: 1,
                          ),
                        ),
                        child: IconButton(
                          key: ValueKey(
                            'sabbath_school_redownload_button_$panelId',
                          ),
                          onPressed: isDownloading ? null : onDownloadQuarterly,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 30,
                            height: 30,
                          ),
                          iconSize: 15,
                          color: colors.textPrimary,
                          icon: isDownloading
                              ? SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.accentNeutral,
                                  ),
                                )
                              : const Icon(Icons.sync_outlined),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (showLessonControls) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _LessonWeekSelector(
                  panelId: panelId,
                  lessonIndex: panelState.lessonIndex,
                  onPrevious:
                      panelState.lessonIndex >
                          PanelSabbathSchoolState.minLessonIndex
                      ? stateNotifier.previousLesson
                      : null,
                  onNext:
                      panelState.lessonIndex <
                          PanelSabbathSchoolState.maxLessonIndex
                      ? stateNotifier.nextLesson
                      : null,
                  onSelectLesson: stateNotifier.selectLesson,
                ),
                _DaySegmentedBar(
                  panelId: panelId,
                  selectedDayIndex: panelState.dayIndex,
                  onSelectDay: stateNotifier.selectDay,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ToolbarCompactButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final String label;
  final bool isLoading;
  final bool isPrimary;
  final VoidCallback? onPressed;

  const _ToolbarCompactButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.isLoading,
    this.isPrimary = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fgColor = isPrimary
        ? (isDark ? colors.bgCanvas : colors.bgSurface)
        : colors.textPrimary;
    final bgColor = isPrimary ? colors.accentNeutral : colors.bgCanvas;
    final borderColor = isPrimary ? colors.accentNeutral : colors.borderSubtle;

    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: 30,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            elevation: 0,
            backgroundColor: bgColor,
            foregroundColor: fgColor,
            side: BorderSide(color: borderColor, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 30),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isLoading)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: fgColor,
                  ),
                )
              else
                Icon(
                  icon,
                  size: 14,
                  color: isPrimary ? fgColor : colors.textSecondary,
                ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LessonWeekSelector extends StatelessWidget {
  final String panelId;
  final int lessonIndex;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<int> onSelectLesson;

  const _LessonWeekSelector({
    required this.panelId,
    required this.lessonIndex,
    required this.onPrevious,
    required this.onNext,
    required this.onSelectLesson,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _LessonStepIconButton(
          key: ValueKey('sabbath_school_prev_lesson_button_$panelId'),
          tooltip: 'Lección anterior',
          icon: Icons.chevron_left,
          onPressed: onPrevious,
        ),
        const SizedBox(width: 4),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: colors.bgCanvas,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.borderSubtle, width: 1),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              key: ValueKey('sabbath_school_lesson_dropdown_$panelId'),
              value: lessonIndex,
              isDense: true,
              elevation: 0,
              dropdownColor: colors.bgSurface,
              borderRadius: BorderRadius.circular(8),
              icon: Icon(
                Icons.keyboard_arrow_down,
                size: 15,
                color: colors.textSecondary,
              ),
              style: textTheme.bodySmall?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
              items: [
                for (
                  var i = PanelSabbathSchoolState.minLessonIndex;
                  i <= PanelSabbathSchoolState.maxLessonIndex;
                  i++
                )
                  DropdownMenuItem<int>(
                    value: i,
                    child: Text(
                      'Lección $i',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  onSelectLesson(value);
                }
              },
            ),
          ),
        ),
        const SizedBox(width: 4),
        _LessonStepIconButton(
          key: ValueKey('sabbath_school_next_lesson_button_$panelId'),
          tooltip: 'Lección siguiente',
          icon: Icons.chevron_right,
          onPressed: onNext,
        ),
      ],
    );
  }
}

class _LessonStepIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  const _LessonStepIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Tooltip(
      message: tooltip,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: colors.bgCanvas,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.borderSubtle, width: 1),
        ),
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 28, height: 28),
          iconSize: 16,
          color: colors.textPrimary,
          disabledColor: colors.textSecondary.withValues(alpha: 0.35),
          icon: Icon(icon),
        ),
      ),
    );
  }
}

class _DaySegmentedBar extends StatelessWidget {
  final String panelId;
  final int selectedDayIndex;
  final ValueChanged<int> onSelectDay;

  const _DaySegmentedBar({
    required this.panelId,
    required this.selectedDayIndex,
    required this.onSelectDay,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        height: 28,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: colors.bgCanvas,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.borderSubtle, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (
              var day = PanelSabbathSchoolState.minDayIndex;
              day <= PanelSabbathSchoolState.maxDayIndex;
              day++
            ) ...[
              Tooltip(
                message: sabbathSchoolDayLabel(day),
                child: InkWell(
                  key: ValueKey('sabbath_school_day_button_${panelId}_$day'),
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => onSelectDay(day),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: day == selectedDayIndex
                          ? colors.accentNeutral
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      sabbathSchoolDayShortLabel(day),
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: day == selectedDayIndex
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: day == selectedDayIndex
                            ? (isDark ? colors.bgCanvas : colors.bgSurface)
                            : colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              if (day < PanelSabbathSchoolState.maxDayIndex)
                const SizedBox(width: 2),
            ],
          ],
        ),
      ),
    );
  }
}

class _LessonReadingView extends ConsumerStatefulWidget {
  final String panelId;
  final LinkSetId linkSetId;
  final int lessonIndex;
  final LessonDayDto lesson;
  final ScrollController scrollController;

  const _LessonReadingView({
    required this.panelId,
    required this.linkSetId,
    required this.lessonIndex,
    required this.lesson,
    required this.scrollController,
  });

  @override
  ConsumerState<_LessonReadingView> createState() => _LessonReadingViewState();
}

class _LessonReadingViewState extends ConsumerState<_LessonReadingView> {
  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final fontSize = ref.watch(readingFontSizeProvider);
    final fontFamilySetting = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final resolvedFontFamily = resolveReadingFontFamily(fontFamilySetting);
    final resolvedFontFallback = resolveReadingFontFallback(fontFamilySetting);
    final lesson = widget.lesson;
    final dayLabel = sabbathSchoolDayLabel(lesson.dayIndex);
    final linkColorHex = _colorToCssHex(colors.accentNeutral);
    final underlineColorHex = _colorToCssHex(colors.textSecondary);

    return SelectionArea(
      contextMenuBuilder: _selectionContextGuard.buildContextMenu,
      child: SingleChildScrollView(
        controller: widget.scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              decoration: BoxDecoration(
                color: colors.bgSurface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.borderSubtle, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Lección ${widget.lessonIndex} · $dayLabel',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (lesson.dateLabel.trim().isNotEmpty)
                        Text(
                          lesson.dateLabel,
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    lesson.title,
                    style: TextStyle(
                      fontFamily: resolvedFontFamily,
                      fontFamilyFallback: resolvedFontFallback,
                      fontSize: (fontSize + 4).clamp(18.0, 28.0),
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: colors.borderSubtle),
                  const SizedBox(height: 18),
                  if (lesson.htmlContent.trim().isEmpty)
                    Text(
                      'Esta lección no contiene contenido disponible para este día.',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    )
                  else
                    SelaHtmlContent(
                      html: lesson.htmlContent,
                      factoryBuilder: () => SelaBibleLinkHtmlWidgetFactory(
                        onSecondaryTapBibleUrl:
                            (url, globalPosition, displayLabel) {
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
                                ),
                              );
                            },
                      ),
                      textStyle: TextStyle(
                        fontFamily: resolvedFontFamily,
                        fontFamilyFallback: resolvedFontFallback,
                        fontSize: fontSize,
                        height: 1.65,
                        color: colors.textPrimary,
                      ),
                      customStylesBuilder: (element) {
                        if (element.localName == 'a') {
                          final href = element.attributes['href'] ?? '';
                          if (parseBibleRefUri(href) != null) {
                            return <String, String>{
                              'color': linkColorHex,
                              'text-decoration': 'underline',
                              'text-decoration-color': underlineColorHex,
                              'font-weight': '500',
                            };
                          }
                        }
                        return null;
                      },
                      onTapUrl: (url) {
                        final handled = navigateBibleRefFromSabbathSchool(
                          ref,
                          widget.panelId,
                          widget.linkSetId,
                          url,
                        );
                        if (handled) {
                          return true;
                        }
                        if (url.trim().toLowerCase().startsWith('bible://')) {
                          showSelaSnackBar(
                            context,
                            message: 'No se pudo interpretar la cita bíblica seleccionada.',
                            isError: true,
                          );
                          return true;
                        }
                        return false;
                      },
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

class _EmptyQuarterliesState extends StatelessWidget {
  final String panelId;
  final bool isRefreshing;
  final VoidCallback onRefreshCatalog;

  const _EmptyQuarterliesState({
    required this.panelId,
    required this.isRefreshing,
    required this.onRefreshCatalog,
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
                      Icons.auto_stories_outlined,
                      size: 20,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No hay trimestres de Escuela Sabática',
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Actualizá el catálogo remoto para buscar y descargar las lecciones disponibles para lectura offline.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: ValueKey(
                      'sabbath_school_empty_refresh_button_$panelId',
                    ),
                    onPressed: isRefreshing ? null : onRefreshCatalog,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isRefreshing)
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgSurface,
                            ),
                          )
                        else
                          const Icon(Icons.refresh, size: 16),
                        const SizedBox(width: 8),
                        Text(
                          isRefreshing
                              ? 'Actualizando catálogo...'
                              : 'Actualizar catálogo',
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

class _QuarterlyNotDownloadedCard extends StatelessWidget {
  final String panelId;
  final QuarterlySummaryDto quarterly;
  final SabbathSchoolDownloadEntry? downloadEntry;
  final VoidCallback onDownloadPressed;

  const _QuarterlyNotDownloadedCard({
    required this.panelId,
    required this.quarterly,
    required this.downloadEntry,
    required this.onDownloadPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isDownloading = downloadEntry?.isDownloading ?? false;
    final errorMessage = downloadEntry?.errorMessage;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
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
                      Icons.cloud_download_outlined,
                      size: 20,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    quarterly.title,
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  if (quarterly.humanDate.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      quarterly.humanDate,
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Este trimestre aún no está descargado. Descargalo para leer las lecciones sin conexión e indexar sus citas bíblicas.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.bgElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.error,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        errorMessage,
                        textAlign: TextAlign.center,
                        style: textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    key: ValueKey(
                      'sabbath_school_card_download_button_$panelId',
                    ),
                    onPressed: isDownloading ? null : onDownloadPressed,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isDownloading)
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgSurface,
                            ),
                          )
                        else
                          const Icon(Icons.download_outlined, size: 16),
                        const SizedBox(width: 8),
                        Text(
                          isDownloading
                              ? 'Descargando trimestre...'
                              : 'Descargar trimestre offline',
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

class _SabbathSchoolLoadingState extends StatelessWidget {
  final String message;

  const _SabbathSchoolLoadingState({required this.message});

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

class _SabbathSchoolErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _SabbathSchoolErrorState({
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

String _colorToCssHex(Color color) {
  final rgb = (color.toARGB32() & 0x00FFFFFF).toRadixString(16).padLeft(6, '0');
  return '#$rgb';
}
