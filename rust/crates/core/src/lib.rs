pub mod error;
pub mod modules;
pub mod parser;
pub mod search;
pub mod state;
pub mod storage;

pub use error::{CoreError, CoreResult};
pub use modules::{
    get_books, get_chapter, get_commentaries_for_verse, import_module, list_modules, BookInfo,
    CommentaryEntry, MyBibleModuleType, Verse,
};
pub use parser::{parse_reference, CanonicalBook, ParsedReference};
pub use search::{
    clear_fts_source, index_documents_in_batches, index_module, sanitize_fts5_query, search_global,
    FtsDocument, SearchFilters, SearchHit, FTS_BATCH_SIZE,
};
pub use state::AppState;
pub use storage::{
    check_sqlite_health, get_highlights_for_chapter, open_user_db, remove_highlight,
    upsert_highlight, HighlightBadge, HighlightRecord, ModuleSummary, VALID_HIGHLIGHT_CATEGORIES,
};

/// Versión actual del motor `sela_core`.
pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
