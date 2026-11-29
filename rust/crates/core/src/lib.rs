pub mod error;
pub mod modules;
pub mod parser;
pub mod state;
pub mod storage;

pub use error::{CoreError, CoreResult};
pub use modules::{
    get_books, get_chapter, import_module, list_modules, BookInfo, MyBibleModuleType, Verse,
};
pub use parser::{parse_reference, CanonicalBook, ParsedReference};
pub use state::AppState;
pub use storage::{check_sqlite_health, open_user_db, HighlightBadge, ModuleSummary};

/// Versión actual del motor `sela_core`.
pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
