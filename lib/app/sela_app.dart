import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/bible_reader/widgets/bible_reader_helpers.dart';
import '../features/commentary/widgets/commentary_panel_view.dart';
import '../features/library/widgets/library_reader_helpers.dart';
import '../features/library/widgets/pdf_reader_panel.dart';
import '../features/workspace/widgets/workspace_shell.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';

/// Raíz visual de la aplicación de escritorio Sela.
class SelaApp extends ConsumerWidget {
  /// Callback opcional para seleccionar archivos `.SQLite3` en tests o escritorio.
  final PickBibleFileFn? onPickBibleFile;

  /// Callback opcional para seleccionar archivos `.SQLite3` de comentarios.
  final PickCommentaryFileFn? onPickCommentaryFile;

  /// Hook opcional para inyectar el visor de comentarios en el workspace.
  final CommentaryPanelBuilder? commentaryPanelBuilder;

  /// Callback opcional para seleccionar archivos `.pdf` o `.epub` en tests o escritorio.
  final PickDocumentFileFn? onPickDocumentFile;

  /// Hook opcional para inyectar el canvas PDF en tests.
  final PdfViewerCanvasBuilder? pdfCanvasBuilder;

  const SelaApp({
    super.key,
    this.onPickBibleFile,
    this.onPickCommentaryFile,
    this.commentaryPanelBuilder,
    this.onPickDocumentFile,
    this.pdfCanvasBuilder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'Sela',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: WorkspaceShell(
        onPickBibleFile: onPickBibleFile,
        onPickCommentaryFile: onPickCommentaryFile,
        commentaryPanelBuilder: commentaryPanelBuilder,
        onPickDocumentFile: onPickDocumentFile,
        pdfCanvasBuilder: pdfCanvasBuilder,
      ),
    );
  }
}
