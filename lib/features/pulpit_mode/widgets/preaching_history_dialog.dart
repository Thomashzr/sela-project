import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64;
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../src/rust/api/pulpit.dart' show PreachingRecordDto;
import '../../bible_reader/providers/bible_providers.dart'
    show formatBridgeErrorMessage;
import '../providers/pulpit_providers.dart';

/// Abre el diálogo modal de Historial de Predicación para un sermón o nota.
Future<void> showPreachingHistoryDialog(
  BuildContext context, {
  required String noteId,
  String? noteTitle,
  int? suggestedDurationMins,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (context) => PreachingHistoryDialog(
      noteId: noteId,
      noteTitle: noteTitle,
      suggestedDurationMins: suggestedDurationMins,
    ),
  );
}

String _todayIsoDate() {
  final now = DateTime.now();
  final yyyy = now.year.toString().padLeft(4, '0');
  final mm = now.month.toString().padLeft(2, '0');
  final dd = now.day.toString().padLeft(2, '0');
  return '$yyyy-$mm-$dd';
}

/// Diálogo minimalista para listar, crear, editar y eliminar registros de predicación.
class PreachingHistoryDialog extends ConsumerStatefulWidget {
  /// Identificador de la nota/sermón en `notes_index`.
  final String noteId;

  /// Título opcional del sermón mostrado en el encabezado del diálogo.
  final String? noteTitle;

  /// Duración sugerida en minutos (por ejemplo, desde el temporizador del púlpito).
  final int? suggestedDurationMins;

  const PreachingHistoryDialog({
    super.key,
    required this.noteId,
    this.noteTitle,
    this.suggestedDurationMins,
  });

  @override
  ConsumerState<PreachingHistoryDialog> createState() =>
      _PreachingHistoryDialogState();
}

class _PreachingHistoryDialogState
    extends ConsumerState<PreachingHistoryDialog> {
  static final RegExp _isoDateRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  late final TextEditingController _dateController;
  late final TextEditingController _locationController;
  late final TextEditingController _durationController;
  late final TextEditingController _notesController;

  PlatformInt64? _editingRecordId;
  bool _isSubmitting = false;
  PlatformInt64? _deletingRecordId;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: _todayIsoDate());
    _locationController = TextEditingController();
    _durationController = TextEditingController(
      text:
          widget.suggestedDurationMins != null &&
              widget.suggestedDurationMins! > 0
          ? widget.suggestedDurationMins.toString()
          : '',
    );
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _dateController.dispose();
    _locationController.dispose();
    _durationController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _startEditing(PreachingRecordDto record) {
    setState(() {
      _editingRecordId = record.id;
      _dateController.text = record.preachedDate;
      _locationController.text = record.location;
      _durationController.text = record.durationMins?.toString() ?? '';
      _notesController.text = record.audienceNotes ?? '';
      _formError = null;
    });
  }

  void _resetForm({bool clearSuggestedDuration = false}) {
    setState(() {
      _editingRecordId = null;
      _dateController.text = _todayIsoDate();
      _locationController.clear();
      _durationController.text =
          !clearSuggestedDuration &&
              widget.suggestedDurationMins != null &&
              widget.suggestedDurationMins! > 0
          ? widget.suggestedDurationMins.toString()
          : '';
      _notesController.clear();
      _formError = null;
    });
  }

  Future<void> _submitForm() async {
    if (_isSubmitting) {
      return;
    }

    final date = _dateController.text.trim();
    final location = _locationController.text.trim();
    final durationText = _durationController.text.trim();
    final notesText = _notesController.text.trim();

    if (!_isoDateRegex.hasMatch(date)) {
      setState(() {
        _formError = 'Ingresá una fecha válida en formato YYYY-MM-DD.';
      });
      return;
    }

    if (location.isEmpty) {
      setState(() {
        _formError = 'El lugar o iglesia es obligatorio.';
      });
      return;
    }

    int? durationMins;
    if (durationText.isNotEmpty) {
      final parsed = int.tryParse(durationText);
      if (parsed == null || parsed <= 0) {
        setState(() {
          _formError = 'La duración debe ser un número entero mayor a 0.';
        });
        return;
      }
      durationMins = parsed;
    }

    final audienceNotes = notesText.isEmpty ? null : notesText;

    setState(() {
      _isSubmitting = true;
      _formError = null;
    });

    try {
      final controller = ref.read(preachingHistoryControllerProvider);
      if (_editingRecordId == null) {
        await controller.createRecord(
          noteId: widget.noteId,
          preachedDate: date,
          location: location,
          audienceNotes: audienceNotes,
          durationMins: durationMins,
        );
      } else {
        await controller.updateRecord(
          id: _editingRecordId!,
          preachedDate: date,
          location: location,
          audienceNotes: audienceNotes,
          durationMins: durationMins,
        );
      }
      if (!mounted) {
        return;
      }
      _resetForm(clearSuggestedDuration: true);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _formError = formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo guardar el registro de predicación.',
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _deleteRecord(PreachingRecordDto record) async {
    if (_deletingRecordId != null) {
      return;
    }
    setState(() {
      _deletingRecordId = record.id;
      _formError = null;
    });

    try {
      await ref
          .read(preachingHistoryControllerProvider)
          .deleteRecord(id: record.id);
      if (!mounted) {
        return;
      }
      if (_editingRecordId == record.id) {
        _resetForm();
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _formError = formatBridgeErrorMessage(
          error,
          fallback: 'No se pudo eliminar el registro.',
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _deletingRecordId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final historyAsync = ref.watch(preachingHistoryProvider(widget.noteId));
    final subtitleTitle = widget.noteTitle?.trim();

    return Dialog(
      elevation: 0,
      backgroundColor: colors.bgSurface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.borderSubtle, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 560),
        child: SizedBox(
          width: 740,
          height: 540,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_outlined,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Historial de Predicación',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                            ),
                          ),
                          if (subtitleTitle != null &&
                              subtitleTitle.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              subtitleTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('preaching_history_close_button'),
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: colors.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: colors.borderSubtle),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 6,
                      child: _HistoryListPane(
                        historyAsync: historyAsync,
                        editingRecordId: _editingRecordId,
                        deletingRecordId: _deletingRecordId,
                        onEdit: _startEditing,
                        onDelete: (record) => unawaited(_deleteRecord(record)),
                        onRetry: () => ref
                            .read(
                              preachingHistoryRefreshVersionProvider.notifier,
                            )
                            .bump(),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: colors.borderSubtle,
                    ),
                    SizedBox(
                      width: 296,
                      child: _PreachingRecordFormPane(
                        isEditing: _editingRecordId != null,
                        isSubmitting: _isSubmitting,
                        dateController: _dateController,
                        locationController: _locationController,
                        durationController: _durationController,
                        notesController: _notesController,
                        formError: _formError,
                        onSubmit: () => unawaited(_submitForm()),
                        onCancelEdit: () => _resetForm(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryListPane extends StatelessWidget {
  final AsyncValue<List<PreachingRecordDto>> historyAsync;
  final PlatformInt64? editingRecordId;
  final PlatformInt64? deletingRecordId;
  final ValueChanged<PreachingRecordDto> onEdit;
  final ValueChanged<PreachingRecordDto> onDelete;
  final VoidCallback onRetry;

  const _HistoryListPane({
    required this.historyAsync,
    required this.editingRecordId,
    required this.deletingRecordId,
    required this.onEdit,
    required this.onDelete,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return ColoredBox(
      color: colors.bgCanvas,
      child: historyAsync.when(
        loading: () => Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colors.textSecondary,
            ),
          ),
        ),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 20,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 8),
                Text(
                  formatBridgeErrorMessage(
                    error,
                    fallback: 'No se pudo cargar el historial de predicación.',
                  ),
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: onRetry,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ),
        data: (records) {
          if (records.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_note_outlined,
                      size: 24,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Sin registros de predicación',
                      style: textTheme.titleMedium?.copyWith(fontSize: 14),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Registrá cuándo y dónde predicaste este sermón desde el formulario lateral.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(14),
            itemCount: records.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final record = records[index];
              final isEditing = record.id == editingRecordId;
              final isDeleting = record.id == deletingRecordId;
              return _HistoryRecordCard(
                record: record,
                isEditing: isEditing,
                isDeleting: isDeleting,
                onEdit: () => onEdit(record),
                onDelete: () => onDelete(record),
              );
            },
          );
        },
      ),
    );
  }
}

class _HistoryRecordCard extends StatelessWidget {
  final PreachingRecordDto record;
  final bool isEditing;
  final bool isDeleting;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _HistoryRecordCard({
    required this.record,
    required this.isEditing,
    required this.isDeleting,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final notes = record.audienceNotes?.trim();

    return Container(
      key: ValueKey('preaching_record_${record.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isEditing ? colors.bgElevated : colors.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isEditing ? colors.accentNeutral : colors.borderSubtle,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.bgCanvas,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.borderSubtle, width: 1),
                ),
                child: Text(
                  record.preachedDate,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (record.durationMins != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.bgElevated,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.borderSubtle, width: 1),
                  ),
                  child: Text(
                    '${record.durationMins} min',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                key: ValueKey('preaching_record_edit_${record.id}'),
                tooltip: 'Editar registro',
                onPressed: isDeleting ? null : onEdit,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 26,
                ),
                iconSize: 15,
                color: colors.textSecondary,
                icon: const Icon(Icons.edit_outlined),
              ),
              const SizedBox(width: 2),
              IconButton(
                key: ValueKey('preaching_record_delete_${record.id}'),
                tooltip: 'Eliminar registro',
                onPressed: isDeleting ? null : onDelete,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 26,
                ),
                iconSize: 15,
                color: colors.textSecondary,
                icon: isDeleting
                    ? SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: colors.textSecondary,
                        ),
                      )
                    : const Icon(Icons.delete_outline),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            record.location,
            style: textTheme.bodyLarge?.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          if (notes != null && notes.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              notes,
              style: textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PreachingRecordFormPane extends StatelessWidget {
  final bool isEditing;
  final bool isSubmitting;
  final TextEditingController dateController;
  final TextEditingController locationController;
  final TextEditingController durationController;
  final TextEditingController notesController;
  final String? formError;
  final VoidCallback onSubmit;
  final VoidCallback onCancelEdit;

  const _PreachingRecordFormPane({
    required this.isEditing,
    required this.isSubmitting,
    required this.dateController,
    required this.locationController,
    required this.durationController,
    required this.notesController,
    required this.formError,
    required this.onSubmit,
    required this.onCancelEdit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final errorColor = Theme.of(context).colorScheme.error;

    return ColoredBox(
      color: colors.bgSurface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isEditing ? 'Editar predicación' : 'Nueva predicación',
              style: textTheme.titleMedium?.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            _DialogInputField(
              fieldKey: const ValueKey('preaching_form_date_field'),
              label: 'Fecha (YYYY-MM-DD)',
              hintText: '2026-11-29',
              controller: dateController,
              enabled: !isSubmitting,
            ),
            const SizedBox(height: 10),
            _DialogInputField(
              fieldKey: const ValueKey('preaching_form_location_field'),
              label: 'Lugar / Iglesia',
              hintText: 'Ej. Iglesia Central',
              controller: locationController,
              enabled: !isSubmitting,
            ),
            const SizedBox(height: 10),
            _DialogInputField(
              fieldKey: const ValueKey('preaching_form_duration_field'),
              label: 'Duración en minutos (opcional)',
              hintText: 'Ej. 35',
              controller: durationController,
              enabled: !isSubmitting,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 10),
            _DialogInputField(
              fieldKey: const ValueKey('preaching_form_notes_field'),
              label: 'Notas de audiencia (opcional)',
              hintText: 'Reacción, énfasis, decisiones…',
              controller: notesController,
              enabled: !isSubmitting,
              maxLines: 3,
            ),
            if (formError != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('preaching_form_error_banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.bgElevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: errorColor.withValues(alpha: 0.5),
                    width: 1,
                  ),
                ),
                child: Text(
                  formError!,
                  style: textTheme.bodySmall?.copyWith(color: errorColor),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
              key: const ValueKey('preaching_form_submit_button'),
              onPressed: isSubmitting ? null : onSubmit,
              child: isSubmitting
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: colors.bgSurface,
                      ),
                    )
                  : Text(
                      isEditing ? 'Guardar cambios' : 'Registrar predicación',
                    ),
            ),
            if (isEditing) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: const ValueKey('preaching_form_cancel_edit_button'),
                onPressed: isSubmitting ? null : onCancelEdit,
                child: const Text('Cancelar edición'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DialogInputField extends StatelessWidget {
  final Key fieldKey;
  final String label;
  final String hintText;
  final TextEditingController controller;
  final bool enabled;
  final int maxLines;
  final TextInputType? keyboardType;

  const _DialogInputField({
    required this.fieldKey,
    required this.label,
    required this.hintText,
    required this.controller,
    required this.enabled,
    this.maxLines = 1,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.labelMedium?.copyWith(
            color: colors.textSecondary,
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          maxLines: maxLines,
          keyboardType: keyboardType,
          style: textTheme.bodyMedium?.copyWith(color: colors.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: colors.bgCanvas,
            hintText: hintText,
            hintStyle: textTheme.bodySmall?.copyWith(
              color: colors.textSecondary.withValues(alpha: 0.7),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: colors.borderSubtle, width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: colors.accentNeutral, width: 1),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: colors.borderSubtle, width: 1),
            ),
          ),
        ),
      ],
    );
  }
}
