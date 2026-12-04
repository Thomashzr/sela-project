// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Sela';

  @override
  String workspacePanelCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count panels',
      one: '1 panel',
    );
    return '$_temp0';
  }

  @override
  String get railToggleExpand => 'Expand sidebar';

  @override
  String get railToggleCollapse => 'Collapse sidebar';

  @override
  String get navStudy => 'Study';

  @override
  String get navBookmarks => 'Bookmarks';

  @override
  String get navBookmarksFull => 'Bookmarks & Highlights';

  @override
  String get navSermons => 'Sermons';

  @override
  String get navDictionary => 'Dictionary';

  @override
  String get navSabbathSchool => 'Sabbath Sch.';

  @override
  String get navSabbathSchoolFull => 'Sabbath School';

  @override
  String get navModules => 'Modules';

  @override
  String get navSettings => 'Settings';

  @override
  String get searchAction => 'Search';

  @override
  String get searchShortcut => 'Ctrl+K';

  @override
  String get searchTooltip => 'Search or jump to Bible reference (Ctrl+K)';

  @override
  String get modulesAction => 'Modules';

  @override
  String get modulesTooltip => 'Module downloads and repository manager';

  @override
  String get bibleAction => 'Bible';

  @override
  String get addBibleTooltip => 'Add parallel Bible panel (Ctrl+\\)';

  @override
  String get commentariesAction => 'Commentaries';

  @override
  String get addCommentaryTooltip => 'Add Commentaries panel';

  @override
  String get notesAction => 'Notes';

  @override
  String get openNotesTooltip => 'Open Notes & Sermons panel';

  @override
  String get libraryAction => 'Library';

  @override
  String get openLibraryTooltip => 'Open Library panel (PDF / EPUB)';

  @override
  String get sabbathSchoolShortAction => 'Sabbath Sch.';

  @override
  String get openSabbathSchoolTooltip => 'Open Sabbath School panel';

  @override
  String get pulpitAction => 'Pulpit';

  @override
  String get pulpitTooltip => 'Pulpit Mode (F11)';

  @override
  String get fontDecreaseTooltip => 'Decrease font size (Ctrl+-)';

  @override
  String get fontIncreaseTooltip => 'Increase font size (Ctrl++)';

  @override
  String get themeLightMode => 'Light mode';

  @override
  String get themeDarkMode => 'Dark mode';

  @override
  String get themeSystemMode => 'System';

  @override
  String get panelBibleTitle => 'Bible';

  @override
  String get panelCommentaryTitle => 'Commentaries';

  @override
  String get panelNotesTitle => 'Notes & Sermons';

  @override
  String get panelLibraryTitle => 'Library';

  @override
  String get panelSabbathSchoolTitle => 'Sabbath School';

  @override
  String get panelBookmarksTitle => 'Bookmarks & Highlights';

  @override
  String get panelDictionaryTitle => 'Dictionary';

  @override
  String get closePanelTooltip => 'Close panel';

  @override
  String panelLinkTooltip(String label) {
    return 'Panel link: $label';
  }

  @override
  String get linkSetNone => 'Unlinked (—)';

  @override
  String get linkSetA => 'Link Set A';

  @override
  String get linkSetB => 'Link Set B';

  @override
  String get linkSetC => 'Link Set C';

  @override
  String get backToStudy => 'Back to study';

  @override
  String get settingsPlaceholderSubtitle =>
      'Customize Material Design 3 appearance, reading typography, interface language, shortcuts, and storage.';

  @override
  String get colorPresetIndigo => 'Indigo';

  @override
  String get colorPresetSage => 'Sage';

  @override
  String get colorPresetTerracotta => 'Terracotta';

  @override
  String get colorPresetSlate => 'Slate';

  @override
  String get colorPresetDeepBlue => 'Deep Blue';

  @override
  String get colorPresetAmber => 'Amber';

  @override
  String get colorPresetGraphite => 'Graphite';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSectionAppearance => 'Appearance & Colors';

  @override
  String get settingsSectionReading => 'Reading & Typography';

  @override
  String get settingsSectionDictionary => 'Dictionary';

  @override
  String get settingsSectionLanguage => 'Interface Language';

  @override
  String get settingsSectionShortcuts => 'Commands & Shortcuts';

  @override
  String get settingsSectionData => 'Data & Storage';

  @override
  String get settingsThemeModeLabel => 'Theme mode';

  @override
  String get settingsSeedColorLabel => 'Accent seed color';

  @override
  String get settingsCustomHexLabel => 'Custom hex color';

  @override
  String get settingsCustomHexHint => '#3F51B5';

  @override
  String get settingsApplyColorAction => 'Apply';

  @override
  String get settingsInvalidHexError => 'Enter a valid #RRGGBB hex color';

  @override
  String get settingsFontFamilyLabel => 'Reading font family';

  @override
  String get settingsFontSystemOption => 'System';

  @override
  String get settingsFontSizeLabel => 'Font size';

  @override
  String get settingsLineHeightLabel => 'Line height';

  @override
  String get settingsPreviewLabel => 'Live preview';

  @override
  String get settingsPreviewReference => 'John 3:16';

  @override
  String get settingsPreviewVerse =>
      'For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life.';

  @override
  String get settingsDefaultBibleLabel => 'Default Bible version';

  @override
  String settingsDefaultBibleFallback(String id) {
    return 'Default ($id)';
  }

  @override
  String get settingsCommentaryScrollSyncTitle => 'Sync commentary on scroll';

  @override
  String get settingsCommentaryScrollSyncSubtitle =>
      'Automatically keeps commentaries aligned with the visible verse.';

  @override
  String get settingsDictionaryOpenModeLabel =>
      'Behavior when looking up Strong\'s or words';

  @override
  String get settingsDictionaryPopover => 'Floating popover';

  @override
  String get settingsDictionaryPanel => 'Side panel';

  @override
  String get settingsDictionaryBoth => 'Both';

  @override
  String get settingsLanguageLabel => 'Language';

  @override
  String get settingsLanguageSubtitle =>
      'Switch interface menus, panels, and settings immediately.';

  @override
  String get languageSpanish => 'Spanish';

  @override
  String get languageEnglish => 'English';

  @override
  String get settingsShortcutsSubtitle =>
      'Global keyboard shortcuts and sermon editor slash commands.';

  @override
  String get settingsKeyboardShortcutsHeader => 'Keyboard shortcuts';

  @override
  String get settingsSlashCommandsHeader => 'Editor slash commands';

  @override
  String get shortcutSearchLabel => 'Open search & quick jump';

  @override
  String get shortcutSplitBibleLabel => 'Add parallel Bible panel';

  @override
  String get shortcutPulpitLabel => 'Toggle Pulpit Mode';

  @override
  String get shortcutExitPulpitLabel =>
      'Exit Pulpit Mode, close dialog, or clear verse selection';

  @override
  String get shortcutFontSizeLabel => 'Increase or decrease font size';

  @override
  String get shortcutFontResetLabel => 'Reset font size';

  @override
  String get slashBibleLabel => 'Insert the cited Bible passage';

  @override
  String get slashCbaLabel => 'Insert Adventist Bible Commentary';

  @override
  String get slashEgwLabel => 'Insert Ellen G. White quotes';

  @override
  String get settingsDataDirLabel => 'Data directory';

  @override
  String get settingsNotesDirLabel => 'Notes directory';

  @override
  String get settingsCopyPathTooltip => 'Copy path to clipboard';

  @override
  String get settingsPathCopiedMessage => 'Path copied to clipboard';

  @override
  String get settingsLoadingPaths => 'Loading engine paths...';

  @override
  String get settingsAutosaveLabel => 'Editor autosave interval';

  @override
  String settingsAutosaveMsOption(int ms) {
    return '$ms ms';
  }

  @override
  String get favoritesSubtitle =>
      'Browse, filter, and organize your favorite and highlighted verses by category.';

  @override
  String get favoritesFilterAll => 'All marked';

  @override
  String get favoritesFilterOnly => 'Favorites only';

  @override
  String get favoritesSearchHint => 'Filter by reference, text, or note...';

  @override
  String get favoritesSortRecent => 'Most recent';

  @override
  String get favoritesSortCanonical => 'Biblical order';

  @override
  String get favoritesManageCategories => 'Categories';

  @override
  String get favoritesNewCategory => 'New category';

  @override
  String get favoritesOpenAsPanel => 'Open as panel';

  @override
  String get favoritesEmptyTitle => 'No saved verses yet';

  @override
  String get favoritesEmptySubtitle =>
      'Star verses (★) or highlight them in the Bible reader to see them here.';

  @override
  String get favoritesNoMatchesTitle => 'No matches for these filters';

  @override
  String get favoritesClearFilters => 'Clear filters';

  @override
  String favoritesCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count verses',
      one: '1 verse',
    );
    return '$_temp0';
  }

  @override
  String get favoriteAddTooltip => 'Add to favorites';

  @override
  String get favoriteRemoveTooltip => 'Remove from favorites';

  @override
  String get favoriteActionLabel => 'Favorite';

  @override
  String get highlightRemoveAction => 'Remove';

  @override
  String get categoryManagerTitle => 'Manage categories';

  @override
  String get categoryCreateTitle => 'Create category';

  @override
  String get categoryEditTitle => 'Edit category';

  @override
  String get categoryNameLabel => 'Category name';

  @override
  String get categoryNameHint => 'E.g. Christology';

  @override
  String get categoryColorLabel => 'Color';

  @override
  String get categoryHexLabel => 'Hex (#RRGGBB)';

  @override
  String get categorySaveAction => 'Save';

  @override
  String get categoryCancelAction => 'Cancel';

  @override
  String get categoryCreateAction => 'Create';

  @override
  String get categoryEditAction => 'Edit';

  @override
  String get categoryDeleteAction => 'Delete';

  @override
  String get categoryDefaultBadge => 'Default';

  @override
  String get categoryDeleteConfirmTitle => 'Delete category';

  @override
  String categoryDeleteConfirmMessage(String name) {
    return 'Choose what to do with highlights in \"$name\":';
  }

  @override
  String get categoryDeleteWithoutReassign => 'Delete their highlights too';

  @override
  String categoryDeleteDataLossHint(String name) {
    return 'If you choose not to reassign, all highlights in \"$name\" will be permanently deleted.';
  }

  @override
  String categoryDeleteDataLossWarning(String name) {
    return 'Warning: if you do not reassign to another category, all highlights in \"$name\" will be permanently deleted.';
  }

  @override
  String get categoryReassignToLabel => 'Reassign to another category';

  @override
  String get categoryInvalidNameError => 'Enter a category name';

  @override
  String get categoryInvalidHexError => 'Enter a valid #RRGGBB color';

  @override
  String get retryAction => 'Retry';

  @override
  String get highlightUpdateErrorFallback => 'Could not update highlight.';

  @override
  String get favoriteUpdateErrorFallback => 'Could not update favorite.';

  @override
  String get highlightRemoveErrorFallback => 'Could not remove highlight.';

  @override
  String get searchHint =>
      'Search Bibles, commentaries, or jump to reference (e.g. Jn 3:16)...';

  @override
  String get searchClearQueryTooltip => 'Clear search';

  @override
  String get searchEmptyPrompt =>
      'Type a Bible reference (e.g. Jn 3:16, Dan 8:14) or keywords';

  @override
  String get searchFilterAll => 'All';

  @override
  String get searchFilterBibles => 'Bibles';

  @override
  String get searchFilterCommentaries => 'Commentaries';

  @override
  String get searchFilterBooks => 'Books';

  @override
  String get searchFilterNotes => 'Notes';

  @override
  String get searchFilterSabbathSchool => 'Sabbath Sch.';

  @override
  String get searchTestamentAll => 'All';

  @override
  String get searchTestamentOld => 'OT';

  @override
  String get searchTestamentNew => 'NT';

  @override
  String get searchBookAll => 'Book: All';

  @override
  String searchBookSelected(String name) {
    return 'Book: $name';
  }

  @override
  String get searchModuleAll => 'Module: All';

  @override
  String searchModuleSelected(String name) {
    return 'Module: $name';
  }

  @override
  String get searchExactPhrase => 'Exact phrase';

  @override
  String get searchBookSuggestionsLabel => 'Books:';

  @override
  String get searchClearFilters => 'Clear filters';

  @override
  String get searchKeyboardHint => '↑↓ navigate · Enter go · Esc close';

  @override
  String get searchFilterDictionaries => 'Dictionaries';

  @override
  String get dictionarySubtitle =>
      'Look up lexical definitions, Strong\'s numbers, and biblical terms.';

  @override
  String get dictionaryAllModules => 'All dictionaries';

  @override
  String get dictionarySearchHint =>
      'Search word or Strong\'s code (e.g. G2316, H430, Sanctuary)...';

  @override
  String get dictionaryEmptyModulesTitle => 'No dictionary modules installed';

  @override
  String get dictionaryEmptyModulesSubtitle =>
      'Import a .dictionary.SQLite3 file or download one from the Module Store.';

  @override
  String get dictionaryImportAction => 'Import .dictionary.SQLite3';

  @override
  String get dictionaryOpenStoreAction => 'Open Module Store';

  @override
  String get dictionaryEmptyPrompt =>
      'Type a term or Strong\'s code, or right-click any word in the Bible reader.';

  @override
  String dictionaryNoMatches(String query) {
    return 'No definitions found for \"$query\".';
  }

  @override
  String get dictionaryOpenAsPanel => 'Open as panel';

  @override
  String contextMenuReferenceCopied(String ref) {
    return 'Reference copied: $ref';
  }

  @override
  String contextMenuVerseCopied(String ref) {
    return 'Verse copied: $ref';
  }

  @override
  String get contextMenuNoBibleModulesToCopy =>
      'No Bible modules installed to copy the verse.';

  @override
  String get contextMenuFetchVerseError => 'Could not retrieve the verse text.';

  @override
  String contextMenuVerseNotFoundInModule(String ref, String module) {
    return 'No text found for $ref in $module.';
  }

  @override
  String get contextMenuOpenNewBible => 'Open in new Bible panel';

  @override
  String get contextMenuNoBibleModules => 'No Bible versions installed';

  @override
  String get contextMenuOpenCommentary => 'Open in Commentary';

  @override
  String get contextMenuNoCommentaries => 'No commentaries installed';

  @override
  String get contextMenuAllCommentaries => 'All commentaries';

  @override
  String get contextMenuOpenInThisLinkSet => 'Open in this Link Set';

  @override
  String get contextMenuCopyVerse => 'Copy verse';

  @override
  String get contextMenuCopyReference => 'Copy reference';

  @override
  String dictionaryPopoverTitle(String query) {
    return 'Dictionary · $query';
  }

  @override
  String get dictionaryStrongCodeBadge => 'Strong\'s Code';

  @override
  String dictionaryLookupError(String query) {
    return 'Could not look up \"$query\" in the dictionary.';
  }

  @override
  String get dictionaryPopoverNoModules =>
      'No dictionary modules (.dictionary.SQLite3) installed.';

  @override
  String dictionaryPopoverNoDefinitions(String query) {
    return 'No definitions found for \"$query\".';
  }

  @override
  String get dictionaryPopoverInstallAction => 'Install dictionary';

  @override
  String get dictionaryPopoverOpenPanelAction => 'Open in panel';

  @override
  String get dictionaryPopoverSearchLibraryAction => 'Search in library';

  @override
  String bibleVerseTextCopied(String ref) {
    return 'Text copied: $ref';
  }

  @override
  String bibleLinkedNoteCreated(String ref) {
    return 'Note created and linked to $ref.';
  }

  @override
  String get bibleLinkedNoteError => 'Could not create linked note.';

  @override
  String get verseMenuLookupDictionary => 'Look up in Dictionary';

  @override
  String verseMenuLookupWordDictionary(String word) {
    return 'Look up \"$word\" in Dictionary';
  }

  @override
  String get verseMenuRemoveFavorite => 'Remove from favorites';

  @override
  String get verseMenuAddFavorite => 'Add to favorites';

  @override
  String get verseMenuClearHighlight => 'Remove highlight';

  @override
  String get verseMenuHighlightWithCategory => 'Highlight with category';

  @override
  String get verseMenuOpenCommentary => 'Open verse in Commentary';

  @override
  String get verseMenuOpenOtherVersion => 'Open in another version';

  @override
  String get verseMenuCreateLinkedNote => 'Create note linked to this verse';

  @override
  String get verseMenuCopyVerseText => 'Copy verse text';

  @override
  String get bibleLoadingModules => 'Loading Bible modules...';

  @override
  String get bibleLoadModulesError => 'Could not load Bible modules';

  @override
  String get bibleLoadingChapter => 'Loading chapter...';

  @override
  String get bibleLoadChapterError => 'Could not load chapter';

  @override
  String get bibleLoadBooksError => 'Could not load module books';

  @override
  String get biblePreviousChapter => 'Previous chapter';

  @override
  String get bibleNextChapter => 'Next chapter';

  @override
  String get bibleEmptyModulesTitle => 'No Bible modules installed';

  @override
  String get bibleEmptyModulesSubtitle =>
      'Import a .SQLite3 file to start your Bible reading.';

  @override
  String get bibleImportingModule => 'Importing module...';

  @override
  String get bibleImportSqliteAction => 'Import .SQLite3 file';

  @override
  String get bibleEmptyChapterNotice =>
      'This chapter has no verses in the selected module.';

  @override
  String get dictionaryImportDialogTitle =>
      'Import dictionary (.dictionary.SQLite3)';

  @override
  String dictionaryImportedSuccess(String name) {
    return 'Dictionary \"$name\" imported.';
  }

  @override
  String get dictionaryImportError => 'Could not import dictionary module.';

  @override
  String dictionaryDefinitionCopied(String topic) {
    return 'Definition copied: $topic';
  }

  @override
  String get dictionaryLoadModulesError => 'Could not load dictionaries.';

  @override
  String get dictionaryQueryError => 'Error querying dictionary.';

  @override
  String get dictionaryCopyDefinitionTooltip => 'Copy definition';

  @override
  String get searchOpenInDictionary => 'Open in Dictionary';

  @override
  String get searchOpenResult => 'Open result';

  @override
  String get searchCopyTitle => 'Copy title';

  @override
  String get searchSearchingFts => 'Searching FTS5 index...';

  @override
  String get searchErrorFallback => 'Could not complete search.';

  @override
  String searchNoMatches(String query) {
    return 'No matches for \"$query\".';
  }

  @override
  String searchNoExtraTextMatches(String query) {
    return 'No additional text matches for \"$query\".';
  }
}
