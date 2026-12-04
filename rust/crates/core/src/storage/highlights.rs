use std::collections::{HashMap, HashSet};
use std::path::PathBuf;

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use tracing::{debug, warn};
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::modules::mybible::{clean_mybible_text, resolve_module_path, with_cached_mybible_conn};
use crate::parser::canonical_book_name;
use crate::state::AppState;
use crate::storage::user_db::{get_module_by_id, list_modules as list_stored_modules};

/// Categorías semánticas iniciales precargadas en `highlight_categories`.
pub const VALID_HIGHLIGHT_CATEGORIES: &[&str] = &[
    "promesa",
    "profecia",
    "doctrina",
    "aplicacion",
    "investigar",
];

const MAX_CATEGORY_NAME_LEN: usize = 80;
const MAX_CATEGORY_ID_LEN: usize = 64;

/// Categoría de resaltado (predefinida o personalizada) persistida en `highlight_categories`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HighlightCategory {
    pub id: String,
    pub name: String,
    pub color_hex: String,
    pub sort_order: i32,
    pub is_default: bool,
}

/// Registro completo de un subrayado semántico persistido en `highlights`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HighlightRecord {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub category: String,
    pub color_hex: String,
    pub short_note: Option<String>,
}

/// Versículo guardado (favorito y/o resaltado) con referencia legible y texto bíblico resuelto.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SavedVerseItem {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub reference_label: String,
    pub verse_text: String,
    pub is_favorite: bool,
    pub category_id: Option<String>,
    pub category_name: Option<String>,
    pub color_hex: Option<String>,
    pub short_note: Option<String>,
    pub updated_at: String,
}

/// Valida y normaliza una categoría de subrayado predefinida.
pub fn validate_highlight_category(category: &str) -> CoreResult<String> {
    let normalized = category.trim().to_ascii_lowercase();
    if VALID_HIGHLIGHT_CATEGORIES.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Categoría de subrayado inválida: '{category}'. Predefinidas: {}",
            VALID_HIGHLIGHT_CATEGORIES.join(", ")
        )))
    }
}

/// Valida y normaliza un color hexadecimal (`#RGB`, `#RRGGBB` o `#AARRGGBB` / `#RRGGBBAA`).
pub fn validate_color_hex(color_hex: &str) -> CoreResult<String> {
    let trimmed = color_hex.trim();
    let Some(hex_digits) = trimmed.strip_prefix('#') else {
        return Err(CoreError::InvalidInput(format!(
            "Formato de color_hex inválido: '{color_hex}' (debe comenzar con '#')"
        )));
    };

    let valid_len = matches!(hex_digits.len(), 3 | 6 | 8);
    let valid_chars = hex_digits.bytes().all(|b| b.is_ascii_hexdigit());

    if !valid_len || !valid_chars {
        return Err(CoreError::InvalidInput(format!(
            "Formato de color_hex inválido: '{color_hex}' (se esperaba #RGB, #RRGGBB o #AARRGGBB)"
        )));
    }

    Ok(format!("#{}", hex_digits.to_ascii_uppercase()))
}

/// Valida estrictamente `#RRGGBB` o `#AARRGGBB` para categorías persistidas en `highlight_categories`.
///
/// Asimetría intencional con [`validate_color_hex`]: esta función rechaza el formato corto
/// `#RGB` (3 dígitos) porque el color de una categoría se propaga a `highlights.color_hex` y
/// a la UI como valor canónico completo (6/8 dígitos), mientras que `validate_color_hex`
/// acepta 3, 6 u 8 dígitos para subrayados individuales por compatibilidad con datos previos.
fn validate_category_color_hex(color_hex: &str) -> CoreResult<String> {
    let trimmed = color_hex.trim();
    let Some(hex_digits) = trimmed.strip_prefix('#') else {
        return Err(CoreError::InvalidInput(format!(
            "Formato de color_hex inválido: '{color_hex}' (debe comenzar con '#')"
        )));
    };

    let valid_len = matches!(hex_digits.len(), 6 | 8);
    let valid_chars = hex_digits.bytes().all(|b| b.is_ascii_hexdigit());

    if !valid_len || !valid_chars {
        return Err(CoreError::InvalidInput(format!(
            "Formato de color_hex inválido: '{color_hex}' (se esperaba #RRGGBB o #AARRGGBB)"
        )));
    }

    Ok(format!("#{}", hex_digits.to_ascii_uppercase()))
}

fn validate_category_name(name: &str) -> CoreResult<String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "El nombre de la categoría no puede estar vacío".to_string(),
        ));
    }
    if trimmed.chars().count() > MAX_CATEGORY_NAME_LEN {
        return Err(CoreError::InvalidInput(format!(
            "El nombre de la categoría supera el máximo de {MAX_CATEGORY_NAME_LEN} caracteres"
        )));
    }
    Ok(trimmed.to_string())
}

fn validate_or_generate_category_id(id: Option<&str>) -> CoreResult<String> {
    match id.map(str::trim).filter(|s| !s.is_empty()) {
        Some(raw) => {
            if raw.len() > MAX_CATEGORY_ID_LEN {
                return Err(CoreError::InvalidInput(format!(
                    "El identificador de categoría supera {MAX_CATEGORY_ID_LEN} bytes"
                )));
            }
            if !raw
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
            {
                return Err(CoreError::InvalidInput(format!(
                    "Identificador de categoría inválido: '{raw}' (solo se permiten letras ASCII, dígitos, '_' y '-')"
                )));
            }
            Ok(raw.to_string())
        }
        None => Ok(format!("cat_{}", Uuid::new_v4().simple())),
    }
}

fn validate_verse_ref(book_number: i32, chapter: i32, verse: i32) -> CoreResult<()> {
    if book_number <= 0 || chapter <= 0 || verse <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia bíblica inválida: book_number={book_number}, chapter={chapter}, verse={verse}"
        )));
    }
    Ok(())
}

fn validate_chapter_ref(book_number: i32, chapter: i32) -> CoreResult<()> {
    if book_number <= 0 || chapter <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia de capítulo inválida: book_number={book_number}, chapter={chapter}"
        )));
    }
    Ok(())
}

/// Resuelve una categoría existente en `highlight_categories` (exacta o normalizada en minúsculas).
fn resolve_existing_category(
    conn: &Connection,
    category_id: &str,
) -> CoreResult<Option<(String, String)>> {
    let trimmed = category_id.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }

    if let Some(found) = conn
        .query_row(
            "SELECT id, color_hex FROM highlight_categories WHERE id = ?1",
            params![trimmed],
            |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)),
        )
        .optional()?
    {
        return Ok(Some(found));
    }

    let lower = trimmed.to_ascii_lowercase();
    if lower != trimmed {
        if let Some(found) = conn
            .query_row(
                "SELECT id, color_hex FROM highlight_categories WHERE id = ?1",
                params![lower],
                |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)),
            )
            .optional()?
        {
            return Ok(Some(found));
        }
    }

    Ok(None)
}

/// Lista todas las categorías de resaltado ordenadas por `sort_order ASC, name ASC`.
pub fn list_highlight_categories_in_conn(conn: &Connection) -> CoreResult<Vec<HighlightCategory>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, color_hex, sort_order, is_default
        FROM highlight_categories
        ORDER BY sort_order ASC, name COLLATE NOCASE ASC, id ASC
        "#,
    )?;

    let rows = stmt.query_map([], |row| {
        let is_default_int: i64 = row.get(4)?;
        Ok(HighlightCategory {
            id: row.get(0)?,
            name: row.get(1)?,
            color_hex: row.get(2)?,
            sort_order: row.get(3)?,
            is_default: is_default_int != 0,
        })
    })?;

    let mut categories = Vec::new();
    for row in rows {
        categories.push(row?);
    }
    Ok(categories)
}

/// Lista todas las categorías de resaltado usando `AppState`.
pub fn list_highlight_categories(state: &AppState) -> CoreResult<Vec<HighlightCategory>> {
    let conn = state.open_user_db()?;
    list_highlight_categories_in_conn(&conn)
}

/// Crea o actualiza una categoría de resaltado en `highlight_categories`.
///
/// - Si `id` es `None` o vacío, genera un identificador único (`cat_<uuid>`).
/// - Al actualizar una categoría existente, propaga el nuevo `color_hex` a los subrayados asociados
///   y preserva su bandera `is_default`.
pub fn upsert_highlight_category_in_conn(
    conn: &mut Connection,
    id: Option<&str>,
    name: &str,
    color_hex: &str,
    sort_order: i32,
) -> CoreResult<HighlightCategory> {
    let clean_name = validate_category_name(name)?;
    let clean_color = validate_category_color_hex(color_hex)?;
    let effective_id = validate_or_generate_category_id(id)?;

    let tx = conn.transaction()?;
    tx.execute(
        r#"
        INSERT INTO highlight_categories (id, name, color_hex, sort_order, is_default)
        VALUES (?1, ?2, ?3, ?4, 0)
        ON CONFLICT(id) DO UPDATE SET
            name       = excluded.name,
            color_hex  = excluded.color_hex,
            sort_order = excluded.sort_order
        "#,
        params![effective_id, clean_name, clean_color, sort_order],
    )?;

    tx.execute(
        r#"
        UPDATE highlights
        SET color_hex  = ?1,
            updated_at = datetime('now')
        WHERE category_id = ?2
        "#,
        params![clean_color, effective_id],
    )?;

    let saved = tx.query_row(
        r#"
        SELECT id, name, color_hex, sort_order, is_default
        FROM highlight_categories
        WHERE id = ?1
        "#,
        params![effective_id],
        |row| {
            let is_default_int: i64 = row.get(4)?;
            Ok(HighlightCategory {
                id: row.get(0)?,
                name: row.get(1)?,
                color_hex: row.get(2)?,
                sort_order: row.get(3)?,
                is_default: is_default_int != 0,
            })
        },
    )?;

    tx.commit()?;
    debug!(category_id = %saved.id, name = %saved.name, "Categoría de resaltado guardada");
    Ok(saved)
}

/// Crea o actualiza una categoría de resaltado usando `AppState`.
pub fn upsert_highlight_category(
    state: &AppState,
    id: Option<&str>,
    name: &str,
    color_hex: &str,
    sort_order: i32,
) -> CoreResult<HighlightCategory> {
    let mut conn = state.open_user_db()?;
    upsert_highlight_category_in_conn(&mut conn, id, name, color_hex, sort_order)
}

/// Elimina una categoría de resaltado en transacción.
///
/// - Si `reassign_to_id` es `Some(target)` (no vacío), reasigna primero todos los subrayados
///   existentes de `id` hacia `target` (actualizando también su `color_hex` al de `target`).
/// - Si `reassign_to_id` es `None` (o vacío), elimina primero los subrayados asociados a `id`
///   en la misma transacción para respetar `ON DELETE RESTRICT` sin errores de clave foránea.
pub fn delete_highlight_category_in_conn(
    conn: &mut Connection,
    id: &str,
    reassign_to_id: Option<&str>,
) -> CoreResult<()> {
    let clean_id = id.trim();
    if clean_id.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador de categoría a eliminar no puede estar vacío".to_string(),
        ));
    }

    let target_opt = reassign_to_id.map(str::trim).filter(|s| !s.is_empty());

    if target_opt == Some(clean_id) {
        return Err(CoreError::InvalidInput(
            "No se puede reasignar una categoría hacia sí misma".to_string(),
        ));
    }

    // Los chequeos de existencia ocurren dentro de la transacción (sin TOCTOU).
    let tx = conn.transaction()?;

    // Las categorías predefinidas (`is_default = 1`) también se pueden eliminar; el sembrado
    // inicial ocurre una sola vez en la migración v10 y no se repite al abrir la base.
    let exists: Option<i64> = tx
        .query_row(
            "SELECT 1 FROM highlight_categories WHERE id = ?1",
            params![clean_id],
            |row| row.get(0),
        )
        .optional()?;

    if exists.is_none() {
        return Err(CoreError::InvalidInput(format!(
            "Categoría de resaltado inexistente: '{clean_id}'"
        )));
    }

    if let Some(target_id) = target_opt {
        let target_color: Option<String> = tx
            .query_row(
                "SELECT color_hex FROM highlight_categories WHERE id = ?1",
                params![target_id],
                |row| row.get(0),
            )
            .optional()?;

        let Some(target_color_hex) = target_color else {
            return Err(CoreError::InvalidInput(format!(
                "Categoría destino para reasignación inexistente: '{target_id}'"
            )));
        };

        tx.execute(
            r#"
            UPDATE highlights
            SET category_id = ?1,
                color_hex   = ?2,
                updated_at  = datetime('now')
            WHERE category_id = ?3
            "#,
            params![target_id, target_color_hex, clean_id],
        )?;
    } else {
        tx.execute(
            "DELETE FROM highlights WHERE category_id = ?1",
            params![clean_id],
        )?;
    }

    tx.execute(
        "DELETE FROM highlight_categories WHERE id = ?1",
        params![clean_id],
    )?;

    tx.commit()?;
    debug!(
        category_id = clean_id,
        reassign_to_id = ?target_opt,
        "Categoría de resaltado eliminada"
    );
    Ok(())
}

/// Elimina una categoría de resaltado usando `AppState`.
pub fn delete_highlight_category(
    state: &AppState,
    id: &str,
    reassign_to_id: Option<&str>,
) -> CoreResult<()> {
    let mut conn = state.open_user_db()?;
    delete_highlight_category_in_conn(&mut conn, id, reassign_to_id)
}

/// Inserta o actualiza un subrayado semántico sobre una conexión abierta a `user_data.sqlite3`.
///
/// Valida que `category` exista en `highlight_categories`. Si `color_hex` está vacío,
/// utiliza el color registrado de la categoría.
pub fn upsert_highlight_in_conn(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
    verse: i32,
    category: &str,
    color_hex: &str,
    short_note: Option<&str>,
) -> CoreResult<()> {
    validate_verse_ref(book_number, chapter, verse)?;

    let Some((resolved_cat_id, default_cat_color)) = resolve_existing_category(conn, category)?
    else {
        return Err(CoreError::InvalidInput(format!(
            "Categoría de subrayado inexistente: '{category}'"
        )));
    };

    let normalized_color = if color_hex.trim().is_empty() {
        default_cat_color
    } else {
        validate_color_hex(color_hex)?
    };
    let cleaned_note = short_note.map(str::trim).filter(|s| !s.is_empty());

    conn.execute(
        r#"
        INSERT INTO highlights (
            book_number, chapter, verse, category_id, color_hex, short_note
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
        ON CONFLICT(book_number, chapter, verse) DO UPDATE SET
            category_id = excluded.category_id,
            color_hex   = excluded.color_hex,
            short_note  = excluded.short_note,
            updated_at  = datetime('now')
        "#,
        params![
            book_number,
            chapter,
            verse,
            resolved_cat_id,
            normalized_color,
            cleaned_note,
        ],
    )?;

    debug!(
        book_number,
        chapter,
        verse,
        category_id = %resolved_cat_id,
        "Subrayado semántico guardado"
    );
    Ok(())
}

/// Elimina el subrayado semántico de un versículo en una conexión abierta a `user_data.sqlite3`.
pub fn remove_highlight_in_conn(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> CoreResult<()> {
    validate_verse_ref(book_number, chapter, verse)?;

    conn.execute(
        r#"
        DELETE FROM highlights
        WHERE book_number = ?1 AND chapter = ?2 AND verse = ?3
        "#,
        params![book_number, chapter, verse],
    )?;

    debug!(book_number, chapter, verse, "Subrayado semántico eliminado");
    Ok(())
}

/// Obtiene todos los subrayados de un capítulo indexados por número de versículo.
pub fn get_highlights_for_chapter_in_conn(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
) -> CoreResult<HashMap<i32, HighlightRecord>> {
    validate_chapter_ref(book_number, chapter)?;

    let mut stmt = conn.prepare(
        r#"
        SELECT
            h.book_number,
            h.chapter,
            h.verse,
            h.category_id,
            COALESCE(NULLIF(h.color_hex, ''), hc.color_hex) AS color_hex,
            h.short_note
        FROM highlights h
        JOIN highlight_categories hc ON hc.id = h.category_id
        WHERE h.book_number = ?1 AND h.chapter = ?2
        ORDER BY h.verse ASC
        "#,
    )?;

    let rows = stmt.query_map(params![book_number, chapter], |row| {
        let bnum: i32 = row.get(0)?;
        let ch: i32 = row.get(1)?;
        let verse: i32 = row.get(2)?;
        let category: String = row.get(3)?;
        let color_hex: String = row.get(4)?;
        let short_note: Option<String> = row.get(5)?;
        Ok(HighlightRecord {
            book_number: bnum,
            chapter: ch,
            verse,
            category,
            color_hex,
            short_note,
        })
    })?;

    let mut map = HashMap::new();
    for row in rows {
        let record = row?;
        map.insert(record.verse, record);
    }

    Ok(map)
}

/// Inserta o actualiza un subrayado semántico en `user_data.sqlite3` usando `AppState`.
pub fn upsert_highlight(
    state: &AppState,
    book_number: i32,
    chapter: i32,
    verse: i32,
    category: &str,
    color_hex: &str,
    short_note: Option<&str>,
) -> CoreResult<()> {
    let conn = state.open_user_db()?;
    upsert_highlight_in_conn(
        &conn,
        book_number,
        chapter,
        verse,
        category,
        color_hex,
        short_note,
    )
}

/// Elimina el subrayado semántico de un versículo en `user_data.sqlite3` usando `AppState`.
pub fn remove_highlight(
    state: &AppState,
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> CoreResult<()> {
    let conn = state.open_user_db()?;
    remove_highlight_in_conn(&conn, book_number, chapter, verse)
}

/// Obtiene los subrayados semánticos de un capítulo desde `user_data.sqlite3` usando `AppState`.
pub fn get_highlights_for_chapter(
    state: &AppState,
    book_number: i32,
    chapter: i32,
) -> CoreResult<HashMap<i32, HighlightRecord>> {
    let conn = state.open_user_db()?;
    get_highlights_for_chapter_in_conn(&conn, book_number, chapter)
}

/// Alterna el estado de favorito de un versículo en `favorite_verses`.
///
/// - Si ya era favorito: lo elimina y devuelve `Ok(false)`.
/// - Si no era favorito: lo inserta (con `short_note` opcional) y devuelve `Ok(true)`.
pub fn toggle_favorite_verse_in_conn(
    conn: &mut Connection,
    book_number: i32,
    chapter: i32,
    verse: i32,
    short_note: Option<&str>,
) -> CoreResult<bool> {
    validate_verse_ref(book_number, chapter, verse)?;
    let cleaned_note = short_note.map(str::trim).filter(|s| !s.is_empty());

    let tx = conn.transaction()?;
    let deleted = tx.execute(
        r#"
        DELETE FROM favorite_verses
        WHERE book_number = ?1 AND chapter = ?2 AND verse = ?3
        "#,
        params![book_number, chapter, verse],
    )?;

    if deleted > 0 {
        tx.commit()?;
        debug!(book_number, chapter, verse, "Versículo quitado de favoritos");
        return Ok(false);
    }

    tx.execute(
        r#"
        INSERT INTO favorite_verses (book_number, chapter, verse, short_note)
        VALUES (?1, ?2, ?3, ?4)
        "#,
        params![book_number, chapter, verse, cleaned_note],
    )?;

    tx.commit()?;
    debug!(book_number, chapter, verse, "Versículo agregado a favoritos");
    Ok(true)
}

/// Alterna el estado de favorito de un versículo usando `AppState`.
pub fn toggle_favorite_verse(
    state: &AppState,
    book_number: i32,
    chapter: i32,
    verse: i32,
    short_note: Option<&str>,
) -> CoreResult<bool> {
    let mut conn = state.open_user_db()?;
    toggle_favorite_verse_in_conn(&mut conn, book_number, chapter, verse, short_note)
}

/// Obtiene el conjunto de números de versículo marcados como favoritos en un capítulo dado.
pub fn get_chapter_favorites_in_conn(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
) -> CoreResult<HashSet<i32>> {
    validate_chapter_ref(book_number, chapter)?;

    let mut stmt = conn.prepare(
        r#"
        SELECT verse
        FROM favorite_verses
        WHERE book_number = ?1 AND chapter = ?2
        "#,
    )?;

    let rows = stmt.query_map(params![book_number, chapter], |row| row.get::<_, i32>(0))?;
    let mut set = HashSet::new();
    for row in rows {
        set.insert(row?);
    }
    Ok(set)
}

/// Obtiene el conjunto de números de versículo marcados como favoritos en un capítulo usando `AppState`.
pub fn get_chapter_favorites(
    state: &AppState,
    book_number: i32,
    chapter: i32,
) -> CoreResult<HashSet<i32>> {
    let conn = state.open_user_db()?;
    get_chapter_favorites_in_conn(&conn, book_number, chapter)
}

/// Lista versículos guardados (favoritos y/o resaltados) sobre conexiones ya abiertas.
///
/// - `only_favorites`: si es `true`, restringe a los presentes en `favorite_verses`.
/// - `category_id`: si es `Some(cat)` (no vacío), restringe a los resaltados con esa categoría.
/// - `sort_by`: `"canonical"` ordena por `(book_number, chapter, verse)`; cualquier otro valor
///   (incluido `"recent"`) ordena por `updated_at DESC, book_number ASC, chapter ASC, verse ASC`.
pub fn list_saved_verses_in_conn(
    user_db: &Connection,
    bible_conn: Option<&Connection>,
    only_favorites: bool,
    category_id: Option<&str>,
    sort_by: &str,
) -> CoreResult<Vec<SavedVerseItem>> {
    let only_fav_flag: i32 = i32::from(only_favorites);
    let clean_category_id = category_id.map(str::trim).filter(|s| !s.is_empty());
    let is_canonical = sort_by.trim().eq_ignore_ascii_case("canonical");

    let order_clause = if is_canonical {
        "ORDER BY r.book_number ASC, r.chapter ASC, r.verse ASC"
    } else {
        "ORDER BY updated_at DESC, r.book_number ASC, r.chapter ASC, r.verse ASC"
    };

    let sql = format!(
        r#"
        WITH saved_refs AS (
            SELECT book_number, chapter, verse FROM favorite_verses
            UNION
            SELECT book_number, chapter, verse FROM highlights
        )
        SELECT
            r.book_number,
            r.chapter,
            r.verse,
            CASE WHEN f.id IS NOT NULL THEN 1 ELSE 0 END AS is_favorite,
            h.category_id,
            hc.name AS category_name,
            COALESCE(NULLIF(h.color_hex, ''), hc.color_hex) AS color_hex,
            COALESCE(NULLIF(TRIM(f.short_note), ''), NULLIF(TRIM(h.short_note), '')) AS short_note,
            CASE
                WHEN f.created_at IS NOT NULL AND h.updated_at IS NOT NULL THEN
                    CASE WHEN f.created_at >= h.updated_at THEN f.created_at ELSE h.updated_at END
                ELSE COALESCE(f.created_at, h.updated_at, '')
            END AS updated_at
        FROM saved_refs r
        LEFT JOIN favorite_verses f
            ON f.book_number = r.book_number
           AND f.chapter = r.chapter
           AND f.verse = r.verse
        LEFT JOIN highlights h
            ON h.book_number = r.book_number
           AND h.chapter = r.chapter
           AND h.verse = r.verse
        LEFT JOIN highlight_categories hc
            ON hc.id = h.category_id
        WHERE (?1 = 0 OR f.id IS NOT NULL)
          AND (?2 IS NULL OR h.category_id = ?2)
        {order_clause}
        "#
    );

    let mut stmt = user_db.prepare(&sql)?;
    let rows = stmt.query_map(params![only_fav_flag, clean_category_id], |row| {
        let book_number: i32 = row.get(0)?;
        let chapter: i32 = row.get(1)?;
        let verse: i32 = row.get(2)?;
        let is_favorite_int: i64 = row.get(3)?;
        let cat_id: Option<String> = row.get(4)?;
        let cat_name: Option<String> = row.get(5)?;
        let color_hex: Option<String> = row.get(6)?;
        let short_note: Option<String> = row.get(7)?;
        let updated_at: String = row.get(8)?;
        Ok((
            book_number,
            chapter,
            verse,
            is_favorite_int != 0,
            cat_id,
            cat_name,
            color_hex,
            short_note,
            updated_at,
        ))
    })?;

    let mut verse_stmt = match bible_conn {
        Some(conn) => Some(conn.prepare_cached(
            r#"
            SELECT text
            FROM verses
            WHERE book_number = ?1 AND chapter = ?2 AND verse = ?3
            LIMIT 1
            "#,
        )?),
        None => None,
    };

    let mut items = Vec::new();
    for row in rows {
        let (
            book_number,
            chapter,
            verse,
            is_favorite,
            cat_id,
            cat_name,
            color_hex,
            short_note,
            updated_at,
        ) = row?;

        let reference_label = format_verse_reference_label(book_number, chapter, verse);
        let verse_text = match verse_stmt.as_mut() {
            Some(stmt) => {
                let raw_opt: Option<String> = stmt
                    .query_row(params![book_number, chapter, verse], |r| {
                        r.get::<_, Option<String>>(0)
                    })
                    .optional()?
                    .flatten();
                raw_opt
                    .map(|raw| clean_mybible_text(&raw).plain_text)
                    .unwrap_or_default()
            }
            None => String::new(),
        };

        items.push(SavedVerseItem {
            book_number,
            chapter,
            verse,
            reference_label,
            verse_text,
            is_favorite,
            category_id: cat_id,
            category_name: cat_name,
            color_hex,
            short_note,
            updated_at,
        });
    }

    Ok(items)
}

/// Lista versículos guardados (favoritos y/o resaltados) resolviendo texto bíblico desde `bible_module_id`.
///
/// Si el módulo solicitado no existe o no está disponible, intenta usar la primera Biblia instalada;
/// si no hay ninguna disponible, devuelve `verse_text` vacío sin fallar.
pub fn list_saved_verses(
    state: &AppState,
    bible_module_id: &str,
    only_favorites: bool,
    category_id: Option<&str>,
    sort_by: &str,
) -> CoreResult<Vec<SavedVerseItem>> {
    let user_db = state.open_user_db()?;
    if let Some(path) = resolve_optional_bible_path(state, &user_db, bible_module_id) {
        match with_cached_mybible_conn(&path, |conn| {
            list_saved_verses_in_conn(&user_db, Some(conn), only_favorites, category_id, sort_by)
        }) {
            Ok(items) => return Ok(items),
            Err(err) => {
                warn!(
                    path = %path.display(),
                    error = %err,
                    "No se pudo abrir módulo bíblico RO para resolver texto en list_saved_verses"
                );
            }
        }
    }
    list_saved_verses_in_conn(&user_db, None, only_favorites, category_id, sort_by)
}

fn resolve_optional_bible_path(
    state: &AppState,
    user_db: &Connection,
    bible_module_id: &str,
) -> Option<PathBuf> {
    let requested = bible_module_id.trim();
    let candidate = if !requested.is_empty() {
        get_module_by_id(user_db, requested)
            .ok()
            .flatten()
            .filter(|m| m.module_type == "bible")
    } else {
        None
    };

    let resolved = candidate.or_else(|| {
        list_stored_modules(user_db, Some("bible"))
            .ok()
            .and_then(|mut mods| {
                if mods.is_empty() {
                    None
                } else {
                    let first_id = mods.remove(0).id;
                    get_module_by_id(user_db, &first_id).ok().flatten()
                }
            })
    })?;

    match resolve_module_path(state, &resolved) {
        Ok(path) => Some(path),
        Err(err) => {
            warn!(
                module_id = %resolved.id,
                error = %err,
                "No se pudo resolver ruta del módulo bíblico en list_saved_verses"
            );
            None
        }
    }
}

fn format_verse_reference_label(book_number: i32, chapter: i32, verse: i32) -> String {
    let book_name = canonical_book_name(book_number)
        .map(str::to_string)
        .unwrap_or_else(|| format!("Libro {book_number}"));
    format!("{book_name} {chapter}:{verse}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::{get_chapter, import_module};
    use crate::storage::open_in_memory_user_db;
    use tempfile::tempdir;

    #[test]
    fn upsert_updates_existing_highlight_and_remove_deletes_it() {
        let conn = open_in_memory_user_db().unwrap();

        upsert_highlight_in_conn(&conn, 500, 3, 16, "Promesa", "#4ade80", Some("  Amor  "))
            .unwrap();

        let chapter_map = get_highlights_for_chapter_in_conn(&conn, 500, 3).unwrap();
        assert_eq!(chapter_map.len(), 1);
        let h = chapter_map.get(&16).unwrap();
        assert_eq!(h.category, "promesa");
        assert_eq!(h.color_hex, "#4ADE80");
        assert_eq!(h.short_note.as_deref(), Some("Amor"));

        // Update via upsert on the same (book, chapter, verse).
        upsert_highlight_in_conn(&conn, 500, 3, 16, "doctrina", "#60A5FA", None).unwrap();

        let updated = get_highlights_for_chapter_in_conn(&conn, 500, 3).unwrap();
        assert_eq!(updated.len(), 1);
        let h2 = updated.get(&16).unwrap();
        assert_eq!(h2.category, "doctrina");
        assert_eq!(h2.color_hex, "#60A5FA");
        assert_eq!(h2.short_note, None);

        // Remove highlight and verify idempotency on second remove.
        remove_highlight_in_conn(&conn, 500, 3, 16).unwrap();
        remove_highlight_in_conn(&conn, 500, 3, 16).unwrap();

        let after_remove = get_highlights_for_chapter_in_conn(&conn, 500, 3).unwrap();
        assert!(after_remove.is_empty());
    }

    #[test]
    fn rejects_invalid_categories_colors_and_references() {
        let conn = open_in_memory_user_db().unwrap();

        assert!(matches!(
            upsert_highlight_in_conn(&conn, 500, 3, 16, "invalida", "#4ADE80", None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_in_conn(&conn, 500, 3, 16, "", "#4ADE80", None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_in_conn(&conn, 500, 3, 16, "promesa", "4ADE80", None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_in_conn(&conn, 500, 3, 16, "promesa", "#ZZZZZZ", None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_in_conn(&conn, 500, 3, 16, "promesa", "#1234", None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_in_conn(&conn, 0, 3, 16, "promesa", "#4ADE80", None),
            Err(CoreError::InvalidReference(_))
        ));
        assert!(matches!(
            remove_highlight_in_conn(&conn, 500, 0, 16),
            Err(CoreError::InvalidReference(_))
        ));
    }

    #[test]
    fn accepts_all_valid_categories_and_hex_formats() {
        let mut conn = open_in_memory_user_db().unwrap();

        for (idx, cat) in VALID_HIGHLIGHT_CATEGORIES.iter().enumerate() {
            let verse = (idx + 1) as i32;
            upsert_highlight_in_conn(&conn, 230, 23, verse, cat, "#384ade80", None).unwrap();
        }
        let custom = upsert_highlight_category_in_conn(
            &mut conn,
            Some("cristologia"),
            "Cristología",
            "#14B8A6",
            10,
        )
        .unwrap();
        upsert_highlight_in_conn(&conn, 230, 23, 10, &custom.id, "#abc", None).unwrap();

        let map = get_highlights_for_chapter_in_conn(&conn, 230, 23).unwrap();
        assert_eq!(map.len(), VALID_HIGHLIGHT_CATEGORIES.len() + 1);
        assert_eq!(map.get(&10).unwrap().color_hex, "#ABC");
        assert_eq!(map.get(&10).unwrap().category, "cristologia");
    }

    #[test]
    fn category_crud_create_update_delete_with_and_without_reassignment() {
        let mut conn = open_in_memory_user_db().unwrap();

        let initial = list_highlight_categories_in_conn(&conn).unwrap();
        assert_eq!(initial.len(), 5);
        assert_eq!(initial[0].id, "promesa");
        assert_eq!(initial[0].name, "Promesa");
        assert!(initial[0].is_default);

        // Crear categoría personalizada con ID autogenerado.
        let created = upsert_highlight_category_in_conn(
            &mut conn,
            None,
            "  Cristología  ",
            "#ff8800",
            10,
        )
        .unwrap();
        assert!(created.id.starts_with("cat_"));
        assert_eq!(created.name, "Cristología");
        assert_eq!(created.color_hex, "#FF8800");
        assert_eq!(created.sort_order, 10);
        assert!(!created.is_default);

        // Resaltar usando la categoría personalizada (con color vacío heredando el de la categoría).
        upsert_highlight_in_conn(&conn, 500, 1, 1, &created.id, "", Some("El Verbo")).unwrap();
        let hl_before = get_highlights_for_chapter_in_conn(&conn, 500, 1).unwrap();
        assert_eq!(hl_before.get(&1).unwrap().color_hex, "#FF8800");

        // Renombrar y cambiar color de la categoría -> debe propagarse a los subrayados existentes.
        let updated = upsert_highlight_category_in_conn(
            &mut conn,
            Some(&created.id),
            "Jesucristo",
            "#0EA5E9",
            5,
        )
        .unwrap();
        assert_eq!(updated.id, created.id);
        assert_eq!(updated.name, "Jesucristo");
        assert_eq!(updated.color_hex, "#0EA5E9");
        assert_eq!(updated.sort_order, 5);
        assert!(!updated.is_default);

        let hl_after_recolor = get_highlights_for_chapter_in_conn(&conn, 500, 1).unwrap();
        assert_eq!(hl_after_recolor.get(&1).unwrap().color_hex, "#0EA5E9");

        // Validaciones de entrada.
        assert!(matches!(
            upsert_highlight_category_in_conn(&mut conn, None, "   ", "#112233", 0),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            upsert_highlight_category_in_conn(&mut conn, None, "Malo", "#123", 0),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            delete_highlight_category_in_conn(&mut conn, &created.id, Some(&created.id)),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            delete_highlight_category_in_conn(&mut conn, &created.id, Some("inexistente")),
            Err(CoreError::InvalidInput(_))
        ));

        // Las categorías predefinidas también se pueden eliminar; se reasigna 'doctrina' -> creada.
        upsert_highlight_in_conn(&conn, 500, 1, 5, "doctrina", "", None).unwrap();
        delete_highlight_category_in_conn(&mut conn, "doctrina", Some(&created.id)).unwrap();
        let gone: i64 = conn
            .query_row(
                "SELECT count(*) FROM highlight_categories WHERE id = 'doctrina'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(gone, 0);
        let hl_moved = get_highlights_for_chapter_in_conn(&conn, 500, 1).unwrap();
        assert_eq!(hl_moved.get(&5).unwrap().category, created.id);
        // Restaurar 'doctrina' como categoría personalizada para el resto del test.
        upsert_highlight_category_in_conn(&mut conn, Some("doctrina"), "Doctrina", "#60A5FA", 2)
            .unwrap();

        // Eliminar con reasignación hacia 'doctrina'.
        delete_highlight_category_in_conn(&mut conn, &created.id, Some("doctrina")).unwrap();
        let hl_reassigned = get_highlights_for_chapter_in_conn(&conn, 500, 1).unwrap();
        assert_eq!(hl_reassigned.get(&1).unwrap().category, "doctrina");
        assert_eq!(hl_reassigned.get(&1).unwrap().color_hex, "#60A5FA");

        // Crear segunda categoría personalizada, asignarle un subrayado y eliminar sin reasignación.
        let temp_cat =
            upsert_highlight_category_in_conn(&mut conn, Some("temporal"), "Temporal", "#22C55E", 20)
                .unwrap();
        upsert_highlight_in_conn(&conn, 500, 1, 2, &temp_cat.id, "#22C55E", None).unwrap();
        delete_highlight_category_in_conn(&mut conn, &temp_cat.id, None).unwrap();

        let hl_after_delete = get_highlights_for_chapter_in_conn(&conn, 500, 1).unwrap();
        assert!(!hl_after_delete.contains_key(&2));
        assert!(hl_after_delete.contains_key(&1));
    }

    #[test]
    fn toggle_favorite_and_list_saved_verses_filters_and_sorting() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let src_bible = root.path().join("RV_SAVED.SQLite3");
        {
            let conn = Connection::open(&src_bible).unwrap();
            conn.execute_batch(
                r#"
                CREATE TABLE info (name TEXT, value TEXT);
                INSERT INTO info VALUES ('description', 'Biblia Test'), ('short_name', 'BT'), ('language', 'es');
                CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);
                INSERT INTO verses VALUES
                    (10, 1, 1, 'En el principio creó <S>H430</S>Dios los cielos y la tierra.'),
                    (230, 23, 1, 'Jehová es mi pastor; nada me faltará.'),
                    (500, 3, 16, 'Porque de tal manera <J>amó Dios al mundo</J>.');
                "#,
            )
            .unwrap();
        }
        let summary = import_module(&state, &src_bible, "bible").unwrap();

        // Toggle favorite ON -> true, OFF -> false, ON -> true.
        assert!(toggle_favorite_verse(&state, 10, 1, 1, Some("Creación")).unwrap());
        assert!(!toggle_favorite_verse(&state, 10, 1, 1, None).unwrap());
        assert!(toggle_favorite_verse(&state, 10, 1, 1, Some("Inicio")).unwrap());

        // Favorito + subrayado en Juan 3:16.
        assert!(toggle_favorite_verse(&state, 500, 3, 16, Some("Evangelio")).unwrap());
        upsert_highlight(&state, 500, 3, 16, "promesa", "#4ADE80", None).unwrap();

        // Solo subrayado (no favorito) en Salmos 23:1.
        upsert_highlight(&state, 230, 23, 1, "doctrina", "#60A5FA", Some("Confianza")).unwrap();

        // Fijar marcas temporales deterministas para verificar orden "recent" vs "canonical".
        {
            let conn = state.open_user_db().unwrap();
            conn.execute(
                "UPDATE favorite_verses SET created_at = '2026-01-01 10:00:00' WHERE book_number = 10",
                [],
            )
            .unwrap();
            conn.execute(
                "UPDATE highlights SET updated_at = '2026-01-03 10:00:00' WHERE book_number = 230",
                [],
            )
            .unwrap();
            conn.execute(
                "UPDATE favorite_verses SET created_at = '2026-01-02 10:00:00' WHERE book_number = 500",
                [],
            )
            .unwrap();
            conn.execute(
                "UPDATE highlights SET updated_at = '2026-01-02 09:00:00' WHERE book_number = 500",
                [],
            )
            .unwrap();
        }

        // 1. Todos ordenados por más recientes: Sal 23:1 (Jan 3), Jn 3:16 (Jan 2), Gén 1:1 (Jan 1).
        let all_recent = list_saved_verses(&state, &summary.id, false, None, "recent").unwrap();
        assert_eq!(all_recent.len(), 3);
        assert_eq!(all_recent[0].reference_label, "Salmos 23:1");
        assert_eq!(all_recent[0].verse_text, "Jehová es mi pastor; nada me faltará.");
        assert!(!all_recent[0].is_favorite);
        assert_eq!(all_recent[0].category_id.as_deref(), Some("doctrina"));
        assert_eq!(all_recent[0].category_name.as_deref(), Some("Doctrina"));
        assert_eq!(all_recent[0].color_hex.as_deref(), Some("#60A5FA"));
        assert_eq!(all_recent[0].short_note.as_deref(), Some("Confianza"));

        assert_eq!(all_recent[1].reference_label, "Juan 3:16");
        assert_eq!(all_recent[1].verse_text, "Porque de tal manera amó Dios al mundo.");
        assert!(all_recent[1].is_favorite);
        assert_eq!(all_recent[1].category_id.as_deref(), Some("promesa"));
        assert_eq!(all_recent[1].short_note.as_deref(), Some("Evangelio"));

        assert_eq!(all_recent[2].reference_label, "Génesis 1:1");
        assert_eq!(
            all_recent[2].verse_text,
            "En el principio creó Dios los cielos y la tierra."
        );
        assert!(all_recent[2].is_favorite);
        assert_eq!(all_recent[2].category_id, None);

        // 2. Orden canónico: Gén 1:1 (10), Sal 23:1 (230), Jn 3:16 (500).
        let all_canonical =
            list_saved_verses(&state, &summary.id, false, None, "canonical").unwrap();
        assert_eq!(
            all_canonical
                .iter()
                .map(|i| i.book_number)
                .collect::<Vec<_>>(),
            vec![10, 230, 500]
        );

        // 3. Solo favoritos.
        let favs_only = list_saved_verses(&state, &summary.id, true, None, "canonical").unwrap();
        assert_eq!(favs_only.len(), 2);
        assert!(favs_only.iter().all(|i| i.is_favorite));
        assert_eq!(favs_only[0].book_number, 10);
        assert_eq!(favs_only[1].book_number, 500);

        // 4. Solo una categoría.
        let only_doctrina =
            list_saved_verses(&state, &summary.id, false, Some("doctrina"), "canonical").unwrap();
        assert_eq!(only_doctrina.len(), 1);
        assert_eq!(only_doctrina[0].book_number, 230);

        // 5. Combinación: favoritos + categoría 'promesa'.
        let fav_promesa =
            list_saved_verses(&state, &summary.id, true, Some("promesa"), "canonical").unwrap();
        assert_eq!(fav_promesa.len(), 1);
        assert_eq!(fav_promesa[0].book_number, 500);

        // 6. Fallback gracioso si se pasa un módulo bíblico inexistente (usa primera Biblia instalada).
        let fallback_items =
            list_saved_verses(&state, "modulo_inexistente", true, None, "canonical").unwrap();
        assert_eq!(fallback_items.len(), 2);
        assert!(!fallback_items[0].verse_text.is_empty());
    }

    #[test]
    fn get_chapter_reflects_highlights_and_favorites() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let src_bible = root.path().join("RV_HL.SQLite3");
        {
            let conn = Connection::open(&src_bible).unwrap();
            conn.execute_batch(
                r#"
                CREATE TABLE info (name TEXT, value TEXT);
                INSERT INTO info VALUES ('description', 'Biblia Test'), ('short_name', 'BT'), ('language', 'es');
                CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);
                INSERT INTO verses VALUES
                    (500, 3, 16, 'Porque de tal manera amó Dios al mundo.'),
                    (500, 3, 17, 'Porque no envió Dios a su Hijo al mundo para condenar al mundo.');
                "#,
            )
            .unwrap();
        }

        let summary = import_module(&state, &src_bible, "bible").unwrap();

        // Inicialmente sin subrayados ni favoritos.
        let initial = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(initial[0].highlight_category, None);
        assert_eq!(initial[0].highlight_category_id, None);
        assert_eq!(initial[0].highlight_color, None);
        assert!(!initial[0].is_favorite);

        // Insertar subrayado y marcar favorito en v.16; solo favorito en v.17.
        upsert_highlight(&state, 500, 3, 16, "promesa", "#4ade80", Some("Clave")).unwrap();
        assert!(toggle_favorite_verse(&state, 500, 3, 16, None).unwrap());
        assert!(toggle_favorite_verse(&state, 500, 3, 17, None).unwrap());

        let hydrated = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(hydrated[0].highlight_category.as_deref(), Some("promesa"));
        assert_eq!(hydrated[0].highlight_category_id.as_deref(), Some("promesa"));
        assert_eq!(hydrated[0].highlight_color.as_deref(), Some("#4ADE80"));
        assert!(hydrated[0].is_favorite);

        assert_eq!(hydrated[1].highlight_category, None);
        assert_eq!(hydrated[1].highlight_category_id, None);
        assert_eq!(hydrated[1].highlight_color, None);
        assert!(hydrated[1].is_favorite);

        // Actualizar subrayado a otra categoría/color y quitar favorito de v.17.
        upsert_highlight(&state, 500, 3, 16, "profecia", "#FBBF24", None).unwrap();
        assert!(!toggle_favorite_verse(&state, 500, 3, 17, None).unwrap());

        let updated = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(updated[0].highlight_category.as_deref(), Some("profecia"));
        assert_eq!(updated[0].highlight_category_id.as_deref(), Some("profecia"));
        assert_eq!(updated[0].highlight_color.as_deref(), Some("#FBBF24"));
        assert!(updated[0].is_favorite);
        assert!(!updated[1].is_favorite);

        // Eliminar subrayado y verificar limpieza en get_chapter.
        remove_highlight(&state, 500, 3, 16).unwrap();
        let cleared = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(cleared[0].highlight_category, None);
        assert_eq!(cleared[0].highlight_category_id, None);
        assert_eq!(cleared[0].highlight_color, None);
        assert!(cleared[0].is_favorite);
    }
}
