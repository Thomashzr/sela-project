pub mod error;
pub mod state;
pub mod storage;

pub use error::{CoreError, CoreResult};
pub use state::AppState;
pub use storage::check_sqlite_health;

/// Versión actual del motor `sela_core`.
pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
