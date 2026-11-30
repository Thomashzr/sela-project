import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import '../../../src/rust/api/bible.dart' show ModuleSummary;
import '../../bible_reader/providers/bible_providers.dart';
import '../../diagnostics/providers/app_diagnostics_provider.dart';
import '../providers/settings_provider.dart';

/// Pantalla completa de Configuración Material Design 3 conectada a `settingsProvider`.
class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key});

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  late final TextEditingController _hexController;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _hexController = TextEditingController(
      text: ref.read(settingsProvider).seedColorHex,
    );
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  Future<void> _applyCustomHex() async {
    final l10n = context.l10n;
    final normalized = normalizeSeedColorHex(_hexController.text);
    if (normalized == null) {
      setState(() => _hexError = l10n.settingsInvalidHexError);
      return;
    }
    setState(() => _hexError = null);
    if (_hexController.text != normalized) {
      _hexController.text = normalized;
    }
    await ref.read(settingsProvider.notifier).setSeedColorHex(normalized);
  }

  Future<void> _copyPath(String path) async {
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.settingsPathCopiedMessage)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    ref.listen<String>(settingsProvider.select((s) => s.seedColorHex), (
      previous,
      next,
    ) {
      if (!mounted || _hexError != null) {
        return;
      }
      if (_hexController.text != next) {
        _hexController.text = next;
      }
    });

    final modulesAsync = ref.watch(bibleModulesProvider);
    final diagnosticsAsync = ref.watch(appDiagnosticsProvider);

    return ColoredBox(
      key: const ValueKey('settings_view'),
      color: colorScheme.surfaceContainer,
      child: Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.settingsTitle,
                  style: textTheme.titleLarge?.copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.settingsPlaceholderSubtitle,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                _AppearanceSectionCard(
                  settings: settings,
                  hexController: _hexController,
                  hexError: _hexError,
                  onThemeModeChanged: (mode) =>
                      unawaited(notifier.setThemeMode(mode)),
                  onSelectPreset: (preset) {
                    setState(() => _hexError = null);
                    unawaited(notifier.setSeedColorHex(preset.hex));
                  },
                  onApplyCustomHex: () => unawaited(_applyCustomHex()),
                  onHexSubmitted: (_) => unawaited(_applyCustomHex()),
                  onHexChanged: (_) {
                    if (_hexError != null) {
                      setState(() => _hexError = null);
                    }
                  },
                ),
                const SizedBox(height: 16),
                _ReadingSectionCard(
                  settings: settings,
                  modules: modulesAsync.value ?? const <ModuleSummary>[],
                  onFontFamilyChanged: (family) =>
                      unawaited(notifier.setFontFamily(family)),
                  onFontSizeChanged: (size) => unawaited(
                    notifier.setFontSize(size, persist: false),
                  ),
                  onFontSizeChangeEnd: (size) =>
                      unawaited(notifier.setFontSize(size)),
                  onLineHeightChanged: (height) => unawaited(
                    notifier.setLineHeight(height, persist: false),
                  ),
                  onLineHeightChangeEnd: (height) =>
                      unawaited(notifier.setLineHeight(height)),
                  onDefaultBibleChanged: (bibleId) =>
                      unawaited(notifier.setDefaultBibleId(bibleId)),
                  onScrollSyncChanged: (enabled) =>
                      unawaited(notifier.setCommentaryScrollSync(enabled)),
                ),
                const SizedBox(height: 16),
                _DictionarySectionCard(
                  openMode: settings.dictionaryOpenMode,
                  onOpenModeChanged: (mode) =>
                      unawaited(notifier.setDictionaryOpenMode(mode)),
                ),
                const SizedBox(height: 16),
                _LanguageSectionCard(
                  localeCode: settings.localeCode,
                  onLocaleChanged: (code) =>
                      unawaited(notifier.setLocaleCode(code)),
                ),
                const SizedBox(height: 16),
                const _ShortcutsSectionCard(),
                const SizedBox(height: 16),
                _DataStorageSectionCard(
                  diagnosticsAsync: diagnosticsAsync,
                  autosaveMs: settings.autosaveMs,
                  onCopyPath: (path) => unawaited(_copyPath(path)),
                  onAutosaveChanged: (ms) =>
                      unawaited(notifier.setAutosaveMs(ms)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget child;

  const _SettingsSectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

class _AppearanceSectionCard extends StatelessWidget {
  final AppSettingsState settings;
  final TextEditingController hexController;
  final String? hexError;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<SelaColorPreset> onSelectPreset;
  final VoidCallback onApplyCustomHex;
  final ValueChanged<String> onHexSubmitted;
  final ValueChanged<String> onHexChanged;

  const _AppearanceSectionCard({
    required this.settings,
    required this.hexController,
    required this.hexError,
    required this.onThemeModeChanged,
    required this.onSelectPreset,
    required this.onApplyCustomHex,
    required this.onHexSubmitted,
    required this.onHexChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_appearance'),
      icon: Icons.palette_outlined,
      title: l10n.settingsSectionAppearance,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.settingsThemeModeLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            key: const ValueKey('settings_theme_mode_segment'),
            segments: [
              ButtonSegment<ThemeMode>(
                value: ThemeMode.system,
                icon: const Icon(Icons.brightness_auto_outlined, size: 16),
                label: Text(l10n.themeSystemMode),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.light,
                icon: const Icon(Icons.light_mode_outlined, size: 16),
                label: Text(l10n.themeLightMode),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.dark,
                icon: const Icon(Icons.dark_mode_outlined, size: 16),
                label: Text(l10n.themeDarkMode),
              ),
            ],
            selected: {settings.themeMode},
            onSelectionChanged: (selection) =>
                onThemeModeChanged(selection.first),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.settingsSeedColorLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final preset in SelaColorPreset.values)
                _ColorPresetSwatch(
                  key: ValueKey('settings_seed_preset_${preset.id}'),
                  preset: preset,
                  label: preset.localizedLabel(l10n),
                  isSelected:
                      settings.seedColorHex.toUpperCase() ==
                      preset.hex.toUpperCase(),
                  onTap: () => onSelectPreset(preset),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            l10n.settingsCustomHexLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: settings.seedColor,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    width: 1,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 180,
                child: TextField(
                  key: const ValueKey('settings_custom_hex_field'),
                  controller: hexController,
                  onChanged: onHexChanged,
                  onSubmitted: onHexSubmitted,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n.settingsCustomHexHint,
                    errorText: hexError,
                    filled: true,
                    fillColor: colorScheme.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: FilledButton.tonal(
                  key: const ValueKey('settings_custom_hex_apply_button'),
                  onPressed: onApplyCustomHex,
                  child: Text(l10n.settingsApplyColorAction),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ColorPresetSwatch extends StatelessWidget {
  final SelaColorPreset preset;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _ColorPresetSwatch({
    super.key,
    required this.preset,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: '$label (${preset.hex})',
      child: Material(
        color: isSelected
            ? colorScheme.secondaryContainer
            : colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.outlineVariant,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: preset.color,
                    shape: BoxShape.circle,
                  ),
                  child: isSelected
                      ? const Icon(Icons.check, size: 13, color: Colors.white)
                      : null,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: isSelected
                        ? colorScheme.onSecondaryContainer
                        : colorScheme.onSurface,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReadingSectionCard extends StatelessWidget {
  final AppSettingsState settings;
  final List<ModuleSummary> modules;
  final ValueChanged<String> onFontFamilyChanged;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<double> onFontSizeChangeEnd;
  final ValueChanged<double> onLineHeightChanged;
  final ValueChanged<double> onLineHeightChangeEnd;
  final ValueChanged<String> onDefaultBibleChanged;
  final ValueChanged<bool> onScrollSyncChanged;

  const _ReadingSectionCard({
    required this.settings,
    required this.modules,
    required this.onFontFamilyChanged,
    required this.onFontSizeChanged,
    required this.onFontSizeChangeEnd,
    required this.onLineHeightChanged,
    required this.onLineHeightChangeEnd,
    required this.onDefaultBibleChanged,
    required this.onScrollSyncChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final resolvedFontFamily =
        settings.fontFamily == 'System' ? null : settings.fontFamily;
    final resolvedFallback =
        (settings.fontFamily == 'System' || settings.fontFamily == 'Inter')
        ? null
        : const <String>['Noto Serif', 'Georgia', 'serif'];

    final hasConfiguredBible = modules.any(
      (m) => m.id == settings.defaultBibleId,
    );

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_reading'),
      icon: Icons.menu_book_outlined,
      title: l10n.settingsSectionReading,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.settingsFontFamilyLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final family in AppSettingsState.supportedFontFamilies)
                ChoiceChip(
                  key: ValueKey('settings_font_chip_$family'),
                  selected: settings.fontFamily == family,
                  label: Text(
                    family == 'System' ? l10n.settingsFontSystemOption : family,
                  ),
                  onSelected: (_) => onFontFamilyChanged(family),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.settingsFontSizeLabel,
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${settings.fontSize.toStringAsFixed(0)} px',
                          key: const ValueKey('settings_font_size_value'),
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      key: const ValueKey('settings_font_size_slider'),
                      value: settings.fontSize,
                      min: AppSettingsState.minFontSize,
                      max: AppSettingsState.maxFontSize,
                      divisions: 14,
                      label: '${settings.fontSize.toStringAsFixed(0)} px',
                      onChanged: onFontSizeChanged,
                      onChangeEnd: onFontSizeChangeEnd,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.settingsLineHeightLabel,
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${settings.lineHeight.toStringAsFixed(2)}×',
                          key: const ValueKey('settings_line_height_value'),
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      key: const ValueKey('settings_line_height_slider'),
                      value: settings.lineHeight,
                      min: AppSettingsState.minLineHeight,
                      max: AppSettingsState.maxLineHeight,
                      divisions: 14,
                      label: '${settings.lineHeight.toStringAsFixed(2)}×',
                      onChanged: onLineHeightChanged,
                      onChangeEnd: onLineHeightChangeEnd,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('settings_reading_preview'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colorScheme.outlineVariant, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.settingsPreviewLabel} · ${l10n.settingsPreviewReference}',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.settingsPreviewVerse,
                  style: TextStyle(
                    fontFamily: resolvedFontFamily,
                    fontFamilyFallback: resolvedFallback,
                    fontSize: settings.fontSize,
                    height: settings.lineHeight,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.settingsDefaultBibleLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          InputDecorator(
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: colorScheme.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 4,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: colorScheme.outlineVariant),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: colorScheme.outlineVariant),
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const ValueKey('settings_default_bible_dropdown'),
                value: settings.defaultBibleId,
                isExpanded: true,
                isDense: true,
                items: [
                  if (!hasConfiguredBible)
                    DropdownMenuItem<String>(
                      value: settings.defaultBibleId,
                      child: Text(
                        l10n.settingsDefaultBibleFallback(
                          settings.defaultBibleId,
                        ),
                      ),
                    ),
                  for (final module in modules)
                    DropdownMenuItem<String>(
                      value: module.id,
                      child: Text('${module.shortName} — ${module.title}'),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    onDefaultBibleChanged(value);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            key: const ValueKey('settings_scroll_sync_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              l10n.settingsCommentaryScrollSyncTitle,
              style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              l10n.settingsCommentaryScrollSyncSubtitle,
              style: textTheme.bodySmall,
            ),
            value: settings.commentaryScrollSync,
            onChanged: onScrollSyncChanged,
          ),
        ],
      ),
    );
  }
}

class _DictionarySectionCard extends StatelessWidget {
  final DictionaryOpenMode openMode;
  final ValueChanged<DictionaryOpenMode> onOpenModeChanged;

  const _DictionarySectionCard({
    required this.openMode,
    required this.onOpenModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_dictionary'),
      icon: Icons.find_in_page_outlined,
      title: l10n.settingsSectionDictionary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.settingsDictionaryOpenModeLabel,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<DictionaryOpenMode>(
            key: const ValueKey('settings_dictionary_mode_segment'),
            segments: [
              ButtonSegment<DictionaryOpenMode>(
                value: DictionaryOpenMode.popover,
                icon: const Icon(Icons.chat_bubble_outline, size: 16),
                label: Text(l10n.settingsDictionaryPopover),
              ),
              ButtonSegment<DictionaryOpenMode>(
                value: DictionaryOpenMode.panel,
                icon: const Icon(Icons.view_sidebar_outlined, size: 16),
                label: Text(l10n.settingsDictionaryPanel),
              ),
              ButtonSegment<DictionaryOpenMode>(
                value: DictionaryOpenMode.both,
                icon: const Icon(Icons.layers_outlined, size: 16),
                label: Text(l10n.settingsDictionaryBoth),
              ),
            ],
            selected: {openMode},
            onSelectionChanged: (selection) =>
                onOpenModeChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

class _LanguageSectionCard extends StatelessWidget {
  final String localeCode;
  final ValueChanged<String> onLocaleChanged;

  const _LanguageSectionCard({
    required this.localeCode,
    required this.onLocaleChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_language'),
      icon: Icons.translate_outlined,
      title: l10n.settingsSectionLanguage,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.settingsLanguageSubtitle,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            key: const ValueKey('settings_locale_segment'),
            segments: [
              ButtonSegment<String>(
                value: 'es',
                label: Text(l10n.languageSpanish),
              ),
              ButtonSegment<String>(
                value: 'en',
                label: Text(l10n.languageEnglish),
              ),
            ],
            selected: {localeCode == 'en' ? 'en' : 'es'},
            onSelectionChanged: (selection) => onLocaleChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

class _ShortcutsSectionCard extends StatelessWidget {
  const _ShortcutsSectionCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final keyboardItems = <(String, String)>[
      ('Ctrl+K', l10n.shortcutSearchLabel),
      (r'Ctrl+\', l10n.shortcutSplitBibleLabel),
      ('F11', l10n.shortcutPulpitLabel),
      ('Esc', l10n.shortcutExitPulpitLabel),
      ('Ctrl++ / Ctrl+-', l10n.shortcutFontSizeLabel),
      ('Ctrl+0', l10n.shortcutFontResetLabel),
    ];

    final slashItems = <(String, String)>[
      ('/jn 3:16', l10n.slashBibleLabel),
      ('/cba dn 8:14', l10n.slashCbaLabel),
      ('/egw dn 8:14', l10n.slashEgwLabel),
    ];

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_shortcuts'),
      icon: Icons.keyboard_outlined,
      title: l10n.settingsSectionShortcuts,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.settingsShortcutsSubtitle,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.settingsKeyboardShortcutsHeader,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          _ShortcutGuideTable(items: keyboardItems),
          const SizedBox(height: 16),
          Text(
            l10n.settingsSlashCommandsHeader,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          _ShortcutGuideTable(items: slashItems),
        ],
      ),
    );
  }
}

class _ShortcutGuideTable extends StatelessWidget {
  final List<(String, String)> items;

  const _ShortcutGuideTable({required this.items});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(items[i].$2, style: textTheme.bodyMedium),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: colorScheme.outlineVariant,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      items[i].$1,
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DataStorageSectionCard extends StatelessWidget {
  final AsyncValue<AppDiagnosticsSummary> diagnosticsAsync;
  final int autosaveMs;
  final ValueChanged<String> onCopyPath;
  final ValueChanged<int> onAutosaveChanged;

  static const List<int> _autosavePresets = [500, 800, 1500, 3000];

  const _DataStorageSectionCard({
    required this.diagnosticsAsync,
    required this.autosaveMs,
    required this.onCopyPath,
    required this.onAutosaveChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final summary = diagnosticsAsync.value;
    final autosaveOptions = _autosavePresets.contains(autosaveMs)
        ? _autosavePresets
        : (<int>[..._autosavePresets, autosaveMs]..sort());

    return _SettingsSectionCard(
      key: const ValueKey('settings_section_data'),
      icon: Icons.folder_outlined,
      title: l10n.settingsSectionData,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PathInfoRow(
            label: l10n.settingsDataDirLabel,
            path: summary?.dataDir ?? l10n.settingsLoadingPaths,
            copyButtonKey: const ValueKey('settings_copy_data_dir_button'),
            onCopy: summary != null ? () => onCopyPath(summary.dataDir) : null,
          ),
          const SizedBox(height: 10),
          _PathInfoRow(
            label: l10n.settingsNotesDirLabel,
            path: summary?.notesDir ?? l10n.settingsLoadingPaths,
            copyButtonKey: const ValueKey('settings_copy_notes_dir_button'),
            onCopy: summary != null ? () => onCopyPath(summary.notesDir) : null,
          ),
          const SizedBox(height: 16),
          Text(
            l10n.settingsAutosaveLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            key: const ValueKey('settings_autosave_segment'),
            segments: [
              for (final ms in autosaveOptions)
                ButtonSegment<int>(
                  value: ms,
                  label: Text(l10n.settingsAutosaveMsOption(ms)),
                ),
            ],
            selected: {autosaveMs},
            onSelectionChanged: (selection) =>
                onAutosaveChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

class _PathInfoRow extends StatelessWidget {
  final String label;
  final String path;
  final Key copyButtonKey;
  final VoidCallback? onCopy;

  const _PathInfoRow({
    required this.label,
    required this.path,
    required this.copyButtonKey,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  path,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            key: copyButtonKey,
            tooltip: l10n.settingsCopyPathTooltip,
            onPressed: onCopy,
            icon: const Icon(Icons.copy_outlined, size: 16),
          ),
        ],
      ),
    );
  }
}
