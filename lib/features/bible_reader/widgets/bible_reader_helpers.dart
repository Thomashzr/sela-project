import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../providers/bible_providers.dart';

/// Callback opcional para seleccionar un archivo `.SQLite3` desde disco.
typedef PickBibleFileFn = Future<String?> Function();

/// Lista de familias tipográficas serif de respaldo para la lectura bíblica.
const List<String> bibleReadingSerifFallback = <String>[
  'Merriweather',
  'Georgia',
  'Noto Serif',
  'serif',
];

/// Resuelve `fontFamily` efectivo desde la preferencia guardada en ajustes.
String? resolveReadingFontFamily(String fontFamilySetting) {
  return fontFamilySetting == 'System' ? null : fontFamilySetting;
}

/// Resuelve `fontFamilyFallback` efectivo según la familia elegida.
List<String>? resolveReadingFontFallback(String fontFamilySetting) {
  return (fontFamilySetting == 'System' || fontFamilySetting == 'Inter')
      ? null
      : bibleReadingSerifFallback;
}

/// Indica si el foco primario actual pertenece a un campo de texto editable.
bool isTextInputFocused() {
  final focusedContext = FocusManager.instance.primaryFocus?.context;
  if (focusedContext == null) {
    return false;
  }
  if (focusedContext.widget is EditableText) {
    return true;
  }
  return focusedContext.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Muestra un [SnackBar] minimalista coherente con la paleta neutra de Sela.
void showSelaSnackBar(
  BuildContext context, {
  required String message,
  bool isError = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return;
  }

  final colors = context.appColors;
  final errorColor = Theme.of(context).colorScheme.error;

  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: colors.bgElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: isError ? errorColor : colors.borderSubtle,
            width: 1,
          ),
        ),
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              size: 18,
              color: isError ? errorColor : colors.highlightPromise,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
}

/// Abre el selector de archivos `.SQLite3` (o usa [onPickBibleFile]) e importa el módulo.
Future<bool> pickAndImportBibleModule({
  required BuildContext context,
  required WidgetRef ref,
  PickBibleFileFn? onPickBibleFile,
  ValueChanged<String>? onModuleSelected,
}) async {
  try {
    final String? path;
    if (onPickBibleFile != null) {
      path = await onPickBibleFile();
    } else {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['SQLite3', 'sqlite3', 'sqlite', 'db'],
      );
      final files = picked?.files;
      path = (files == null || files.isEmpty) ? null : files.first.path;
    }

    if (!context.mounted) {
      return false;
    }

    if (path == null || path.trim().isEmpty) {
      return false;
    }

    final imported = await ref
        .read(bibleModuleImporterProvider.notifier)
        .importBibleModule(path, onModuleSelected: onModuleSelected);

    if (!context.mounted) {
      return false;
    }
    showSelaSnackBar(
      context,
      message: 'Módulo "${imported.title}" (${imported.shortName}) importado.',
    );
    return true;
  } catch (error) {
    if (!context.mounted) {
      return false;
    }
    showSelaSnackBar(
      context,
      message: formatBridgeErrorMessage(
        error,
        fallback: 'No se pudo importar el módulo bíblico.',
      ),
      isError: true,
    );
    return false;
  }
}
