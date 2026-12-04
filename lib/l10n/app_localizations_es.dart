// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appName => 'Sela';

  @override
  String workspacePanelCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count paneles',
      one: '1 panel',
    );
    return '$_temp0';
  }

  @override
  String get railToggleExpand => 'Expandir barra lateral';

  @override
  String get railToggleCollapse => 'Contraer barra lateral';

  @override
  String get navStudy => 'Estudio';

  @override
  String get navBookmarks => 'Favoritos';

  @override
  String get navBookmarksFull => 'Favoritos y Resaltados';

  @override
  String get navSermons => 'Sermones';

  @override
  String get navDictionary => 'Diccionario';

  @override
  String get navSabbathSchool => 'Esc. Sabática';

  @override
  String get navSabbathSchoolFull => 'Escuela Sabática';

  @override
  String get navModules => 'Módulos';

  @override
  String get navSettings => 'Configuración';

  @override
  String get searchAction => 'Buscar';

  @override
  String get searchShortcut => 'Ctrl+K';

  @override
  String get searchTooltip => 'Buscar o ir a cita bíblica (Ctrl+K)';

  @override
  String get modulesAction => 'Módulos';

  @override
  String get modulesTooltip => 'Gestor de descargas de módulos y repositorios';

  @override
  String get bibleAction => 'Biblia';

  @override
  String get addBibleTooltip => 'Agregar panel de Biblia paralela (Ctrl+\\)';

  @override
  String get commentariesAction => 'Comentarios';

  @override
  String get addCommentaryTooltip => 'Agregar panel de Comentarios';

  @override
  String get notesAction => 'Notas';

  @override
  String get openNotesTooltip => 'Abrir panel de Notas y Sermones';

  @override
  String get libraryAction => 'Biblioteca';

  @override
  String get openLibraryTooltip => 'Abrir panel de Biblioteca (PDF / EPUB)';

  @override
  String get sabbathSchoolShortAction => 'Esc. Sabática';

  @override
  String get openSabbathSchoolTooltip => 'Abrir panel de Escuela Sabática';

  @override
  String get pulpitAction => 'Púlpito';

  @override
  String get pulpitTooltip => 'Modo Púlpito (F11)';

  @override
  String get fontDecreaseTooltip => 'Reducir tamaño de fuente (Ctrl+-)';

  @override
  String get fontIncreaseTooltip => 'Aumentar tamaño de fuente (Ctrl++)';

  @override
  String get themeLightMode => 'Modo claro';

  @override
  String get themeDarkMode => 'Modo oscuro';

  @override
  String get themeSystemMode => 'Sistema';

  @override
  String get panelBibleTitle => 'Biblia';

  @override
  String get panelCommentaryTitle => 'Comentarios';

  @override
  String get panelNotesTitle => 'Notas y Sermones';

  @override
  String get panelLibraryTitle => 'Biblioteca';

  @override
  String get panelSabbathSchoolTitle => 'Escuela Sabática';

  @override
  String get panelBookmarksTitle => 'Favoritos y Resaltados';

  @override
  String get panelDictionaryTitle => 'Diccionario';

  @override
  String get closePanelTooltip => 'Cerrar panel';

  @override
  String panelLinkTooltip(String label) {
    return 'Enlace de panel: $label';
  }

  @override
  String get linkSetNone => 'Sin enlace (—)';

  @override
  String get linkSetA => 'Link Set A';

  @override
  String get linkSetB => 'Link Set B';

  @override
  String get linkSetC => 'Link Set C';

  @override
  String get backToStudy => 'Volver al estudio';

  @override
  String get settingsPlaceholderSubtitle =>
      'Personaliza la apariencia Material Design 3, tipografía de lectura, idioma, comandos y almacenamiento.';

  @override
  String get colorPresetIndigo => 'Índigo';

  @override
  String get colorPresetSage => 'Salvia';

  @override
  String get colorPresetTerracotta => 'Terracota';

  @override
  String get colorPresetSlate => 'Pizarra';

  @override
  String get colorPresetDeepBlue => 'Azul Profundo';

  @override
  String get colorPresetAmber => 'Ámbar';

  @override
  String get colorPresetGraphite => 'Grafito';

  @override
  String get settingsTitle => 'Configuración';

  @override
  String get settingsSectionAppearance => 'Apariencia y Colores';

  @override
  String get settingsSectionReading => 'Lectura y Tipografía';

  @override
  String get settingsSectionDictionary => 'Diccionario';

  @override
  String get settingsSectionLanguage => 'Idioma de la Interfaz';

  @override
  String get settingsSectionShortcuts => 'Comandos y Atajos';

  @override
  String get settingsSectionData => 'Datos y Almacenamiento';

  @override
  String get settingsThemeModeLabel => 'Modo de tema';

  @override
  String get settingsSeedColorLabel => 'Color de énfasis';

  @override
  String get settingsCustomHexLabel => 'Color hexadecimal personalizado';

  @override
  String get settingsCustomHexHint => '#3F51B5';

  @override
  String get settingsApplyColorAction => 'Aplicar';

  @override
  String get settingsInvalidHexError =>
      'Ingresá un color válido en formato #RRGGBB';

  @override
  String get settingsFontFamilyLabel => 'Tipografía de lectura';

  @override
  String get settingsFontSystemOption => 'Sistema';

  @override
  String get settingsFontSizeLabel => 'Tamaño de fuente';

  @override
  String get settingsLineHeightLabel => 'Interlineado';

  @override
  String get settingsPreviewLabel => 'Vista previa';

  @override
  String get settingsPreviewReference => 'Juan 3:16';

  @override
  String get settingsPreviewVerse =>
      'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito, para que todo aquel que en él cree, no se pierda, mas tenga vida eterna.';

  @override
  String get settingsDefaultBibleLabel => 'Versión bíblica por defecto';

  @override
  String settingsDefaultBibleFallback(String id) {
    return 'Predeterminada ($id)';
  }

  @override
  String get settingsCommentaryScrollSyncTitle =>
      'Sincronizar comentarios al hacer scroll';

  @override
  String get settingsCommentaryScrollSyncSubtitle =>
      'Mantiene los comentarios alineados automáticamente con el versículo visible.';

  @override
  String get settingsDictionaryOpenModeLabel =>
      'Comportamiento al consultar Strong o palabras';

  @override
  String get settingsDictionaryPopover => 'Popover flotante';

  @override
  String get settingsDictionaryPanel => 'Panel lateral';

  @override
  String get settingsDictionaryBoth => 'Ambos';

  @override
  String get settingsLanguageLabel => 'Idioma';

  @override
  String get settingsLanguageSubtitle =>
      'Cambia el idioma de los menús, paneles y configuraciones al instante.';

  @override
  String get languageSpanish => 'Español';

  @override
  String get languageEnglish => 'Inglés';

  @override
  String get settingsShortcutsSubtitle =>
      'Atajos globales del teclado y comandos slash del editor de sermones.';

  @override
  String get settingsKeyboardShortcutsHeader => 'Atajos de teclado';

  @override
  String get settingsSlashCommandsHeader => 'Comandos slash del editor';

  @override
  String get shortcutSearchLabel => 'Abrir búsqueda y salto rápido';

  @override
  String get shortcutSplitBibleLabel => 'Agregar panel de Biblia paralela';

  @override
  String get shortcutPulpitLabel => 'Alternar Modo Púlpito';

  @override
  String get shortcutExitPulpitLabel =>
      'Salir del Modo Púlpito, cerrar diálogo o deseleccionar versículo';

  @override
  String get shortcutFontSizeLabel => 'Aumentar o reducir tamaño de fuente';

  @override
  String get shortcutFontResetLabel => 'Restablecer tamaño de fuente';

  @override
  String get slashBibleLabel => 'Inserta el pasaje bíblico citado';

  @override
  String get slashCbaLabel => 'Inserta el comentario del CBA';

  @override
  String get slashEgwLabel => 'Inserta citas de Elena de White';

  @override
  String get settingsDataDirLabel => 'Directorio de datos';

  @override
  String get settingsNotesDirLabel => 'Directorio de notas';

  @override
  String get settingsCopyPathTooltip => 'Copiar ruta al portapapeles';

  @override
  String get settingsPathCopiedMessage => 'Ruta copiada al portapapeles';

  @override
  String get settingsLoadingPaths => 'Cargando rutas del motor...';

  @override
  String get settingsAutosaveLabel => 'Auto-guardado del editor';

  @override
  String settingsAutosaveMsOption(int ms) {
    return '$ms ms';
  }

  @override
  String get favoritesSubtitle =>
      'Explora, filtra y organiza tus versículos favoritos y subrayados por categoría.';

  @override
  String get favoritesFilterAll => 'Todos los marcados';

  @override
  String get favoritesFilterOnly => 'Solo Favoritos';

  @override
  String get favoritesSearchHint => 'Filtrar por referencia, texto o nota...';

  @override
  String get favoritesSortRecent => 'Más recientes';

  @override
  String get favoritesSortCanonical => 'Orden bíblico';

  @override
  String get favoritesManageCategories => 'Categorías';

  @override
  String get favoritesNewCategory => 'Nueva categoría';

  @override
  String get favoritesOpenAsPanel => 'Abrir como panel';

  @override
  String get favoritesEmptyTitle => 'No hay versículos guardados';

  @override
  String get favoritesEmptySubtitle =>
      'Marca versículos con una estrella (★) o subráyalos desde el lector bíblico para verlos aquí.';

  @override
  String get favoritesNoMatchesTitle => 'Sin resultados con estos filtros';

  @override
  String get favoritesClearFilters => 'Limpiar filtros';

  @override
  String favoritesCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count versículos',
      one: '1 versículo',
    );
    return '$_temp0';
  }

  @override
  String get favoriteAddTooltip => 'Agregar a favoritos';

  @override
  String get favoriteRemoveTooltip => 'Quitar de favoritos';

  @override
  String get favoriteActionLabel => 'Favorito';

  @override
  String get highlightRemoveAction => 'Quitar';

  @override
  String get categoryManagerTitle => 'Gestionar categorías';

  @override
  String get categoryCreateTitle => 'Crear categoría';

  @override
  String get categoryEditTitle => 'Editar categoría';

  @override
  String get categoryNameLabel => 'Nombre de categoría';

  @override
  String get categoryNameHint => 'Ej. Cristología';

  @override
  String get categoryColorLabel => 'Color';

  @override
  String get categoryHexLabel => 'Hexadecimal (#RRGGBB)';

  @override
  String get categorySaveAction => 'Guardar';

  @override
  String get categoryCancelAction => 'Cancelar';

  @override
  String get categoryCreateAction => 'Crear';

  @override
  String get categoryEditAction => 'Editar';

  @override
  String get categoryDeleteAction => 'Eliminar';

  @override
  String get categoryDefaultBadge => 'Predefinida';

  @override
  String get categoryDeleteConfirmTitle => 'Eliminar categoría';

  @override
  String categoryDeleteConfirmMessage(String name) {
    return 'Elige qué hacer con los subrayados de \"$name\":';
  }

  @override
  String get categoryDeleteWithoutReassign => 'Eliminar también sus subrayados';

  @override
  String categoryDeleteDataLossHint(String name) {
    return 'Si elegís no reasignar, todos los subrayados de \"$name\" se eliminarán de forma permanente.';
  }

  @override
  String categoryDeleteDataLossWarning(String name) {
    return 'Advertencia: si no reasignas a otra categoría, todos los subrayados de \"$name\" se eliminarán permanentemente.';
  }

  @override
  String get categoryReassignToLabel => 'Reasignar a otra categoría';

  @override
  String get categoryInvalidNameError => 'Ingresá un nombre para la categoría';

  @override
  String get categoryInvalidHexError => 'Ingresá un color válido (#RRGGBB)';

  @override
  String get retryAction => 'Reintentar';

  @override
  String get highlightUpdateErrorFallback =>
      'No se pudo actualizar el subrayado.';

  @override
  String get favoriteUpdateErrorFallback =>
      'No se pudo actualizar el favorito.';

  @override
  String get highlightRemoveErrorFallback => 'No se pudo quitar el subrayado.';

  @override
  String get searchHint =>
      'Buscar en Biblias, comentarios o ir a cita (ej. Jn 3:16)...';

  @override
  String get searchClearQueryTooltip => 'Limpiar búsqueda';

  @override
  String get searchEmptyPrompt =>
      'Escribí una cita bíblica (ej. Jn 3:16, Dan 8:14) o palabras clave';

  @override
  String get searchFilterAll => 'Todos';

  @override
  String get searchFilterBibles => 'Biblias';

  @override
  String get searchFilterCommentaries => 'Comentarios';

  @override
  String get searchFilterBooks => 'Libros';

  @override
  String get searchFilterNotes => 'Notas';

  @override
  String get searchFilterSabbathSchool => 'Esc. Sabática';

  @override
  String get searchTestamentAll => 'Todo';

  @override
  String get searchTestamentOld => 'AT';

  @override
  String get searchTestamentNew => 'NT';

  @override
  String get searchBookAll => 'Libro: Todos';

  @override
  String searchBookSelected(String name) {
    return 'Libro: $name';
  }

  @override
  String get searchModuleAll => 'Módulo: Todos';

  @override
  String searchModuleSelected(String name) {
    return 'Módulo: $name';
  }

  @override
  String get searchExactPhrase => 'Frase exacta';

  @override
  String get searchBookSuggestionsLabel => 'Libros:';

  @override
  String get searchClearFilters => 'Limpiar filtros';

  @override
  String get searchKeyboardHint => '↑↓ navegar · Enter ir · Esc cerrar';

  @override
  String get searchFilterDictionaries => 'Diccionarios';

  @override
  String get dictionarySubtitle =>
      'Consulta definiciones léxicas, códigos Strong y términos bíblicos.';

  @override
  String get dictionaryAllModules => 'Todos los diccionarios';

  @override
  String get dictionarySearchHint =>
      'Buscar palabra o código Strong (ej. G2316, H430, Santuario)...';

  @override
  String get dictionaryEmptyModulesTitle => 'No hay diccionarios instalados';

  @override
  String get dictionaryEmptyModulesSubtitle =>
      'Importá un archivo .dictionary.SQLite3 o descargá uno desde el Gestor de Módulos.';

  @override
  String get dictionaryImportAction => 'Importar .dictionary.SQLite3';

  @override
  String get dictionaryOpenStoreAction => 'Abrir Gestor de Módulos';

  @override
  String get dictionaryEmptyPrompt =>
      'Escribí un término o código Strong, o hacé click derecho sobre una palabra en el lector bíblico.';

  @override
  String dictionaryNoMatches(String query) {
    return 'Sin definiciones encontradas para \"$query\".';
  }

  @override
  String get dictionaryOpenAsPanel => 'Abrir como panel';

  @override
  String contextMenuReferenceCopied(String ref) {
    return 'Referencia copiada: $ref';
  }

  @override
  String contextMenuVerseCopied(String ref) {
    return 'Versículo copiado: $ref';
  }

  @override
  String get contextMenuNoBibleModulesToCopy =>
      'No hay módulos bíblicos instalados para copiar el versículo.';

  @override
  String get contextMenuFetchVerseError =>
      'No se pudo obtener el texto del versículo.';

  @override
  String contextMenuVerseNotFoundInModule(String ref, String module) {
    return 'No se encontró texto para $ref en $module.';
  }

  @override
  String get contextMenuOpenNewBible => 'Abrir en un nuevo panel de Biblia';

  @override
  String get contextMenuNoBibleModules => 'Sin versiones bíblicas instaladas';

  @override
  String get contextMenuOpenCommentary => 'Abrir en Comentario';

  @override
  String get contextMenuNoCommentaries => 'Sin comentarios instalados';

  @override
  String get contextMenuAllCommentaries => 'Todos los comentarios';

  @override
  String get contextMenuOpenInThisLinkSet => 'Abrir en este Link Set';

  @override
  String get contextMenuCopyVerse => 'Copiar versículo';

  @override
  String get contextMenuCopyReference => 'Copiar referencia';

  @override
  String dictionaryPopoverTitle(String query) {
    return 'Diccionario · $query';
  }

  @override
  String get dictionaryStrongCodeBadge => 'Código Strong';

  @override
  String dictionaryLookupError(String query) {
    return 'No se pudo consultar el diccionario para \"$query\".';
  }

  @override
  String get dictionaryPopoverNoModules =>
      'No hay módulos de diccionario (.dictionary.SQLite3) instalados.';

  @override
  String dictionaryPopoverNoDefinitions(String query) {
    return 'No se encontraron definiciones para \"$query\".';
  }

  @override
  String get dictionaryPopoverInstallAction => 'Instalar diccionario';

  @override
  String get dictionaryPopoverOpenPanelAction => 'Abrir en panel';

  @override
  String get dictionaryPopoverSearchLibraryAction => 'Buscar en biblioteca';

  @override
  String bibleVerseTextCopied(String ref) {
    return 'Texto copiado: $ref';
  }

  @override
  String bibleLinkedNoteCreated(String ref) {
    return 'Nota creada y vinculada a $ref.';
  }

  @override
  String get bibleLinkedNoteError => 'No se pudo crear la nota vinculada.';

  @override
  String get verseMenuLookupDictionary => 'Buscar en Diccionario';

  @override
  String verseMenuLookupWordDictionary(String word) {
    return 'Buscar \"$word\" en Diccionario';
  }

  @override
  String get verseMenuRemoveFavorite => 'Quitar de favoritos';

  @override
  String get verseMenuAddFavorite => 'Agregar a favoritos';

  @override
  String get verseMenuClearHighlight => 'Quitar resaltado';

  @override
  String get verseMenuHighlightWithCategory => 'Resaltar con categoría';

  @override
  String get verseMenuOpenCommentary => 'Abrir versículo en Comentario';

  @override
  String get verseMenuOpenOtherVersion => 'Abrir en otra versión';

  @override
  String get verseMenuCreateLinkedNote =>
      'Crear nota vinculada a este versículo';

  @override
  String get verseMenuCopyVerseText => 'Copiar texto del versículo';

  @override
  String get bibleLoadingModules => 'Cargando módulos bíblicos...';

  @override
  String get bibleLoadModulesError =>
      'No se pudieron cargar los módulos bíblicos';

  @override
  String get bibleLoadingChapter => 'Cargando capítulo...';

  @override
  String get bibleLoadChapterError => 'No se pudo cargar el capítulo';

  @override
  String get bibleLoadBooksError =>
      'No se pudieron cargar los libros del módulo';

  @override
  String get biblePreviousChapter => 'Capítulo anterior';

  @override
  String get bibleNextChapter => 'Capítulo siguiente';

  @override
  String get bibleEmptyModulesTitle => 'No hay módulos bíblicos instalados';

  @override
  String get bibleEmptyModulesSubtitle =>
      'Importá un archivo .SQLite3 para comenzar tu lectura bíblica.';

  @override
  String get bibleImportingModule => 'Importando módulo...';

  @override
  String get bibleImportSqliteAction => 'Importar archivo .SQLite3';

  @override
  String get bibleEmptyChapterNotice =>
      'Este capítulo no contiene versículos en el módulo seleccionado.';

  @override
  String get dictionaryImportDialogTitle =>
      'Importar diccionario (.dictionary.SQLite3)';

  @override
  String dictionaryImportedSuccess(String name) {
    return 'Diccionario \"$name\" importado.';
  }

  @override
  String get dictionaryImportError =>
      'No se pudo importar el módulo de diccionario.';

  @override
  String dictionaryDefinitionCopied(String topic) {
    return 'Definición copiada: $topic';
  }

  @override
  String get dictionaryLoadModulesError =>
      'No se pudieron cargar los diccionarios.';

  @override
  String get dictionaryQueryError => 'Error al consultar el diccionario.';

  @override
  String get dictionaryCopyDefinitionTooltip => 'Copiar definición';

  @override
  String get searchOpenInDictionary => 'Abrir en Diccionario';

  @override
  String get searchOpenResult => 'Abrir resultado';

  @override
  String get searchCopyTitle => 'Copiar título';

  @override
  String get searchSearchingFts => 'Buscando en índice FTS5...';

  @override
  String get searchErrorFallback => 'No se pudo completar la búsqueda.';

  @override
  String searchNoMatches(String query) {
    return 'Sin coincidencias para \"$query\".';
  }

  @override
  String searchNoExtraTextMatches(String query) {
    return 'Sin coincidencias adicionales de texto para \"$query\".';
  }
}
