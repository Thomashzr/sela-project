import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/bible_reader/providers/bible_providers.dart';
import '../../features/bible_reader/widgets/bible_reader_helpers.dart'
    show showSelaSnackBar;
import '../../features/commentary/providers/commentary_providers.dart'
    show commentaryModulesProvider, parseBibleRefUriRange;
import '../../features/settings/providers/settings_provider.dart';
import '../../features/workspace/providers/workspace_providers.dart';
import '../../l10n/l10n.dart';
import '../../src/rust/api/bible.dart' show ModuleSummary, VerseDto;
import '../utils/bible_reference_detector.dart';

VoidCallback? _activeContextMenuDismiss;

/// Cierra cualquier menú contextual Material 3 actualmente visible.
void dismissActiveSelaContextMenu() {
  final dismiss = _activeContextMenuDismiss;
  _activeContextMenuDismiss = null;
  dismiss?.call();
}

/// Estilo Material Design 3 limpio (`surfaceContainerHigh`, borde `1px`, `elevation: 0`).
MenuStyle buildSelaMenuStyle(ColorScheme colorScheme) {
  return MenuStyle(
    elevation: const WidgetStatePropertyAll<double>(0),
    backgroundColor: WidgetStatePropertyAll<Color>(
      colorScheme.surfaceContainerHigh,
    ),
    surfaceTintColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
    padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
      EdgeInsets.symmetric(vertical: 6, horizontal: 4),
    ),
    shape: WidgetStatePropertyAll<OutlinedBorder>(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
    ),
  );
}

/// Muestra un menú contextual Material Design 3 en [globalPosition] con soporte
/// nativo de submenús (`SubmenuButton`), teclado y cierre al hacer clic fuera.
void showSelaContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<Widget> menuChildren,
  Key? menuAnchorKey,
}) {
  dismissActiveSelaContextMenu();

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || menuChildren.isEmpty) {
    return;
  }

  final theme = Theme.of(context);
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final localPosition = overlayBox != null
      ? overlayBox.globalToLocal(globalPosition)
      : globalPosition;

  late OverlayEntry entry;
  var removed = false;

  void removeEntry() {
    if (removed) {
      return;
    }
    removed = true;
    if (identical(_activeContextMenuDismiss, removeEntry)) {
      _activeContextMenuDismiss = null;
    }
    if (overlay.mounted && entry.mounted) {
      entry.remove();
    }
    entry.dispose();
  }

  _activeContextMenuDismiss = removeEntry;

  entry = OverlayEntry(
    builder: (overlayContext) => Theme(
      data: theme,
      child: _FloatingContextMenuHost(
        menuAnchorKey: menuAnchorKey,
        localPosition: localPosition,
        menuChildren: menuChildren,
        onClosed: removeEntry,
        onDisposed: () {
          if (identical(_activeContextMenuDismiss, removeEntry)) {
            _activeContextMenuDismiss = null;
          }
        },
      ),
    ),
  );

  overlay.insert(entry);
}

class _FloatingContextMenuHost extends StatefulWidget {
  final Key? menuAnchorKey;
  final Offset localPosition;
  final List<Widget> menuChildren;
  final VoidCallback onClosed;
  final VoidCallback onDisposed;

  const _FloatingContextMenuHost({
    this.menuAnchorKey,
    required this.localPosition,
    required this.menuChildren,
    required this.onClosed,
    required this.onDisposed,
  });

  @override
  State<_FloatingContextMenuHost> createState() =>
      _FloatingContextMenuHostState();
}

class _FloatingContextMenuHostState extends State<_FloatingContextMenuHost> {
  final MenuController _menuController = MenuController();
  bool _hasOpened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasOpened) {
        return;
      }
      _hasOpened = true;
      _menuController.open(position: Offset.zero);
    });
  }

  @override
  void dispose() {
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final menuStyle = buildSelaMenuStyle(colorScheme);

    return Stack(
      children: [
        Positioned(
          left: widget.localPosition.dx,
          top: widget.localPosition.dy,
          width: 1,
          height: 1,
          child: MenuAnchor(
            key: widget.menuAnchorKey,
            controller: _menuController,
            consumeOutsideTap: true,
            useRootOverlay: false,
            style: menuStyle,
            onClose: widget.onClosed,
            menuChildren: widget.menuChildren,
            child: const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}

/// Resuelve el [LinkSetId] efectivo donde navegar desde un panel o diálogo.
LinkSetId resolveTargetBibleLinkSet(
  WidgetRef ref, {
  LinkSetId? sourceLinkSetId,
  String? panelId,
}) {
  if (panelId != null) {
    final configured = ref.read(workspacePanelByIdProvider(panelId))?.linkSetId;
    if (configured != null && configured.isLinked) {
      return configured;
    }
  }
  if (sourceLinkSetId != null && sourceLinkSetId.isLinked) {
    return sourceLinkSetId;
  }
  return resolveActiveBibleLinkSetFromPanels(ref.read(workspacePanelsProvider));
}

/// Navega hacia una cita bíblica en el Link Set activo (abriendo un panel de Biblia
/// si no hay ninguno abierto en el workspace) y dispara el pulso visual en el destino.
void openBibleRefNavigation(
  WidgetRef ref, {
  required int bookNumber,
  required int chapter,
  int? verseStart,
  int? verseEnd,
  String? normalizedLabel,
  LinkSetId? sourceLinkSetId,
  String? panelId,
}) {
  final targetLinkSet = resolveTargetBibleLinkSet(
    ref,
    sourceLinkSetId: sourceLinkSetId,
    panelId: panelId,
  );

  final panels = ref.read(workspacePanelsProvider);
  final hasBiblePanel = panels.any(
    (panel) => panel.type == WorkspacePanelType.bible,
  );
  if (!hasBiblePanel) {
    ref
        .read(workspacePanelsProvider.notifier)
        .addPanel(WorkspacePanelType.bible, linkSetId: targetLinkSet);
  }

  ref
      .read(linkSetProvider(targetLinkSet).notifier)
      .goToReference(
        bookNumber: bookNumber,
        chapter: chapter,
        verse: verseStart,
        verseEnd: verseEnd ?? verseStart,
        normalizedLabel: normalizedLabel,
      );

  if (verseStart != null && verseStart > 0) {
    ref
        .read(versePulseProvider.notifier)
        .trigger(
          linkSetId: targetLinkSet,
          bookNumber: bookNumber,
          chapter: chapter,
          verse: verseStart,
        );
  }
}

/// Abre una cita bíblica en un nuevo panel paralelo de Biblia independiente (`LinkSetId.none`).
void openBibleRefInNewPanel(
  WidgetRef ref, {
  required String moduleId,
  required int bookNumber,
  required int chapter,
  int? verseStart,
  int? verseEnd,
  String? normalizedLabel,
}) {
  final created = ref
      .read(workspacePanelsProvider.notifier)
      .addPanel(
        WorkspacePanelType.bible,
        linkSetId: LinkSetId.none,
        moduleId: moduleId,
      );

  ref
      .read(panelLocalReferenceProvider(created.id).notifier)
      .goToReference(
        bookNumber: bookNumber,
        chapter: chapter,
        verse: verseStart,
        verseEnd: verseEnd ?? verseStart,
        normalizedLabel: normalizedLabel,
      );
}

/// Abre o enfoca un panel de Comentarios en el módulo indicado y navega al pasaje.
void openBibleRefInCommentary(
  WidgetRef ref, {
  String? commentaryModuleId,
  required int bookNumber,
  required int chapter,
  int? verseStart,
  int? verseEnd,
  String? normalizedLabel,
  LinkSetId? sourceLinkSetId,
  String? panelId,
}) {
  final targetLinkSet = resolveTargetBibleLinkSet(
    ref,
    sourceLinkSetId: sourceLinkSetId,
    panelId: panelId,
  );

  final panels = ref.read(workspacePanelsProvider);
  final panelsNotifier = ref.read(workspacePanelsProvider.notifier);

  WorkspacePanelConfig? targetCommentaryPanel;
  for (final panel in panels) {
    if (panel.type == WorkspacePanelType.commentary) {
      targetCommentaryPanel = panel;
      break;
    }
  }

  targetCommentaryPanel ??= panelsNotifier.addPanel(
    WorkspacePanelType.commentary,
    linkSetId: targetLinkSet,
    moduleId: commentaryModuleId,
  );

  panelsNotifier.setPanelModule(targetCommentaryPanel.id, commentaryModuleId);

  final targetVerse = (verseStart != null && verseStart > 0) ? verseStart : 1;
  if (targetCommentaryPanel.linkSetId.isLinked) {
    ref
        .read(linkSetProvider(targetCommentaryPanel.linkSetId).notifier)
        .goToReference(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: targetVerse,
          verseEnd: verseEnd ?? targetVerse,
          normalizedLabel: normalizedLabel,
        );
  } else {
    ref
        .read(panelLocalReferenceProvider(targetCommentaryPanel.id).notifier)
        .goToReference(
          bookNumber: bookNumber,
          chapter: chapter,
          verse: targetVerse,
          verseEnd: verseEnd ?? targetVerse,
          normalizedLabel: normalizedLabel,
        );
  }
}

/// Copia una referencia legible al portapapeles y muestra confirmación minimalista.
Future<void> copyBibleReferenceToClipboard(
  BuildContext context, {
  required String referenceLabel,
}) async {
  await Clipboard.setData(ClipboardData(text: referenceLabel));
  if (!context.mounted) {
    return;
  }
  showSelaSnackBar(
    context,
    message: context.l10n.contextMenuReferenceCopied(referenceLabel),
  );
}

/// Copia el texto de un versículo (o pasaje) desde el módulo bíblico activo o texto precargado.
Future<void> copyBibleVerseToClipboard(
  BuildContext context,
  WidgetRef ref, {
  required int bookNumber,
  required int chapter,
  int? verseStart,
  int? verseEnd,
  required String referenceLabel,
  String? preloadedVerseText,
}) async {
  final l10n = context.l10n;
  final preloaded = preloadedVerseText?.trim();
  if (preloaded != null && preloaded.isNotEmpty) {
    final text = '$preloaded — $referenceLabel';
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: l10n.contextMenuVerseCopied(referenceLabel),
    );
    return;
  }

  List<ModuleSummary> modules;
  try {
    modules =
        ref.read(bibleModulesProvider).value ??
        await ref.read(bibleBridgeProvider).listModules(moduleType: 'bible');
  } on Object {
    modules = const <ModuleSummary>[];
  }

  if (modules.isEmpty) {
    if (!context.mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: l10n.contextMenuNoBibleModulesToCopy,
      isError: true,
    );
    return;
  }

  final preferredId =
      ref.read(effectiveModuleIdProvider) ??
      ref.read(settingsProvider).defaultBibleId;
  final activeModule = modules.firstWhere(
    (m) => m.id == preferredId,
    orElse: () => modules.first,
  );

  List<VerseDto> chapterVerses;
  try {
    chapterVerses = await ref.read(
      bibleChapterByKeyProvider((
        moduleId: activeModule.id,
        bookNumber: bookNumber,
        chapter: chapter,
      )).future,
    );
  } on Object catch (error) {
    if (!context.mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: formatBridgeErrorMessage(
        error,
        fallback: l10n.contextMenuFetchVerseError,
      ),
      isError: true,
    );
    return;
  }

  final Iterable<VerseDto> matchingVerses;
  if (verseStart != null && verseStart > 0) {
    final end = (verseEnd != null && verseEnd >= verseStart)
        ? verseEnd
        : verseStart;
    matchingVerses = chapterVerses.where(
      (v) => v.verse >= verseStart && v.verse <= end,
    );
  } else {
    matchingVerses = chapterVerses;
  }

  final selected = matchingVerses.toList(growable: false);
  if (selected.isEmpty) {
    if (!context.mounted) {
      return;
    }
    showSelaSnackBar(
      context,
      message: l10n.contextMenuVerseNotFoundInModule(
        referenceLabel,
        activeModule.shortName,
      ),
      isError: true,
    );
    return;
  }

  final body = selected.length == 1
      ? selected.first.plainText.trim()
      : selected.map((v) => '${v.verse} ${v.plainText.trim()}').join(' ');
  final payload = '$body — $referenceLabel (${activeModule.shortName})';

  await Clipboard.setData(ClipboardData(text: payload));
  if (!context.mounted) {
    return;
  }
  showSelaSnackBar(
    context,
    message: l10n.contextMenuVerseCopied(referenceLabel),
  );
}

/// Construye las entradas de submenú para abrir en un nuevo panel de Biblia.
Widget buildOpenInNewBiblePanelSubmenu({
  required AppLocalizations l10n,
  required List<ModuleSummary> bibleModules,
  required ValueChanged<ModuleSummary> onSelectBible,
  String? label,
}) {
  return SubmenuButton(
    key: const ValueKey('context_menu_open_new_bible_submenu'),
    leadingIcon: const Icon(Icons.vertical_split_outlined, size: 17),
    menuChildren: bibleModules.isEmpty
        ? [
            MenuItemButton(
              onPressed: null,
              child: Text(l10n.contextMenuNoBibleModules),
            ),
          ]
        : [
            for (final module in bibleModules)
              MenuItemButton(
                key: ValueKey('context_menu_bible_module_${module.id}'),
                leadingIcon: const Icon(Icons.menu_book_outlined, size: 16),
                onPressed: () => onSelectBible(module),
                child: Text('${module.shortName} · ${module.title}'),
              ),
          ],
    child: Text(label ?? l10n.contextMenuOpenNewBible),
  );
}

/// Construye las entradas de submenú para abrir en Comentario (CBA, EGW, etc.).
Widget buildOpenInCommentarySubmenu({
  required AppLocalizations l10n,
  required List<ModuleSummary> commentaryModules,
  required ValueChanged<String?> onSelectCommentary,
  String? label,
}) {
  return SubmenuButton(
    key: const ValueKey('context_menu_open_commentary_submenu'),
    leadingIcon: const Icon(Icons.comment_outlined, size: 17),
    menuChildren: commentaryModules.isEmpty
        ? [
            MenuItemButton(
              onPressed: null,
              child: Text(l10n.contextMenuNoCommentaries),
            ),
          ]
        : [
            MenuItemButton(
              key: const ValueKey('context_menu_commentary_all'),
              leadingIcon: const Icon(Icons.layers_outlined, size: 16),
              onPressed: () => onSelectCommentary(null),
              child: Text(l10n.contextMenuAllCommentaries),
            ),
            const Divider(height: 1),
            for (final module in commentaryModules)
              MenuItemButton(
                key: ValueKey('context_menu_commentary_module_${module.id}'),
                leadingIcon: const Icon(Icons.auto_stories_outlined, size: 16),
                onPressed: () => onSelectCommentary(module.id),
                child: Text('${module.shortName} · ${module.title}'),
              ),
          ],
    child: Text(label ?? l10n.contextMenuOpenCommentary),
  );
}

/// Abre el menú contextual Material Design 3 para cualquier enlace `bible://...`
/// (notas, comentarios CBA/EGW, Escuela Sabática, Favoritos y búsqueda).
Future<void> showBibleLinkContextMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Offset globalPosition,
  required String uri,
  LinkSetId? sourceLinkSetId,
  String? panelId,
  String? displayLabel,
  String? preloadedVerseText,
  VoidCallback? onAfterNavigate,
}) async {
  final parsed = parseBibleRefUriRange(uri);
  if (parsed == null) {
    return;
  }

  final referenceLabel = formatBibleReferenceLabel(
    bookNumber: parsed.bookNumber,
    chapter: parsed.chapter,
    verseStart: parsed.verseStart,
    verseEnd: parsed.verseEnd,
    fallbackLabel: displayLabel,
  );

  final bibleModules = await _resolveModules(
    ref,
    cached: ref.read(bibleModulesProvider).value,
    moduleType: 'bible',
  );
  final commentaryModules = await _resolveModules(
    ref,
    cached: ref.read(commentaryModulesProvider).value,
    moduleType: 'commentary',
  );

  if (!context.mounted) {
    return;
  }
  final l10n = context.l10n;

  showSelaContextMenu(
    context: context,
    globalPosition: globalPosition,
    menuAnchorKey: const ValueKey('bible_link_context_menu'),
    menuChildren: [
      MenuItemButton(
        key: const ValueKey('bible_link_menu_open_link_set'),
        leadingIcon: const Icon(Icons.menu_book_outlined, size: 17),
        onPressed: () {
          openBibleRefNavigation(
            ref,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
            normalizedLabel: referenceLabel,
            sourceLinkSetId: sourceLinkSetId,
            panelId: panelId,
          );
          onAfterNavigate?.call();
        },
        child: Text(l10n.contextMenuOpenInThisLinkSet),
      ),
      buildOpenInNewBiblePanelSubmenu(
        l10n: l10n,
        bibleModules: bibleModules,
        onSelectBible: (module) {
          openBibleRefInNewPanel(
            ref,
            moduleId: module.id,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
            normalizedLabel: referenceLabel,
          );
          onAfterNavigate?.call();
        },
      ),
      buildOpenInCommentarySubmenu(
        l10n: l10n,
        commentaryModules: commentaryModules,
        onSelectCommentary: (commentaryModuleId) {
          openBibleRefInCommentary(
            ref,
            commentaryModuleId: commentaryModuleId,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
            normalizedLabel: referenceLabel,
            sourceLinkSetId: sourceLinkSetId,
            panelId: panelId,
          );
          onAfterNavigate?.call();
        },
      ),
      const Divider(height: 1),
      MenuItemButton(
        key: const ValueKey('bible_link_menu_copy_verse'),
        leadingIcon: const Icon(Icons.content_copy_outlined, size: 17),
        onPressed: () => unawaited(
          copyBibleVerseToClipboard(
            context,
            ref,
            bookNumber: parsed.bookNumber,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
            referenceLabel: referenceLabel,
            preloadedVerseText: preloadedVerseText,
          ),
        ),
        child: Text(l10n.contextMenuCopyVerse),
      ),
      MenuItemButton(
        key: const ValueKey('bible_link_menu_copy_reference'),
        leadingIcon: const Icon(Icons.link_outlined, size: 17),
        onPressed: () => unawaited(
          copyBibleReferenceToClipboard(
            context,
            referenceLabel: referenceLabel,
          ),
        ),
        child: Text(l10n.contextMenuCopyReference),
      ),
    ],
  );
}

Future<List<ModuleSummary>> _resolveModules(
  WidgetRef ref, {
  required List<ModuleSummary>? cached,
  required String moduleType,
}) async {
  if (cached != null) {
    return cached;
  }
  try {
    return await ref
        .read(bibleBridgeProvider)
        .listModules(moduleType: moduleType);
  } on Object {
    return const <ModuleSummary>[];
  }
}

/// Callback para manejar click derecho sobre un enlace `<a href="bible://...">` o `strong://` en `HtmlWidget`.
typedef HtmlBibleLinkSecondaryTapFn = void Function(
  String url,
  Offset globalPosition,
  String? displayLabel,
);

/// Evita que `SelectionArea` abra su barra nativa de "Copiar / Seleccionar todo"
/// encima de un menú contextual personalizado de Sela al hacer clic derecho.
class SelaSelectionContextGuard {
  DateTime? _suppressUntil;

  /// Suprime la apertura inmediata del menú nativo de `SelectionArea`.
  void suppressOnce() {
    _suppressUntil = DateTime.now().add(const Duration(milliseconds: 250));
  }

  /// Builder compatible con `SelectionArea.contextMenuBuilder`.
  Widget buildContextMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) {
    final until = _suppressUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      _suppressUntil = null;
      return const SizedBox.shrink();
    }
    _suppressUntil = null;
    return AdaptiveTextSelectionToolbar.selectableRegion(
      selectableRegionState: selectableRegionState,
    );
  }
}

/// `WidgetFactory` personalizado para `HtmlWidget` que conecta `onSecondaryTapDown`
/// sobre cualquier enlace `<a href="bible://...">` (y opcionalmente `strong://...`)
/// preservando el `onTapUrl` estándar.
class SelaBibleLinkHtmlWidgetFactory extends WidgetFactory {
  final HtmlBibleLinkSecondaryTapFn? onSecondaryTapBibleUrl;
  final HtmlBibleLinkSecondaryTapFn? onSecondaryTapStrongUrl;

  SelaBibleLinkHtmlWidgetFactory({
    this.onSecondaryTapBibleUrl,
    this.onSecondaryTapStrongUrl,
  });

  @override
  GestureRecognizer? buildGestureRecognizer(
    BuildTree tree, {
    GestureTapCallback? onTap,
  }) {
    final recognizer = super.buildGestureRecognizer(tree, onTap: onTap);
    if (recognizer is TapGestureRecognizer) {
      final href = tree.element.attributes['href'];
      final url = href != null ? (urlFull(href) ?? href) : null;
      if (url != null) {
        final label = tree.element.text.trim();
        final effectiveLabel = label.isEmpty ? null : label;
        if (onSecondaryTapBibleUrl != null &&
            parseBibleRefUriRange(url) != null) {
          recognizer.onSecondaryTapDown = (details) {
            onSecondaryTapBibleUrl!(
              url,
              details.globalPosition,
              effectiveLabel,
            );
          };
        } else if (onSecondaryTapStrongUrl != null &&
            normalizeStrongCode(url) != null) {
          recognizer.onSecondaryTapDown = (details) {
            onSecondaryTapStrongUrl!(
              url,
              details.globalPosition,
              effectiveLabel,
            );
          };
        }
      }
    }
    return recognizer;
  }
}
