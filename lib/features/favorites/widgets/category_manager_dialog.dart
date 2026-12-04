import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../../src/rust/api/study.dart' show HighlightCategoryDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../../bible_reader/providers/highlight_providers.dart';
import '../../bible_reader/widgets/bible_reader_helpers.dart';
import '../providers/favorites_providers.dart';

/// Abre el diálogo Material 3 para crear, editar y eliminar categorías de resaltado.
Future<void> showCategoryManagerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => const CategoryManagerDialog(),
  );
}

/// Diálogo Material 3 limpio para gestionar categorías de resaltado personalizadas.
class CategoryManagerDialog extends ConsumerStatefulWidget {
  const CategoryManagerDialog({super.key});

  @override
  ConsumerState<CategoryManagerDialog> createState() =>
      _CategoryManagerDialogState();
}

class _CategoryManagerDialogState extends ConsumerState<CategoryManagerDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _hexController = TextEditingController(
    text: highlightCategoryColorPalette.first,
  );

  String? _editingCategoryId;
  int? _editingSortOrder;
  String _selectedHex = highlightCategoryColorPalette.first;
  String? _formError;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _hexController.dispose();
    super.dispose();
  }

  void _startEdit(HighlightCategoryDto category) {
    final normalizedHex =
        normalizeHighlightHex(category.colorHex) ??
        highlightCategoryColorPalette.first;
    setState(() {
      _editingCategoryId = category.id;
      _editingSortOrder = category.sortOrder;
      _nameController.text = category.name;
      _selectedHex = normalizedHex;
      _hexController.text = normalizedHex;
      _formError = null;
    });
  }

  void _resetForm() {
    setState(() {
      _editingCategoryId = null;
      _editingSortOrder = null;
      _nameController.clear();
      _selectedHex = highlightCategoryColorPalette.first;
      _hexController.text = _selectedHex;
      _formError = null;
    });
  }

  void _selectPaletteColor(String hex) {
    setState(() {
      _selectedHex = hex;
      _hexController.text = hex;
      _formError = null;
    });
  }

  Future<void> _saveCategory(List<HighlightCategoryDto> existing) async {
    final l10n = context.l10n;
    final cleanName = _nameController.text.trim();
    if (cleanName.isEmpty) {
      setState(() => _formError = l10n.categoryInvalidNameError);
      return;
    }

    final normalizedHex = normalizeHighlightHex(_hexController.text);
    if (normalizedHex == null) {
      setState(() => _formError = l10n.categoryInvalidHexError);
      return;
    }

    setState(() {
      _isSaving = true;
      _formError = null;
    });

    try {
      final nextSortOrder =
          _editingSortOrder ??
          (existing.isEmpty
              ? 0
              : existing
                        .map((c) => c.sortOrder)
                        .reduce((a, b) => a > b ? a : b) +
                    1);
      await ref
          .read(favoritesControllerProvider)
          .upsertCategory(
            id: _editingCategoryId,
            name: cleanName,
            colorHex: normalizedHex,
            sortOrder: nextSortOrder,
          );
      if (!mounted) {
        return;
      }
      _resetForm();
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _formError = formatBridgeErrorMessage(error);
      });
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _confirmAndDelete(
    HighlightCategoryDto category,
    List<HighlightCategoryDto> allCategories,
  ) async {
    final otherCategories = allCategories
        .where((c) => c.id != category.id)
        .toList(growable: false);

    final result = await showDialog<({bool confirmed, String? reassignToId})>(
      context: context,
      builder: (context) => _DeleteCategoryConfirmDialog(
        category: category,
        otherCategories: otherCategories,
      ),
    );

    if (result == null || !result.confirmed || !mounted) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      await ref
          .read(favoritesControllerProvider)
          .deleteCategory(id: category.id, reassignToId: result.reassignToId);
      if (_editingCategoryId == category.id && mounted) {
        _resetForm();
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      showSelaSnackBar(
        context,
        message: formatBridgeErrorMessage(error),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final categoriesAsync = ref.watch(highlightCategoriesProvider);
    final categories = resolveHighlightCategories(categoriesAsync);
    final isEditing = _editingCategoryId != null;

    return Dialog(
      key: const ValueKey('category_manager_dialog'),
      elevation: 0,
      backgroundColor: colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Icon(
                    Icons.palette_outlined,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.categoryManagerTitle,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.categoryCancelAction,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    isEditing
                        ? l10n.categoryEditTitle
                        : l10n.categoryCreateTitle,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          key: const ValueKey('category_name_field'),
                          controller: _nameController,
                          enabled: !_isSaving,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: l10n.categoryNameLabel,
                            hintText: l10n.categoryNameHint,
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) {
                            if (_formError != null) {
                              setState(() => _formError = null);
                            }
                          },
                          onSubmitted: (_) => _saveCategory(categories),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: const ValueKey('category_hex_field'),
                          controller: _hexController,
                          enabled: !_isSaving,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: l10n.categoryHexLabel,
                            border: const OutlineInputBorder(),
                            prefixIcon: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  color:
                                      parseHighlightColorHex(
                                        _hexController.text,
                                      ) ??
                                      parseHighlightColorHex(_selectedHex) ??
                                      colorScheme.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colorScheme.outlineVariant,
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          onChanged: (value) {
                            final parsed = normalizeHighlightHex(value);
                            setState(() {
                              if (parsed != null) {
                                _selectedHex = parsed;
                              }
                              _formError = null;
                            });
                          },
                          onSubmitted: (_) => _saveCategory(categories),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final hex in highlightCategoryColorPalette)
                        InkWell(
                          key: ValueKey('category_color_swatch_$hex'),
                          borderRadius: BorderRadius.circular(999),
                          onTap: _isSaving
                              ? null
                              : () => _selectPaletteColor(hex),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: parseHighlightColorHex(hex),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _selectedHex == hex
                                    ? colorScheme.onSurface
                                    : colorScheme.outlineVariant,
                                width: _selectedHex == hex ? 2.5 : 1,
                              ),
                            ),
                            child: _selectedHex == hex
                                ? Icon(
                                    Icons.check,
                                    size: 14,
                                    color: colorScheme.onSurface,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                  if (_formError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _formError!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (isEditing) ...[
                        TextButton(
                          key: const ValueKey('category_cancel_edit_button'),
                          onPressed: _isSaving ? null : _resetForm,
                          child: Text(l10n.categoryCancelAction),
                        ),
                        const SizedBox(width: 8),
                      ],
                      FilledButton.icon(
                        key: const ValueKey('category_save_button'),
                        onPressed: _isSaving
                            ? null
                            : () => _saveCategory(categories),
                        icon: Icon(
                          isEditing ? Icons.save_outlined : Icons.add,
                          size: 16,
                        ),
                        label: Text(
                          isEditing
                              ? l10n.categorySaveAction
                              : l10n.categoryCreateAction,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: colorScheme.outlineVariant,
                  ),
                  const SizedBox(height: 12),
                  if (categoriesAsync.isLoading && !categoriesAsync.hasValue)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    for (final category in categories)
                      _CategoryListRow(
                        category: category,
                        isEditingThis: _editingCategoryId == category.id,
                        isBusy: _isSaving,
                        onEdit: () => _startEdit(category),
                        onDelete: () => _confirmAndDelete(category, categories),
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

class _CategoryListRow extends StatelessWidget {
  final HighlightCategoryDto category;
  final bool isEditingThis;
  final bool isBusy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CategoryListRow({
    required this.category,
    required this.isEditingThis,
    required this.isBusy,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final dotColor =
        parseHighlightColorHex(category.colorHex) ?? colorScheme.primary;

    return Container(
      key: ValueKey('category_row_${category.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isEditingThis
            ? colorScheme.secondaryContainer.withValues(alpha: 0.45)
            : colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isEditingThis
              ? colorScheme.primary
              : colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              border: Border.all(color: colorScheme.outlineVariant, width: 1),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    category.name,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (category.isDefault) ...[
                  const SizedBox(width: 8),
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
                      l10n.categoryDefaultBadge,
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            key: ValueKey('category_edit_${category.id}'),
            tooltip: l10n.categoryEditAction,
            onPressed: isBusy ? null : onEdit,
            icon: const Icon(Icons.edit_outlined, size: 17),
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            key: ValueKey('category_delete_${category.id}'),
            tooltip: l10n.categoryDeleteAction,
            onPressed: isBusy ? null : onDelete,
            icon: Icon(
              Icons.delete_outline,
              size: 17,
              color: colorScheme.error,
            ),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _DeleteCategoryConfirmDialog extends StatefulWidget {
  final HighlightCategoryDto category;
  final List<HighlightCategoryDto> otherCategories;

  const _DeleteCategoryConfirmDialog({
    required this.category,
    required this.otherCategories,
  });

  @override
  State<_DeleteCategoryConfirmDialog> createState() =>
      _DeleteCategoryConfirmDialogState();
}

class _DeleteCategoryConfirmDialogState
    extends State<_DeleteCategoryConfirmDialog> {
  String? _reassignToId;

  @override
  void initState() {
    super.initState();
    _reassignToId = widget.otherCategories.isNotEmpty
        ? widget.otherCategories.first.id
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      key: const ValueKey('category_delete_confirm_dialog'),
      title: Text(l10n.categoryDeleteConfirmTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.categoryDeleteConfirmMessage(widget.category.name),
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            if (widget.otherCategories.isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                key: const ValueKey('category_reassign_dropdown'),
                initialValue: _reassignToId,
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.categoryReassignToLabel,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final target in widget.otherCategories)
                    DropdownMenuItem<String?>(
                      value: target.id,
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color:
                                  parseHighlightColorHex(target.colorHex) ??
                                  colorScheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              target.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      l10n.categoryDeleteWithoutReassign,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _reassignToId = value),
              ),
              if (_reassignToId != null) ...[
                const SizedBox(height: 10),
                Text(
                  key: const ValueKey('category_delete_data_loss_hint'),
                  l10n.categoryDeleteDataLossHint(widget.category.name),
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            if (_reassignToId == null) ...[
              if (widget.otherCategories.isNotEmpty) const SizedBox(height: 10),
              Container(
                key: const ValueKey('category_delete_data_loss_warning'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colorScheme.error, width: 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.categoryDeleteDataLossWarning(
                          widget.category.name,
                        ),
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onErrorContainer,
                          fontWeight: FontWeight.w500,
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
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.categoryCancelAction),
        ),
        FilledButton(
          key: const ValueKey('category_delete_confirm_button'),
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          onPressed: () =>
              Navigator.of(context)
                  .pop((confirmed: true, reassignToId: _reassignToId)),
          child: Text(l10n.categoryDeleteAction),
        ),
      ],
    );
  }
}
