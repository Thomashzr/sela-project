import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../bible_reader/widgets/bible_reader_helpers.dart'
    show showSelaSnackBar;
import '../../workspace/providers/workspace_providers.dart';
import '../providers/library_providers.dart';

/// Callback opcional para seleccionar un archivo `.pdf` o `.epub` desde disco.
typedef PickDocumentFileFn = Future<String?> Function();

/// Abre el selector de archivos `.pdf` / `.epub` (o usa [onPickDocumentFile])
/// e importa el documento en la biblioteca local.
Future<ModuleSummary?> pickAndImportLibraryDocument({
  required BuildContext context,
  required WidgetRef ref,
  PickDocumentFileFn? onPickDocumentFile,
  String? panelId,
}) async {
  try {
    final String? path;
    if (onPickDocumentFile != null) {
      path = await onPickDocumentFile();
    } else {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'epub'],
      );
      final files = picked?.files;
      path = (files == null || files.isEmpty) ? null : files.first.path;
    }

    if (!context.mounted) {
      return null;
    }
    if (path == null || path.trim().isEmpty) {
      return null;
    }

    final imported = await ref
        .read(docNavigationControllerProvider)
        .importDocument(path);

    if (!context.mounted || imported == null) {
      return null;
    }

    if (panelId != null) {
      ref
          .read(workspacePanelsProvider.notifier)
          .setPanelModule(panelId, imported.id);
      ref.read(panelDocumentStateProvider(panelId).notifier).reset();
    }

    showSelaSnackBar(
      context,
      message:
          'Documento "${imported.title}" (${imported.shortName}) importado.',
    );
    return imported;
  } catch (error) {
    if (!context.mounted) {
      return null;
    }
    showSelaSnackBar(
      context,
      message: formatBridgeErrorMessage(
        error,
        fallback: 'No se pudo importar el documento.',
      ),
      isError: true,
    );
    return null;
  }
}

/// Barra superior compartida para los lectores PDF y EPUB de la biblioteca.
class LibraryReaderToolbar extends StatelessWidget {
  final String panelId;
  final List<ModuleSummary> modules;
  final ModuleSummary activeModule;
  final bool isImporting;
  final VoidCallback onImportPressed;
  final List<Widget> navigationControls;
  final String? egwRefCode;
  final Key egwBadgeKey;
  final Key copyCitationButtonKey;
  final bool recentlyCopied;
  final VoidCallback onCopyCitationPressed;

  const LibraryReaderToolbar({
    super.key,
    required this.panelId,
    required this.modules,
    required this.activeModule,
    required this.isImporting,
    required this.onImportPressed,
    required this.navigationControls,
    required this.egwRefCode,
    required this.egwBadgeKey,
    required this.copyCitationButtonKey,
    required this.recentlyCopied,
    required this.onCopyCitationPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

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
              _LibraryDocumentDropdown(
                panelId: panelId,
                modules: modules,
                activeModuleId: activeModule.id,
              ),
              const SizedBox(width: 6),
              _LibraryImportIconButton(
                panelId: panelId,
                isImporting: isImporting,
                onPressed: onImportPressed,
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...navigationControls,
              if (egwRefCode != null && egwRefCode!.trim().isNotEmpty)
                LibraryEgwBadge(key: egwBadgeKey, code: egwRefCode!.trim()),
              _CopyLiveCitationButton(
                key: copyCitationButtonKey,
                recentlyCopied: recentlyCopied,
                onPressed: onCopyCitationPressed,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LibraryDocumentDropdown extends ConsumerWidget {
  final String panelId;
  final List<ModuleSummary> modules;
  final String activeModuleId;

  const _LibraryDocumentDropdown({
    required this.panelId,
    required this.modules,
    required this.activeModuleId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: 30,
      constraints: const BoxConstraints(minWidth: 120, maxWidth: 210),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: ValueKey('library_module_dropdown_$panelId'),
          value: modules.any((m) => m.id == activeModuleId)
              ? activeModuleId
              : null,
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
          items: [
            for (final module in modules)
              DropdownMenuItem<String>(
                value: module.id,
                child: Text(
                  '${module.shortName} · ${module.moduleType.toUpperCase()}',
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
              : (String? selectedId) {
                  if (selectedId == null || selectedId == activeModuleId) {
                    return;
                  }
                  ref
                      .read(workspacePanelsProvider.notifier)
                      .setPanelModule(panelId, selectedId);
                  ref
                      .read(panelDocumentStateProvider(panelId).notifier)
                      .reset();
                },
        ),
      ),
    );
  }
}

class _LibraryImportIconButton extends StatelessWidget {
  final String panelId;
  final bool isImporting;
  final VoidCallback onPressed;

  const _LibraryImportIconButton({
    required this.panelId,
    required this.isImporting,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: IconButton(
        key: ValueKey('library_import_button_$panelId'),
        tooltip: isImporting
            ? 'Importando documento...'
            : 'Importar PDF / EPUB',
        onPressed: isImporting ? null : onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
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
    );
  }
}

/// Botón compacto cuadrado de `30x30` para controles de paginación o zoom.
class LibraryToolbarIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  const LibraryToolbarIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
        iconSize: 16,
        color: colors.textPrimary,
        disabledColor: colors.textSecondary.withValues(alpha: 0.4),
        icon: Icon(icon),
      ),
    );
  }
}

/// Indicador compacto de página o capítulo en la barra del lector documental.
class LibraryLocatorChip extends StatelessWidget {
  final String label;

  const LibraryLocatorChip({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: 30,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        label,
        style: textTheme.labelMedium?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Badge discreto que exhibe el código de paginación EGW activo (`{CS 423.1}`).
class LibraryEgwBadge extends StatelessWidget {
  final String code;

  const LibraryEgwBadge({super.key, required this.code});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: 30,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        '{$code}',
        style: textTheme.labelSmall?.copyWith(
          color: colors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CopyLiveCitationButton extends StatelessWidget {
  final bool recentlyCopied;
  final VoidCallback onPressed;

  const _CopyLiveCitationButton({
    super.key,
    required this.recentlyCopied,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Tooltip(
      message: 'Copiar cita viva Markdown con enlace doc://',
      child: SizedBox(
        height: 30,
        child: OutlinedButton.icon(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            elevation: 0,
            backgroundColor: recentlyCopied
                ? colors.bgElevated
                : colors.bgCanvas,
            foregroundColor: colors.textPrimary,
            side: BorderSide(color: colors.borderSubtle, width: 1),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 30),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          icon: Icon(
            recentlyCopied ? Icons.check : Icons.format_quote_outlined,
            size: 14,
            color: recentlyCopied
                ? colors.highlightPromise
                : colors.textSecondary,
          ),
          label: Text(recentlyCopied ? 'Cita copiada' : 'Copiar cita viva'),
        ),
      ),
    );
  }
}

/// Estado de carga minimalista para la biblioteca documental.
class LibraryLoadingState extends StatelessWidget {
  final String message;

  const LibraryLoadingState({super.key, required this.message});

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

/// Estado de error minimalista con acción de reintento.
class LibraryErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;
  final Widget? secondaryAction;

  const LibraryErrorState({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
    this.secondaryAction,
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
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: onRetry,
                        child: const Text('Reintentar'),
                      ),
                      ?secondaryAction,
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
}
