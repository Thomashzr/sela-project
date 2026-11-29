import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../src/rust/api/bible.dart' show BookInfo, ModuleSummary;
import '../providers/bible_providers.dart';
import 'bible_reader_helpers.dart';

/// Barra superior minimalista del lector bíblico para escritorio.
class BibleToolbar extends ConsumerStatefulWidget {
  /// Callback opcional para seleccionar un archivo `.SQLite3` en tests o escritorio.
  final PickBibleFileFn? onPickBibleFile;

  const BibleToolbar({super.key, this.onPickBibleFile});

  @override
  ConsumerState<BibleToolbar> createState() => _BibleToolbarState();
}

class _BibleToolbarState extends ConsumerState<BibleToolbar> {
  final TextEditingController _jumpController = TextEditingController();
  final FocusNode _jumpFocusNode = FocusNode();

  @override
  void dispose() {
    _jumpController.dispose();
    _jumpFocusNode.dispose();
    super.dispose();
  }

  void _handleJumpSubmitted(String query) {
    final result = ref
        .read(activeBiblePositionProvider.notifier)
        .jumpToQuery(query);
    if (!result.isSuccess) {
      showSelaSnackBar(
        context,
        message: result.errorMessage ?? 'No se pudo interpretar la referencia.',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final themeMode = ref.watch(themeModeProvider);
    final isDark = themeMode == ThemeMode.dark;

    final modulesAsync = ref.watch(bibleModulesProvider);
    final effectiveModuleId = ref.watch(effectiveModuleIdProvider);
    final booksAsync = ref.watch(bibleBooksProvider);
    final position = ref.watch(activeBiblePositionProvider);
    final fontSize = ref.watch(readingFontSizeProvider);
    final importerAsync = ref.watch(bibleModuleImporterProvider);

    final modules = modulesAsync.valueOrNull ?? const <ModuleSummary>[];
    final books = booksAsync.valueOrNull ?? const <BookInfo>[];

    final String? validModuleId = modules.any((m) => m.id == effectiveModuleId)
        ? effectiveModuleId
        : null;

    final int bookIndex = books.indexWhere(
      (b) => b.bookNumber == position.bookNumber,
    );
    final BookInfo? currentBook = bookIndex >= 0 ? books[bookIndex] : null;
    final int? validBookNumber = currentBook?.bookNumber;

    final int chapterCount = currentBook?.chapterCount ?? 0;
    final int? validChapter =
        (currentBook != null &&
            position.chapter >= 1 &&
            position.chapter <= chapterCount)
        ? position.chapter
        : null;

    final bool canGoPrevious =
        currentBook != null && (position.chapter > 1 || bookIndex > 0);
    final bool canGoNext =
        currentBook != null &&
        (position.chapter < chapterCount ||
            (bookIndex >= 0 && bookIndex + 1 < books.length));

    final bool canDecreaseFont = fontSize > ReadingFontSizeNotifier.minSize;
    final bool canIncreaseFont = fontSize < ReadingFontSizeNotifier.maxSize;
    final bool isImporting = importerAsync.isLoading;

    final positionNotifier = ref.read(activeBiblePositionProvider.notifier);
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ToolbarDropdownBox<String>(
                key: const ValueKey('bible_module_dropdown'),
                hint: 'Sin versión',
                value: validModuleId,
                width: 124,
                items: modules
                    .map(
                      (module) => DropdownMenuItem<String>(
                        value: module.id,
                        child: Text(
                          module.shortName,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: modules.isEmpty
                    ? null
                    : (moduleId) {
                        if (moduleId != null) {
                          positionNotifier.selectModule(moduleId);
                        }
                      },
              ),
              _ToolbarDropdownBox<int>(
                key: const ValueKey('bible_book_dropdown'),
                hint: 'Libro',
                value: validBookNumber,
                width: 172,
                items: books
                    .map(
                      (book) => DropdownMenuItem<int>(
                        value: book.bookNumber,
                        child: Text(
                          book.longName,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: books.isEmpty
                    ? null
                    : (bookNumber) {
                        if (bookNumber != null) {
                          positionNotifier.selectBook(bookNumber);
                        }
                      },
              ),
              _ToolbarIconButton(
                tooltip: 'Capítulo anterior',
                icon: Icons.chevron_left,
                onPressed: canGoPrevious
                    ? () => positionNotifier.previousChapter(books)
                    : null,
              ),
              _ToolbarDropdownBox<int>(
                key: const ValueKey('bible_chapter_dropdown'),
                hint: 'Cap.',
                value: validChapter,
                width: 82,
                items: List<DropdownMenuItem<int>>.generate(chapterCount, (
                  index,
                ) {
                  final chapter = index + 1;
                  return DropdownMenuItem<int>(
                    value: chapter,
                    child: Text(
                      '$chapter',
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium,
                    ),
                  );
                }),
                onChanged: chapterCount <= 0
                    ? null
                    : (chapter) {
                        if (chapter != null) {
                          positionNotifier.selectChapter(chapter);
                        }
                      },
              ),
              _ToolbarIconButton(
                tooltip: 'Capítulo siguiente',
                icon: Icons.chevron_right,
                onPressed: canGoNext
                    ? () => positionNotifier.nextChapter(books)
                    : null,
              ),
              SizedBox(
                width: 152,
                height: 34,
                child: TextField(
                  key: const ValueKey('bible_quick_jump_field'),
                  controller: _jumpController,
                  focusNode: _jumpFocusNode,
                  textInputAction: TextInputAction.go,
                  onSubmitted: _handleJumpSubmitted,
                  style: textTheme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: 'Jn 3:16',
                    hintStyle: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: colors.bgCanvas,
                    prefixIcon: Icon(
                      Icons.search,
                      size: 15,
                      color: colors.textSecondary,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 34,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: colors.borderSubtle,
                        width: 1,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: colors.borderSubtle,
                        width: 1,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                        color: colors.accentNeutral,
                        width: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FontSizeControlGroup(
                canDecrease: canDecreaseFont,
                canIncrease: canIncreaseFont,
                onDecrease: fontNotifier.decrease,
                onIncrease: fontNotifier.increase,
              ),
              SizedBox(
                height: 34,
                child: OutlinedButton.icon(
                  onPressed: isImporting
                      ? null
                      : () => pickAndImportBibleModule(
                          context: context,
                          ref: ref,
                          onPickBibleFile: widget.onPickBibleFile,
                        ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: colors.bgCanvas,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 34),
                  ),
                  icon: isImporting
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.accentNeutral,
                          ),
                        )
                      : const Icon(Icons.file_upload_outlined, size: 16),
                  label: Text(
                    isImporting ? 'Importando...' : 'Importar .SQLite3',
                  ),
                ),
              ),
              _ToolbarIconButton(
                tooltip: isDark ? 'Modo claro' : 'Modo oscuro',
                icon: isDark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                onPressed: () => ref.read(themeModeProvider.notifier).toggle(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolbarDropdownBox<T> extends StatelessWidget {
  final String hint;
  final T? value;
  final double width;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;

  const _ToolbarDropdownBox({
    super.key,
    required this.hint,
    required this.value,
    required this.width,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: width,
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          elevation: 0,
          dropdownColor: colors.bgSurface,
          borderRadius: BorderRadius.circular(8),
          icon: Icon(
            Icons.keyboard_arrow_down,
            size: 16,
            color: colors.textSecondary,
          ),
          hint: Text(
            hint,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          style: textTheme.bodyMedium,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _ToolbarIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  const _ToolbarIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        iconSize: 18,
        color: colors.textPrimary,
        disabledColor: colors.textSecondary.withValues(alpha: 0.4),
        icon: Icon(icon),
      ),
    );
  }
}

class _FontSizeControlGroup extends StatelessWidget {
  final bool canDecrease;
  final bool canIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  const _FontSizeControlGroup({
    required this.canDecrease,
    required this.canIncrease,
    required this.onDecrease,
    required this.onIncrease,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(36, 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      shape: const RoundedRectangleBorder(),
      foregroundColor: colors.textPrimary,
      disabledForegroundColor: colors.textSecondary.withValues(alpha: 0.4),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: colors.bgCanvas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'Reducir tamaño de fuente',
            child: TextButton(
              onPressed: canDecrease ? onDecrease : null,
              style: buttonStyle,
              child: const Text('A-'),
            ),
          ),
          Container(width: 1, height: 18, color: colors.borderSubtle),
          Tooltip(
            message: 'Aumentar tamaño de fuente',
            child: TextButton(
              onPressed: canIncrease ? onIncrease : null,
              style: buttonStyle,
              child: const Text('A+'),
            ),
          ),
        ],
      ),
    );
  }
}
