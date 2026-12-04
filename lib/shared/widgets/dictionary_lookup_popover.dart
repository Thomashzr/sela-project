import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'sela_html_content.dart';
import '../../features/bible_reader/providers/bible_providers.dart';
import '../../features/bible_reader/widgets/bible_reader_helpers.dart'
    show resolveReadingFontFallback, resolveReadingFontFamily;
import '../../features/commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import '../../features/dictionary/providers/dictionary_providers.dart';
import '../../features/module_store/widgets/module_store_dialog.dart';
import '../../features/search/widgets/command_palette_dialog.dart';
import '../../features/settings/providers/settings_provider.dart';
import '../../features/workspace/providers/workspace_providers.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/bible.dart' show ModuleSummary;
import '../../src/rust/api/dictionary.dart' show DictionaryEntryDto;
import '../utils/bible_reference_detector.dart';
import 'bible_link_context_menu.dart';

/// Solicitud registrada al consultar una palabra o código Strong en Diccionario.
@immutable
class DictionaryLookupRequest {
  final String rawQuery;
  final String normalizedQuery;
  final bool isStrongCode;
  final DictionaryOpenMode openMode;
  final Offset? anchorPosition;
  final int tick;

  const DictionaryLookupRequest({
    required this.rawQuery,
    required this.normalizedQuery,
    required this.isStrongCode,
    required this.openMode,
    this.anchorPosition,
    required this.tick,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DictionaryLookupRequest &&
          runtimeType == other.runtimeType &&
          rawQuery == other.rawQuery &&
          normalizedQuery == other.normalizedQuery &&
          isStrongCode == other.isStrongCode &&
          openMode == other.openMode &&
          anchorPosition == other.anchorPosition &&
          tick == other.tick;

  @override
  int get hashCode => Object.hash(
    rawQuery,
    normalizedQuery,
    isStrongCode,
    openMode,
    anchorPosition,
    tick,
  );
}

/// Administra la última solicitud de búsqueda en Diccionario desde el lector bíblico.
class DictionaryLookupRequestNotifier
    extends Notifier<DictionaryLookupRequest?> {
  @override
  DictionaryLookupRequest? build() => null;

  /// Registra una nueva consulta de palabra o código Strong respetando [openMode].
  DictionaryLookupRequest recordLookup({
    required String rawQuery,
    required String normalizedQuery,
    required bool isStrongCode,
    required DictionaryOpenMode openMode,
    Offset? anchorPosition,
  }) {
    final nextTick = (state?.tick ?? 0) + 1;
    final request = DictionaryLookupRequest(
      rawQuery: rawQuery,
      normalizedQuery: normalizedQuery,
      isStrongCode: isStrongCode,
      openMode: openMode,
      anchorPosition: anchorPosition,
      tick: nextTick,
    );
    state = request;
    return request;
  }
}

/// Provider que expone la consulta activa hacia Diccionario.
final dictionaryLookupRequestProvider =
    NotifierProvider<DictionaryLookupRequestNotifier, DictionaryLookupRequest?>(
      DictionaryLookupRequestNotifier.new,
    );

/// Callback para abrir o enfocar el panel lateral de Diccionario dentro del workspace.
final dictionaryPanelOpenerProvider =
    Provider<void Function(DictionaryLookupRequest request)?>((ref) {
      return (request) {
        ref.read(workspacePanelsProvider.notifier).openOrFocusDictionaryPanel();
      };
    });

VoidCallback? _activePopoverDismiss;

/// Cierra cualquier popover flotante de diccionario actualmente visible.
void dismissActiveDictionaryPopover() {
  final dismiss = _activePopoverDismiss;
  _activePopoverDismiss = null;
  dismiss?.call();
}

/// Ejecuta una consulta en Diccionario respetando `dictionary.open_mode`
/// (`popover`, `panel` o `both`), normalizando códigos Strong y puntuación.
Future<void> openDictionaryLookup({
  required BuildContext context,
  required WidgetRef ref,
  required String query,
  required Offset anchorPosition,
  LinkSetId? sourceLinkSetId,
  String? panelId,
}) async {
  final target = buildWordTargetFromRaw(query);
  if (target == null) {
    return;
  }

  final openMode = ref.read(settingsProvider).dictionaryOpenMode;
  final request = ref
      .read(dictionaryLookupRequestProvider.notifier)
      .recordLookup(
        rawQuery: query,
        normalizedQuery: target.normalizedQuery,
        isStrongCode: target.isStrongCode,
        openMode: openMode,
        anchorPosition: anchorPosition,
      );

  List<ModuleSummary> dictionaryModules = const <ModuleSummary>[];
  try {
    dictionaryModules =
        ref.read(dictionaryModulesProvider).value ??
        await ref
            .read(bibleBridgeProvider)
            .listModules(moduleType: 'dictionary');
  } on Object {
    dictionaryModules = const <ModuleSummary>[];
  }

  if (!context.mounted) {
    return;
  }

  final panelOpener = ref.read(dictionaryPanelOpenerProvider);
  if (openMode == DictionaryOpenMode.panel ||
      openMode == DictionaryOpenMode.both) {
    unawaited(
      ref
          .read(dictionaryControllerProvider.notifier)
          .lookup(target.normalizedQuery),
    );
    panelOpener?.call(request);
  }

  if (openMode == DictionaryOpenMode.popover ||
      openMode == DictionaryOpenMode.both) {
    final entriesFuture = _lookupEntriesSafe(
      ref: ref,
      query: target.normalizedQuery,
    );

    _showDictionaryPopoverOverlay(
      context: context,
      ref: ref,
      request: request,
      dictionaryModules: dictionaryModules,
      entriesFuture: entriesFuture,
      sourceLinkSetId: sourceLinkSetId,
      panelId: panelId,
      onOpenInPanel: () {
        final panelRequest = ref
            .read(dictionaryLookupRequestProvider.notifier)
            .recordLookup(
              rawQuery: query,
              normalizedQuery: target.normalizedQuery,
              isStrongCode: target.isStrongCode,
              openMode: DictionaryOpenMode.panel,
              anchorPosition: anchorPosition,
            );
        unawaited(
          ref
              .read(dictionaryControllerProvider.notifier)
              .lookup(target.normalizedQuery),
        );
        panelOpener?.call(panelRequest);
      },
    );
  }
}

typedef _PopoverLookupOutcome = ({
  List<DictionaryEntryDto> entries,
  Object? error,
});

Future<_PopoverLookupOutcome> _lookupEntriesSafe({
  required WidgetRef ref,
  required String query,
}) async {
  try {
    final entries = await ref
        .read(dictionaryBridgeProvider)
        .lookupDictionary(query: query, moduleIds: const <String>[]);
    return (entries: entries, error: null);
  } on Object catch (error) {
    return (entries: const <DictionaryEntryDto>[], error: error);
  }
}

void _showDictionaryPopoverOverlay({
  required BuildContext context,
  required WidgetRef ref,
  required DictionaryLookupRequest request,
  required List<ModuleSummary> dictionaryModules,
  required Future<_PopoverLookupOutcome> entriesFuture,
  required LinkSetId? sourceLinkSetId,
  required String? panelId,
  required VoidCallback onOpenInPanel,
}) {
  dismissActiveDictionaryPopover();

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) {
    return;
  }

  final theme = Theme.of(context);
  final anchorGlobal = request.anchorPosition ?? Offset.zero;
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final localAnchor = overlayBox != null
      ? overlayBox.globalToLocal(anchorGlobal)
      : anchorGlobal;
  final overlaySize = overlayBox?.size ?? MediaQuery.sizeOf(context);

  late OverlayEntry entry;
  var removed = false;

  void removeEntry() {
    if (removed) {
      return;
    }
    removed = true;
    if (identical(_activePopoverDismiss, removeEntry)) {
      _activePopoverDismiss = null;
    }
    if (entry.mounted) {
      entry.remove();
    }
    entry.dispose();
  }

  _activePopoverDismiss = removeEntry;

  entry = OverlayEntry(
    builder: (overlayContext) => Theme(
      data: theme,
      child: _DictionaryPopoverHost(
        anchor: localAnchor,
        overlaySize: overlaySize,
        request: request,
        dictionaryModules: dictionaryModules,
        entriesFuture: entriesFuture,
        onDismiss: removeEntry,
        onOpenInPanel: () {
          removeEntry();
          onOpenInPanel();
        },
        onOpenModuleStore: () {
          removeEntry();
          if (context.mounted) {
            unawaited(showModuleStoreDialog(context));
          }
        },
        onSearchInPalette: () {
          removeEntry();
          if (context.mounted) {
            unawaited(
              showCommandPaletteDialog(
                context,
                initialQuery: request.normalizedQuery,
              ),
            );
          }
        },
        onTapBibleUrl: (url) {
          final parsed = parseBibleRefUriRange(url);
          if (parsed == null) {
            return false;
          }
          removeEntry();
          openBibleRefNavigation(
            ref,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
            sourceLinkSetId: sourceLinkSetId,
            panelId: panelId,
          );
          return true;
        },
        onSecondaryTapBibleUrl: (url, globalPosition, displayLabel) {
          if (!context.mounted) {
            return;
          }
          unawaited(
            showBibleLinkContextMenu(
              context: context,
              ref: ref,
              globalPosition: globalPosition,
              uri: url,
              sourceLinkSetId: sourceLinkSetId,
              panelId: panelId,
              displayLabel: displayLabel,
              onAfterNavigate: removeEntry,
            ),
          );
        },
        onTapStrongUrl: (url) {
          final target = buildWordTargetFromRaw(url);
          final nextQuery = target?.normalizedQuery ?? url;
          if (!context.mounted) {
            return false;
          }
          unawaited(
            openDictionaryLookup(
              context: context,
              ref: ref,
              query: nextQuery,
              anchorPosition: anchorGlobal,
              sourceLinkSetId: sourceLinkSetId,
              panelId: panelId,
            ),
          );
          return true;
        },
      ),
    ),
  );

  overlay.insert(entry);
}

class _DictionaryPopoverHost extends StatefulWidget {
  final Offset anchor;
  final Size overlaySize;
  final DictionaryLookupRequest request;
  final List<ModuleSummary> dictionaryModules;
  final Future<_PopoverLookupOutcome> entriesFuture;
  final VoidCallback onDismiss;
  final VoidCallback onOpenInPanel;
  final VoidCallback onOpenModuleStore;
  final VoidCallback onSearchInPalette;
  final bool Function(String url) onTapBibleUrl;
  final HtmlBibleLinkSecondaryTapFn onSecondaryTapBibleUrl;
  final bool Function(String url) onTapStrongUrl;

  const _DictionaryPopoverHost({
    required this.anchor,
    required this.overlaySize,
    required this.request,
    required this.dictionaryModules,
    required this.entriesFuture,
    required this.onDismiss,
    required this.onOpenInPanel,
    required this.onOpenModuleStore,
    required this.onSearchInPalette,
    required this.onTapBibleUrl,
    required this.onSecondaryTapBibleUrl,
    required this.onTapStrongUrl,
  });

  @override
  State<_DictionaryPopoverHost> createState() => _DictionaryPopoverHostState();
}

class _DictionaryPopoverHostState extends State<_DictionaryPopoverHost> {
  static const double _popoverWidth = 380.0;
  static const double _estimatedHeight = 320.0;
  static const double _edgeMargin = 12.0;

  final SelaSelectionContextGuard _selectionContextGuard =
      SelaSelectionContextGuard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final maxLeft = (widget.overlaySize.width - _popoverWidth - _edgeMargin)
        .clamp(_edgeMargin, double.infinity);
    final left = widget.anchor.dx.clamp(_edgeMargin, maxLeft);

    final maxTop = (widget.overlaySize.height - _estimatedHeight - _edgeMargin)
        .clamp(_edgeMargin, double.infinity);
    final top = (widget.anchor.dy + 10).clamp(_edgeMargin, maxTop);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
      },
      child: Focus(
        autofocus: true,
        child: Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: _popoverWidth,
              child: TapRegion(
                consumeOutsideTaps: true,
                onTapOutside: (_) => widget.onDismiss(),
                child: Material(
                  key: const ValueKey('dictionary_lookup_popover'),
                  elevation: 0,
                  color: colorScheme.surfaceContainerHigh,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.menu_book_outlined,
                              size: 17,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.dictionaryPopoverTitle(
                                  widget.request.normalizedQuery,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (widget.request.isStrongCode) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  l10n.dictionaryStrongCodeBadge,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 4),
                            IconButton(
                              key: const ValueKey(
                                'dictionary_popover_close_button',
                              ),
                              onPressed: widget.onDismiss,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 24,
                                height: 24,
                              ),
                              iconSize: 16,
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Divider(height: 1, color: colorScheme.outlineVariant),
                        const SizedBox(height: 10),
                        FutureBuilder<_PopoverLookupOutcome>(
                          future: widget.entriesFuture,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState ==
                                ConnectionState.waiting) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 18),
                                child: Center(
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              );
                            }

                            final outcome = snapshot.data;
                            if (outcome?.error != null) {
                              return Text(
                                formatBridgeErrorMessage(
                                  outcome!.error!,
                                  fallback: l10n.dictionaryLookupError(
                                    widget.request.normalizedQuery,
                                  ),
                                ),
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              );
                            }

                            final entries =
                                outcome?.entries ??
                                const <DictionaryEntryDto>[];
                            if (entries.isEmpty) {
                              return Text(
                                widget.dictionaryModules.isEmpty
                                    ? l10n.dictionaryPopoverNoModules
                                    : l10n.dictionaryPopoverNoDefinitions(
                                        widget.request.normalizedQuery,
                                      ),
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              );
                            }

                            return ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 240),
                              child: SelectionArea(
                                contextMenuBuilder:
                                    _selectionContextGuard.buildContextMenu,
                                child: ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: entries.length,
                                  separatorBuilder: (context, index) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (context, index) {
                                    final entry = entries[index];
                                    return _PopoverEntryTile(
                                      entry: entry,
                                      onTapBibleUrl: widget.onTapBibleUrl,
                                      onSecondaryTapBibleUrl:
                                          (url, pos, label) {
                                            _selectionContextGuard
                                                .suppressOnce();
                                            widget.onSecondaryTapBibleUrl(
                                              url,
                                              pos,
                                              label,
                                            );
                                          },
                                      onTapStrongUrl: widget.onTapStrongUrl,
                                    );
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.end,
                          children: [
                            if (widget.dictionaryModules.isEmpty)
                              TextButton(
                                key: const ValueKey(
                                  'dictionary_popover_open_store_button',
                                ),
                                onPressed: widget.onOpenModuleStore,
                                child: Text(
                                  l10n.dictionaryPopoverInstallAction,
                                ),
                              ),
                            if (widget.request.openMode ==
                                DictionaryOpenMode.popover)
                              TextButton(
                                key: const ValueKey(
                                  'dictionary_popover_open_panel_button',
                                ),
                                onPressed: widget.onOpenInPanel,
                                child: Text(
                                  l10n.dictionaryPopoverOpenPanelAction,
                                ),
                              ),
                            FilledButton.tonalIcon(
                              key: const ValueKey(
                                'dictionary_popover_search_library_button',
                              ),
                              onPressed: widget.onSearchInPalette,
                              icon: const Icon(Icons.search, size: 15),
                              label: Text(
                                l10n.dictionaryPopoverSearchLibraryAction,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PopoverEntryTile extends ConsumerWidget {
  final DictionaryEntryDto entry;
  final bool Function(String url) onTapBibleUrl;
  final HtmlBibleLinkSecondaryTapFn onSecondaryTapBibleUrl;
  final bool Function(String url) onTapStrongUrl;

  const _PopoverEntryTile({
    required this.entry,
    required this.onTapBibleUrl,
    required this.onSecondaryTapBibleUrl,
    required this.onTapStrongUrl,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fontFamilySetting = ref.watch(
      settingsProvider.select((s) => s.fontFamily),
    );
    final resolvedFontFamily = resolveReadingFontFamily(fontFamilySetting);
    final resolvedFontFallback = resolveReadingFontFallback(fontFamilySetting);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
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
                    horizontal: 6,
                    vertical: 2,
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
                    entry.moduleShortName,
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.topic,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SelaHtmlContent(
            html: entry.definitionHtml,
            factoryBuilder: () => SelaBibleLinkHtmlWidgetFactory(
              onSecondaryTapBibleUrl: onSecondaryTapBibleUrl,
            ),
            textStyle: TextStyle(
              fontFamily: resolvedFontFamily,
              fontFamilyFallback: resolvedFontFallback,
              fontSize: 13.5,
              height: 1.5,
              color: colorScheme.onSurface,
            ),
            onTapUrl: (url) {
              if (onTapBibleUrl(url)) {
                return true;
              }
              final lower = url.trim().toLowerCase();
              if (lower.startsWith('strong://') ||
                  lower.startsWith('dict://')) {
                return onTapStrongUrl(url);
              }
              return false;
            },
          ),
        ],
      ),
    );
  }
}
