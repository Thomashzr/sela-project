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

  /// No description provided for @panelBookmarksTitle.
  ///
  /// In es, this message translates to:
  /// **'Favoritos y Resaltados'**
  String get panelBookmarksTitle;

  /// No description provided for @panelDictionaryTitle.
  ///
  /// In es, this message translates to:
  /// **'Diccionario'**
  String get panelDictionaryTitle;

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

  /// No description provided for @favoritesSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Explora, filtra y organiza tus versículos favoritos y subrayados por categoría.'**
  String get favoritesSubtitle;

  /// No description provided for @favoritesFilterAll.
  ///
  /// In es, this message translates to:
  /// **'Todos los marcados'**
  String get favoritesFilterAll;

  /// No description provided for @favoritesFilterOnly.
  ///
  /// In es, this message translates to:
  /// **'Solo Favoritos'**
  String get favoritesFilterOnly;

  /// No description provided for @favoritesSearchHint.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por referencia, texto o nota...'**
  String get favoritesSearchHint;

  /// No description provided for @favoritesSortRecent.
  ///
  /// In es, this message translates to:
  /// **'Más recientes'**
  String get favoritesSortRecent;

  /// No description provided for @favoritesSortCanonical.
  ///
  /// In es, this message translates to:
  /// **'Orden bíblico'**
  String get favoritesSortCanonical;

  /// No description provided for @favoritesManageCategories.
  ///
  /// In es, this message translates to:
  /// **'Categorías'**
  String get favoritesManageCategories;

  /// No description provided for @favoritesNewCategory.
  ///
  /// In es, this message translates to:
  /// **'Nueva categoría'**
  String get favoritesNewCategory;

  /// No description provided for @favoritesOpenAsPanel.
  ///
  /// In es, this message translates to:
  /// **'Abrir como panel'**
  String get favoritesOpenAsPanel;

  /// No description provided for @favoritesEmptyTitle.
  ///
  /// In es, this message translates to:
  /// **'No hay versículos guardados'**
  String get favoritesEmptyTitle;

  /// No description provided for @favoritesEmptySubtitle.
  ///
  /// In es, this message translates to:
  /// **'Marca versículos con una estrella (★) o subráyalos desde el lector bíblico para verlos aquí.'**
  String get favoritesEmptySubtitle;

  /// No description provided for @favoritesNoMatchesTitle.
  ///
  /// In es, this message translates to:
  /// **'Sin resultados con estos filtros'**
  String get favoritesNoMatchesTitle;

  /// No description provided for @favoritesClearFilters.
  ///
  /// In es, this message translates to:
  /// **'Limpiar filtros'**
  String get favoritesClearFilters;

  /// No description provided for @favoritesCountLabel.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 versículo} other{{count} versículos}}'**
  String favoritesCountLabel(int count);

  /// No description provided for @favoriteAddTooltip.
  ///
  /// In es, this message translates to:
  /// **'Agregar a favoritos'**
  String get favoriteAddTooltip;

  /// No description provided for @favoriteRemoveTooltip.
  ///
  /// In es, this message translates to:
  /// **'Quitar de favoritos'**
  String get favoriteRemoveTooltip;

  /// No description provided for @favoriteActionLabel.
  ///
  /// In es, this message translates to:
  /// **'Favorito'**
  String get favoriteActionLabel;

  /// No description provided for @highlightRemoveAction.
  ///
  /// In es, this message translates to:
  /// **'Quitar'**
  String get highlightRemoveAction;

  /// No description provided for @categoryManagerTitle.
  ///
  /// In es, this message translates to:
  /// **'Gestionar categorías'**
  String get categoryManagerTitle;

  /// No description provided for @categoryCreateTitle.
  ///
  /// In es, this message translates to:
  /// **'Crear categoría'**
  String get categoryCreateTitle;

  /// No description provided for @categoryEditTitle.
  ///
  /// In es, this message translates to:
  /// **'Editar categoría'**
  String get categoryEditTitle;

  /// No description provided for @categoryNameLabel.
  ///
  /// In es, this message translates to:
  /// **'Nombre de categoría'**
  String get categoryNameLabel;

  /// No description provided for @categoryNameHint.
  ///
  /// In es, this message translates to:
  /// **'Ej. Cristología'**
  String get categoryNameHint;

  /// No description provided for @categoryColorLabel.
  ///
  /// In es, this message translates to:
  /// **'Color'**
  String get categoryColorLabel;

  /// No description provided for @categoryHexLabel.
  ///
  /// In es, this message translates to:
  /// **'Hexadecimal (#RRGGBB)'**
  String get categoryHexLabel;

  /// No description provided for @categorySaveAction.
  ///
  /// In es, this message translates to:
  /// **'Guardar'**
  String get categorySaveAction;

  /// No description provided for @categoryCancelAction.
  ///
  /// In es, this message translates to:
  /// **'Cancelar'**
  String get categoryCancelAction;

  /// No description provided for @categoryCreateAction.
  ///
  /// In es, this message translates to:
  /// **'Crear'**
  String get categoryCreateAction;

  /// No description provided for @categoryEditAction.
  ///
  /// In es, this message translates to:
  /// **'Editar'**
  String get categoryEditAction;

  /// No description provided for @categoryDeleteAction.
  ///
  /// In es, this message translates to:
  /// **'Eliminar'**
  String get categoryDeleteAction;

  /// No description provided for @categoryDefaultBadge.
  ///
  /// In es, this message translates to:
  /// **'Predefinida'**
  String get categoryDefaultBadge;

  /// No description provided for @categoryDeleteConfirmTitle.
  ///
  /// In es, this message translates to:
  /// **'Eliminar categoría'**
  String get categoryDeleteConfirmTitle;

  /// No description provided for @categoryDeleteConfirmMessage.
  ///
  /// In es, this message translates to:
  /// **'Elige qué hacer con los subrayados de \"{name}\":'**
  String categoryDeleteConfirmMessage(String name);

  /// No description provided for @categoryDeleteWithoutReassign.
  ///
  /// In es, this message translates to:
  /// **'Eliminar también sus subrayados'**
  String get categoryDeleteWithoutReassign;

  /// No description provided for @categoryDeleteDataLossHint.
  ///
  /// In es, this message translates to:
  /// **'Si elegís no reasignar, todos los subrayados de \"{name}\" se eliminarán de forma permanente.'**
  String categoryDeleteDataLossHint(String name);

  /// No description provided for @categoryDeleteDataLossWarning.
  ///
  /// In es, this message translates to:
  /// **'Advertencia: si no reasignas a otra categoría, todos los subrayados de \"{name}\" se eliminarán permanentemente.'**
  String categoryDeleteDataLossWarning(String name);

  /// No description provided for @categoryReassignToLabel.
  ///
  /// In es, this message translates to:
  /// **'Reasignar a otra categoría'**
  String get categoryReassignToLabel;

  /// No description provided for @categoryInvalidNameError.
  ///
  /// In es, this message translates to:
  /// **'Ingresá un nombre para la categoría'**
  String get categoryInvalidNameError;

  /// No description provided for @categoryInvalidHexError.
  ///
  /// In es, this message translates to:
  /// **'Ingresá un color válido (#RRGGBB)'**
  String get categoryInvalidHexError;

  /// No description provided for @retryAction.
  ///
  /// In es, this message translates to:
  /// **'Reintentar'**
  String get retryAction;

  /// No description provided for @highlightUpdateErrorFallback.
  ///
  /// In es, this message translates to:
  /// **'No se pudo actualizar el subrayado.'**
  String get highlightUpdateErrorFallback;

  /// No description provided for @favoriteUpdateErrorFallback.
  ///
  /// In es, this message translates to:
  /// **'No se pudo actualizar el favorito.'**
  String get favoriteUpdateErrorFallback;

  /// No description provided for @highlightRemoveErrorFallback.
  ///
  /// In es, this message translates to:
  /// **'No se pudo quitar el subrayado.'**
  String get highlightRemoveErrorFallback;

  /// No description provided for @searchHint.
  ///
  /// In es, this message translates to:
  /// **'Buscar en Biblias, comentarios o ir a cita (ej. Jn 3:16)...'**
  String get searchHint;

  /// No description provided for @searchClearQueryTooltip.
  ///
  /// In es, this message translates to:
  /// **'Limpiar búsqueda'**
  String get searchClearQueryTooltip;

  /// No description provided for @searchEmptyPrompt.
  ///
  /// In es, this message translates to:
  /// **'Escribí una cita bíblica (ej. Jn 3:16, Dan 8:14) o palabras clave'**
  String get searchEmptyPrompt;

  /// No description provided for @searchFilterAll.
  ///
  /// In es, this message translates to:
  /// **'Todos'**
  String get searchFilterAll;

  /// No description provided for @searchFilterBibles.
  ///
  /// In es, this message translates to:
  /// **'Biblias'**
  String get searchFilterBibles;

  /// No description provided for @searchFilterCommentaries.
  ///
  /// In es, this message translates to:
  /// **'Comentarios'**
  String get searchFilterCommentaries;

  /// No description provided for @searchFilterBooks.
  ///
  /// In es, this message translates to:
  /// **'Libros'**
  String get searchFilterBooks;

  /// No description provided for @searchFilterNotes.
  ///
  /// In es, this message translates to:
  /// **'Notas'**
  String get searchFilterNotes;

  /// No description provided for @searchFilterSabbathSchool.
  ///
  /// In es, this message translates to:
  /// **'Esc. Sabática'**
  String get searchFilterSabbathSchool;

  /// No description provided for @searchTestamentAll.
  ///
  /// In es, this message translates to:
  /// **'Todo'**
  String get searchTestamentAll;

  /// No description provided for @searchTestamentOld.
  ///
  /// In es, this message translates to:
  /// **'AT'**
  String get searchTestamentOld;

  /// No description provided for @searchTestamentNew.
  ///
  /// In es, this message translates to:
  /// **'NT'**
  String get searchTestamentNew;

  /// No description provided for @searchBookAll.
  ///
  /// In es, this message translates to:
  /// **'Libro: Todos'**
  String get searchBookAll;

  /// No description provided for @searchBookSelected.
  ///
  /// In es, this message translates to:
  /// **'Libro: {name}'**
  String searchBookSelected(String name);

  /// No description provided for @searchModuleAll.
  ///
  /// In es, this message translates to:
  /// **'Módulo: Todos'**
  String get searchModuleAll;

  /// No description provided for @searchModuleSelected.
  ///
  /// In es, this message translates to:
  /// **'Módulo: {name}'**
  String searchModuleSelected(String name);

  /// No description provided for @searchExactPhrase.
  ///
  /// In es, this message translates to:
  /// **'Frase exacta'**
  String get searchExactPhrase;

  /// No description provided for @searchBookSuggestionsLabel.
  ///
  /// In es, this message translates to:
  /// **'Libros:'**
  String get searchBookSuggestionsLabel;

  /// No description provided for @searchClearFilters.
  ///
  /// In es, this message translates to:
  /// **'Limpiar filtros'**
  String get searchClearFilters;

  /// No description provided for @searchKeyboardHint.
  ///
  /// In es, this message translates to:
  /// **'↑↓ navegar · Enter ir · Esc cerrar'**
  String get searchKeyboardHint;

  /// No description provided for @searchFilterDictionaries.
  ///
  /// In es, this message translates to:
  /// **'Diccionarios'**
  String get searchFilterDictionaries;

  /// No description provided for @dictionarySubtitle.
  ///
  /// In es, this message translates to:
  /// **'Consulta definiciones léxicas, códigos Strong y términos bíblicos.'**
  String get dictionarySubtitle;

  /// No description provided for @dictionaryAllModules.
  ///
  /// In es, this message translates to:
  /// **'Todos los diccionarios'**
  String get dictionaryAllModules;

  /// No description provided for @dictionarySearchHint.
  ///
  /// In es, this message translates to:
  /// **'Buscar palabra o código Strong (ej. G2316, H430, Santuario)...'**
  String get dictionarySearchHint;

  /// No description provided for @dictionaryEmptyModulesTitle.
  ///
  /// In es, this message translates to:
  /// **'No hay diccionarios instalados'**
  String get dictionaryEmptyModulesTitle;

  /// No description provided for @dictionaryEmptyModulesSubtitle.
  ///
  /// In es, this message translates to:
  /// **'Importá un archivo .dictionary.SQLite3 en formato MyBible o descargá uno desde el Gestor de Módulos.'**
  String get dictionaryEmptyModulesSubtitle;

  /// No description provided for @dictionaryImportAction.
  ///
  /// In es, this message translates to:
  /// **'Importar .dictionary.SQLite3'**
  String get dictionaryImportAction;

  /// No description provided for @dictionaryOpenStoreAction.
  ///
  /// In es, this message translates to:
  /// **'Abrir Gestor de Módulos'**
  String get dictionaryOpenStoreAction;

  /// No description provided for @dictionaryEmptyPrompt.
  ///
  /// In es, this message translates to:
  /// **'Escribí un término o código Strong, o hacé click derecho sobre una palabra en el lector bíblico.'**
  String get dictionaryEmptyPrompt;

  /// No description provided for @dictionaryNoMatches.
  ///
  /// In es, this message translates to:
  /// **'Sin definiciones encontradas para \"{query}\".'**
  String dictionaryNoMatches(String query);

  /// No description provided for @dictionaryOpenAsPanel.
  ///
  /// In es, this message translates to:
  /// **'Abrir como panel'**
  String get dictionaryOpenAsPanel;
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
