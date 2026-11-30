// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
  ];

  /// No description provided for @appName.
  ///
  /// In es, this message translates to:
  /// **'Sela'**
  String get appName;

  /// No description provided for @workspacePanelCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 panel} other{{count} paneles}}'**
  String workspacePanelCount(int count);

  /// No description provided for @railToggleExpand.
  ///
  /// In es, this message translates to:
  /// **'Expandir barra lateral'**
  String get railToggleExpand;

  /// No description provided for @railToggleCollapse.
  ///
  /// In es, this message translates to:
  /// **'Contraer barra lateral'**
  String get railToggleCollapse;

  /// No description provided for @navStudy.
  ///
  /// In es, this message translates to:
  /// **'Estudio'**
  String get navStudy;

  /// No description provided for @navBookmarks.
  ///
  /// In es, this message translates to:
  /// **'Favoritos'**
  String get navBookmarks;

  /// No description provided for @navBookmarksFull.
  ///
  /// In es, this message translates to:
  /// **'Favoritos y Resaltados'**
  String get navBookmarksFull;

  /// No description provided for @navSermons.
  ///
  /// In es, this message translates to:
  /// **'Sermones'**
  String get navSermons;

  /// No description provided for @navDictionary.
  ///
  /// In es, this message translates to:
  /// **'Diccionario'**
  String get navDictionary;

  /// No description provided for @navSabbathSchool.
  ///
  /// In es, this message translates to:
  /// **'Esc. Sabática'**
  String get navSabbathSchool;

  /// No description provided for @navSabbathSchoolFull.
  ///
  /// In es, this message translates to:
  /// **'Escuela Sabática'**
  String get navSabbathSchoolFull;

  /// No description provided for @navModules.
  ///
  /// In es, this message translates to:
  /// **'Módulos'**
  String get navModules;

  /// No description provided for @navSettings.
  ///
  /// In es, this message translates to:
  /// **'Configuración'**
  String get navSettings;

  /// No description provided for @searchAction.
  ///
  /// In es, this message translates to:
  /// **'Buscar'**
  String get searchAction;

  /// No description provided for @searchShortcut.
  ///
  /// In es, this message translates to:
  /// **'Ctrl+K'**
  String get searchShortcut;

  /// No description provided for @searchTooltip.
  ///
  /// In es, this message translates to:
  /// **'Buscar o ir a cita bíblica (Ctrl+K)'**
  String get searchTooltip;

  /// No description provided for @modulesAction.
  ///
  /// In es, this message translates to:
  /// **'Módulos'**
  String get modulesAction;

  /// No description provided for @modulesTooltip.
  ///
  /// In es, this message translates to:
  /// **'Gestor de descargas de módulos y repositorios'**
  String get modulesTooltip;

  /// No description provided for @bibleAction.
  ///
  /// In es, this message translates to:
  /// **'Biblia'**
  String get bibleAction;

  /// No description provided for @addBibleTooltip.
  ///
  /// In es, this message translates to:
  /// **'Agregar panel de Biblia paralela (Ctrl+\\)'**
  String get addBibleTooltip;

  /// No description provided for @commentariesAction.
  ///
  /// In es, this message translates to:
  /// **'Comentarios'**
  String get commentariesAction;

  /// No description provided for @addCommentaryTooltip.
  ///
  /// In es, this message translates to:
  /// **'Agregar panel de Comentarios'**
  String get addCommentaryTooltip;

  /// No description provided for @notesAction.
  ///
  /// In es, this message translates to:
  /// **'Notas'**
  String get notesAction;

  /// No description provided for @openNotesTooltip.
  ///
  /// In es, this message translates to:
  /// **'Abrir panel de Notas y Sermones'**
  String get openNotesTooltip;

  /// No description provided for @libraryAction.
  ///
  /// In es, this message translates to:
  /// **'Biblioteca'**
  String get libraryAction;

  /// No description provided for @openLibraryTooltip.
  ///
  /// In es, this message translates to:
  /// **'Abrir panel de Biblioteca (PDF / EPUB)'**
  String get openLibraryTooltip;

  /// No description provided for @sabbathSchoolShortAction.
  ///
  /// In es, this message translates to:
  /// **'Esc. Sabática'**
  String get sabbathSchoolShortAction;

  /// No description provided for @openSabbathSchoolTooltip.
  ///
  /// In es, this message translates to:
  /// **'Abrir panel de Escuela Sabática'**
  String get openSabbathSchoolTooltip;

  /// No description provided for @pulpitAction.
  ///
  /// In es, this message translates to:
  /// **'Púlpito'**
  String get pulpitAction;

  /// No description provided for @pulpitTooltip.
  ///
  /// In es, this message translates to:
  /// **'Modo Púlpito (F11)'**
  String get pulpitTooltip;

  /// No description provided for @fontDecreaseTooltip.
  ///
  /// In es, this message translates to:
  /// **'Reducir tamaño de fuente (Ctrl+-)'**
  String get fontDecreaseTooltip;

  /// No description provided for @fontIncreaseTooltip.
  ///
  /// In es, this message translates to:
  /// **'Aumentar tamaño de fuente (Ctrl++)'**
  String get fontIncreaseTooltip;

  /// No description provided for @themeLightMode.
  ///
  /// In es, this message translates to:
  /// **'Modo claro'**
  String get themeLightMode;

  /// No description provided for @themeDarkMode.
  ///
  /// In es, this message translates to:
  /// **'Modo oscuro'**
  String get themeDarkMode;

  /// No description provided for @themeSystemMode.
  ///
  /// In es, this message translates to:
  /// **'Sistema'**
  String get themeSystemMode;

  /// No description provided for @panelBibleTitle.
  ///
  /// In es, this message translates to:
  /// **'Biblia'**
  String get panelBibleTitle;

  /// No description provided for @panelCommentaryTitle.
  ///
  /// In es, this message translates to:
  /// **'Comentarios'**
  String get panelCommentaryTitle;

  /// No description provided for @panelNotesTitle.
  ///
  /// In es, this message translates to:
  /// **'Notas y Sermones'**
  String get panelNotesTitle;

  /// No description provided for @panelLibraryTitle.
  ///
  /// In es, this message translates to:
  /// **'Biblioteca'**
  String get panelLibraryTitle;

  /// No description provided for @panelSabbathSchoolTitle.
  ///
  /// In es, this message translates to:
  /// **'Escuela Sabática'**
  String get panelSabbathSchoolTitle;

  /// No description provided for @closePanelTooltip.
  ///
  /// In es, this message translates to:
  /// **'Cerrar panel'**
  String get closePanelTooltip;

  /// No description provided for @panelLinkTooltip.
  ///
  /// In es, this message translates to:
  /// **'Enlace de panel: {label}'**
  String panelLinkTooltip(String label);

  /// No description provided for @linkSetNone.
  ///
  /// In es, this message translates to:
  /// **'Sin enlace (—)'**
  String get linkSetNone;

  /// No description provided for @linkSetA.
  ///
  /// In es, this message translates to:
  /// **'Link Set A'**
  String get linkSetA;

  /// No description provided for @linkSetB.
  ///
  /// In es, this message translates to:
  /// **'Link Set B'**
  String get linkSetB;

  /// No description provided for @linkSetC.
  ///
  /// In es, this message translates to:
  /// **'Link Set C'**
  String get linkSetC;

  /// No description provided for @backToStudy.
  ///
  /// In es, this message translates to:
  /// **'Volver al estudio'**
  String get backToStudy;

  /// No description provided for @bookmarksPlaceholderTitle.
  ///
  /// In es, this message translates to:
  /// **'Favoritos y Resaltados'**
  String get bookmarksPlaceholderTitle;

  /// No description provided for @bookmarksPlaceholderSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Aquí podrás explorar y filtrar tus versículos resaltados por categoría semántica, favoritos y notas rápidas.'**
  String get bookmarksPlaceholderSubtitle;

  /// No description provided for @bookmarksPlaceholderBadge.
  ///
  /// In es, this message translates to:
  /// **'Próximamente · Fase 8'**
  String get bookmarksPlaceholderBadge;

  /// No description provided for @dictionaryPlaceholderTitle.
  ///
  /// In es, this message translates to:
  /// **'Diccionario Bíblico y Concordancia'**
  String get dictionaryPlaceholderTitle;

  /// No description provided for @dictionaryPlaceholderSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Consulta definiciones léxicas, códigos Strong y términos teológicos sin perder el contexto del estudio.'**
  String get dictionaryPlaceholderSubtitle;

  /// No description provided for @dictionaryPlaceholderBadge.
  ///
  /// In es, this message translates to:
  /// **'Próximamente · Fase 7'**
  String get dictionaryPlaceholderBadge;

  /// No description provided for @settingsPlaceholderSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Personaliza la apariencia Material Design 3, tipografía de lectura, idioma, comandos y almacenamiento.'**
  String get settingsPlaceholderSubtitle;

  /// No description provided for @colorPresetIndigo.
  ///
  /// In es, this message translates to:
  /// **'Índigo'**
  String get colorPresetIndigo;

  /// No description provided for @colorPresetSage.
  ///
  /// In es, this message translates to:
  /// **'Salvia'**
  String get colorPresetSage;

  /// No description provided for @colorPresetTerracotta.
  ///
  /// In es, this message translates to:
  /// **'Terracota'**
  String get colorPresetTerracotta;

  /// No description provided for @colorPresetSlate.
  ///
  /// In es, this message translates to:
  /// **'Pizarra'**
  String get colorPresetSlate;

  /// No description provided for @colorPresetDeepBlue.
  ///
  /// In es, this message translates to:
  /// **'Azul Profundo'**
  String get colorPresetDeepBlue;

  /// No description provided for @colorPresetAmber.
  ///
  /// In es, this message translates to:
  /// **'Ámbar'**
  String get colorPresetAmber;

  /// No description provided for @colorPresetGraphite.
  ///
  /// In es, this message translates to:
  /// **'Grafito'**
  String get colorPresetGraphite;

  /// No description provided for @settingsTitle.
  ///
  /// In es, this message translates to:
  /// **'Configuración'**
  String get settingsTitle;

  /// No description provided for @settingsSectionAppearance.
  ///
  /// In es, this message translates to:
  /// **'Apariencia y Colores'**
  String get settingsSectionAppearance;

  /// No description provided for @settingsSectionReading.
  ///
  /// In es, this message translates to:
  /// **'Lectura y Tipografía'**
  String get settingsSectionReading;

  /// No description provided for @settingsSectionDictionary.
  ///
  /// In es, this message translates to:
  /// **'Diccionario'**
  String get settingsSectionDictionary;

  /// No description provided for @settingsSectionLanguage.
  ///
  /// In es, this message translates to:
  /// **'Idioma de la Interfaz'**
  String get settingsSectionLanguage;

  /// No description provided for @settingsSectionShortcuts.
  ///
  /// In es, this message translates to:
  /// **'Comandos y Atajos'**
  String get settingsSectionShortcuts;

  /// No description provided for @settingsSectionData.
  ///
  /// In es, this message translates to:
  /// **'Datos y Almacenamiento'**
  String get settingsSectionData;

  /// No description provided for @settingsThemeModeLabel.
  ///
  /// In es, this message translates to:
  /// **'Modo de tema'**
  String get settingsThemeModeLabel;

  /// No description provided for @settingsSeedColorLabel.
  ///
  /// In es, this message translates to:
  /// **'Color de énfasis'**
  String get settingsSeedColorLabel;

  /// No description provided for @settingsCustomHexLabel.
  ///
  /// In es, this message translates to:
  /// **'Color hexadecimal personalizado'**
  String get settingsCustomHexLabel;

  /// No description provided for @settingsCustomHexHint.
  ///
  /// In es, this message translates to:
  /// **'#3F51B5'**
  String get settingsCustomHexHint;

  /// No description provided for @settingsApplyColorAction.
  ///
  /// In es, this message translates to:
  /// **'Aplicar'**
  String get settingsApplyColorAction;

  /// No description provided for @settingsInvalidHexError.
  ///
  /// In es, this message translates to:
  /// **'Ingresá un color válido en formato #RRGGBB'**
  String get settingsInvalidHexError;

  /// No description provided for @settingsFontFamilyLabel.
  ///
  /// In es, this message translates to:
  /// **'Tipografía de lectura'**
  String get settingsFontFamilyLabel;

  /// No description provided for @settingsFontSystemOption.
  ///
  /// In es, this message translates to:
  /// **'Sistema'**
  String get settingsFontSystemOption;

  /// No description provided for @settingsFontSizeLabel.
  ///
  /// In es, this message translates to:
  /// **'Tamaño de fuente'**
  String get settingsFontSizeLabel;

  /// No description provided for @settingsLineHeightLabel.
  ///
  /// In es, this message translates to:
  /// **'Interlineado'**
  String get settingsLineHeightLabel;

  /// No description provided for @settingsPreviewLabel.
  ///
  /// In es, this message translates to:
  /// **'Vista previa'**
  String get settingsPreviewLabel;

  /// No description provided for @settingsPreviewReference.
  ///
  /// In es, this message translates to:
  /// **'Juan 3:16'**
  String get settingsPreviewReference;

  /// No description provided for @settingsPreviewVerse.
  ///
  /// In es, this message translates to:
  /// **'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito, para que todo aquel que en él cree, no se pierda, mas tenga vida eterna.'**
  String get settingsPreviewVerse;

  /// No description provided for @settingsDefaultBibleLabel.
  ///
  /// In es, this message translates to:
  /// **'Versión bíblica por defecto'**
  String get settingsDefaultBibleLabel;

  /// No description provided for @settingsDefaultBibleFallback.
  ///
  /// In es, this message translates to:
  /// **'Predeterminada ({id})'**
  String settingsDefaultBibleFallback(String id);

  /// No description provided for @settingsCommentaryScrollSyncTitle.
  ///
  /// In es, this message translates to:
  /// **'Sincronizar comentarios al hacer scroll'**
  String get settingsCommentaryScrollSyncTitle;

  /// No description provided for @settingsCommentaryScrollSyncSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Mantiene los comentarios alineados automáticamente con el versículo visible.'**
  String get settingsCommentaryScrollSyncSubtitle;

  /// No description provided for @settingsDictionaryOpenModeLabel.
  ///
  /// In es, this message translates to:
  /// **'Comportamiento al consultar Strong o palabras'**
  String get settingsDictionaryOpenModeLabel;

  /// No description provided for @settingsDictionaryPopover.
  ///
  /// In es, this message translates to:
  /// **'Popover flotante'**
  String get settingsDictionaryPopover;

  /// No description provided for @settingsDictionaryPanel.
  ///
  /// In es, this message translates to:
  /// **'Panel lateral'**
  String get settingsDictionaryPanel;

  /// No description provided for @settingsDictionaryBoth.
  ///
  /// In es, this message translates to:
  /// **'Ambos'**
  String get settingsDictionaryBoth;

  /// No description provided for @settingsLanguageLabel.
  ///
  /// In es, this message translates to:
  /// **'Idioma'**
  String get settingsLanguageLabel;

  /// No description provided for @settingsLanguageSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Cambia el idioma de los menús, paneles y configuraciones al instante.'**
  String get settingsLanguageSubtitle;

  /// No description provided for @languageSpanish.
  ///
  /// In es, this message translates to:
  /// **'Español'**
  String get languageSpanish;

  /// No description provided for @languageEnglish.
  ///
  /// In es, this message translates to:
  /// **'Inglés'**
  String get languageEnglish;

  /// No description provided for @settingsShortcutsSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Atajos globales del teclado y comandos slash del editor de sermones.'**
  String get settingsShortcutsSubtitle;

  /// No description provided for @settingsKeyboardShortcutsHeader.
  ///
  /// In es, this message translates to:
  /// **'Atajos de teclado'**
  String get settingsKeyboardShortcutsHeader;

  /// No description provided for @settingsSlashCommandsHeader.
  ///
  /// In es, this message translates to:
  /// **'Comandos slash del editor'**
  String get settingsSlashCommandsHeader;

  /// No description provided for @shortcutSearchLabel.
  ///
  /// In es, this message translates to:
  /// **'Abrir búsqueda y salto rápido'**
  String get shortcutSearchLabel;

  /// No description provided for @shortcutSplitBibleLabel.
  ///
  /// In es, this message translates to:
  /// **'Agregar panel de Biblia paralela'**
  String get shortcutSplitBibleLabel;

  /// No description provided for @shortcutPulpitLabel.
  ///
  /// In es, this message translates to:
  /// **'Alternar Modo Púlpito'**
  String get shortcutPulpitLabel;

  /// No description provided for @shortcutExitPulpitLabel.
  ///
  /// In es, this message translates to:
  /// **'Salir del Modo Púlpito / cerrar diálogo'**
  String get shortcutExitPulpitLabel;

  /// No description provided for @shortcutFontSizeLabel.
  ///
  /// In es, this message translates to:
  /// **'Aumentar o reducir tamaño de fuente'**
  String get shortcutFontSizeLabel;

  /// No description provided for @shortcutFontResetLabel.
  ///
  /// In es, this message translates to:
  /// **'Restablecer tamaño de fuente'**
  String get shortcutFontResetLabel;

  /// No description provided for @slashBibleLabel.
  ///
  /// In es, this message translates to:
  /// **'Inserta el pasaje bíblico citado'**
  String get slashBibleLabel;

  /// No description provided for @slashCbaLabel.
  ///
  /// In es, this message translates to:
  /// **'Inserta el comentario del CBA'**
  String get slashCbaLabel;

  /// No description provided for @slashEgwLabel.
  ///
  /// In es, this message translates to:
  /// **'Inserta citas de Elena de White'**
  String get slashEgwLabel;

  /// No description provided for @settingsDataDirLabel.
  ///
  /// In es, this message translates to:
  /// **'Directorio de datos'**
  String get settingsDataDirLabel;

  /// No description provided for @settingsNotesDirLabel.
  ///
  /// In es, this message translates to:
  /// **'Directorio de notas'**
  String get settingsNotesDirLabel;

  /// No description provided for @settingsCopyPathTooltip.
  ///
  /// In es, this message translates to:
  /// **'Copiar ruta al portapapeles'**
  String get settingsCopyPathTooltip;

  /// No description provided for @settingsPathCopiedMessage.
  ///
  /// In es, this message translates to:
  /// **'Ruta copiada al portapapeles'**
  String get settingsPathCopiedMessage;

  /// No description provided for @settingsLoadingPaths.
  ///
  /// In es, this message translates to:
  /// **'Cargando rutas del motor...'**
  String get settingsLoadingPaths;

  /// No description provided for @settingsAutosaveLabel.
  ///
  /// In es, this message translates to:
  /// **'Auto-guardado del editor'**
  String get settingsAutosaveLabel;

  /// No description provided for @settingsAutosaveMsOption.
  ///
  /// In es, this message translates to:
  /// **'{ms} ms'**
  String settingsAutosaveMsOption(int ms);

  /// No description provided for @settingsOpenFolderAction.
  ///
  /// In es, this message translates to:
  /// **'Abrir carpeta'**
  String get settingsOpenFolderAction;

  /// No description provided for @settingsResetDefaultsAction.
  ///
  /// In es, this message translates to:
  /// **'Restablecer valores'**
  String get settingsResetDefaultsAction;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
