pub mod docs;
pub mod error;
pub mod modules;
pub mod notes;
pub mod parser;
pub mod pulpit;
pub mod registry;
pub mod sabbath_school;
pub mod search;
pub mod state;
pub mod storage;

pub use docs::{
    extract_egw_ref_codes, extract_epub_chunks, extract_pdf_chunks, first_egw_ref_code,
    get_document_path, get_epub_chapter_html, import_document_module, ingest_document,
    ingest_document_in_conn, resolve_doc_uri, sanitize_epub_html, DocLocation, DocumentChunk,
};
pub use error::{CoreError, CoreResult};
pub use modules::{
    clean_dictionary_query, get_books, get_chapter, get_commentaries_for_verse, import_module,
    list_modules, lookup_dictionary, normalize_strong_code, search_dictionary_topics, BookInfo,
    CommentaryEntry, DictionaryEntry, MyBibleModuleType, Verse,
};
pub use notes::{
    extract_citations_from_markdown, get_backlinks_for_verse, list_notes, read_note,
    reindex_note_file, remove_note_by_path, resolve_citation_command, save_note, sync_notes_dir,
    validate_note_type, Backlink, CitationResolution, ExtractedCitation, NoteDetail, NoteSummary,
    NotesWatcher, DEFAULT_WATCHER_DEBOUNCE, VALID_NOTE_TYPES,
};
pub use parser::{parse_reference, CanonicalBook, ParsedReference};
pub use pulpit::{
    create_preaching_record, delete_preaching_record, export_sermon_slides_html,
    extract_slides_from_markdown, generate_sermon_slides_html, list_preaching_history,
    update_preaching_record, PreachingRecord, SlideDeckExport, SlideItem,
};
pub use registry::{
    add_module_source, add_module_source_in_conn, download_and_install_module,
    ensure_default_module_source, extract_sqlite_from_zip_safely, fetch_remote_catalog,
    hydrate_installed_flags, install_downloaded_file, list_module_sources,
    list_module_sources_in_conn, parse_ebible_catalog_csv, parse_manifest,
    parse_mybible_registry_manifest, parse_sela_v1_manifest, remove_module_source,
    remove_module_source_in_conn, sanitize_module_id, touch_module_source_synced,
    validate_http_url, verify_sha256_file, DefaultPublicSource, DownloadProgress, ModuleSource,
    RemoteModule, DEFAULT_PUBLIC_SOURCES, DEFAULT_PUBLIC_SOURCE_FORMAT, DEFAULT_PUBLIC_SOURCE_ID,
    DEFAULT_PUBLIC_SOURCE_NAME, DEFAULT_PUBLIC_SOURCE_URL, STAGE_DONE, STAGE_DOWNLOADING,
    STAGE_ERROR, STAGE_EXTRACTING, STAGE_INDEXING, STAGE_VERIFYING, VALID_MODULE_FORMATS,
    VALID_MODULE_TYPES, VALID_SOURCE_FORMATS,
};
pub use sabbath_school::{
    autolink_bible_citations_in_html, download_quarterly, get_day_lesson, index_local_quarterly,
    list_local_quarterlies, list_quarterlies, markdown_to_plain_text, merge_quarterlies,
    parse_adventech_quarterlies_index, render_lesson_markdown_to_html, validate_language_code,
    validate_quarterly_id, LessonDay, QuarterlySummary, ADVENTECH_API_BASE_URL,
    ADVENTECH_RAW_BASE_URL, MAX_DAYS_PER_LESSON, MAX_LESSONS_PER_QUARTERLY,
    SABBATH_SCHOOL_FTS_SOURCE_TYPE,
};
pub use search::{
    build_fts5_query, clear_fts_source, index_documents_in_batches, index_module,
    sanitize_fts5_query, search_global, FtsDocument, SearchFilters, SearchHit, FTS_BATCH_SIZE,
    NEW_TESTAMENT_START_BOOK,
};
pub use state::AppState;
pub use storage::{
    check_sqlite_health, default_settings_map, delete_highlight_category,
    delete_highlight_category_in_conn, get_all_settings, get_all_settings_in_conn,
    get_chapter_favorites, get_chapter_favorites_in_conn, get_highlights_for_chapter,
    list_highlight_categories, list_highlight_categories_in_conn, list_saved_verses,
    list_saved_verses_in_conn, open_user_db, remove_highlight, set_setting, set_setting_in_conn,
    toggle_favorite_verse, toggle_favorite_verse_in_conn, upsert_highlight,
    upsert_highlight_category, upsert_highlight_category_in_conn, validate_setting_key,
    HighlightBadge, HighlightCategory, HighlightRecord, ModuleSummary, SavedVerseItem,
    DEFAULT_DICTIONARY_OPEN_MODE, DEFAULT_EDITOR_AUTOSAVE_MS,
    DEFAULT_READING_COMMENTARY_SCROLL_SYNC, DEFAULT_READING_DEFAULT_BIBLE_ID,
    DEFAULT_READING_FONT_FAMILY, DEFAULT_READING_FONT_SIZE, DEFAULT_READING_LINE_HEIGHT,
    DEFAULT_UI_LOCALE, DEFAULT_UI_SEED_COLOR, DEFAULT_UI_THEME_MODE,
    SETTING_DICTIONARY_OPEN_MODE, SETTING_EDITOR_AUTOSAVE_MS,
    SETTING_READING_COMMENTARY_SCROLL_SYNC, SETTING_READING_DEFAULT_BIBLE_ID,
    SETTING_READING_FONT_FAMILY, SETTING_READING_FONT_SIZE, SETTING_READING_LINE_HEIGHT,
    SETTING_UI_LOCALE, SETTING_UI_SEED_COLOR, SETTING_UI_THEME_MODE, VALID_DICTIONARY_OPEN_MODES,
    VALID_FONT_FAMILIES, VALID_HIGHLIGHT_CATEGORIES, VALID_LOCALES, VALID_THEME_MODES,
};

/// Versión actual del motor `sela_core`.
pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
