import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'app/sela_app.dart';
import 'src/rust/frb_generated.dart';

/// Resuelve la ruta de `libsela_bridge.dylib` embebida dentro del `.app` de macOS.
///
/// Devuelve `null` cuando `resolvedExecutable` está vacío o la biblioteca no
/// existe en `../Frameworks/libsela_bridge.dylib` (por ejemplo, en modo
/// desarrollo fuera del bundle), permitiendo que `RustLib.init()` use su
/// cargador por defecto.
String? resolveMacOsBridgeLibraryPath({
  required String resolvedExecutable,
  required bool Function(String path) fileExists,
}) {
  if (resolvedExecutable.isEmpty) {
    return null;
  }

  final bundledPath = Uri.file(resolvedExecutable, windows: false)
      .resolve('../Frameworks/libsela_bridge.dylib')
      .toFilePath(windows: false);

  return fileExists(bundledPath) ? bundledPath : null;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Window? desktopWindow;
  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    try {
      desktopWindow = WindowManager.instance.getCurrent();
      if (desktopWindow != null) {
        desktopWindow.title = 'Sela';
        desktopWindow.minimumSize = const Size(960, 640).toNative();
        desktopWindow.setSize(const Size(1200, 760).toNative(), false);
        desktopWindow.center();
      }
    } catch (e) {
      debugPrint('WindowManager init error: $e');
    }
  }

  final macOsBridgePath = Platform.isMacOS
      ? resolveMacOsBridgeLibraryPath(
          resolvedExecutable: Platform.resolvedExecutable,
          fileExists: (path) => File(path).existsSync(),
        )
      : null;

  await RustLib.init(
    externalLibrary: macOsBridgePath != null
        ? ExternalLibrary.open(macOsBridgePath)
        : null,
  );

  runApp(
    ProviderScope(retry: (retryCount, error) => null, child: const SelaApp()),
  );

  if (desktopWindow != null) {
    final windowToShow = desktopWindow;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        windowToShow.show();
        windowToShow.focus();
      } catch (e) {
        debugPrint('WindowManager show error: $e');
      }
    });
  }
}
