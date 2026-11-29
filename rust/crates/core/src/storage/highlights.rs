use std::collections::HashMap;

use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};
use crate::state::AppState;

/// Categorías semánticas permitidas para subrayados en `user_data.sqlite3`.
pub const VALID_HIGHLIGHT_CATEGORIES: &[&str] = &[
    "promesa",
    "profecia",
    "doctrina",
    "aplicacion",
    "investigar",
    "otro",
];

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

/// Valida y normaliza una categoría de subrayado semántico.
pub fn validate_highlight_category(category: &str) -> CoreResult<String> {
    let normalized = category.trim().to_ascii_lowercase();
    if VALID_HIGHLIGHT_CATEGORIES.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Categoría de subrayado inválida: '{category}'. Permitidas: {}",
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
            "Formato de color_hex inválido: '{color_hex}' (se esperaba #RGB, #RRGGBB o #RRGGBBAA)"
        )));
    }

    Ok(format!("#{}", hex_digits.to_ascii_uppercase()))
}

fn validate_verse_ref(book_number: i32, chapter: i32, verse: i32) -> CoreResult<()> {
    if book_number <= 0 || chapter <= 0 || verse <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia de subrayado inválida: book_number={book_number}, chapter={chapter}, verse={verse}"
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

/// Inserta o actualiza un subrayado semántico sobre una conexión abierta a `user_data.sqlite3`.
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
    let normalized_category = validate_highlight_category(category)?;
    let normalized_color = validate_color_hex(color_hex)?;
    let cleaned_note = short_note.map(str::trim).filter(|s| !s.is_empty());

    conn.execute(
        r#"
        INSERT INTO highlights (
            book_number, chapter, verse, category, color_hex, short_note
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
        ON CONFLICT(book_number, chapter, verse) DO UPDATE SET
            category   = excluded.category,
            color_hex  = excluded.color_hex,
            short_note = excluded.short_note,
            updated_at = datetime('now')
        "#,
        params![
            book_number,
            chapter,
            verse,
            normalized_category,
            normalized_color,
            cleaned_note,
        ],
    )?;

    debug!(
        book_number,
        chapter,
        verse,
        category = %normalized_category,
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
        SELECT book_number, chapter, verse, category, color_hex, short_note
        FROM highlights
        WHERE book_number = ?1 AND chapter = ?2
        ORDER BY verse ASC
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
        let conn = open_in_memory_user_db().unwrap();

        for (idx, cat) in VALID_HIGHLIGHT_CATEGORIES.iter().enumerate() {
            let verse = (idx + 1) as i32;
            upsert_highlight_in_conn(&conn, 230, 23, verse, cat, "#384ade80", None).unwrap();
        }
        upsert_highlight_in_conn(&conn, 230, 23, 10, "otro", "#abc", None).unwrap();

        let map = get_highlights_for_chapter_in_conn(&conn, 230, 23).unwrap();
        assert_eq!(map.len(), VALID_HIGHLIGHT_CATEGORIES.len() + 1);
        assert_eq!(map.get(&10).unwrap().color_hex, "#ABC");
    }

    #[test]
    fn get_chapter_reflects_upsert_and_remove_highlight() {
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

        // Inicialmente sin subrayados.
        let initial = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(initial[0].highlight_category, None);
        assert_eq!(initial[0].highlight_color, None);

        // Insertar subrayado y verificar que get_chapter lo hidrate.
        upsert_highlight(&state, 500, 3, 16, "promesa", "#4ade80", Some("Clave")).unwrap();
        let highlighted = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(highlighted[0].highlight_category.as_deref(), Some("promesa"));
        assert_eq!(highlighted[0].highlight_color.as_deref(), Some("#4ADE80"));
        assert_eq!(highlighted[1].highlight_category, None);
        assert_eq!(highlighted[1].highlight_color, None);

        // Actualizar subrayado a otra categoría/color.
        upsert_highlight(&state, 500, 3, 16, "profecia", "#FBBF24", None).unwrap();
        let updated = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(updated[0].highlight_category.as_deref(), Some("profecia"));
        assert_eq!(updated[0].highlight_color.as_deref(), Some("#FBBF24"));

        // Eliminar subrayado y verificar limpieza en get_chapter.
        remove_highlight(&state, 500, 3, 16).unwrap();
        let cleared = get_chapter(&state, &summary.id, 500, 3).unwrap();
        assert_eq!(cleared[0].highlight_category, None);
        assert_eq!(cleared[0].highlight_color, None);
    }
}
