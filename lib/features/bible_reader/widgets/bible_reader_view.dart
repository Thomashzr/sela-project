import 'package:material_ui/material_ui.dart';

import '../../../src/rust/api/bible.dart' show VerseDto;
import 'bible_chapter_view.dart';
import 'bible_reader_helpers.dart';
import 'bible_toolbar.dart';

/// Vista embebible del lector bíblico (barra de navegación + vista de capítulo).
///
/// Puede montarse dentro de un panel del workspace proporcionando [panelId],
/// o de forma independiente con `panelId == null` (modo standalone de
/// [BibleReaderScreen]).
class BibleReaderView extends StatelessWidget {
  /// Identificador opcional del panel en `workspacePanelsProvider`.
  final String? panelId;

  /// Callback opcional para seleccionar un archivo `.SQLite3`.
  final PickBibleFileFn? onPickBibleFile;

  /// Muestra el botón de alternar tema claro/oscuro en la barra interna.
  final bool showThemeToggle;

  /// Muestra los controles `A-` / `A+` en la barra interna.
  final bool showFontSizeControls;

  /// Callback adicional opcional invocado al hacer clic en un versículo.
  final ValueChanged<VerseDto>? onVerseSelected;

  /// Hook opcional por versículo para inyectar controles (ej. subrayado semántico).
  final BibleVerseAccessoryBuilder? verseAccessoryBuilder;

  const BibleReaderView({
    super.key,
    this.panelId,
    this.onPickBibleFile,
    this.showThemeToggle = false,
    this.showFontSizeControls = false,
    this.onVerseSelected,
    this.verseAccessoryBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        BibleToolbar(
          panelId: panelId,
          onPickBibleFile: onPickBibleFile,
          showThemeToggle: showThemeToggle,
          showFontSizeControls: showFontSizeControls,
        ),
        Expanded(
          child: BibleChapterView(
            panelId: panelId,
            onPickBibleFile: onPickBibleFile,
            onVerseSelected: onVerseSelected,
            verseAccessoryBuilder: verseAccessoryBuilder,
          ),
        ),
      ],
    );
  }
}
