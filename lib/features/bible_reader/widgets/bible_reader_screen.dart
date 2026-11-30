import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../providers/bible_providers.dart';
import 'bible_reader_helpers.dart';
import 'bible_reader_view.dart';

/// Pantalla principal del lector bíblico minimalista de escritorio.
class BibleReaderScreen extends ConsumerWidget {
  /// Callback opcional para seleccionar un archivo `.SQLite3` en tests o escritorio.
  final PickBibleFileFn? onPickBibleFile;

  const BibleReaderScreen({super.key, this.onPickBibleFile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final fontNotifier = ref.read(readingFontSizeProvider.notifier);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.equal, control: true):
            fontNotifier.increase,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          control: true,
          shift: true,
        ): fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.add, control: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.equal, meta: true):
            fontNotifier.increase,
        const SingleActivator(
          LogicalKeyboardKey.equal,
          meta: true,
          shift: true,
        ): fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.add, meta: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true):
            fontNotifier.increase,
        const SingleActivator(LogicalKeyboardKey.minus, control: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.minus, meta: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
            fontNotifier.decrease,
        const SingleActivator(LogicalKeyboardKey.digit0, control: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            fontNotifier.reset,
        const SingleActivator(LogicalKeyboardKey.numpad0, meta: true):
            fontNotifier.reset,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          if (ModalRoute.of(context)?.isCurrent == false) {
            return KeyEventResult.ignored;
          }
          if (isTextInputFocused()) {
            return KeyEventResult.ignored;
          }
          if (ref.read(activeBiblePositionProvider).selectedVerse == null) {
            return KeyEventResult.ignored;
          }
          ref.read(activeBiblePositionProvider.notifier).clearVerseSelection();
          return KeyEventResult.handled;
        },
        child: Scaffold(
          backgroundColor: colors.bgCanvas,
          body: BibleReaderView(
            onPickBibleFile: onPickBibleFile,
            showThemeToggle: true,
            showFontSizeControls: true,
          ),
        ),
      ),
    );
  }
}
