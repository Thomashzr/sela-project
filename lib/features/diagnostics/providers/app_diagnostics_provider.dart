import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../src/rust/api/app.dart';

/// Modelo de presentación con los datos de diagnóstico del motor Sela.
///
/// Desacopla la capa de widgets de los DTOs FFI generados en `lib/src/rust/`.
class AppDiagnosticsSummary {
  final String appVersion;
  final String sqliteVersion;
  final bool fts5Enabled;
  final String dataDir;
  final String notesDir;

  const AppDiagnosticsSummary({
    required this.appVersion,
    required this.sqliteVersion,
    required this.fts5Enabled,
    required this.dataDir,
    required this.notesDir,
  });
}

/// Inicializa el motor Rust en los directorios de soporte de la plataforma
/// y expone el resumen de diagnóstico para la UI.
final appDiagnosticsProvider = FutureProvider<AppDiagnosticsSummary>(
  (ref) async {
    final supportDir = await getApplicationSupportDirectory();
    final dataDir = supportDir.path;
    final notesDir = '$dataDir${Platform.pathSeparator}notes';

    final info = await initApp(dataDir: dataDir, notesDir: notesDir);
    return AppDiagnosticsSummary(
      appVersion: info.appVersion,
      sqliteVersion: info.sqliteVersion,
      fts5Enabled: info.fts5Enabled,
      dataDir: info.dataDir,
      notesDir: info.notesDir,
    );
  },
  retry: (retryCount, error) => null,
);
