import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_provider.dart';
import '../providers/app_diagnostics_provider.dart';

/// Pantalla temporal de diagnóstico E2E del motor Sela (Fase 0).
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.appColors;
    final themeMode = ref.watch(themeModeProvider);
    final diagnosticsAsync = ref.watch(appDiagnosticsProvider);
    final isDark = themeMode == ThemeMode.dark;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Sela — Diagnóstico del Motor'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: OutlinedButton.icon(
              onPressed: () => ref.read(themeModeProvider.notifier).toggle(),
              icon: Icon(
                isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                size: 16,
              ),
              label: Text(isDark ? 'Modo claro' : 'Modo oscuro'),
            ),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: diagnosticsAsync.when(
                  loading: () => const _LoadingState(),
                  error: (error, _) => _ErrorState(
                    message: error.toString(),
                    onRetry: () => ref.invalidate(appDiagnosticsProvider),
                  ),
                  data: (summary) => _DiagnosticsContent(summary: summary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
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
          Flexible(
            child: Text(
              'Inicializando motor SQLite y directorios...',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('No se pudo inicializar el motor', style: textTheme.titleMedium),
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
            style: textTheme.bodySmall?.copyWith(color: colors.textPrimary),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: onRetry, child: const Text('Reintentar')),
      ],
    );
  }
}

class _DiagnosticsContent extends StatelessWidget {
  final AppDiagnosticsSummary summary;

  const _DiagnosticsContent({required this.summary});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Estado del motor local', style: textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    'Verificación FFI entre Flutter y sela_core',
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            _StatusBadge(enabled: summary.fts5Enabled),
          ],
        ),
        const SizedBox(height: 20),
        Divider(color: colors.borderSubtle, height: 1),
        const SizedBox(height: 16),
        _DiagnosticRow(label: 'Versión de Sela', value: summary.appVersion),
        const SizedBox(height: 12),
        _DiagnosticRow(
          label: 'Versión de SQLite',
          value: summary.sqliteVersion,
        ),
        const SizedBox(height: 12),
        _DiagnosticRow(
          label: 'Soporte FTS5',
          value: summary.fts5Enabled ? 'Habilitado' : 'Deshabilitado',
        ),
        const SizedBox(height: 12),
        _DiagnosticRow(
          label: 'Directorio de datos',
          value: summary.dataDir,
          monospace: true,
        ),
        const SizedBox(height: 12),
        _DiagnosticRow(
          label: 'Directorio de notas',
          value: summary.notesDir,
          monospace: true,
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final bool enabled;

  const _StatusBadge({required this.enabled});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled
                  ? colors.highlightPromise
                  : colors.highlightInvestigate,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            enabled ? 'FTS5 Habilitado' : 'FTS5 Deshabilitado',
            style: textTheme.labelMedium?.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }
}

class _DiagnosticRow extends StatelessWidget {
  final String label;
  final String value;
  final bool monospace;

  const _DiagnosticRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 160, child: Text(label, style: textTheme.bodySmall)),
        const SizedBox(width: 16),
        Expanded(
          child: SelectableText(
            value,
            style: textTheme.bodyMedium?.copyWith(
              color: colors.textPrimary,
              fontFamily: monospace ? 'monospace' : null,
            ),
          ),
        ),
      ],
    );
  }
}
