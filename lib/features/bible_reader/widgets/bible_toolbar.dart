import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_provider.dart';
import '../../../src/rust/api/bible.dart' show BookInfo, ModuleSummary;
import '../../workspace/providers/workspace_providers.dart';
import '../providers/bible_providers.dart';
import 'bible_reader_helpers.dart';

/// Barra superior minimalista del lector bíblico para escritorio.
class BibleToolbar extends ConsumerStatefulWidget {
  /// Identificador opcional del panel en el workspace.
  ///
  /// Cuando es `null`, opera sobre el estado global [activeBiblePositionProvider]
  /// manteniendo compatibilidad con [BibleReaderScreen].
  final String? panelId;

  /// Callback opcional para seleccionar un archivo `.SQLite3` en tests o escritorio.
  final PickBibleFileFn? onPickBibleFile;

  /// Muestra el botón de alternar tema claro/oscuro.
  final bool showThemeToggle;

  /// Muestra los controles `A-` / `A+` de tamaño de fuente.
  final bool showFontSizeControls;

  const BibleToolbar({
    super.key,
    this.panelId,
    this.onPickBibleFile,
    this.showThemeToggle = true,
    this.showFontSizeControls = true,
  });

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

  ValueKey<String> _scopedKey(String base) {
    final panelId = widget.panelId;
    return panelId == null ? ValueKey(base) : ValueKey('${base}_$panelId');
  }

  void _handleJumpSubmitted(String query) {
    final panelId = widget.panelId;
    final JumpToQueryResult result;
    if (panelId != null) {
      result = ref
          .read(panelNavigationControllerProvider(panelId))
          .jumpToQuery(query);
    } else {
      result = ref
          .read(activeBiblePositionProvider.notifier)
          .jumpToQuery(query);
    }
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
    final panelId = widget.panelId;
    final isCompact = panelId != null;

    final modulesAsync = ref.watch(bibleModulesProvider);
    final effectiveModuleId = panelId != null
        ? ref.watch(panelEffectiveModuleIdProvider(panelId))
        : ref.watch(effectiveModuleIdProvider);
    final booksAsync = panelId != null
        ? ref.watch(panelBibleBooksProvider(panelId))
        : ref.watch(bibleBooksProvider);
    final (bookNumber, chapter) = panelId != null
        ? ref.watch(
            panelBiblePositionProvider(panelId)
                .select((pos) => (pos.bookNumber, pos.chapter)),
          )
        : ref.watch(
            activeBiblePositionProvider.select(
              (pos) => (pos.bookNumber, pos.chapter),
            ),
          );
    final fontSize = ref.watch(readingFontSizeProvider);
    final importerAsync = ref.watch(bibleModuleImporterProvider);

    final modules = modulesAsync.value ?? const <ModuleSummary>[];
    final books = booksAsync.value ?? const <BookInfo>[];

    final String? validModuleId = modules.any((m) => m.id == effectiveModuleId)
        ? effectiveModuleId
        : null;

    final int bookIndex = books.indexWhere((b) => b.bookNumber == bookNumber);
    final BookInfo? currentBook = bookIndex >= 0 ? books[bookIndex] : null;
    final int? validBookNumber = currentBook?.bookNumber;

    final int chapterCount = currentBook?.chapterCount ?? 0;
    final int? validChapter =
        (currentBook != null && chapter >= 1 && chapter <= chapterCount)
        ? chapter
        : null;

    final bool canGoPrevious =
        currentBook != null && (chapter > 1 || bookIndex > 0);
    final bool canGoNext =
        currentBook != null &&
        (chapter < chapterCount ||
            (bookIndex >= 0 && bookIndex + 1 < books.length));

    final bool canDecreaseFont = fontSize > ReadingFontSizeNotifier.minSize;
    final bool canIncreaseFont = fontSize < ReadingFontSizeNotifier.maxSize;
    final bool isImporting = importerAsync.isLoading;

    final fontNotifier = ref.read(readingFontSizeProvider.notifier);

    void onSelectModule(String moduleId) {
      if (panelId != null) {
        ref
            .read(panelNavigationControllerProvider(panelId))
            .selectModule(moduleId);
      } else {
        ref.read(activeBiblePositionProvider.notifier).selectModule(moduleId);
      }
    }

    void onSelectBook(int bookNumber) {
      if (panelId != null) {
        ref
            .read(panelNavigationControllerProvider(panelId))
            .selectBook(bookNumber);
      } else {
        ref.read(activeBiblePositionProvider.notifier).selectBook(bookNumber);
      }
    }

    void onSelectChapter(int chapter) {
      if (panelId != null) {
        ref
            .read(panelNavigationControllerProvider(panelId))
            .selectChapter(chapter);
      } else {
        ref.read(activeBiblePositionProvider.notifier).selectChapter(chapter);
      }
    }

    void onPreviousChapter() {
      if (panelId != null) {
        ref
            .read(panelNavigationControllerProvider(panelId))
            .previousChapter(books);
      } else {
        ref.read(activeBiblePositionProvider.notifier).previousChapter(books);
      }
    }

    void onNextChapter() {
      if (panelId != null) {
        ref.read(panelNavigationControllerProvider(panelId)).nextChapter(books);
      } else {
        ref.read(activeBiblePositionProvider.notifier).nextChapter(books);
      }
    }

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 12 : 16,
        vertical: isCompact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Wrap(
        spacing: isCompact ? 8 : 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: isCompact ? 6 : 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ToolbarDropdownBox<String>(
                key: _scopedKey('bible_module_dropdown'),
                hint: 'Sin versión',
                value: validModuleId,
                width: isCompact ? 104 : 124,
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
                          onSelectModule(moduleId);
                        }
                      },
              ),
              _ToolbarDropdownBox<int>(
                key: _scopedKey('bible_book_dropdown'),
                hint: 'Libro',
                value: validBookNumber,
                width: isCompact ? 148 : 172,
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
                          onSelectBook(bookNumber);
                        }
                      },
              ),
              _ToolbarIconButton(
                tooltip: 'Capítulo anterior',
                icon: Icons.chevron_left,
                onPressed: canGoPrevious ? onPreviousChapter : null,
              ),
              _ToolbarDropdownBox<int>(
                key: _scopedKey('bible_chapter_dropdown'),
                hint: 'Cap.',
                value: validChapter,
                width: isCompact ? 72 : 82,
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
                          onSelectChapter(chapter);
                        }
                      },
              ),
              _ToolbarIconButton(
                tooltip: 'Capítulo siguiente',
                icon: Icons.chevron_right,
                onPressed: canGoNext ? onNextChapter : null,
              ),
              SizedBox(
                width: isCompact ? 132 : 152,
                height: 34,
                child: TextField(
                  key: _scopedKey('bible_quick_jump_field'),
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
              if (widget.showFontSizeControls)
                _FontSizeControlGroup(
                  canDecrease: canDecreaseFont,
                  canIncrease: canIncreaseFont,
                  onDecrease: fontNotifier.decrease,
                  onIncrease: fontNotifier.increase,
                ),
              if (isCompact)
                _ToolbarIconButton(
                  tooltip: isImporting
                      ? 'Importando módulo...'
                      : 'Importar .SQLite3',
                  icon: Icons.file_upload_outlined,
                  onPressed: isImporting
                      ? null
                      : () => pickAndImportBibleModule(
                          context: context,
                          ref: ref,
                          onPickBibleFile: widget.onPickBibleFile,
                          onModuleSelected: onSelectModule,
                        ),
                )
              else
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
              if (widget.showThemeToggle)
                _ToolbarIconButton(
                  tooltip: isDark ? 'Modo claro' : 'Modo oscuro',
                  icon: isDark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  onPressed: () =>
                      ref.read(themeModeProvider.notifier).toggle(),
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
