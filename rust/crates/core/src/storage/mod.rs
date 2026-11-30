pub mod highlights;
pub mod settings;
pub mod user_db;

use rusqlite::{params, Connection};
use tracing::{debug, warn};

use crate::error::CoreError;

pub use highlights::{
    delete_highlight_category, delete_highlight_category_in_conn, get_chapter_favorites,
    get_chapter_favorites_in_conn, get_highlights_for_chapter, get_highlights_for_chapter_in_conn,
    list_highlight_categories, list_highlight_categories_in_conn, list_saved_verses,
    list_saved_verses_in_conn, remove_highlight, remove_highlight_in_conn, toggle_favorite_verse,
    toggle_favorite_verse_in_conn, upsert_highlight, upsert_highlight_category,
    upsert_highlight_category_in_conn, upsert_highlight_in_conn, validate_color_hex,
    validate_highlight_category, HighlightCategory, HighlightRecord, SavedVerseItem,
    VALID_HIGHLIGHT_CATEGORIES,
};
pub use settings::{
    default_settings_map, get_all_settings, get_all_settings_in_conn, set_setting,
    set_setting_in_conn, validate_setting_key, DEFAULT_DICTIONARY_OPEN_MODE,
    DEFAULT_EDITOR_AUTOSAVE_MS, DEFAULT_READING_COMMENTARY_SCROLL_SYNC,
    DEFAULT_READING_DEFAULT_BIBLE_ID, DEFAULT_READING_FONT_FAMILY, DEFAULT_READING_FONT_SIZE,
    DEFAULT_READING_LINE_HEIGHT, DEFAULT_UI_LOCALE, DEFAULT_UI_SEED_COLOR, DEFAULT_UI_THEME_MODE,
    MAX_EDITOR_AUTOSAVE_MS, MAX_READING_FONT_SIZE, MAX_READING_LINE_HEIGHT, MAX_SETTING_KEY_LEN,
    MAX_SETTING_VALUE_BYTES, MIN_EDITOR_AUTOSAVE_MS, MIN_READING_FONT_SIZE,
    MIN_READING_LINE_HEIGHT,
    SETTING_DICTIONARY_OPEN_MODE, SETTING_EDITOR_AUTOSAVE_MS,
    SETTING_READING_COMMENTARY_SCROLL_SYNC, SETTING_READING_DEFAULT_BIBLE_ID,
    SETTING_READING_FONT_FAMILY, SETTING_READING_FONT_SIZE, SETTING_READING_LINE_HEIGHT,
    SETTING_UI_LOCALE, SETTING_UI_SEED_COLOR, SETTING_UI_THEME_MODE, VALID_DICTIONARY_OPEN_MODES,
    VALID_FONT_FAMILIES, VALID_LOCALES, VALID_THEME_MODES,
};
pub use user_db::{
    get_chapter_highlights, get_module_by_hash, get_module_by_id, insert_or_update_module,
    list_modules as list_stored_modules, migrate_user_db, open_in_memory_user_db, open_user_db,
    set_module_indexed, HighlightBadge, ModuleSummary, NewModuleRecord, StoredModule,
    CURRENT_SCHEMA_VERSION,
};

/// Verifica la salud del motor SQLite integrado y confirma que la extensión FTS5
/// está compilada y operativa en una base de datos `:memory:`.
///
/// Retorna `(sqlite_version, fts5_enabled)`.
pub fn check_sqlite_health() -> Result<(String, bool), CoreError> {
    let conn = Connection::open_in_memory()?;

    let sqlite_version: String =
        conn.query_row("SELECT sqlite_version()", [], |row| row.get(0))?;

    let fts5_enabled = probe_fts5(&conn);

    debug!(
        sqlite_version = %sqlite_version,
        fts5_enabled = fts5_enabled,
        "Chequeo de salud SQLite completado"
    );

    Ok((sqlite_version, fts5_enabled))
}

/// Comprueba de forma práctica que FTS5 pueda crear una tabla virtual,
/// insertar contenido y resolver una consulta `MATCH`.
fn probe_fts5(conn: &Connection) -> bool {
    let probe_result: Result<i64, rusqlite::Error> = (|| {
        conn.execute(
            "CREATE VIRTUAL TABLE _sela_fts5_health_check USING fts5(content)",
            [],
        )?;
        conn.execute(
            "INSERT INTO _sela_fts5_health_check (content) VALUES (?1)",
            params!["sela estudio biblico fts5"],
        )?;
        conn.query_row(
            "SELECT count(*) FROM _sela_fts5_health_check WHERE _sela_fts5_health_check MATCH ?1",
            params!["fts5"],
            |row| row.get(0),
        )
    })();

    match probe_result {
        Ok(matched_rows) => matched_rows == 1,
        Err(err) => {
            warn!(error = %err, "La verificación operativa de FTS5 falló");
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn check_sqlite_health_reports_version_and_fts5_enabled() {
        let (version, fts5_enabled) =
            check_sqlite_health().expect("el chequeo de SQLite en memoria debe funcionar");

        assert!(
            !version.trim().is_empty(),
            "la versión de SQLite no debe estar vacía"
        );
        assert!(
            version.starts_with("3."),
            "se esperaba SQLite 3.x, se obtuvo: {version}"
        );
        assert!(fts5_enabled, "FTS5 debe estar habilitado y operativo");
    }

    #[test]
    fn probe_fts5_succeeds_on_fresh_in_memory_connection() {
        let conn = Connection::open_in_memory().expect("abrir :memory:");
        assert!(probe_fts5(&conn));
    }
}
