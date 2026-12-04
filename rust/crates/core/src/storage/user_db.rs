use std::collections::HashMap;
use std::path::Path;

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};

/// Versión actual del esquema migrado en `user_data.sqlite3`.
pub const CURRENT_SCHEMA_VERSION: i32 = 11;

const PRAGMAS_SQL: &str = r#"
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA foreign_keys = ON;
PRAGMA cache_size = -16000;
PRAGMA mmap_size = 67108864;
PRAGMA temp_store = MEMORY;
PRAGMA busy_timeout = 5000;
"#;

const MIGRATION_V1_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS module_sources (
    id              TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    url             TEXT NOT NULL UNIQUE,
    source_format   TEXT NOT NULL DEFAULT 'sela_v1' CHECK (source_format IN (
                        'sela_v1', 'mybible_registry', 'ebible_catalog'
                    )),
    enabled         INTEGER NOT NULL DEFAULT 1,
    last_synced_at  TEXT,
    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS modules (
    id              TEXT PRIMARY KEY,
    module_type     TEXT NOT NULL CHECK (module_type IN (
                        'bible', 'commentary', 'dictionary', 'pdf', 'epub'
                    )),
    title           TEXT NOT NULL,
    short_name      TEXT NOT NULL,
    language        TEXT NOT NULL DEFAULT 'es',
    author          TEXT,
    source_id       TEXT REFERENCES module_sources(id) ON DELETE SET NULL,
    file_path       TEXT NOT NULL UNIQUE,
    file_hash       TEXT NOT NULL,
    is_indexed      INTEGER NOT NULL DEFAULT 0,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS highlights (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    book_number     INTEGER NOT NULL,
    chapter         INTEGER NOT NULL,
    verse           INTEGER NOT NULL,
    category        TEXT NOT NULL CHECK (category IN (
                        'promesa', 'profecia', 'doctrina', 'aplicacion', 'investigar', 'otro'
                    )),
    color_hex       TEXT NOT NULL,
    short_note      TEXT,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(book_number, chapter, verse)
);

CREATE INDEX IF NOT EXISTS idx_highlights_ref ON highlights(book_number, chapter, verse);
CREATE INDEX IF NOT EXISTS idx_highlights_cat ON highlights(category);
"#;

const MIGRATION_V2_SQL: &str = r#"
CREATE VIRTUAL TABLE IF NOT EXISTS global_fts USING fts5(
    source_type,
    source_id,
    location_key,
    title_label,
    body_text,
    tokenize = 'unicode61 remove_diacritics 2'
);
"#;

const MIGRATION_V4_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS notes_index (
    id              TEXT PRIMARY KEY,
    file_path       TEXT NOT NULL UNIQUE,
    title           TEXT NOT NULL,
    note_type       TEXT NOT NULL DEFAULT 'note' CHECK (note_type IN ('note', 'sermon', 'illustration')),
    tags_json       TEXT NOT NULL DEFAULT '[]',
    file_mtime      INTEGER NOT NULL,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS note_backlinks (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    note_id         TEXT NOT NULL REFERENCES notes_index(id) ON DELETE CASCADE,
    book_number     INTEGER NOT NULL,
    chapter         INTEGER NOT NULL,
    verse_start     INTEGER NOT NULL,
    verse_end       INTEGER NOT NULL,
    excerpt         TEXT NOT NULL,
    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_backlinks_ref
    ON note_backlinks(book_number, chapter, verse_start, verse_end);
CREATE INDEX IF NOT EXISTS idx_backlinks_note ON note_backlinks(note_id);
"#;

const MIGRATION_V5_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS document_chunks (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    module_id       TEXT NOT NULL REFERENCES modules(id) ON DELETE CASCADE,
    locator         TEXT NOT NULL,
    locator_label   TEXT NOT NULL,
    egw_ref_code    TEXT,
    plain_text      TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_doc_chunks_mod ON document_chunks(module_id, locator);
CREATE INDEX IF NOT EXISTS idx_doc_chunks_egw ON document_chunks(egw_ref_code);
"#;

const MIGRATION_V6_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS sabbath_school_quarterlies (
    id              TEXT PRIMARY KEY,
    language        TEXT NOT NULL DEFAULT 'es',
    title           TEXT NOT NULL,
    description     TEXT,
    human_date      TEXT NOT NULL,
    cover_url       TEXT,
    local_dir       TEXT NOT NULL UNIQUE,
    downloaded_at   TEXT NOT NULL DEFAULT (datetime('now'))
);
"#;

const MIGRATION_V7_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS preaching_history (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    note_id         TEXT NOT NULL REFERENCES notes_index(id) ON DELETE CASCADE,
    preached_date   TEXT NOT NULL,
    location        TEXT NOT NULL,
    audience_notes  TEXT,
    duration_mins   INTEGER
);
CREATE INDEX IF NOT EXISTS idx_preaching_note ON preaching_history(note_id);
"#;

const MIGRATION_V9_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS app_settings (
    key             TEXT PRIMARY KEY,
    value_json      TEXT NOT NULL,
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);
"#;

const MIGRATION_V10_BASE_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS highlight_categories (
    id          TEXT PRIMARY KEY,
    name        TEXT NOT NULL,
    color_hex   TEXT NOT NULL,
    sort_order  INTEGER NOT NULL DEFAULT 0,
    is_default  INTEGER NOT NULL DEFAULT 0,
    created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);

INSERT OR IGNORE INTO highlight_categories (id, name, color_hex, sort_order, is_default) VALUES
    ('promesa',    'Promesa',    '#4ADE80', 0, 1),
    ('profecia',   'Profecía',   '#FBBF24', 1, 1),
    ('doctrina',   'Doctrina',   '#60A5FA', 2, 1),
    ('aplicacion', 'Aplicación', '#A78BFA', 3, 1),
    ('investigar', 'Investigar', '#FB7185', 4, 1);

CREATE TABLE IF NOT EXISTS favorite_verses (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    book_number INTEGER NOT NULL,
    chapter     INTEGER NOT NULL,
    verse       INTEGER NOT NULL,
    short_note  TEXT,
    created_at  TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(book_number, chapter, verse)
);

CREATE INDEX IF NOT EXISTS idx_favorites_ref ON favorite_verses(book_number, chapter, verse);
"#;

const HIGHLIGHTS_V10_CREATE_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS highlights (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    book_number     INTEGER NOT NULL,
    chapter         INTEGER NOT NULL,
    verse           INTEGER NOT NULL,
    category_id     TEXT NOT NULL REFERENCES highlight_categories(id) ON DELETE RESTRICT,
    color_hex       TEXT NOT NULL,
    short_note      TEXT,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(book_number, chapter, verse)
);

CREATE INDEX IF NOT EXISTS idx_highlights_ref ON highlights(book_number, chapter, verse);
CREATE INDEX IF NOT EXISTS idx_highlights_cat ON highlights(category_id);
"#;

/// Resumen público de un módulo instalado, alineado con `ModuleSummary` en `ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModuleSummary {
    pub id: String,
    pub module_type: String,
    pub title: String,
    pub short_name: String,
    pub language: String,
    pub is_indexed: bool,
}

/// Registro completo de un módulo persistido en `user_data.sqlite3`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StoredModule {
    pub id: String,
    pub module_type: String,
    pub title: String,
    pub short_name: String,
    pub language: String,
    pub author: Option<String>,
    pub source_id: Option<String>,
    pub file_path: String,
    pub file_hash: String,
    pub is_indexed: bool,
}

impl StoredModule {
    /// Convierte el registro interno al resumen público expuesto por el motor.
    pub fn into_summary(self) -> ModuleSummary {
        ModuleSummary {
            id: self.id,
            module_type: self.module_type,
            title: self.title,
            short_name: self.short_name,
            language: self.language,
            is_indexed: self.is_indexed,
        }
    }
}

/// Datos de entrada para registrar o actualizar un módulo en `user_data.sqlite3`.
#[derive(Debug, Clone)]
pub struct NewModuleRecord<'a> {
    pub id: &'a str,
    pub module_type: &'a str,
    pub title: &'a str,
    pub short_name: &'a str,
    pub language: &'a str,
    pub author: Option<&'a str>,
    pub source_id: Option<&'a str>,
    pub file_path: &'a str,
    pub file_hash: &'a str,
    pub is_indexed: bool,
}

/// Información mínima de un subrayado para hidratar versículos en `get_chapter`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HighlightBadge {
    pub category: String,
    pub color_hex: String,
}

/// Abre (o crea) `user_data.sqlite3`, aplica pragmas recomendados y ejecuta migraciones pendientes.
pub fn open_user_db(path: &Path) -> CoreResult<Connection> {
    let mut conn = Connection::open(path)?;
    configure_and_migrate(&mut conn)?;
    debug!(path = %path.display(), "Base user_data.sqlite3 abierta y migrada");
    Ok(conn)
}

/// Abre una base `user_data` en memoria con pragmas y migraciones aplicadas (útil para tests).
pub fn open_in_memory_user_db() -> CoreResult<Connection> {
    let mut conn = Connection::open_in_memory()?;
    configure_and_migrate(&mut conn)?;
    Ok(conn)
}

fn configure_and_migrate(conn: &mut Connection) -> CoreResult<()> {
    conn.execute_batch(PRAGMAS_SQL)?;
    migrate_user_db(conn)?;
    Ok(())
}

/// Ejecuta migraciones versionadas idempotentes utilizando `PRAGMA user_version`.
pub fn migrate_user_db(conn: &mut Connection) -> CoreResult<()> {
    let current_version: i32 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;

    if current_version < 1 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V1_SQL)?;
        tx.execute_batch("PRAGMA user_version = 1;")?;
        tx.commit()?;
        debug!("Migración v1 aplicada en user_data.sqlite3");
    }

    if current_version < 2 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V2_SQL)?;
        tx.execute_batch("PRAGMA user_version = 2;")?;
        tx.commit()?;
        debug!("Migración v2 aplicada en user_data.sqlite3 (global_fts)");
    }

    if current_version < 3 {
        let tx = conn.transaction()?;
        crate::registry::ensure_default_module_source(&tx)?;
        tx.execute_batch("PRAGMA user_version = 3;")?;
        tx.commit()?;
        debug!("Migración v3 aplicada en user_data.sqlite3 (repositorio público por defecto)");
    }

    if current_version < 4 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V4_SQL)?;
        tx.execute_batch("PRAGMA user_version = 4;")?;
        tx.commit()?;
        debug!("Migración v4 aplicada en user_data.sqlite3 (notes_index y note_backlinks)");
    }

    if current_version < 5 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V5_SQL)?;
        tx.execute_batch("PRAGMA user_version = 5;")?;
        tx.commit()?;
        debug!("Migración v5 aplicada en user_data.sqlite3 (document_chunks)");
    }

    if current_version < 6 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V6_SQL)?;
        tx.execute_batch("PRAGMA user_version = 6;")?;
        tx.commit()?;
        debug!("Migración v6 aplicada en user_data.sqlite3 (sabbath_school_quarterlies)");
    }

    if current_version < 7 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V7_SQL)?;
        tx.execute_batch("PRAGMA user_version = 7;")?;
        tx.commit()?;
        debug!("Migración v7 aplicada en user_data.sqlite3 (preaching_history)");
    }

    if current_version < 8 {
        migrate_to_v8(conn)?;
        debug!("Migración v8 aplicada en user_data.sqlite3 (repositorios públicos eBible/MyBible)");
    }

    if current_version < 9 {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V9_SQL)?;
        tx.execute_batch("PRAGMA user_version = 9;")?;
        tx.commit()?;
        debug!("Migración v9 aplicada en user_data.sqlite3 (app_settings)");
    }

    if current_version < 10 {
        migrate_to_v10(conn)?;
        debug!("Migración v10 aplicada en user_data.sqlite3 (highlight_categories y favorite_verses)");
    }

    if current_version < 11 {
        let tx = conn.transaction()?;
        crate::registry::normalize_legacy_default_source_names(&tx)?;
        tx.execute_batch("PRAGMA user_version = 11;")?;
        tx.commit()?;
        debug!("Migración v11 aplicada en user_data.sqlite3 (normalización nombres fuentes públicas)");
    }

    Ok(())
}

fn migrate_to_v8(conn: &mut Connection) -> CoreResult<()> {
    let table_ddl: Option<String> = conn
        .query_row(
            "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'module_sources'",
            [],
            |row| row.get(0),
        )
        .optional()?;

    let needs_table_rebuild = table_ddl
        .as_deref()
        .is_some_and(|ddl| !ddl.contains("ebible_catalog"));

    if needs_table_rebuild {
        conn.execute_batch("PRAGMA foreign_keys = OFF;")?;
        let rebuild_result: CoreResult<()> = (|| {
            let tx = conn.transaction()?;
            tx.execute_batch(
                r#"
                CREATE TABLE module_sources_v8 (
                    id              TEXT PRIMARY KEY,
                    name            TEXT NOT NULL,
                    url             TEXT NOT NULL UNIQUE,
                    source_format   TEXT NOT NULL DEFAULT 'sela_v1' CHECK (source_format IN (
                                        'sela_v1', 'mybible_registry', 'ebible_catalog'
                                    )),
                    enabled         INTEGER NOT NULL DEFAULT 1,
                    last_synced_at  TEXT,
                    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
                );
                INSERT INTO module_sources_v8 (
                    id, name, url, source_format, enabled, last_synced_at, created_at
                )
                SELECT id, name, url, source_format, enabled, last_synced_at, created_at
                FROM module_sources;
                DROP TABLE module_sources;
                ALTER TABLE module_sources_v8 RENAME TO module_sources;
                "#,
            )?;
            tx.commit()?;
            Ok(())
        })();
        let fk_restore = conn.execute_batch("PRAGMA foreign_keys = ON;");
        rebuild_result?;
        fk_restore?;
    }

    let tx = conn.transaction()?;
    tx.execute(
        r#"
        UPDATE module_sources
        SET name = ?1,
            url = ?2,
            source_format = ?3
        WHERE id = ?4
          AND url = ?5
        "#,
        params![
            crate::registry::DEFAULT_PUBLIC_SOURCE_NAME,
            crate::registry::DEFAULT_PUBLIC_SOURCE_URL,
            crate::registry::DEFAULT_PUBLIC_SOURCE_FORMAT,
            crate::registry::DEFAULT_PUBLIC_SOURCE_ID,
            crate::registry::LEGACY_PLACEHOLDER_SOURCE_URL,
        ],
    )?;
    crate::registry::ensure_default_module_source(&tx)?;
    tx.execute_batch("PRAGMA user_version = 8;")?;
    tx.commit()?;
    Ok(())
}

fn migrate_to_v10(conn: &mut Connection) -> CoreResult<()> {
    let mut highlight_columns = Vec::new();
    {
        let mut stmt = conn.prepare("PRAGMA table_info(highlights)")?;
        let rows = stmt.query_map([], |row| row.get::<_, String>(1))?;
        for col in rows {
            highlight_columns.push(col?.to_ascii_lowercase());
        }
    }

    let highlights_exists = !highlight_columns.is_empty();
    let has_legacy_category = highlight_columns.iter().any(|c| c == "category");
    let has_category_id = highlight_columns.iter().any(|c| c == "category_id");

    conn.execute_batch("PRAGMA foreign_keys = OFF;")?;
    let migration_result: CoreResult<()> = (|| {
        let tx = conn.transaction()?;
        tx.execute_batch(MIGRATION_V10_BASE_SQL)?;

        if !highlights_exists {
            tx.execute_batch(HIGHLIGHTS_V10_CREATE_SQL)?;
        } else if has_legacy_category && !has_category_id {
            // Preservar cualquier categoría heredada (ej. 'otro' o valores previos personalizados)
            // insertándola en `highlight_categories` antes de reconstruir `highlights` con FK.
            let mut legacy_cats: Vec<(String, String)> = Vec::new();
            {
                let mut stmt = tx.prepare(
                    r#"
                    SELECT
                        CASE WHEN trim(COALESCE(category, '')) = ''
                             THEN 'promesa'
                             ELSE lower(trim(category))
                        END AS cat_id,
                        COALESCE(NULLIF(trim(color_hex), ''), '#9CA3AF') AS cat_color
                    FROM highlights
                    GROUP BY cat_id
                    "#,
                )?;
                let rows = stmt.query_map([], |row| {
                    let cat_id: String = row.get(0)?;
                    let cat_color: String = row.get(1)?;
                    Ok((cat_id, cat_color))
                })?;
                for row in rows {
                    legacy_cats.push(row?);
                }
            }

            for (sort_idx, (cat_id, cat_color)) in (100_i32..).zip(legacy_cats) {
                let display_name = legacy_category_display_name(&cat_id);
                tx.execute(
                    r#"
                    INSERT OR IGNORE INTO highlight_categories (id, name, color_hex, sort_order, is_default)
                    VALUES (?1, ?2, ?3, ?4, 0)
                    "#,
                    params![cat_id, display_name, cat_color, sort_idx],
                )?;
            }

            tx.execute_batch(
                r#"
                CREATE TABLE highlights_v10 (
                    id              INTEGER PRIMARY KEY AUTOINCREMENT,
                    book_number     INTEGER NOT NULL,
                    chapter         INTEGER NOT NULL,
                    verse           INTEGER NOT NULL,
                    category_id     TEXT NOT NULL REFERENCES highlight_categories(id) ON DELETE RESTRICT,
                    color_hex       TEXT NOT NULL,
                    short_note      TEXT,
                    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
                    updated_at      TEXT NOT NULL DEFAULT (datetime('now')),
                    UNIQUE(book_number, chapter, verse)
                );

                INSERT INTO highlights_v10 (
                    id, book_number, chapter, verse, category_id, color_hex, short_note, created_at, updated_at
                )
                SELECT
                    id,
                    book_number,
                    chapter,
                    verse,
                    CASE WHEN trim(COALESCE(category, '')) = ''
                         THEN 'promesa'
                         ELSE lower(trim(category))
                    END,
                    color_hex,
                    short_note,
                    created_at,
                    updated_at
                FROM highlights;

                DROP TABLE highlights;
                ALTER TABLE highlights_v10 RENAME TO highlights;

                CREATE INDEX IF NOT EXISTS idx_highlights_ref ON highlights(book_number, chapter, verse);
                CREATE INDEX IF NOT EXISTS idx_highlights_cat ON highlights(category_id);
                "#,
            )?;
        } else {
            tx.execute_batch(
                r#"
                CREATE INDEX IF NOT EXISTS idx_highlights_ref ON highlights(book_number, chapter, verse);
                CREATE INDEX IF NOT EXISTS idx_highlights_cat ON highlights(category_id);
                "#,
            )?;
        }

        tx.execute_batch("PRAGMA user_version = 10;")?;

        // Con foreign_keys = OFF hay que verificar la integridad antes de confirmar.
        let violations: i64 = {
            let mut stmt = tx.prepare("PRAGMA foreign_key_check")?;
            let mut rows = stmt.query([])?;
            let mut count = 0i64;
            while rows.next()?.is_some() {
                count += 1;
            }
            count
        };
        if violations > 0 {
            // `tx` se descarta sin commit => rollback automático.
            return Err(CoreError::InvalidInput(format!(
                "Migración v10 abortada: {violations} violación(es) de clave foránea"
            )));
        }

        tx.commit()?;
        Ok(())
    })();

    let fk_restore = conn.execute_batch("PRAGMA foreign_keys = ON;");
    migration_result?;
    fk_restore?;
    Ok(())
}

fn legacy_category_display_name(cat_id: &str) -> String {
    match cat_id {
        "otro" => "Otro".to_string(),
        other => {
            let mut chars = other.chars();
            match chars.next() {
                Some(first) => {
                    let mut label: String = first.to_uppercase().collect();
                    label.push_str(chars.as_str());
                    label
                }
                None => "Otro".to_string(),
            }
        }
    }
}

/// Inserta o actualiza un módulo instalado en la tabla `modules`.
pub fn insert_or_update_module(conn: &Connection, record: &NewModuleRecord<'_>) -> CoreResult<()> {
    let is_indexed_int: i32 = i32::from(record.is_indexed);
    conn.execute(
        r#"
        INSERT INTO modules (
            id, module_type, title, short_name, language,
            author, source_id, file_path, file_hash, is_indexed
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
        ON CONFLICT(id) DO UPDATE SET
            module_type = excluded.module_type,
            title       = excluded.title,
            short_name  = excluded.short_name,
            language    = excluded.language,
            author      = excluded.author,
            source_id   = excluded.source_id,
            file_path   = excluded.file_path,
            file_hash   = excluded.file_hash,
            is_indexed  = excluded.is_indexed,
            updated_at  = datetime('now')
        "#,
        params![
            record.id,
            record.module_type,
            record.title,
            record.short_name,
            record.language,
            record.author,
            record.source_id,
            record.file_path,
            record.file_hash,
            is_indexed_int,
        ],
    )?;
    Ok(())
}

/// Lista los módulos registrados, filtrando opcionalmente por `module_type`.
pub fn list_modules(
    conn: &Connection,
    module_type: Option<&str>,
) -> CoreResult<Vec<ModuleSummary>> {
    let filter = module_type.map(str::trim).filter(|s| !s.is_empty());

    let mut modules = Vec::new();
    if let Some(mtype) = filter {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, module_type, title, short_name, language, is_indexed
            FROM modules
            WHERE module_type = ?1
            ORDER BY short_name COLLATE NOCASE ASC, title COLLATE NOCASE ASC
            "#,
        )?;
        let rows = stmt.query_map(params![mtype], map_module_summary_row)?;
        for row in rows {
            modules.push(row?);
        }
    } else {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, module_type, title, short_name, language, is_indexed
            FROM modules
            ORDER BY module_type ASC, short_name COLLATE NOCASE ASC, title COLLATE NOCASE ASC
            "#,
        )?;
        let rows = stmt.query_map([], map_module_summary_row)?;
        for row in rows {
            modules.push(row?);
        }
    }

    Ok(modules)
}

/// Busca un módulo por su `id`.
pub fn get_module_by_id(conn: &Connection, module_id: &str) -> CoreResult<Option<StoredModule>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, module_type, title, short_name, language,
               author, source_id, file_path, file_hash, is_indexed
        FROM modules
        WHERE id = ?1
        "#,
    )?;
    let module = stmt
        .query_row(params![module_id], map_stored_module_row)
        .optional()?;
    Ok(module)
}

/// Busca un módulo por su hash SHA-256 (útil para evitar duplicados al reimportar).
pub fn get_module_by_hash(conn: &Connection, file_hash: &str) -> CoreResult<Option<StoredModule>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, module_type, title, short_name, language,
               author, source_id, file_path, file_hash, is_indexed
        FROM modules
        WHERE file_hash = ?1
        LIMIT 1
        "#,
    )?;
    let module = stmt
        .query_row(params![file_hash], map_stored_module_row)
        .optional()?;
    Ok(module)
}

/// Actualiza la marca `is_indexed` de un módulo registrado en `modules`.
pub fn set_module_indexed(conn: &Connection, module_id: &str, is_indexed: bool) -> CoreResult<()> {
    let flag: i32 = i32::from(is_indexed);
    conn.execute(
        r#"
        UPDATE modules
        SET is_indexed = ?1,
            updated_at = datetime('now')
        WHERE id = ?2
        "#,
        params![flag, module_id],
    )?;
    Ok(())
}

/// Obtiene los subrayados de un capítulo indexados por número de versículo.
pub fn get_chapter_highlights(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
) -> CoreResult<HashMap<i32, HighlightBadge>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT h.verse, h.category_id, COALESCE(NULLIF(h.color_hex, ''), hc.color_hex)
        FROM highlights h
        JOIN highlight_categories hc ON hc.id = h.category_id
        WHERE h.book_number = ?1 AND h.chapter = ?2
        "#,
    )?;
    let rows = stmt.query_map(params![book_number, chapter], |row| {
        let verse: i32 = row.get(0)?;
        let category: String = row.get(1)?;
        let color_hex: String = row.get(2)?;
        Ok((verse, HighlightBadge { category, color_hex }))
    })?;

    let mut highlights = HashMap::new();
    for row in rows {
        let (verse, badge) = row?;
        highlights.insert(verse, badge);
    }
    Ok(highlights)
}

fn map_module_summary_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<ModuleSummary> {
    let is_indexed: i64 = row.get(5)?;
    Ok(ModuleSummary {
        id: row.get(0)?,
        module_type: row.get(1)?,
        title: row.get(2)?,
        short_name: row.get(3)?,
        language: row.get(4)?,
        is_indexed: is_indexed != 0,
    })
}

fn map_stored_module_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<StoredModule> {
    let is_indexed: i64 = row.get(9)?;
    Ok(StoredModule {
        id: row.get(0)?,
        module_type: row.get(1)?,
        title: row.get(2)?,
        short_name: row.get(3)?,
        language: row.get(4)?,
        author: row.get(5)?,
        source_id: row.get(6)?,
        file_path: row.get(7)?,
        file_hash: row.get(8)?,
        is_indexed: is_indexed != 0,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::CoreError;
    use tempfile::tempdir;

    #[test]
    fn open_user_db_enables_wal_foreign_keys_and_migrates_v1_idempotently() {
        let dir = tempdir().unwrap();
        let db_path = dir.path().join("user_data.sqlite3");

        let conn = open_user_db(&db_path).unwrap();

        let journal_mode: String = conn
            .query_row("PRAGMA journal_mode", [], |r| r.get(0))
            .unwrap();
        assert_eq!(journal_mode.to_ascii_lowercase(), "wal");

        let foreign_keys: i32 = conn
            .query_row("PRAGMA foreign_keys", [], |r| r.get(0))
            .unwrap();
        assert_eq!(foreign_keys, 1);

        let busy_timeout: i32 = conn
            .query_row("PRAGMA busy_timeout", [], |r| r.get(0))
            .unwrap();
        assert_eq!(busy_timeout, 5000);

        let user_version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(user_version, CURRENT_SCHEMA_VERSION);

        for table in [
            "module_sources",
            "modules",
            "highlight_categories",
            "highlights",
            "favorite_verses",
            "global_fts",
            "notes_index",
            "note_backlinks",
            "document_chunks",
            "sabbath_school_quarterlies",
            "preaching_history",
            "app_settings",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                    params![table],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(exists, 1, "falta tabla esperada: {table}");
        }

        for index in [
            "idx_highlights_ref",
            "idx_highlights_cat",
            "idx_favorites_ref",
            "idx_backlinks_ref",
            "idx_backlinks_note",
            "idx_doc_chunks_mod",
            "idx_doc_chunks_egw",
            "idx_preaching_note",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    params![index],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(exists, 1, "falta índice esperado: {index}");
        }

        drop(conn);

        // Segunda apertura debe ser completamente idempotente.
        let conn2 = open_user_db(&db_path).unwrap();
        let user_version_2: i32 = conn2
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(user_version_2, CURRENT_SCHEMA_VERSION);
    }

    #[test]
    fn module_crud_and_filtering_work_with_parameterized_queries() {
        let conn = open_in_memory_user_db().unwrap();

        insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "rv1909",
                module_type: "bible",
                title: "Reina-Valera 1909",
                short_name: "RV1909",
                language: "es",
                author: None,
                source_id: None,
                file_path: "bibles/rv1909.SQLite3",
                file_hash: "aaaa1111",
                is_indexed: false,
            },
        )
        .unwrap();

        insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "cba_es",
                module_type: "commentary",
                title: "Comentario Bíblico Adventista",
                short_name: "CBA",
                language: "es",
                author: Some("Asociación General"),
                source_id: None,
                file_path: "commentaries/cba_es.commentaries.SQLite3",
                file_hash: "bbbb2222",
                is_indexed: true,
            },
        )
        .unwrap();

        let all = list_modules(&conn, None).unwrap();
        assert_eq!(all.len(), 2);

        let bibles = list_modules(&conn, Some("bible")).unwrap();
        assert_eq!(bibles.len(), 1);
        assert_eq!(bibles[0].id, "rv1909");
        assert!(!bibles[0].is_indexed);

        let comms = list_modules(&conn, Some("commentary")).unwrap();
        assert_eq!(comms.len(), 1);
        assert_eq!(comms[0].id, "cba_es");
        assert!(comms[0].is_indexed);

        let stored = get_module_by_id(&conn, "cba_es").unwrap().unwrap();
        assert_eq!(stored.author.as_deref(), Some("Asociación General"));
        assert_eq!(stored.file_hash, "bbbb2222");

        let by_hash = get_module_by_hash(&conn, "aaaa1111").unwrap().unwrap();
        assert_eq!(by_hash.id, "rv1909");
    }

    #[test]
    fn chapter_highlights_returns_matching_verses_only() {
        let conn = open_in_memory_user_db().unwrap();

        conn.execute(
            r#"
            INSERT INTO highlights (book_number, chapter, verse, category_id, color_hex, short_note)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![500, 3, 16, "promesa", "#EAB308", "Amor de Dios"],
        )
        .unwrap();
        conn.execute(
            r#"
            INSERT INTO highlights (book_number, chapter, verse, category_id, color_hex, short_note)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![500, 3, 17, "doctrina", "#3B82F6", None::<String>],
        )
        .unwrap();
        conn.execute(
            r#"
            INSERT INTO highlights (book_number, chapter, verse, category_id, color_hex, short_note)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![500, 4, 1, "investigar", "#FB7185", None::<String>],
        )
        .unwrap();

        let map = get_chapter_highlights(&conn, 500, 3).unwrap();
        assert_eq!(map.len(), 2);
        assert_eq!(map.get(&16).unwrap().category, "promesa");
        assert_eq!(map.get(&16).unwrap().color_hex, "#EAB308");
        assert_eq!(map.get(&17).unwrap().category, "doctrina");
        assert!(!map.contains_key(&1));
    }

    #[test]
    fn enforces_check_constraint_on_invalid_module_type() {
        let conn = open_in_memory_user_db().unwrap();
        let err = insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "bad",
                module_type: "unknown_type",
                title: "Bad",
                short_name: "BAD",
                language: "es",
                author: None,
                source_id: None,
                file_path: "bibles/bad.SQLite3",
                file_hash: "0000",
                is_indexed: false,
            },
        );
        assert!(matches!(err, Err(CoreError::Database(_))));
    }

    #[test]
    fn migration_v4_enforces_note_backlinks_cascade_and_note_type_check() {
        let mut conn = open_in_memory_user_db().unwrap();

        // Ejecutar migrate_user_db nuevamente debe ser idempotente en CURRENT_SCHEMA_VERSION.
        migrate_user_db(&mut conn).unwrap();
        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        // Validar CHECK en note_type.
        let bad_type = conn.execute(
            r#"
            INSERT INTO notes_index (id, file_path, title, note_type, tags_json, file_mtime)
            VALUES ('n_bad', 'bad.md', 'Mal tipo', 'invalid', '[]', 100)
            "#,
            [],
        );
        assert!(bad_type.is_err());

        // Insertar nota válida y backlinks asociados.
        conn.execute(
            r#"
            INSERT INTO notes_index (id, file_path, title, note_type, tags_json, file_mtime)
            VALUES ('n1', 'sermon_gracia.md', 'Sermón de Gracia', 'sermon', '["gracia"]', 1700000000)
            "#,
            [],
        )
        .unwrap();

        conn.execute(
            r#"
            INSERT INTO note_backlinks (note_id, book_number, chapter, verse_start, verse_end, excerpt)
            VALUES ('n1', 500, 3, 16, 18, 'Porque de tal manera amó Dios al mundo...')
            "#,
            [],
        )
        .unwrap();

        let count_before: i64 = conn
            .query_row(
                "SELECT count(*) FROM note_backlinks WHERE note_id = 'n1'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_before, 1);

        // Borrar la nota debe eliminar en cascada sus note_backlinks.
        conn.execute("DELETE FROM notes_index WHERE id = 'n1'", [])
            .unwrap();

        let count_after: i64 = conn
            .query_row(
                "SELECT count(*) FROM note_backlinks WHERE note_id = 'n1'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_after, 0);
    }

    #[test]
    fn migration_v5_creates_document_chunks_and_enforces_cascade_on_module_delete() {
        let mut conn = open_in_memory_user_db().unwrap();

        migrate_user_db(&mut conn).unwrap();
        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "egw_cs_es",
                module_type: "epub",
                title: "El Conflicto de los Siglos",
                short_name: "CS",
                language: "es",
                author: Some("Elena G. de White"),
                source_id: None,
                file_path: "books/egw_cs_es.epub",
                file_hash: "cccc3333",
                is_indexed: true,
            },
        )
        .unwrap();

        conn.execute(
            r#"
            INSERT INTO document_chunks (module_id, locator, locator_label, egw_ref_code, plain_text)
            VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params![
                "egw_cs_es",
                "chapter=24",
                "Cap. 24",
                "CS 423.1",
                "Texto del santuario {CS 423.1}"
            ],
        )
        .unwrap();

        let count_before: i64 = conn
            .query_row(
                "SELECT count(*) FROM document_chunks WHERE module_id = ?1",
                params!["egw_cs_es"],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_before, 1);

        // Eliminar el módulo debe borrar en cascada sus document_chunks.
        conn.execute("DELETE FROM modules WHERE id = ?1", params!["egw_cs_es"])
            .unwrap();

        let count_after: i64 = conn
            .query_row(
                "SELECT count(*) FROM document_chunks WHERE module_id = ?1",
                params!["egw_cs_es"],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_after, 0);
    }

    #[test]
    fn migration_v6_creates_sabbath_school_quarterlies_table_with_unique_local_dir() {
        let mut conn = open_in_memory_user_db().unwrap();

        migrate_user_db(&mut conn).unwrap();
        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        conn.execute(
            r#"
            INSERT INTO sabbath_school_quarterlies (
                id, language, title, description, human_date, cover_url, local_dir
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
            "#,
            params![
                "es/2026-04",
                "es",
                "El libro de Daniel",
                Some("Estudio profético"),
                "Octubre · Noviembre · Diciembre 2026",
                Some("https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png"),
                "es/2026-04",
            ],
        )
        .unwrap();

        // `local_dir` debe ser UNIQUE según docs/specs/db_schema.sql.
        let dup = conn.execute(
            r#"
            INSERT INTO sabbath_school_quarterlies (
                id, language, title, human_date, local_dir
            ) VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params![
                "es/2026-04-dup",
                "es",
                "Duplicado",
                "Q4 2026",
                "es/2026-04",
            ],
        );
        assert!(dup.is_err());

        let (title, downloaded_at): (String, String) = conn
            .query_row(
                "SELECT title, downloaded_at FROM sabbath_school_quarterlies WHERE id = ?1",
                params!["es/2026-04"],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(title, "El libro de Daniel");
        assert!(!downloaded_at.trim().is_empty());
    }

    #[test]
    fn migration_v7_creates_preaching_history_with_cascade_delete() {
        let mut conn = open_in_memory_user_db().unwrap();

        migrate_user_db(&mut conn).unwrap();
        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        // Insertar un registro con note_id inexistente debe fallar por clave foránea.
        let orphan_insert = conn.execute(
            r#"
            INSERT INTO preaching_history (note_id, preached_date, location, audience_notes, duration_mins)
            VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params!["missing_note", "2026-11-29", "Iglesia Central", None::<String>, Some(35)],
        );
        assert!(orphan_insert.is_err());

        // Insertar una nota válida y registros de predicación asociados.
        conn.execute(
            r#"
            INSERT INTO notes_index (id, file_path, title, note_type, tags_json, file_mtime)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![
                "sermon_1",
                "sermon_esperanza.md",
                "Sermón de Esperanza",
                "sermon",
                "[\"esperanza\"]",
                1700000000
            ],
        )
        .unwrap();

        conn.execute(
            r#"
            INSERT INTO preaching_history (note_id, preached_date, location, audience_notes, duration_mins)
            VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params![
                "sermon_1",
                "2026-11-28",
                "Iglesia Central",
                Some("Culto divino con recepción muy positiva"),
                Some(40)
            ],
        )
        .unwrap();

        let count_before: i64 = conn
            .query_row(
                "SELECT count(*) FROM preaching_history WHERE note_id = ?1",
                params!["sermon_1"],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_before, 1);

        // Eliminar la nota debe borrar en cascada su historial de predicación.
        conn.execute("DELETE FROM notes_index WHERE id = ?1", params!["sermon_1"])
            .unwrap();

        let count_after: i64 = conn
            .query_row(
                "SELECT count(*) FROM preaching_history WHERE note_id = ?1",
                params!["sermon_1"],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(count_after, 0);
    }

    #[test]
    fn migration_v8_upgrades_legacy_placeholder_and_seeds_public_sources() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(PRAGMAS_SQL).unwrap();

        // Simular una base real en v7 con el CHECK antiguo (sin 'ebible_catalog') y el placeholder viejo.
        conn.execute_batch(
            r#"
            CREATE TABLE module_sources (
                id              TEXT PRIMARY KEY,
                name            TEXT NOT NULL,
                url             TEXT NOT NULL UNIQUE,
                source_format   TEXT NOT NULL DEFAULT 'sela_v1' CHECK (source_format IN (
                                    'sela_v1', 'mybible_registry'
                                )),
                enabled         INTEGER NOT NULL DEFAULT 1,
                last_synced_at  TEXT,
                created_at      TEXT NOT NULL DEFAULT (datetime('now'))
            );
            CREATE TABLE modules (
                id              TEXT PRIMARY KEY,
                module_type     TEXT NOT NULL CHECK (module_type IN (
                                    'bible', 'commentary', 'dictionary', 'pdf', 'epub'
                                )),
                title           TEXT NOT NULL,
                short_name      TEXT NOT NULL,
                language        TEXT NOT NULL DEFAULT 'es',
                author          TEXT,
                source_id       TEXT REFERENCES module_sources(id) ON DELETE SET NULL,
                file_path       TEXT NOT NULL UNIQUE,
                file_hash       TEXT NOT NULL,
                is_indexed      INTEGER NOT NULL DEFAULT 0,
                created_at      TEXT NOT NULL DEFAULT (datetime('now')),
                updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
            );
            INSERT INTO module_sources (id, name, url, source_format, enabled) VALUES
                ('official_public', 'Catálogo Público de Sela (Dominio Público)', 'https://sela-project.github.io/sela-catalog/registry.json', 'sela_v1', 1),
                ('custom_user', 'Mi Repo Propio', 'https://custom.example.org/registry.json', 'mybible_registry', 1);
            INSERT INTO modules (id, module_type, title, short_name, language, source_id, file_path, file_hash, is_indexed)
            VALUES ('rv1909', 'bible', 'RV1909', 'RV1909', 'es', 'official_public', 'bibles/rv1909.SQLite3', 'abc123', 1);
            PRAGMA user_version = 7;
            "#,
        )
        .unwrap();

        migrate_user_db(&mut conn).unwrap();

        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        // Verificar integridad de claves foráneas tras reconstrucción de tabla.
        let mut fk_stmt = conn.prepare("PRAGMA foreign_key_check").unwrap();
        let fk_violations: Vec<String> = fk_stmt
            .query_map([], |r| r.get::<_, String>(0))
            .unwrap()
            .map(|r| r.unwrap())
            .collect();
        assert!(fk_violations.is_empty());

        let sources = crate::registry::list_module_sources_in_conn(&conn).unwrap();
        assert_eq!(sources.len(), 4);
        assert_eq!(sources[0].id, crate::registry::DEFAULT_PUBLIC_SOURCE_ID);
        assert_eq!(sources[0].name, crate::registry::DEFAULT_PUBLIC_SOURCE_NAME);
        assert_eq!(sources[0].url, crate::registry::DEFAULT_PUBLIC_SOURCE_URL);
        assert_eq!(
            sources[0].source_format,
            crate::registry::DEFAULT_PUBLIC_SOURCE_FORMAT
        );
        assert_eq!(sources[1].id, "public_tkju_mybible");
        assert_eq!(sources[2].id, "public_pearl_mybible");
        assert_eq!(sources[3].id, "custom_user");
        assert_eq!(sources[3].url, "https://custom.example.org/registry.json");

        // El módulo existente debe conservar su source_id intacto.
        let mod_source: Option<String> = conn
            .query_row(
                "SELECT source_id FROM modules WHERE id = 'rv1909'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(mod_source.as_deref(), Some("official_public"));

        // Verificar también que si official_public tenía una URL personalizada, v8 no la pisa.
        let mut conn2 = Connection::open_in_memory().unwrap();
        conn2.execute_batch(PRAGMAS_SQL).unwrap();
        conn2
            .execute_batch(
                r#"
                CREATE TABLE module_sources (
                    id              TEXT PRIMARY KEY,
                    name            TEXT NOT NULL,
                    url             TEXT NOT NULL UNIQUE,
                    source_format   TEXT NOT NULL DEFAULT 'sela_v1' CHECK (source_format IN (
                                        'sela_v1', 'mybible_registry'
                                    )),
                    enabled         INTEGER NOT NULL DEFAULT 1,
                    last_synced_at  TEXT,
                    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
                );
                INSERT INTO module_sources (id, name, url, source_format, enabled) VALUES
                    ('official_public', 'Custom Mirror', 'https://mirror.local/custom.json', 'sela_v1', 1);
                PRAGMA user_version = 7;
                "#,
            )
            .unwrap();

        migrate_user_db(&mut conn2).unwrap();
        let sources2 = crate::registry::list_module_sources_in_conn(&conn2).unwrap();
        assert_eq!(sources2.len(), 3);
        assert_eq!(sources2[0].url, "https://mirror.local/custom.json");
        assert_eq!(sources2[0].source_format, "sela_v1");
        assert_eq!(sources2[1].id, "public_tkju_mybible");
        assert_eq!(sources2[2].id, "public_pearl_mybible");
    }

    #[test]
    fn migration_v9_creates_app_settings_table_idempotently() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(PRAGMAS_SQL).unwrap();

        // Simular una base existente en v8 (sin la tabla app_settings).
        conn.execute_batch("PRAGMA user_version = 8;").unwrap();

        migrate_user_db(&mut conn).unwrap();

        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        let table_exists: i64 = conn
            .query_row(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'app_settings'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(table_exists, 1);

        // Insertar un ajuste y comprobar que `updated_at` se completa automáticamente.
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params!["ui.theme_mode", "\"dark\""],
        )
        .unwrap();

        let (stored_value, updated_at): (String, String) = conn
            .query_row(
                "SELECT value_json, updated_at FROM app_settings WHERE key = ?1",
                params!["ui.theme_mode"],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(stored_value, "\"dark\"");
        assert!(!updated_at.trim().is_empty());

        // Ejecutar migrate_user_db de nuevo debe ser idempotente y preservar datos existentes.
        migrate_user_db(&mut conn).unwrap();

        let version_after: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version_after, CURRENT_SCHEMA_VERSION);

        let preserved: String = conn
            .query_row(
                "SELECT value_json FROM app_settings WHERE key = ?1",
                params!["ui.theme_mode"],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(preserved, "\"dark\"");
    }

    #[test]
    fn migration_v10_rolls_back_on_foreign_key_violation() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(PRAGMAS_SQL).unwrap();
        conn.execute_batch(
            r#"
            PRAGMA foreign_keys = OFF;
            CREATE TABLE fk_parent (id INTEGER PRIMARY KEY);
            CREATE TABLE fk_child (
                id INTEGER PRIMARY KEY,
                parent_id INTEGER NOT NULL REFERENCES fk_parent(id)
            );
            INSERT INTO fk_child (id, parent_id) VALUES (1, 999);
            PRAGMA foreign_keys = ON;
            PRAGMA user_version = 9;
            "#,
        )
        .unwrap();

        let result = migrate_to_v10(&mut conn);
        assert!(matches!(result, Err(CoreError::InvalidInput(_))));

        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, 9);
        let cats: i64 = conn
            .query_row(
                "SELECT count(*) FROM sqlite_master WHERE name = 'highlight_categories'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(cats, 0);
        let fk: i64 = conn
            .query_row("PRAGMA foreign_keys", [], |r| r.get(0))
            .unwrap();
        assert_eq!(fk, 1);
    }

    #[test]
    fn migration_v10_migrates_legacy_highlights_and_creates_categories_and_favorites() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(PRAGMAS_SQL).unwrap();

        // Simular una base real de v1.0 (esquema v9) con tabla highlights antigua y datos previos.
        conn.execute_batch(
            r#"
            CREATE TABLE highlights (
                id              INTEGER PRIMARY KEY AUTOINCREMENT,
                book_number     INTEGER NOT NULL,
                chapter         INTEGER NOT NULL,
                verse           INTEGER NOT NULL,
                category        TEXT NOT NULL CHECK (category IN (
                                    'promesa', 'profecia', 'doctrina', 'aplicacion', 'investigar', 'otro'
                                )),
                color_hex       TEXT NOT NULL,
                short_note      TEXT,
                created_at      TEXT NOT NULL DEFAULT (datetime('now')),
                updated_at      TEXT NOT NULL DEFAULT (datetime('now')),
                UNIQUE(book_number, chapter, verse)
            );
            CREATE INDEX idx_highlights_ref ON highlights(book_number, chapter, verse);
            CREATE INDEX idx_highlights_cat ON highlights(category);

            INSERT INTO highlights (book_number, chapter, verse, category, color_hex, short_note, created_at, updated_at)
            VALUES
                (500, 3, 16, 'promesa', '#4ADE80', 'Verso central', '2026-01-01 10:00:00', '2026-01-01 10:00:00'),
                (340, 8, 14, 'profecia', '#FBBF24', '2300 tardes y mañanas', '2026-01-02 10:00:00', '2026-01-02 10:00:00'),
                (230, 23, 1, 'otro', '#9CA3AF', 'Salmo favorito', '2026-01-03 10:00:00', '2026-01-03 10:00:00');
            PRAGMA user_version = 9;
            "#,
        )
        .unwrap();

        migrate_user_db(&mut conn).unwrap();

        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);

        // Verificar integridad de claves foráneas tras reconstrucción.
        let fk_violations: Vec<String> = {
            let mut fk_stmt = conn.prepare("PRAGMA foreign_key_check").unwrap();
            fk_stmt
                .query_map([], |r| r.get::<_, String>(0))
                .unwrap()
                .map(|r| r.unwrap())
                .collect()
        };
        assert!(fk_violations.is_empty());

        // Verificar que las 5 categorías iniciales existen con is_default = 1 y la heredada 'otro' se preservó.
        let default_count: i64 = conn
            .query_row(
                "SELECT count(*) FROM highlight_categories WHERE is_default = 1",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(default_count, 5);

        let otro_name: String = conn
            .query_row(
                "SELECT name FROM highlight_categories WHERE id = 'otro' AND is_default = 0",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(otro_name, "Otro");

        // Verificar que los 3 subrayados previos sobrevivieron intactos en `category_id`.
        let rows: Vec<(i32, i32, i32, String, String, Option<String>)> = {
            let mut stmt = conn
                .prepare(
                    "SELECT book_number, chapter, verse, category_id, color_hex, short_note FROM highlights ORDER BY id ASC",
                )
                .unwrap();
            stmt.query_map([], |r| {
                Ok((
                    r.get(0)?,
                    r.get(1)?,
                    r.get(2)?,
                    r.get(3)?,
                    r.get(4)?,
                    r.get(5)?,
                ))
            })
            .unwrap()
            .map(|r| r.unwrap())
            .collect()
        };
        assert_eq!(rows.len(), 3);
        assert_eq!(rows[0], (500, 3, 16, "promesa".to_string(), "#4ADE80".to_string(), Some("Verso central".to_string())));
        assert_eq!(rows[1], (340, 8, 14, "profecia".to_string(), "#FBBF24".to_string(), Some("2300 tardes y mañanas".to_string())));
        assert_eq!(rows[2], (230, 23, 1, "otro".to_string(), "#9CA3AF".to_string(), Some("Salmo favorito".to_string())));

        // Verificar restricción FK ON DELETE RESTRICT en highlights.category_id.
        let bad_insert = conn.execute(
            "INSERT INTO highlights (book_number, chapter, verse, category_id, color_hex) VALUES (10, 1, 1, 'no_existe', '#FFFFFF')",
            [],
        );
        assert!(bad_insert.is_err());

        let restricted_delete =
            conn.execute("DELETE FROM highlight_categories WHERE id = 'promesa'", []);
        assert!(restricted_delete.is_err());

        // Verificar tabla favorite_verses y UNIQUE(book_number, chapter, verse).
        conn.execute(
            "INSERT INTO favorite_verses (book_number, chapter, verse, short_note) VALUES (500, 3, 16, 'Favorito')",
            [],
        )
        .unwrap();
        let dup_fav = conn.execute(
            "INSERT INTO favorite_verses (book_number, chapter, verse) VALUES (500, 3, 16)",
            [],
        );
        assert!(dup_fav.is_err());

        // Idempotencia al volver a migrar.
        migrate_user_db(&mut conn).unwrap();
        let count_after: i64 = conn
            .query_row("SELECT count(*) FROM highlights", [], |r| r.get(0))
            .unwrap();
        assert_eq!(count_after, 3);
    }

    #[test]
    fn migrate_from_v10_normalizes_legacy_public_source_names() {
        let mut conn = open_in_memory_user_db().unwrap();

        // Simular una base existente en v10 con los nombres legados previos a v1.1.0
        // y una fuente personalizada del usuario que no debe alterarse.
        conn.execute(
            "UPDATE module_sources SET name = 'TKJU — Timeless King James Update (MyBible)' WHERE id = 'public_tkju_mybible'",
            [],
        )
        .unwrap();
        conn.execute(
            "UPDATE module_sources SET name = 'Pearl Bible NT (MyBible)' WHERE id = 'public_pearl_mybible'",
            [],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO module_sources (id, name, url, source_format, enabled) VALUES ('custom_user_src', 'Mi Fuente (MyBible)', 'https://example.org/registry.json', 'mybible_registry', 1)",
            [],
        )
        .unwrap();
        conn.execute_batch("PRAGMA user_version = 10;").unwrap();

        migrate_user_db(&mut conn).unwrap();

        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(version, CURRENT_SCHEMA_VERSION);
        assert_eq!(version, 11);

        let tkju_name: String = conn
            .query_row(
                "SELECT name FROM module_sources WHERE id = 'public_tkju_mybible'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(tkju_name, "TKJU — Timeless King James Update");

        let pearl_name: String = conn
            .query_row(
                "SELECT name FROM module_sources WHERE id = 'public_pearl_mybible'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(pearl_name, "Pearl Bible NT");

        let custom_name: String = conn
            .query_row(
                "SELECT name FROM module_sources WHERE id = 'custom_user_src'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(custom_name, "Mi Fuente (MyBible)");
    }
}
