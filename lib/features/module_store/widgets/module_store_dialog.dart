import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/registry.dart'
    show ModuleSourceDto, RemoteModuleDto;
import '../../bible_reader/providers/bible_providers.dart';
import '../providers/module_store_providers.dart';

/// Abre el diálogo modal del Gestor de Descargas de Módulos y Repositorios.
Future<void> showModuleStoreDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => const ModuleStoreDialog(),
  );
}

enum _ModuleStoreTab {
  catalog('Catálogo'),
  sources('Repositorios');

  final String label;

  const _ModuleStoreTab(this.label);
}

/// Diálogo desktop minimalista para explorar el catálogo remoto y administrar repositorios.
class ModuleStoreDialog extends ConsumerStatefulWidget {
  const ModuleStoreDialog({super.key});

  @override
  ConsumerState<ModuleStoreDialog> createState() => _ModuleStoreDialogState();
}

class _ModuleStoreDialogState extends ConsumerState<ModuleStoreDialog> {
  _ModuleStoreTab _activeTab = _ModuleStoreTab.catalog;
  ModuleStoreCategory _selectedCategory = ModuleStoreCategory.all;
  String? _selectedLanguage;
  String _searchQuery = '';
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      elevation: 0,
      backgroundColor: colors.bgSurface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.borderSubtle, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 600),
        child: SizedBox(
          width: 820,
          height: 600,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.extension_outlined,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Gestor de Módulos',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    _ModuleStoreTabSwitcher(
                      activeTab: _activeTab,
                      onChanged: (tab) => setState(() => _activeTab = tab),
                    ),
                    const SizedBox(width: 10),
                    IconButton(
                      key: const ValueKey('module_store_close_button'),
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: colors.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: colors.borderSubtle),
              Expanded(
                child: switch (_activeTab) {
                  _ModuleStoreTab.catalog => _CatalogTabBody(
                    searchController: _searchController,
                    searchQuery: _searchQuery,
                    selectedCategory: _selectedCategory,
                    selectedLanguage: _selectedLanguage,
                    onSearchChanged: (value) =>
                        setState(() => _searchQuery = value),
                    onCategoryChanged: (category) =>
                        setState(() => _selectedCategory = category),
                    onLanguageChanged: (language) =>
                        setState(() => _selectedLanguage = language),
                  ),
                  _ModuleStoreTab.sources => const _SourcesTabBody(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModuleStoreTabSwitcher extends StatelessWidget {
  final _ModuleStoreTab activeTab;
  final ValueChanged<_ModuleStoreTab> onChanged;

  const _ModuleStoreTabSwitcher({
    required this.activeTab,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final tab in _ModuleStoreTab.values)
            InkWell(
              key: ValueKey('module_store_tab_${tab.name}'),
              borderRadius: BorderRadius.circular(5),
              onTap: () => onChanged(tab),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: tab == activeTab
                      ? colors.accentNeutral
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  tab.label,
                  style: textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    fontWeight: tab == activeTab
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: tab == activeTab
                        ? (isDark ? colors.bgCanvas : colors.bgSurface)
                        : colors.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LanguageFilterOption {
  final String? code;
  final String label;
  final Key key;

  const _LanguageFilterOption({
    required this.code,
    required this.label,
    required this.key,
  });
}

const List<_LanguageFilterOption> _languageFilterOptions =
    <_LanguageFilterOption>[
      _LanguageFilterOption(
        code: null,
        label: 'Todos',
        key: ValueKey('module_store_language_all'),
      ),
      _LanguageFilterOption(
        code: 'es',
        label: 'Español',
        key: ValueKey('module_store_language_es'),
      ),
      _LanguageFilterOption(
        code: 'en',
        label: 'Inglés',
        key: ValueKey('module_store_language_en'),
      ),
    ];

class _CatalogTabBody extends ConsumerWidget {
  final TextEditingController searchController;
  final String searchQuery;
  final ModuleStoreCategory selectedCategory;
  final String? selectedLanguage;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<ModuleStoreCategory> onCategoryChanged;
  final ValueChanged<String?> onLanguageChanged;

  const _CatalogTabBody({
    required this.searchController,
    required this.searchQuery,
    required this.selectedCategory,
    required this.selectedLanguage,
    required this.onSearchChanged,
    required this.onCategoryChanged,
    required this.onLanguageChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    final catalogAsync = ref.watch(remoteCatalogProvider);
    final sourcesAsync = ref.watch(moduleSourcesProvider);
    final sources = sourcesAsync.valueOrNull ?? const <ModuleSourceDto>[];
    final selectedSourceId = ref.watch(remoteCatalogSourceFilterProvider);
    final effectiveSourceId =
        selectedSourceId != null &&
            sources.any((source) => source.id == selectedSourceId)
        ? selectedSourceId
        : null;
    final sourceNamesById = <String, String>{
      for (final source in sources) source.id: source.name,
    };

    final downloads = ref.watch(moduleDownloadsProvider);
    final downloadController = ref.read(moduleDownloadsProvider.notifier);
    final sourcesController = ref.read(moduleSourcesControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: colors.bgCanvas,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: colors.bgSurface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colors.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search,
                            size: 15,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const ValueKey(
                                'module_store_catalog_search_field',
                              ),
                              controller: searchController,
                              onChanged: onSearchChanged,
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                hintText:
                                    'Filtrar por título, sigla, autor o idioma...',
                                hintStyle: textTheme.bodySmall?.copyWith(
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                          if (searchQuery.isNotEmpty)
                            InkWell(
                              onTap: () {
                                searchController.clear();
                                onSearchChanged('');
                              },
                              child: Icon(
                                Icons.close,
                                size: 14,
                                color: colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Refrescar catálogo',
                    child: SizedBox(
                      height: 34,
                      child: OutlinedButton.icon(
                        key: const ValueKey('module_store_refresh_button'),
                        onPressed: sourcesController.refreshCatalog,
                        style: OutlinedButton.styleFrom(
                          elevation: 0,
                          backgroundColor: colors.bgSurface,
                          side: BorderSide(
                            color: colors.borderSubtle,
                            width: 1,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        icon: Icon(
                          Icons.refresh,
                          size: 15,
                          color: colors.textSecondary,
                        ),
                        label: const Text('Refrescar'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final category in ModuleStoreCategory.values) ...[
                      _FilterPill(
                        pillKey: ValueKey(
                          'module_store_category_${category.name}',
                        ),
                        label: category.label,
                        selected: category == selectedCategory,
                        onTap: () => onCategoryChanged(category),
                      ),
                      if (category != ModuleStoreCategory.values.last)
                        const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    'Idioma:',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (final option in _languageFilterOptions) ...[
                    _FilterPill(
                      pillKey: option.key,
                      label: option.label,
                      selected: selectedLanguage == option.code,
                      onTap: () => onLanguageChanged(option.code),
                    ),
                    if (option != _languageFilterOptions.last)
                      const SizedBox(width: 6),
                  ],
                  const Spacer(),
                  Text(
                    'Repositorio:',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 240,
                    height: 30,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: colors.bgSurface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colors.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          key: const ValueKey(
                            'module_store_source_filter_dropdown',
                          ),
                          value: effectiveSourceId,
                          isExpanded: true,
                          isDense: true,
                          elevation: 0,
                          dropdownColor: colors.bgSurface,
                          borderRadius: BorderRadius.circular(6),
                          icon: Icon(
                            Icons.expand_more,
                            size: 16,
                            color: colors.textSecondary,
                          ),
                          style: textTheme.labelMedium?.copyWith(
                            fontSize: 12,
                            color: colors.textPrimary,
                          ),
                          onChanged: (value) {
                            ref
                                .read(
                                  remoteCatalogSourceFilterProvider.notifier,
                                )
                                .setSourceId(value);
                          },
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                'Todos los repositorios',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final source in sources)
                              DropdownMenuItem<String?>(
                                value: source.id,
                                child: Text(
                                  source.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: colors.borderSubtle),
        Expanded(
          child: catalogAsync.when(
            loading: () => Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Cargando catálogo remoto...',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            error: (error, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 28,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      formatBridgeErrorMessage(
                        error,
                        fallback: 'No se pudo cargar el catálogo remoto.',
                      ),
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: sourcesController.refreshCatalog,
                      icon: const Icon(Icons.refresh, size: 15),
                      label: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
            data: (modules) {
              final filtered = filterRemoteModules(
                modules: modules,
                category: selectedCategory,
                searchQuery: searchQuery,
                languageFilter: selectedLanguage,
              );
              if (filtered.isEmpty) {
                return Center(
                  child: Text(
                    modules.isEmpty
                        ? 'No hay módulos disponibles en los repositorios activos.'
                        : 'Ningún módulo coincide con los filtros actuales.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(14),
                itemCount: filtered.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final module = filtered[index];
                  return _RemoteModuleRow(
                    module: module,
                    sourceName: sourceNamesById[module.sourceId],
                    downloadEntry: downloads[module.id],
                    onDownload: () => downloadController.startDownload(module),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RemoteModuleRow extends StatelessWidget {
  final RemoteModuleDto module;
  final String? sourceName;
  final ModuleDownloadEntry? downloadEntry;
  final VoidCallback onDownload;

  const _RemoteModuleRow({
    required this.module,
    required this.sourceName,
    required this.downloadEntry,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final sizeLabel = formatModuleSizeBytes(module.sizeBytes);
    final author = module.author?.trim() ?? '';
    final formatLabel = _formatModuleFormatLabel(module.format);
    final resolvedSourceName = sourceName?.trim() ?? '';

    return Container(
      key: ValueKey('module_store_module_row_${module.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.bgElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: colors.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        module.shortName,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        module.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _formatModuleTypeLabel(module.moduleType),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    if (formatLabel.isNotEmpty)
                      Text(
                        formatLabel,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    if (author.isNotEmpty)
                      Text(
                        author,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    if (module.language.trim().isNotEmpty)
                      Text(
                        'Idioma: ${module.language.toUpperCase()}',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    if (sizeLabel.isNotEmpty)
                      Text(
                        sizeLabel,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    if (resolvedSourceName.isNotEmpty)
                      _SubtleMetaBadge(
                        badgeKey: ValueKey(
                          'module_store_module_source_${module.id}',
                        ),
                        label: resolvedSourceName,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _buildActionWidget(context),
        ],
      ),
    );
  }

  Widget _buildActionWidget(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final entry = downloadEntry;

    if (module.isInstalled || (entry?.isCompleted ?? false)) {
      return Container(
        key: ValueKey('module_store_installed_badge_${module.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colors.bgElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: colors.borderSubtle, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check, size: 14, color: colors.highlightPromise),
            const SizedBox(width: 5),
            Text(
              'Instalado',
              style: textTheme.labelMedium?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    if (entry != null && entry.isActive) {
      final progress = entry.progress;
      final pct = (progress?.progressPct ?? 0).clamp(0.0, 100.0);
      final stageLabel = formatDownloadStageLabel(
        progress?.stage ?? 'downloading',
      );

      return SizedBox(
        key: ValueKey('module_store_progress_${module.id}'),
        width: 190,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    stageLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${pct.round()}%',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: pct / 100.0,
                minHeight: 4,
                backgroundColor: colors.bgElevated,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accentNeutral),
              ),
            ),
          ],
        ),
      );
    }

    if (entry?.errorMessage != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              entry!.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: ValueKey('module_store_retry_${module.id}'),
            onPressed: onDownload,
            style: OutlinedButton.styleFrom(
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(0, 32),
            ),
            child: const Text('Reintentar'),
          ),
        ],
      );
    }

    return FilledButton(
      key: ValueKey('module_store_download_${module.id}'),
      onPressed: onDownload,
      style: FilledButton.styleFrom(
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 32),
      ),
      child: const Text('Descargar'),
    );
  }
}

String _formatModuleTypeLabel(String moduleType) {
  return switch (moduleType.trim().toLowerCase()) {
    'bible' => 'Biblia',
    'commentary' => 'Comentario',
    'dictionary' => 'Diccionario',
    'pdf' => 'Libro PDF',
    'epub' => 'Libro EPUB',
    _ => moduleType,
  };
}

String _formatModuleFormatLabel(String format) {
  return switch (format.trim().toLowerCase()) {
    'ebible_vpl_zip' => 'eBible -> MyBible',
    'mybible_zip' => 'MyBible ZIP',
    'sqlite3' => 'SQLite3',
    'pdf' || 'epub' => '',
    _ => format.trim(),
  };
}

class _FilterPill extends StatelessWidget {
  final Key? pillKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    this.pillKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return InkWell(
      key: pillKey,
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.accentNeutral : colors.bgSurface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? colors.accentNeutral : colors.borderSubtle,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: textTheme.labelMedium?.copyWith(
            fontSize: 12,
            color: selected
                ? (isDark ? colors.bgCanvas : colors.bgSurface)
                : colors.textPrimary,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _SubtleMetaBadge extends StatelessWidget {
  final Key? badgeKey;
  final String label;

  const _SubtleMetaBadge({this.badgeKey, required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: badgeKey,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        label,
        style: textTheme.labelSmall?.copyWith(
          color: colors.textSecondary,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _SourcesTabBody extends ConsumerStatefulWidget {
  const _SourcesTabBody();

  @override
  ConsumerState<_SourcesTabBody> createState() => _SourcesTabBodyState();
}

class _SourcesTabBodyState extends ConsumerState<_SourcesTabBody> {
  bool _showAddForm = false;
  bool _isSubmitting = false;
  String? _formError;
  ModuleSourceFormatOption _selectedFormat = ModuleSourceFormatOption.selaV1;
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _urlController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _submitNewSource() async {
    final name = _nameController.text.trim();
    final url = _urlController.text.trim();

    if (name.isEmpty) {
      setState(() => _formError = 'Ingresá un nombre para el repositorio.');
      return;
    }

    final parsedUri = Uri.tryParse(url);
    final isValidHttp =
        parsedUri != null &&
        (parsedUri.scheme == 'https' || parsedUri.scheme == 'http') &&
        parsedUri.host.isNotEmpty;
    if (!isValidHttp) {
      setState(
        () => _formError = 'Ingresá una URL válida (http:// o https://).',
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _formError = null;
    });

    try {
      await ref
          .read(moduleSourcesControllerProvider)
          .addSource(name: name, url: url, sourceFormat: _selectedFormat.value);
      if (!mounted) {
        return;
      }
      _nameController.clear();
      _urlController.clear();
      setState(() {
        _isSubmitting = false;
        _showAddForm = false;
        _selectedFormat = ModuleSourceFormatOption.selaV1;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _formError = formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo registrar el repositorio.',
        );
      });
    }
  }

  Future<void> _removeSource(ModuleSourceDto source) async {
    try {
      await ref.read(moduleSourcesControllerProvider).removeSource(source.id);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _formError = formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo eliminar el repositorio.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final sourcesAsync = ref.watch(moduleSourcesProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: colors.bgCanvas,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Repositorios de módulos (registry.json / translations.csv)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                key: const ValueKey('module_store_add_source_button'),
                onPressed: () {
                  setState(() {
                    _showAddForm = !_showAddForm;
                    _formError = null;
                  });
                },
                style: FilledButton.styleFrom(
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 32),
                ),
                icon: Icon(_showAddForm ? Icons.close : Icons.add, size: 15),
                label: Text(
                  _showAddForm
                      ? 'Cerrar formulario'
                      : 'Agregar URL de repositorio',
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: colors.borderSubtle),
        if (_showAddForm) ...[
          _AddSourceForm(
            nameController: _nameController,
            urlController: _urlController,
            selectedFormat: _selectedFormat,
            isSubmitting: _isSubmitting,
            errorMessage: _formError,
            onFormatChanged: (format) =>
                setState(() => _selectedFormat = format),
            onCancel: () {
              setState(() {
                _showAddForm = false;
                _formError = null;
              });
            },
            onSubmit: _submitNewSource,
          ),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
        ],
        Expanded(
          child: sourcesAsync.when(
            loading: () => Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.textSecondary,
              ),
            ),
            error: (error, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  formatBridgeErrorMessage(
                    error,
                    fallback: 'No se pudieron cargar los repositorios.',
                  ),
                  style: textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
            data: (sources) {
              if (sources.isEmpty) {
                return Center(
                  child: Text(
                    'No hay repositorios configurados.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(14),
                itemCount: sources.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final source = sources[index];
                  return _SourceRow(
                    source: source,
                    onDelete: () => _removeSource(source),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AddSourceForm extends StatelessWidget {
  final TextEditingController nameController;
  final TextEditingController urlController;
  final ModuleSourceFormatOption selectedFormat;
  final bool isSubmitting;
  final String? errorMessage;
  final ValueChanged<ModuleSourceFormatOption> onFormatChanged;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;

  const _AddSourceForm({
    required this.nameController,
    required this.urlController,
    required this.selectedFormat,
    required this.isSubmitting,
    required this.errorMessage,
    required this.onFormatChanged,
    required this.onCancel,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      color: colors.bgCanvas,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: _MinimalFormField(
                  fieldKey: const ValueKey('module_store_source_name_field'),
                  controller: nameController,
                  label: 'Nombre',
                  hintText: 'Ej. Repositorio Comunitario',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: _MinimalFormField(
                  fieldKey: const ValueKey('module_store_source_url_field'),
                  controller: urlController,
                  label: 'URL del manifiesto',
                  hintText:
                      'https://ejemplo.org/registry.json, .registry.json, .zip o translations.csv',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Formato:',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    for (final option in ModuleSourceFormatOption.values)
                      _FilterPill(
                        pillKey: ValueKey('module_store_format_${option.value}'),
                        label: option.label,
                        selected: option == selectedFormat,
                        onTap: () => onFormatChanged(option),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: isSubmitting ? null : onCancel,
                style: OutlinedButton.styleFrom(
                  elevation: 0,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('Cancelar'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('module_store_save_source_button'),
                onPressed: isSubmitting ? null : onSubmit,
                style: FilledButton.styleFrom(
                  elevation: 0,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: Text(isSubmitting ? 'Guardando...' : 'Guardar'),
              ),
            ],
          ),
          if (errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              errorMessage!,
              key: const ValueKey('module_store_source_form_error'),
              style: textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MinimalFormField extends StatelessWidget {
  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final String hintText;

  const _MinimalFormField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.hintText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: 4),
        Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.borderSubtle, width: 1),
          ),
          child: TextField(
            key: fieldKey,
            controller: controller,
            style: textTheme.bodyMedium?.copyWith(color: colors.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              hintText: hintText,
              hintStyle: textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  final ModuleSourceDto source;
  final VoidCallback onDelete;

  const _SourceRow({required this.source, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isPreloaded =
        source.id == 'official_public' || source.id.startsWith('public_');
    final syncedLabel = source.lastSyncedAt?.trim().isNotEmpty == true
        ? 'Última sincronización: ${source.lastSyncedAt}'
        : 'Sin sincronizar';

    return Container(
      key: ValueKey('module_store_source_row_${source.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _SubtleMetaBadge(label: source.sourceFormat),
                    if (isPreloaded) ...[
                      const SizedBox(width: 6),
                      _SubtleMetaBadge(
                        badgeKey: ValueKey(
                          'module_store_source_preloaded_${source.id}',
                        ),
                        label: 'Precargado',
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  source.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  syncedLabel,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: 'Eliminar repositorio',
            child: IconButton(
              key: ValueKey('module_store_delete_source_${source.id}'),
              onPressed: onDelete,
              icon: Icon(
                Icons.delete_outline,
                size: 18,
                color: colors.textSecondary,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            ),
          ),
        ],
      ),
    );
  }
}
