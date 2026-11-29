import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/bible.dart'
    show BookInfo, ModuleSummary, VerseDto;
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../providers/bible_providers.dart';
import 'bible_reader_helpers.dart';

/// Vista principal de lectura bíblica por capítulo con tipografía serif.
class BibleChapterView extends ConsumerStatefulWidget {
  /// Callback opcional para seleccionar un archivo `.SQLite3` desde el estado vacío.
  final PickBibleFileFn? onPickBibleFile;

  const BibleChapterView({super.key, this.onPickBibleFile});

  @override
  ConsumerState<BibleChapterView> createState() => _BibleChapterViewState();
}

class _BibleChapterViewState extends ConsumerState<BibleChapterView> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _verseKeys = <int, GlobalKey>{};

  String? _lastScrolledTargetKey;
  String? _lastChapterKey;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleAutoScroll({
    required String chapterKey,
    required int? targetVerse,
  }) {
    if (targetVerse != null) {
      final targetKey = '$chapterKey:$targetVerse';
      if (targetKey == _lastScrolledTargetKey) {
        return;
      }
      _lastChapterKey = chapterKey;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final targetContext = _verseKeys[targetVerse]?.currentContext;
        if (targetContext == null) {
          return;
        }
        _lastScrolledTargetKey = targetKey;
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: 0.15,
        );
      });
      return;
    }

    _lastScrolledTargetKey = null;
    if (_lastChapterKey != null && _lastChapterKey != chapterKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) {
          return;
        }
        _scrollController.jumpTo(0);
      });
    }
    _lastChapterKey = chapterKey;
  }

  @override
  Widget build(BuildContext context) {
    final modulesAsync = ref.watch(bibleModulesProvider);

    if (modulesAsync.isLoading && !modulesAsync.hasValue) {
      return const _LoadingState(message: 'Cargando módulos bíblicos...');
    }

    if (modulesAsync.hasError && !modulesAsync.hasValue) {
      return _ErrorState(
        title: 'No se pudieron cargar los módulos bíblicos',
        message: formatBridgeErrorMessage(modulesAsync.error!),
        onRetry: () {
          ref.invalidate(appDiagnosticsProvider);
          ref.invalidate(bibleModulesProvider);
        },
      );
    }

    final modules = modulesAsync.valueOrNull ?? const <ModuleSummary>[];
    if (modules.isEmpty) {
      return _EmptyModulesState(onPickBibleFile: widget.onPickBibleFile);
    }

    final effectiveModuleId = ref.watch(effectiveModuleIdProvider);
    final activeModule = modules.firstWhere(
      (m) => m.id == effectiveModuleId,
      orElse: () => modules.first,
    );

    final booksAsync = ref.watch(bibleBooksProvider);
    final chapterAsync = ref.watch(currentChapterProvider);

    if (chapterAsync.isLoading || booksAsync.isLoading) {
      return const _LoadingState(message: 'Cargando capítulo...');
    }

    if (chapterAsync.hasError) {
      return _ErrorState(
        title: 'No se pudo cargar el capítulo',
        message: formatBridgeErrorMessage(chapterAsync.error!),
        onRetry: () {
          ref.invalidate(bibleBooksProvider);
          ref.invalidate(currentChapterProvider);
        },
      );
    }

    if (booksAsync.hasError) {
      return _ErrorState(
        title: 'No se pudieron cargar los libros del módulo',
        message: formatBridgeErrorMessage(booksAsync.error!),
        onRetry: () {
          ref.invalidate(bibleBooksProvider);
          ref.invalidate(currentChapterProvider);
        },
      );
    }

    final books = booksAsync.valueOrNull ?? const <BookInfo>[];
    final verses = chapterAsync.valueOrNull ?? const <VerseDto>[];
    final position = ref.watch(activeBiblePositionProvider);
    final versesMatchPosition = verses.every(
      (v) =>
          v.bookNumber == position.bookNumber && v.chapter == position.chapter,
    );
    if (!versesMatchPosition) {
      return const _LoadingState(message: 'Cargando capítulo...');
    }

    final fontSize = ref.watch(readingFontSizeProvider);
    final colors = context.appColors;

    final bookIndex = books.indexWhere(
      (b) => b.bookNumber == position.bookNumber,
    );
    final BookInfo? currentBook = bookIndex >= 0 ? books[bookIndex] : null;
    final bookTitle = currentBook?.longName ?? 'Libro ${position.bookNumber}';

    final canGoPrevious =
        currentBook != null && (position.chapter > 1 || bookIndex > 0);
    final canGoNext =
        currentBook != null &&
        (position.chapter < currentBook.chapterCount ||
            (bookIndex >= 0 && bookIndex + 1 < books.length));

    final presentVerseNumbers = verses.map((v) => v.verse).toSet();
    _verseKeys.removeWhere(
      (verseNumber, _) => !presentVerseNumbers.contains(verseNumber),
    );
    for (final verse in verses) {
      _verseKeys.putIfAbsent(verse.verse, GlobalKey.new);
    }

    final chapterKey =
        '${activeModule.id}:${position.bookNumber}:${position.chapter}';
    _scheduleAutoScroll(
      chapterKey: chapterKey,
      targetVerse: position.verseStart,
    );

    final positionNotifier = ref.read(activeBiblePositionProvider.notifier);
    final seenVerseNumbers = <int>{};

    return SelectionArea(
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ChapterHeader(
                  bookTitle: bookTitle,
                  chapter: position.chapter,
                  moduleShortName: activeModule.shortName,
                  fontSize: fontSize,
                ),
                const SizedBox(height: 20),
                if (verses.isEmpty)
                  const _EmptyChapterNotice()
                else
                  ...verses.map((verse) {
                    final isFirstOccurrence = seenVerseNumbers.add(verse.verse);
                    final isTargeted = _isVerseInTargetRange(
                      verse.verse,
                      position,
                    );
                    return _VerseTile(
                      key: isFirstOccurrence ? _verseKeys[verse.verse] : null,
                      verse: verse,
                      fontSize: fontSize,
                      isTargeted: isTargeted,
                    );
                  }),
                const SizedBox(height: 28),
                Divider(color: colors.borderSubtle, height: 1),
                const SizedBox(height: 20),
                _ChapterFooterNavigation(
                  canGoPrevious: canGoPrevious,
                  canGoNext: canGoNext,
                  onPrevious: () => positionNotifier.previousChapter(books),
                  onNext: () => positionNotifier.nextChapter(books),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _isVerseInTargetRange(int verseNumber, BiblePosition position) {
  final start = position.verseStart;
  if (start == null) {
    return false;
  }
  final end = position.verseEnd ?? start;
  return verseNumber >= start && verseNumber <= end;
}

Color? _parseHighlightColor(String? raw) {
  if (raw == null) {
    return null;
  }
  var cleaned = raw.trim();
  if (cleaned.isEmpty) {
    return null;
  }
  if (cleaned.startsWith('#')) {
    cleaned = cleaned.substring(1);
  } else if (cleaned.startsWith('0x') || cleaned.startsWith('0X')) {
    cleaned = cleaned.substring(2);
  }
  if (cleaned.length == 6) {
    cleaned = 'FF$cleaned';
  }
  if (cleaned.length != 8) {
    return null;
  }
  final value = int.tryParse(cleaned, radix: 16);
  return value == null ? null : Color(value);
}

class _ChapterHeader extends StatelessWidget {
  final String bookTitle;
  final int chapter;
  final String moduleShortName;
  final double fontSize;

  const _ChapterHeader({
    required this.bookTitle,
    required this.chapter,
    required this.moduleShortName,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              '$bookTitle $chapter',
              style: TextStyle(
                fontFamily: 'Literata',
                fontFamilyFallback: bibleReadingSerifFallback,
                fontSize: (fontSize + 8).clamp(22.0, 38.0),
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
                letterSpacing: -0.3,
                height: 1.25,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.borderSubtle, width: 1),
            ),
            child: Text(
              moduleShortName,
              style: textTheme.labelMedium?.copyWith(
                color: colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VerseTile extends StatelessWidget {
  final VerseDto verse;
  final double fontSize;
  final bool isTargeted;

  const _VerseTile({
    super.key,
    required this.verse,
    required this.fontSize,
    required this.isTargeted,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final userHighlight = _parseHighlightColor(verse.highlightColor);

    Color? backgroundColor;
    Border? border;

    if (userHighlight != null && isTargeted) {
      backgroundColor = userHighlight.withValues(alpha: 0.22);
      border = Border.all(
        color: colors.accentNeutral.withValues(alpha: 0.45),
        width: 1,
      );
    } else if (userHighlight != null) {
      backgroundColor = userHighlight.withValues(alpha: 0.16);
    } else if (isTargeted) {
      backgroundColor = colors.accentNeutral.withValues(alpha: 0.08);
      border = Border.all(color: colors.borderSubtle, width: 1);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: EdgeInsets.symmetric(
        horizontal: (backgroundColor != null) ? 10 : 2,
        vertical: (backgroundColor != null) ? 6 : 2,
      ),
      decoration: backgroundColor == null
          ? null
          : BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(6),
              border: border,
            ),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.top,
              child: Padding(
                padding: const EdgeInsets.only(right: 6, top: 2),
                child: Text(
                  '${verse.verse}',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: (fontSize * 0.65).clamp(10.0, 18.0),
                    fontWeight: FontWeight.w600,
                    color: colors.textSecondary,
                    height: 1.0,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            TextSpan(
              text: verse.plainText,
              style: TextStyle(
                fontFamily: 'Literata',
                fontFamilyFallback: bibleReadingSerifFallback,
                fontSize: fontSize,
                height: 1.65,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChapterFooterNavigation extends StatelessWidget {
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _ChapterFooterNavigation({
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        OutlinedButton.icon(
          onPressed: canGoPrevious ? onPrevious : null,
          icon: const Icon(Icons.chevron_left, size: 18),
          label: const Text('Capítulo anterior'),
        ),
        OutlinedButton(
          onPressed: canGoNext ? onNext : null,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Capítulo siguiente'),
              SizedBox(width: 6),
              Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyModulesState extends ConsumerWidget {
  final PickBibleFileFn? onPickBibleFile;

  const _EmptyModulesState({this.onPickBibleFile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isImporting = ref.watch(bibleModuleImporterProvider).isLoading;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: Icon(
                      Icons.menu_book_outlined,
                      size: 22,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No hay módulos bíblicos instalados',
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Importá un archivo .SQLite3 en formato MyBible para comenzar tu lectura bíblica.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: isImporting
                        ? null
                        : () => pickAndImportBibleModule(
                            context: context,
                            ref: ref,
                            onPickBibleFile: onPickBibleFile,
                          ),
                    icon: isImporting
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgSurface,
                            ),
                          )
                        : const Icon(Icons.file_upload_outlined, size: 17),
                    label: Text(
                      isImporting
                          ? 'Importando módulo...'
                          : 'Importar archivo .SQLite3',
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

class _EmptyChapterNotice extends StatelessWidget {
  const _EmptyChapterNotice();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Text(
        'Este capítulo no contiene versículos en el módulo seleccionado.',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colors.textSecondary),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  final String message;

  const _LoadingState({required this.message});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accentNeutral,
            ),
          ),
          const SizedBox(width: 12),
          Text(message, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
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
                  const SizedBox(height: 16),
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
