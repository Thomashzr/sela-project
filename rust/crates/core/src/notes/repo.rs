use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};

use pulldown_cmark::{Event, HeadingLevel, Options, Parser, Tag, TagEnd};
use regex::Regex;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Deserializer, Serialize};
use sha2::{Digest, Sha256};
use tracing::{debug, warn};
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::parser::{book_by_number, parse_reference};
use crate::state::AppState;

/// Tipos permitidos de nota en `user_data.sqlite3` y frontmatter YAML.
pub const VALID_NOTE_TYPES: &[&str] = &["note", "sermon", "illustration"];

const NOTE_FTS_SOURCE_TYPE: &str = "note";
const EXCERPT_BEFORE_CHARS: usize = 60;
const EXCERPT_AFTER_CHARS: usize = 80;
const EXCERPT_MAX_CHARS: usize = 180;

const CITATION_CANDIDATE_PATTERN: &str = r"(?i)(?:(?:[123](?:[ªº°]|ra|da|er|ro|do|a|o)?\s*(?:de\s+)?|(?:I{1,3}|Primera|Segunda|Tercera|Primer|Segundo|Tercer)\s+(?:de\s+)?)?(?:Cantar\s+de\s+los\s+Cantares|Hechos\s+de\s+los\s+Ap[oó]stoles|[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]{2,16}\.?))\s+\d{1,3}(?:(?:\s*:\s*|[.,])\d{1,3}(?:\s*[-–—]\s*\d{1,3})?|\s*[-–—]\s*\d{1,3})?";

/// Abreviaturas de 2 letras coincidentes con palabras muy frecuentes del español
/// (ej. `"de 10:30"`, `"la 3"`, `"mi 2"`). En prosa libre solo se aceptan si llevan
/// mayúscula inicial o punto de abreviatura (ej. `"De. 10:12"`).
const AMBIGUOUS_LOWERCASE_STOPWORDS: &[&str] = &[
    "de", "la", "mi", "he", "ha", "os", "so", "le", "ex", "es", "ca", "ti", "na", "ne", "am", "is",
];

/// Palabras comunes de 3 letras en español que solo se aceptan como cita de capítulo completo
/// (sin `:versículo`) si llevan mayúscula inicial o punto (ej. `"Mar 5"`, `"Mal 3"`, `"Amó 5"`).
const AMBIGUOUS_CHAPTER_ONLY_WORDS: &[&str] = &["amo", "mar", "mal", "pro", "can", "est", "act"];

static CITATION_CANDIDATE_RE: OnceLock<Option<Regex>> = OnceLock::new();

/// Resumen de una nota/sermón alineado con `NoteSummaryDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NoteSummary {
    pub id: String,
    pub title: String,
    pub note_type: String,
    pub file_path: String,
    pub tags: Vec<String>,
    pub updated_at: String,
}

/// Detalle completo de una nota/sermón alineado con `NoteDetailDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NoteDetail {
    pub summary: NoteSummary,
    pub markdown_body: String,
}

/// Backlink hacia un versículo alineado con `BacklinkDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Backlink {
    pub note_id: String,
    pub note_title: String,
    pub note_type: String,
    pub excerpt: String,
}

/// Referencia bíblica extraída del cuerpo Markdown de una nota junto con su extracto contextual.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExtractedCitation {
    pub book_number: i32,
    pub chapter: i32,
    /// `0` cuando la cita apunta a un capítulo completo (ej. `Sal 23`).
    pub verse_start: i32,
    /// `0` cuando la cita apunta a un capítulo completo (ej. `Sal 23`).
    pub verse_end: i32,
    pub excerpt: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct NoteFrontmatter {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    title: Option<String>,
    #[serde(default, alias = "type", skip_serializing_if = "Option::is_none")]
    note_type: Option<String>,
    #[serde(default, deserialize_with = "deserialize_flexible_tags")]
    tags: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    created_at: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    updated_at: Option<String>,
}

#[derive(Debug, Clone)]
struct ParsedMarkdownAnalysis {
    first_h1: Option<String>,
    plain_text: String,
    citations: Vec<ExtractedCitation>,
}

struct StoredNoteMeta {
    id: String,
    file_path: String,
    created_at: String,
}

/// Valida y normaliza el tipo de nota (`"note"`, `"sermon"`, `"illustration"`).
pub fn validate_note_type(note_type: &str) -> CoreResult<String> {
    let normalized = note_type.trim().to_ascii_lowercase();
    if VALID_NOTE_TYPES.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Tipo de nota inválido: '{note_type}'. Permitidos: {}",
            VALID_NOTE_TYPES.join(", ")
        )))
    }
}

/// Lista las notas indexadas en `user_data.sqlite3`, filtrando opcionalmente por `note_type`.
pub fn list_notes(state: &AppState, note_type: Option<&str>) -> CoreResult<Vec<NoteSummary>> {
    let conn = state.open_user_db()?;
    let filter = match note_type.map(str::trim).filter(|s| !s.is_empty()) {
        Some(raw) => Some(validate_note_type(raw)?),
        None => None,
    };

    let mut notes = Vec::new();
    if let Some(nt) = filter {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, title, note_type, file_path, tags_json, updated_at
            FROM notes_index
            WHERE note_type = ?1
            ORDER BY updated_at DESC, title COLLATE NOCASE ASC, id ASC
            "#,
        )?;
        let rows = stmt.query_map(params![nt], map_note_summary_row)?;
        for row in rows {
            notes.push(row?);
        }
    } else {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, title, note_type, file_path, tags_json, updated_at
            FROM notes_index
            ORDER BY updated_at DESC, title COLLATE NOCASE ASC, id ASC
            "#,
        )?;
        let rows = stmt.query_map([], map_note_summary_row)?;
        for row in rows {
            notes.push(row?);
        }
    }

    Ok(notes)
}

/// Lee el detalle completo (metadatos + cuerpo Markdown sin frontmatter) de una nota por su `id`.
pub fn read_note(state: &AppState, note_id: &str) -> CoreResult<NoteDetail> {
    let trimmed_id = note_id.trim();
    if trimmed_id.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador de nota no puede estar vacío".to_string(),
        ));
    }

    let conn = state.open_user_db()?;
    let summary = conn
        .query_row(
            r#"
            SELECT id, title, note_type, file_path, tags_json, updated_at
            FROM notes_index
            WHERE id = ?1
            "#,
            params![trimmed_id],
            map_note_summary_row,
        )
        .optional()?
        .ok_or_else(|| CoreError::NoteNotFound(trimmed_id.to_string()))?;

    let full_path = resolve_safe_note_path(state.notes_dir(), &summary.file_path)?;
    match fs::symlink_metadata(&full_path) {
        Ok(meta) if meta.file_type().is_symlink() => {
            return Err(CoreError::InvalidInput(format!(
                "Symlink no permitido al leer nota: '{}'",
                summary.file_path
            )));
        }
        Ok(meta) if meta.file_type().is_file() => {}
        Ok(_) => return Err(CoreError::NoteNotFound(trimmed_id.to_string())),
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            return Err(CoreError::NoteNotFound(trimmed_id.to_string()));
        }
        Err(err) => return Err(CoreError::Io(err)),
    }

    let raw_content = fs::read_to_string(&full_path)?;
    let (_, markdown_body) = split_frontmatter(&raw_content);

    Ok(NoteDetail {
        summary,
        markdown_body: markdown_body.to_string(),
    })
}

/// Crea o actualiza una nota Markdown con frontmatter YAML de forma atómica en disco
/// y actualiza `notes_index`, `note_backlinks` y `global_fts` en una sola transacción SQLite.
pub fn save_note(
    state: &AppState,
    note_id: Option<&str>,
    title: &str,
    note_type: &str,
    tags: &[String],
    markdown_body: &str,
) -> CoreResult<NoteSummary> {
    let validated_type = validate_note_type(note_type)?;
    let clean_title = title.trim();
    if clean_title.is_empty() {
        return Err(CoreError::InvalidInput(
            "El título de la nota no puede estar vacío".to_string(),
        ));
    }

    let clean_tags = sanitize_tags(tags);
    let requested_id = match note_id.map(str::trim).filter(|s| !s.is_empty()) {
        Some(id) => {
            validate_note_id(id)?;
            Some(id.to_string())
        }
        None => None,
    };

    let mut conn = state.open_user_db()?;
    let existing = match requested_id.as_deref() {
        Some(id) => find_note_meta_by_id(&conn, id)?,
        None => None,
    };

    let now_unix = current_unix_secs();
    let now_iso = format_unix_timestamp_utc(now_unix);

    let (id, rel_file_path, created_at) = if let Some(meta) = existing {
        // Validar siempre la ruta almacenada antes de escribir.
        let _ = resolve_safe_note_path(state.notes_dir(), &meta.file_path)?;
        (meta.id, meta.file_path, meta.created_at)
    } else {
        let new_id = requested_id.unwrap_or_else(|| Uuid::new_v4().to_string());
        let file_path = choose_unique_note_rel_path(state.notes_dir(), &conn, clean_title, &new_id)?;
        (new_id, file_path, now_iso.clone())
    };

    let frontmatter = NoteFrontmatter {
        id: Some(id.clone()),
        title: Some(clean_title.to_string()),
        note_type: Some(validated_type.clone()),
        tags: clean_tags.clone(),
        created_at: Some(created_at.clone()),
        updated_at: Some(now_iso.clone()),
    };

    let rendered = serialize_markdown_with_frontmatter(&frontmatter, markdown_body)?;
    let full_path = resolve_safe_note_path(state.notes_dir(), &rel_file_path)?;
    write_file_atomically(state.notes_dir(), &full_path, rendered.as_bytes())?;

    let file_mtime = read_file_mtime_secs(&full_path).unwrap_or(now_unix);
    let analysis = analyze_markdown(markdown_body);

    let summary = NoteSummary {
        id: id.clone(),
        title: clean_title.to_string(),
        note_type: validated_type,
        file_path: rel_file_path,
        tags: clean_tags,
        updated_at: now_iso,
    };

    upsert_note_in_db(
        &mut conn,
        &summary,
        &created_at,
        file_mtime,
        &analysis.plain_text,
        &analysis.citations,
    )?;

    debug!(
        note_id = %summary.id,
        file_path = %summary.file_path,
        backlinks = analysis.citations.len(),
        "Nota guardada e indexada atómicamente"
    );

    Ok(summary)
}

/// Obtiene los backlinks de notas/sermones que citan el versículo `(book_number, chapter, verse)`.
///
/// Soporta versículos exactos, rangos (`verse_start <= verse AND verse_end >= verse`)
/// y citas de capítulo completo (`verse_start = 0 AND verse_end = 0`).
pub fn get_backlinks_for_verse(
    state: &AppState,
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> CoreResult<Vec<Backlink>> {
    if book_number <= 0 || chapter <= 0 || verse <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia inválida para backlinks: book_number={book_number}, chapter={chapter}, verse={verse}"
        )));
    }

    let conn = state.open_user_db()?;
    let mut stmt = conn.prepare(
        r#"
        SELECT
            b.note_id,
            n.title,
            n.note_type,
            b.excerpt
        FROM note_backlinks b
        INNER JOIN notes_index n ON n.id = b.note_id
        WHERE b.book_number = ?1
          AND b.chapter = ?2
          AND (
              (b.verse_start <= ?3 AND b.verse_end >= ?3)
              OR (b.verse_start = 0 AND b.verse_end = 0)
          )
        ORDER BY
            CASE WHEN b.verse_start = 0 THEN 1 ELSE 0 END ASC,
            (b.verse_end - b.verse_start) ASC,
            n.updated_at DESC,
            n.title COLLATE NOCASE ASC,
            b.id ASC
        "#,
    )?;

    let rows = stmt.query_map(params![book_number, chapter, verse], |row| {
        Ok(Backlink {
            note_id: row.get(0)?,
            note_title: row.get(1)?,
            note_type: row.get(2)?,
            excerpt: row.get(3)?,
        })
    })?;

    let mut backlinks = Vec::new();
    for row in rows {
        backlinks.push(row?);
    }
    Ok(backlinks)
}

/// Reindexa un archivo `.md` individual dentro de `<notes_dir>/`.
///
/// Retorna `Ok(None)` si el archivo no es un `.md` indexable (ej. oculto, `.tmp`, symlink o inexistente).
pub fn reindex_note_file(state: &AppState, path: &Path) -> CoreResult<Option<NoteSummary>> {
    let resolved_path = resolve_input_note_path(state.notes_dir(), path)?;

    if !is_markdown_filename(&resolved_path) {
        return Ok(None);
    }

    match fs::symlink_metadata(&resolved_path) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                warn!(
                    path = %resolved_path.display(),
                    "Symlink ignorado durante reindex_note_file"
                );
                return Ok(None);
            }
            if !meta.file_type().is_file() {
                return Ok(None);
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(CoreError::Io(err)),
    }

    if path_traverses_symlink_under_root(state.notes_dir(), &resolved_path)? {
        warn!(
            path = %resolved_path.display(),
            "Componente intermedio symlink ignorado durante reindex_note_file"
        );
        return Ok(None);
    }

    let Some(rel_path) = relative_note_path_if_indexable(state.notes_dir(), &resolved_path)? else {
        return Ok(None);
    };

    let raw_content = fs::read_to_string(&resolved_path)?;
    let (frontmatter, markdown_body) = split_frontmatter(&raw_content);
    let analysis = analyze_markdown(markdown_body);

    let mut conn = state.open_user_db()?;
    let existing_by_path = find_note_meta_by_path(&conn, &rel_path)?;

    let id = match frontmatter
        .id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty() && validate_note_id(s).is_ok())
    {
        Some(fm_id) => fm_id.to_string(),
        None => existing_by_path
            .as_ref()
            .map(|m| m.id.clone())
            .unwrap_or_else(|| derive_stable_external_id(&rel_path)),
    };

    let file_stem = resolved_path
        .file_stem()
        .and_then(|s| s.to_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Sin título");

    let title = frontmatter
        .title
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| analysis.first_h1.clone())
        .unwrap_or_else(|| file_stem.to_string());

    let note_type = match frontmatter
        .note_type
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(raw_type) => match validate_note_type(raw_type) {
            Ok(valid) => valid,
            Err(_) => {
                warn!(
                    file_path = %rel_path,
                    note_type = raw_type,
                    "Tipo de nota desconocido en frontmatter externo; usando 'note'"
                );
                "note".to_string()
            }
        },
        None => "note".to_string(),
    };

    let tags = sanitize_tags(&frontmatter.tags);
    let file_mtime = read_file_mtime_secs(&resolved_path).unwrap_or_else(current_unix_secs);
    let mtime_iso = format_unix_timestamp_utc(file_mtime);

    let created_at = frontmatter
        .created_at
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .or_else(|| existing_by_path.as_ref().map(|m| m.created_at.clone()))
        .unwrap_or_else(|| mtime_iso.clone());

    let updated_at = frontmatter
        .updated_at
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .unwrap_or(mtime_iso);

    let summary = NoteSummary {
        id,
        title,
        note_type,
        file_path: rel_path,
        tags,
        updated_at,
    };

    upsert_note_in_db(
        &mut conn,
        &summary,
        &created_at,
        file_mtime,
        &analysis.plain_text,
        &analysis.citations,
    )?;

    debug!(
        note_id = %summary.id,
        file_path = %summary.file_path,
        backlinks = analysis.citations.len(),
        "Archivo Markdown reindexado"
    );

    Ok(Some(summary))
}

/// Elimina del índice SQLite (`notes_index`, `note_backlinks` por cascada y `global_fts`)
/// la nota asociada a `path`. Retorna `true` si existía y fue eliminada.
pub fn remove_note_by_path(state: &AppState, path: &Path) -> CoreResult<bool> {
    let Some(rel_path) = relative_note_path_for_removal(state.notes_dir(), path) else {
        return Ok(false);
    };

    let mut conn = state.open_user_db()?;
    let tx = conn.transaction()?;

    let existing_id: Option<String> = tx
        .query_row(
            "SELECT id FROM notes_index WHERE file_path = ?1",
            params![&rel_path],
            |row| row.get(0),
        )
        .optional()?;

    let Some(note_id) = existing_id else {
        return Ok(false);
    };

    tx.execute("DELETE FROM notes_index WHERE id = ?1", params![&note_id])?;
    tx.execute(
        "DELETE FROM global_fts WHERE source_type = ?1 AND source_id = ?2",
        params![NOTE_FTS_SOURCE_TYPE, &note_id],
    )?;
    tx.commit()?;

    debug!(
        note_id = %note_id,
        file_path = %rel_path,
        "Nota eliminada de notes_index, note_backlinks y global_fts"
    );

    Ok(true)
}

/// Escanea recursivamente `<notes_dir>/`, reindexa todos los archivos `.md` vigentes
/// y poda del índice los archivos que ya fueron eliminados del disco.
///
/// Retorna la cantidad de archivos Markdown indexados.
pub fn sync_notes_dir(state: &AppState) -> CoreResult<usize> {
    let notes_dir = state.notes_dir();
    if !notes_dir.exists() {
        fs::create_dir_all(notes_dir)?;
    }

    let mut markdown_files = Vec::new();
    collect_markdown_files_recursive(notes_dir, notes_dir, &mut markdown_files)?;
    markdown_files.sort();

    let mut active_rel_paths = HashSet::with_capacity(markdown_files.len());
    let mut indexed_count: usize = 0;

    for file_path in &markdown_files {
        match reindex_note_file(state, file_path) {
            Ok(Some(summary)) => {
                active_rel_paths.insert(summary.file_path);
                indexed_count += 1;
            }
            Ok(None) => {}
            Err(err) => {
                warn!(
                    path = %file_path.display(),
                    error = %err,
                    "No se pudo reindexar archivo Markdown durante sync_notes_dir"
                );
            }
        }
    }

    // Podar entradas huérfanas cuyos archivos ya no existen en disco.
    let mut conn = state.open_user_db()?;
    let tx = conn.transaction()?;
    let stale_notes: Vec<(String, String)> = {
        let mut stmt = tx.prepare("SELECT id, file_path FROM notes_index")?;
        let rows = stmt.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, file_path) = row?;
            if !active_rel_paths.contains(&file_path) {
                out.push((id, file_path));
            }
        }
        out
    };

    for (stale_id, stale_path) in &stale_notes {
        tx.execute("DELETE FROM notes_index WHERE id = ?1", params![stale_id])?;
        tx.execute(
            "DELETE FROM global_fts WHERE source_type = ?1 AND source_id = ?2",
            params![NOTE_FTS_SOURCE_TYPE, stale_id],
        )?;
        debug!(
            note_id = %stale_id,
            file_path = %stale_path,
            "Nota huérfana podada durante sync_notes_dir"
        );
    }
    tx.commit()?;

    Ok(indexed_count)
}

/// Extrae citas bíblicas desde un documento Markdown ignorando bloques de código y código inline.
pub fn extract_citations_from_markdown(markdown_body: &str) -> Vec<ExtractedCitation> {
    analyze_markdown(markdown_body).citations
}

fn upsert_note_in_db(
    conn: &mut Connection,
    summary: &NoteSummary,
    created_at: &str,
    file_mtime: i64,
    plain_text: &str,
    citations: &[ExtractedCitation],
) -> CoreResult<()> {
    let tags_json = serde_json::to_string(&summary.tags).map_err(|err| {
        CoreError::InvalidInput(format!("No se pudieron serializar las etiquetas: {err}"))
    })?;

    let tx = conn.transaction()?;

    // Si otro registro ocupaba el mismo file_path con un id distinto (ej. edición externa del frontmatter),
    // limpiar ese registro previo para no violar UNIQUE(file_path) ni dejar basura en global_fts.
    let conflicting_id: Option<String> = tx
        .query_row(
            "SELECT id FROM notes_index WHERE file_path = ?1 AND id != ?2",
            params![&summary.file_path, &summary.id],
            |row| row.get(0),
        )
        .optional()?;
    if let Some(old_id) = conflicting_id {
        tx.execute("DELETE FROM notes_index WHERE id = ?1", params![&old_id])?;
        tx.execute(
            "DELETE FROM global_fts WHERE source_type = ?1 AND source_id = ?2",
            params![NOTE_FTS_SOURCE_TYPE, &old_id],
        )?;
    }

    tx.execute(
        r#"
        INSERT INTO notes_index (
            id, file_path, title, note_type, tags_json, file_mtime, created_at, updated_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
        ON CONFLICT(id) DO UPDATE SET
            file_path  = excluded.file_path,
            title      = excluded.title,
            note_type  = excluded.note_type,
            tags_json  = excluded.tags_json,
            file_mtime = excluded.file_mtime,
            updated_at = excluded.updated_at
        "#,
        params![
            &summary.id,
            &summary.file_path,
            &summary.title,
            &summary.note_type,
            &tags_json,
            file_mtime,
            created_at,
            &summary.updated_at,
        ],
    )?;

    tx.execute(
        "DELETE FROM note_backlinks WHERE note_id = ?1",
        params![&summary.id],
    )?;

    if !citations.is_empty() {
        let mut bl_stmt = tx.prepare_cached(
            r#"
            INSERT INTO note_backlinks (
                note_id, book_number, chapter, verse_start, verse_end, excerpt
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
        )?;
        for citation in citations {
            bl_stmt.execute(params![
                &summary.id,
                citation.book_number,
                citation.chapter,
                citation.verse_start,
                citation.verse_end,
                &citation.excerpt,
            ])?;
        }
    }

    tx.execute(
        "DELETE FROM global_fts WHERE source_type = ?1 AND source_id = ?2",
        params![NOTE_FTS_SOURCE_TYPE, &summary.id],
    )?;

    let clean_title = strip_fts_sentinels(summary.title.trim());
    let clean_body = strip_fts_sentinels(plain_text.trim());
    if !clean_title.is_empty() || !clean_body.is_empty() {
        tx.execute(
            r#"
            INSERT INTO global_fts (
                source_type, source_id, location_key, title_label, body_text
            ) VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params![
                NOTE_FTS_SOURCE_TYPE,
                &summary.id,
                &summary.file_path,
                &clean_title,
                &clean_body,
            ],
        )?;
    }

    tx.commit()?;
    Ok(())
}

fn find_note_meta_by_id(conn: &Connection, note_id: &str) -> CoreResult<Option<StoredNoteMeta>> {
    let meta = conn
        .query_row(
            "SELECT id, file_path, created_at FROM notes_index WHERE id = ?1",
            params![note_id],
            |row| {
                Ok(StoredNoteMeta {
                    id: row.get(0)?,
                    file_path: row.get(1)?,
                    created_at: row.get(2)?,
                })
            },
        )
        .optional()?;
    Ok(meta)
}

fn find_note_meta_by_path(
    conn: &Connection,
    rel_file_path: &str,
) -> CoreResult<Option<StoredNoteMeta>> {
    let meta = conn
        .query_row(
            "SELECT id, file_path, created_at FROM notes_index WHERE file_path = ?1",
            params![rel_file_path],
            |row| {
                Ok(StoredNoteMeta {
                    id: row.get(0)?,
                    file_path: row.get(1)?,
                    created_at: row.get(2)?,
                })
            },
        )
        .optional()?;
    Ok(meta)
}

fn map_note_summary_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<NoteSummary> {
    let tags_json: String = row.get(4)?;
    let tags: Vec<String> = serde_json::from_str(&tags_json).unwrap_or_default();
    Ok(NoteSummary {
        id: row.get(0)?,
        title: row.get(1)?,
        note_type: row.get(2)?,
        file_path: row.get(3)?,
        tags,
        updated_at: row.get(5)?,
    })
}

fn validate_note_id(id: &str) -> CoreResult<()> {
    if id.is_empty()
        || id.len() > 128
        || id.contains('/')
        || id.contains('\\')
        || id.contains("..")
        || id.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de nota inválido: '{id}'"
        )));
    }
    Ok(())
}

fn sanitize_tags(tags: &[String]) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for tag in tags {
        let trimmed = tag.trim();
        if !trimmed.is_empty() && seen.insert(trimmed.to_string()) {
            out.push(trimmed.to_string());
        }
    }
    out
}

fn deserialize_flexible_tags<'de, D>(deserializer: D) -> Result<Vec<String>, D::Error>
where
    D: Deserializer<'de>,
{
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum TagsRepr {
        List(Vec<String>),
        Single(String),
        Null,
    }

    match Option::<TagsRepr>::deserialize(deserializer)? {
        Some(TagsRepr::List(items)) => Ok(items),
        Some(TagsRepr::Single(single)) => Ok(single
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .collect()),
        Some(TagsRepr::Null) | None => Ok(Vec::new()),
    }
}

fn split_frontmatter(raw: &str) -> (NoteFrontmatter, &str) {
    let content = raw.strip_prefix('\u{FEFF}').unwrap_or(raw);

    let after_open = if let Some(rest) = content.strip_prefix("---\r\n") {
        rest
    } else if let Some(rest) = content.strip_prefix("---\n") {
        rest
    } else {
        return (NoteFrontmatter::default(), content);
    };

    let mut offset = 0usize;
    for line in after_open.split_inclusive('\n') {
        let line_no_nl = line.trim_end_matches(&['\r', '\n'][..]);
        if line_no_nl.trim() == "---" || line_no_nl.trim() == "..." {
            let yaml_block = &after_open[..offset];
            let body = &after_open[offset + line.len()..];
            let parsed = match serde_yaml::from_str::<NoteFrontmatter>(yaml_block) {
                Ok(fm) => fm,
                Err(err) => {
                    warn!(error = %err, "Frontmatter YAML malformado; se usarán metadatos por defecto");
                    NoteFrontmatter::default()
                }
            };
            return (parsed, body);
        }
        offset += line.len();
    }

    // También soportar cierre al final del archivo sin salto de línea final.
    if after_open.trim_end() == "---" || after_open.trim_end() == "..." {
        return (NoteFrontmatter::default(), "");
    }

    (NoteFrontmatter::default(), content)
}

fn serialize_markdown_with_frontmatter(
    frontmatter: &NoteFrontmatter,
    markdown_body: &str,
) -> CoreResult<String> {
    let yaml = serde_yaml::to_string(frontmatter).map_err(|err| {
        CoreError::InvalidInput(format!("No se pudo serializar el frontmatter YAML: {err}"))
    })?;
    let mut out = String::with_capacity(yaml.len() + markdown_body.len() + 16);
    out.push_str("---\n");
    out.push_str(&yaml);
    if !yaml.ends_with('\n') {
        out.push('\n');
    }
    out.push_str("---\n");
    out.push_str(markdown_body);
    Ok(out)
}

/// Resuelve una ruta relativa dentro de `notes_dir` previniendo path traversal y symlink traversal.
pub(crate) fn resolve_safe_note_path(notes_dir: &Path, rel_file_path: &str) -> CoreResult<PathBuf> {
    let rel = Path::new(rel_file_path);
    if rel_file_path.trim().is_empty()
        || rel.is_absolute()
        || rel
            .components()
            .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
        || !rel.components().any(|c| matches!(c, Component::Normal(_)))
    {
        return Err(CoreError::InvalidInput(format!(
            "Ruta relativa de nota inválida (posible path traversal): '{rel_file_path}'"
        )));
    }

    let candidate = notes_dir.join(rel);
    ensure_contained_no_symlinks(notes_dir, &candidate)
}

/// Verifica que `candidate` (incluyendo todos los componentes existentes dentro de `notes_dir`)
/// no atraviese ningún symlink y permanezca contenido dentro de `fs::canonicalize(notes_dir)`.
pub(crate) fn ensure_contained_no_symlinks(
    notes_dir: &Path,
    candidate: &Path,
) -> CoreResult<PathBuf> {
    let canon_root = fs::canonicalize(notes_dir)?;
    let rel = candidate
        .strip_prefix(notes_dir)
        .or_else(|_| candidate.strip_prefix(&canon_root))
        .map_err(|_| {
            CoreError::InvalidInput(format!(
                "La ruta '{}' está fuera del directorio de notas '{}'",
                candidate.display(),
                notes_dir.display()
            ))
        })?;

    if rel
        .components()
        .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
    {
        return Err(CoreError::InvalidInput(format!(
            "Ruta de nota inválida (posible path traversal): '{}'",
            candidate.display()
        )));
    }

    let mut current = notes_dir.to_path_buf();
    let mut deepest_existing = notes_dir.to_path_buf();
    let mut remaining_components: Vec<&std::ffi::OsStr> = Vec::new();
    let mut missing_seen = false;

    for comp in rel.components() {
        match comp {
            Component::CurDir => {}
            Component::Normal(part) => {
                if missing_seen {
                    remaining_components.push(part);
                    continue;
                }
                current.push(part);
                match fs::symlink_metadata(&current) {
                    Ok(meta) => {
                        if meta.file_type().is_symlink() {
                            return Err(CoreError::InvalidInput(format!(
                                "Symlink no permitido dentro del directorio de notas: '{}'",
                                current.display()
                            )));
                        }
                        deepest_existing = current.clone();
                    }
                    Err(err) if err.kind() == io::ErrorKind::NotFound => {
                        missing_seen = true;
                        remaining_components.push(part);
                    }
                    Err(err) => return Err(CoreError::Io(err)),
                }
            }
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(CoreError::InvalidInput(format!(
                    "Ruta de nota inválida: '{}'",
                    candidate.display()
                )));
            }
        }
    }

    let canon_existing = fs::canonicalize(&deepest_existing)?;
    if !canon_existing.starts_with(&canon_root) {
        return Err(CoreError::InvalidInput(format!(
            "Ruta resuelta fuera del directorio de notas: '{}'",
            candidate.display()
        )));
    }

    let mut safe_path = canon_existing;
    for part in remaining_components {
        safe_path.push(part);
    }
    Ok(safe_path)
}

fn resolve_input_note_path(notes_dir: &Path, path: &Path) -> CoreResult<PathBuf> {
    if path.is_absolute() {
        return Ok(path.to_path_buf());
    }

    if path.as_os_str().is_empty()
        || path
            .components()
            .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
    {
        return Err(CoreError::InvalidInput(format!(
            "Ruta relativa de nota inválida (posible path traversal): '{}'",
            path.display()
        )));
    }

    Ok(notes_dir.join(path))
}

fn path_traverses_symlink_under_root(notes_dir: &Path, candidate: &Path) -> CoreResult<bool> {
    let canon_root = fs::canonicalize(notes_dir)?;
    let rel = if let Ok(r) = candidate.strip_prefix(notes_dir) {
        r
    } else if let Ok(r) = candidate.strip_prefix(&canon_root) {
        r
    } else {
        return Ok(false);
    };

    let base = if candidate.starts_with(notes_dir) {
        notes_dir
    } else {
        &canon_root
    };
    let mut current = base.to_path_buf();
    for comp in rel.components() {
        if let Component::Normal(part) = comp {
            current.push(part);
            match fs::symlink_metadata(&current) {
                Ok(meta) => {
                    if meta.file_type().is_symlink() {
                        return Ok(true);
                    }
                }
                Err(err) if err.kind() == io::ErrorKind::NotFound => break,
                Err(err) => return Err(CoreError::Io(err)),
            }
        }
    }

    Ok(false)
}

fn write_file_atomically(notes_dir: &Path, dest: &Path, content: &[u8]) -> CoreResult<()> {
    let safe_dest = ensure_contained_no_symlinks(notes_dir, dest)?;

    if let Some(parent) = safe_dest.parent() {
        fs::create_dir_all(parent)?;
        let _ = ensure_contained_no_symlinks(notes_dir, parent)?;
    }

    let tmp_name = format!(".sela_note_{}.tmp", Uuid::new_v4().simple());
    let tmp_path = safe_dest.with_file_name(tmp_name);

    let write_result: CoreResult<()> = (|| {
        let mut file = File::create(&tmp_path)?;
        file.write_all(content)?;
        file.sync_all()?;
        Ok(())
    })();

    if let Err(err) = write_result {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    // Revalidar destino justo antes de renombrar para evitar sobrescribir un symlink.
    if let Err(err) = ensure_contained_no_symlinks(notes_dir, &safe_dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    if let Err(err) = fs::rename(&tmp_path, &safe_dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(CoreError::Io(err));
    }

    Ok(())
}

fn choose_unique_note_rel_path(
    notes_dir: &Path,
    conn: &Connection,
    title: &str,
    note_id: &str,
) -> CoreResult<String> {
    let title_slug = slugify_note_name(title);
    let short_id = slugify_note_name(note_id);
    let short_suffix = short_id.get(..8).unwrap_or(&short_id);

    let base = if short_suffix.is_empty() {
        title_slug.clone()
    } else {
        format!("{title_slug}-{short_suffix}")
    };

    let candidate = format!("{base}.md");
    if fs::symlink_metadata(notes_dir.join(&candidate)).is_err()
        && find_note_meta_by_path(conn, &candidate)?.is_none()
    {
        return Ok(candidate);
    }

    let mut counter: u32 = 2;
    loop {
        let numbered = format!("{base}-{counter}.md");
        if fs::symlink_metadata(notes_dir.join(&numbered)).is_err()
            && find_note_meta_by_path(conn, &numbered)?.is_none()
        {
            return Ok(numbered);
        }
        counter = counter.saturating_add(1);
    }
}

fn slugify_note_name(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut last_sep = true;

    for ch in input.chars() {
        let mapped = match ch {
            'á' | 'à' | 'ä' | 'â' | 'Á' | 'À' | 'Ä' | 'Â' => 'a',
            'é' | 'è' | 'ë' | 'ê' | 'É' | 'È' | 'Ë' | 'Ê' => 'e',
            'í' | 'ì' | 'ï' | 'î' | 'Í' | 'Ì' | 'Ï' | 'Î' => 'i',
            'ó' | 'ò' | 'ö' | 'ô' | 'Ó' | 'Ò' | 'Ö' | 'Ô' => 'o',
            'ú' | 'ù' | 'ü' | 'û' | 'Ú' | 'Ù' | 'Ü' | 'Û' => 'u',
            'ñ' | 'Ñ' => 'n',
            other => other.to_ascii_lowercase(),
        };

        if mapped.is_ascii_alphanumeric() {
            out.push(mapped);
            last_sep = false;
        } else if !last_sep {
            out.push('-');
            last_sep = true;
        }
    }

    while out.ends_with('-') {
        out.pop();
    }

    if out.len() > 48 {
        out.truncate(48);
        while out.ends_with('-') {
            out.pop();
        }
    }

    if out.is_empty() {
        "nota".to_string()
    } else {
        out
    }
}

fn derive_stable_external_id(rel_path: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(rel_path.as_bytes());
    let digest = hex::encode(hasher.finalize());
    let prefix = digest.get(..16).unwrap_or(&digest);
    format!("ext_{prefix}")
}

/// Comprueba si `path` es un archivo `.md` indexable dentro de `notes_dir` y devuelve
/// su ruta relativa normalizada con separadores `/`.
pub(crate) fn is_markdown_filename(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
        return false;
    };
    if name.starts_with('.') {
        return false;
    }
    let lower = name.to_ascii_lowercase();
    lower.ends_with(".md") && !lower.ends_with(".tmp")
}

fn relative_note_path_if_indexable(notes_dir: &Path, path: &Path) -> CoreResult<Option<String>> {
    if !is_markdown_filename(path) {
        return Ok(None);
    }

    let rel = match strip_notes_dir_prefix(notes_dir, path, true) {
        Some(r) => r,
        None => {
            return Err(CoreError::InvalidInput(format!(
                "La ruta '{}' está fuera del directorio de notas '{}'",
                path.display(),
                notes_dir.display()
            )));
        }
    };

    if has_hidden_or_unsafe_component(&rel) {
        return Ok(None);
    }

    Ok(Some(normalize_rel_path_string(&rel)))
}

fn relative_note_path_for_removal(notes_dir: &Path, path: &Path) -> Option<String> {
    if !is_markdown_filename(path) {
        return None;
    }

    let rel = strip_notes_dir_prefix(notes_dir, path, false)?;
    if has_hidden_or_unsafe_component(&rel) {
        return None;
    }

    Some(normalize_rel_path_string(&rel))
}

fn strip_notes_dir_prefix(
    notes_dir: &Path,
    path: &Path,
    canonicalize_target: bool,
) -> Option<PathBuf> {
    let canon_root = fs::canonicalize(notes_dir).ok()?;

    if canonicalize_target {
        let candidate = if path.is_absolute() {
            path.to_path_buf()
        } else {
            if path
                .components()
                .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
            {
                return None;
            }
            notes_dir.join(path)
        };

        let canon_target = fs::canonicalize(&candidate).ok()?;
        if !canon_target.starts_with(&canon_root) {
            return None;
        }
        return canon_target.strip_prefix(&canon_root).ok().map(Path::to_path_buf);
    }

    if !path.is_absolute() {
        return Some(path.to_path_buf());
    }

    if let Ok(stripped) = path.strip_prefix(notes_dir) {
        return Some(stripped.to_path_buf());
    }

    if let Ok(stripped) = path.strip_prefix(&canon_root) {
        return Some(stripped.to_path_buf());
    }

    if let Some(parent) = path.parent() {
        if let (Ok(canon_parent), Some(file_name)) = (fs::canonicalize(parent), path.file_name()) {
            let reconstructed = canon_parent.join(file_name);
            if let Ok(stripped) = reconstructed.strip_prefix(&canon_root) {
                return Some(stripped.to_path_buf());
            }
        }
    }

    None
}

fn has_hidden_or_unsafe_component(rel: &Path) -> bool {
    let mut empty = true;
    for comp in rel.components() {
        empty = false;
        match comp {
            Component::Normal(part) => {
                if part.to_str().is_none_or(|s| s.is_empty() || s.starts_with('.')) {
                    return true;
                }
            }
            Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => return true,
        }
    }
    empty
}

fn normalize_rel_path_string(rel: &Path) -> String {
    rel.components()
        .filter_map(|c| match c {
            Component::Normal(part) => part.to_str(),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}

fn collect_markdown_files_recursive(
    root: &Path,
    dir: &Path,
    out: &mut Vec<PathBuf>,
) -> CoreResult<()> {
    let entries = fs::read_dir(dir)?;
    for entry_res in entries {
        let entry = entry_res?;
        let path = entry.path();
        let file_name = entry.file_name();
        if file_name.to_str().is_none_or(|s| s.starts_with('.')) {
            continue;
        }

        let file_type = entry.file_type()?;
        if file_type.is_symlink() {
            continue;
        }

        if file_type.is_dir() {
            collect_markdown_files_recursive(root, &path, out)?;
        } else if file_type.is_file() && is_markdown_filename(&path) {
            if let Ok(Some(_)) = relative_note_path_if_indexable(root, &path) {
                out.push(path);
            }
        }
    }
    Ok(())
}

fn analyze_markdown(markdown_body: &str) -> ParsedMarkdownAnalysis {
    let parser = Parser::new_ext(markdown_body, Options::all());

    let mut first_h1: Option<String> = None;
    let mut in_h1 = false;
    let mut current_h1 = String::new();
    let mut code_block_depth: usize = 0;

    let mut prose_blocks: Vec<String> = Vec::new();
    let mut current_block = String::new();
    let mut pending_links: Vec<(String, usize)> = Vec::new();
    let mut fts_chunks: Vec<String> = Vec::new();

    for event in parser {
        match event {
            Event::Start(Tag::CodeBlock(_)) => {
                flush_prose_block(&mut current_block, &mut prose_blocks);
                code_block_depth = code_block_depth.saturating_add(1);
            }
            Event::End(TagEnd::CodeBlock) => {
                code_block_depth = code_block_depth.saturating_sub(1);
            }
            Event::Start(Tag::Heading { level, .. }) if code_block_depth == 0 => {
                flush_prose_block(&mut current_block, &mut prose_blocks);
                if level == HeadingLevel::H1 && first_h1.is_none() {
                    in_h1 = true;
                    current_h1.clear();
                }
            }
            Event::End(TagEnd::Heading(level)) if code_block_depth == 0 => {
                if level == HeadingLevel::H1 && in_h1 {
                    let trimmed = collapse_whitespace(&current_h1);
                    if !trimmed.is_empty() {
                        first_h1 = Some(trimmed);
                    }
                    in_h1 = false;
                }
                flush_prose_block(&mut current_block, &mut prose_blocks);
            }
            Event::Start(Tag::Paragraph | Tag::Item | Tag::TableCell | Tag::BlockQuote(_))
                if code_block_depth == 0 =>
            {
                flush_prose_block(&mut current_block, &mut prose_blocks);
            }
            Event::End(TagEnd::Paragraph | TagEnd::Item | TagEnd::TableCell | TagEnd::BlockQuote(_))
                if code_block_depth == 0 =>
            {
                flush_prose_block(&mut current_block, &mut prose_blocks);
            }
            Event::Start(Tag::Link { dest_url, .. }) if code_block_depth == 0 => {
                let url = dest_url.as_ref();
                if url.starts_with("bible://ref/") {
                    pending_links.push((url.to_string(), prose_blocks.len()));
                }
            }
            Event::Text(text) if code_block_depth == 0 => {
                let s = text.as_ref();
                if in_h1 {
                    current_h1.push_str(s);
                }
                current_block.push_str(s);
                fts_chunks.push(s.to_string());
            }
            Event::Code(_) if code_block_depth == 0 => {
                // Evitar analizar código inline como cita bíblica, manteniendo separación de palabras.
                if !current_block.ends_with(char::is_whitespace) {
                    current_block.push(' ');
                }
            }
            Event::SoftBreak | Event::HardBreak if code_block_depth == 0 => {
                if !current_block.ends_with(char::is_whitespace) {
                    current_block.push(' ');
                }
                fts_chunks.push(" ".to_string());
            }
            _ => {}
        }
    }

    flush_prose_block(&mut current_block, &mut prose_blocks);

    let mut citations = Vec::new();
    let mut seen_keys: HashSet<(i32, i32, i32, i32)> = HashSet::new();

    for block in &prose_blocks {
        extract_citations_from_prose_block(block, &mut citations, &mut seen_keys);
    }

    for (uri, block_idx) in pending_links {
        if let Some((book_number, chapter, verse_start, verse_end)) = parse_bible_ref_uri(&uri) {
            let key = (book_number, chapter, verse_start, verse_end);
            if seen_keys.insert(key) {
                let excerpt = prose_blocks
                    .get(block_idx)
                    .map(|b| truncate_excerpt_from_start(b))
                    .filter(|e| !e.is_empty())
                    .unwrap_or_else(|| uri.clone());
                citations.push(ExtractedCitation {
                    book_number,
                    chapter,
                    verse_start,
                    verse_end,
                    excerpt,
                });
            }
        }
    }

    let plain_text = collapse_whitespace(&fts_chunks.join(" "));

    ParsedMarkdownAnalysis {
        first_h1,
        plain_text,
        citations,
    }
}

fn flush_prose_block(current_block: &mut String, blocks: &mut Vec<String>) {
    let collapsed = collapse_whitespace(current_block);
    current_block.clear();
    if !collapsed.is_empty() {
        blocks.push(collapsed);
    }
}

fn citation_candidate_regex() -> Option<&'static Regex> {
    CITATION_CANDIDATE_RE
        .get_or_init(|| Regex::new(CITATION_CANDIDATE_PATTERN).ok())
        .as_ref()
}

fn extract_citations_from_prose_block(
    block: &str,
    out: &mut Vec<ExtractedCitation>,
    seen_keys: &mut HashSet<(i32, i32, i32, i32)>,
) {
    let Some(re) = citation_candidate_regex() else {
        return;
    };

    let mut cursor = 0usize;
    while cursor < block.len() {
        let Some(slice) = block.get(cursor..) else {
            break;
        };
        let Some(m) = re.find(slice) else {
            break;
        };

        let abs_start = cursor + m.start();
        let abs_end = cursor + m.end();
        let candidate = m.as_str();

        let prev_ok = block[..abs_start]
            .chars()
            .next_back()
            .is_none_or(|c| !c.is_alphanumeric());
        let next_char = block[abs_end..].chars().next();
        let next_ok = next_char.is_none_or(|c| !c.is_alphanumeric() && c != ':');

        if prev_ok && next_ok && !is_ambiguous_prose_false_positive(candidate) {
            if let Ok(parsed) = parse_reference(candidate) {
                let valid_chapter = book_by_number(parsed.book_number)
                    .is_some_and(|b| parsed.chapter <= b.chapter_count);
                if valid_chapter {
                    let (verse_start, verse_end) = match (parsed.verse_start, parsed.verse_end) {
                        (Some(vs), Some(ve)) => (vs, ve),
                        (Some(vs), None) => (vs, vs),
                        (None, _) => (0, 0),
                    };

                    let key = (parsed.book_number, parsed.chapter, verse_start, verse_end);
                    if seen_keys.insert(key) {
                        let excerpt = build_contextual_excerpt(block, abs_start, abs_end);
                        out.push(ExtractedCitation {
                            book_number: parsed.book_number,
                            chapter: parsed.chapter,
                            verse_start,
                            verse_end,
                            excerpt,
                        });
                    }
                    cursor = abs_end;
                    continue;
                }
            }
        }

        // Si el candidato no era una cita válida (ej. "dice 1" antes de "1 Juan 3:16"),
        // avanzar únicamente más allá de la primera palabra para no perder el prefijo numérico.
        cursor = advance_past_first_token(block, abs_start, abs_end);
    }
}

fn is_ambiguous_prose_false_positive(candidate: &str) -> bool {
    let trimmed = candidate.trim();
    let Some((book_raw, num_raw)) = split_candidate_book_and_num(trimmed) else {
        return true;
    };

    let has_verse_sep = num_raw.contains(':') || num_raw.contains(',') || num_raw.contains('.');
    let has_book_dot = book_raw.ends_with('.');
    let starts_upper = book_raw
        .chars()
        .next()
        .is_some_and(char::is_uppercase);
    let lower_book = book_raw.trim_end_matches('.').to_ascii_lowercase();

    // Palabras comunes de 2 letras en español (ej. "de 10:30", "la 3", "mi 2").
    if AMBIGUOUS_LOWERCASE_STOPWORDS.contains(&lower_book.as_str())
        && !starts_upper
        && !has_book_dot
    {
        return true;
    }

    // Para referencias sin versículo (solo capítulo), evitar falsos positivos con palabras comunes
    // en minúscula (ej. "el mar 3", "mal 2", "amo 4") y abreviaturas de 2 letras no numeradas.
    if !has_verse_sep {
        let is_numbered_book = book_raw
            .chars()
            .next()
            .is_some_and(|c| matches!(c, '1' | '2' | '3'));
        if !is_numbered_book {
            if lower_book.chars().count() <= 2 && !has_book_dot {
                return true;
            }
            if AMBIGUOUS_CHAPTER_ONLY_WORDS.contains(&lower_book.as_str())
                && !starts_upper
                && !has_book_dot
            {
                return true;
            }
        }
    }

    false
}

fn split_candidate_book_and_num(candidate: &str) -> Option<(&str, &str)> {
    let mut seen_alpha = false;
    for (idx, ch) in candidate.char_indices() {
        if ch.is_ascii_digit() {
            if seen_alpha {
                let (book, num) = candidate.split_at(idx);
                return Some((book.trim(), num.trim()));
            }
        } else if ch.is_alphabetic() {
            seen_alpha = true;
        }
    }
    None
}

fn advance_past_first_token(block: &str, abs_start: usize, abs_end: usize) -> usize {
    let Some(slice) = block.get(abs_start..abs_end) else {
        return block.len();
    };
    if let Some(ws_rel) = slice.find(char::is_whitespace) {
        let after_token = abs_start + ws_rel;
        if after_token > abs_start {
            return after_token;
        }
    }
    if let Some(ch) = slice.chars().next() {
        abs_start + ch.len_utf8()
    } else {
        abs_end.max(abs_start + 1)
    }
}

/// Parsea una URI interna `bible://ref/<book>/<chapter>` o `bible://ref/<book>/<chapter>/<verse>`
/// (también soporta rango `bible://ref/<book>/<chapter>/<v_start>-<v_end>`).
fn parse_bible_ref_uri(uri: &str) -> Option<(i32, i32, i32, i32)> {
    let rest = uri.trim().strip_prefix("bible://ref/")?;
    let mut parts = rest.split('/');
    let book_number: i32 = parts.next()?.parse().ok()?;
    let chapter: i32 = parts.next()?.parse().ok()?;
    if book_number <= 0 || chapter <= 0 {
        return None;
    }

    let Some(verse_part) = parts.next() else {
        return Some((book_number, chapter, 0, 0));
    };

    if verse_part.is_empty() {
        return Some((book_number, chapter, 0, 0));
    }

    if let Some((vs_str, ve_str)) = verse_part.split_once('-') {
        let vs: i32 = vs_str.parse().ok()?;
        let ve: i32 = ve_str.parse().ok()?;
        if vs > 0 && ve >= vs {
            return Some((book_number, chapter, vs, ve));
        }
        return None;
    }

    let vs: i32 = verse_part.parse().ok()?;
    if vs > 0 {
        Some((book_number, chapter, vs, vs))
    } else {
        None
    }
}

/// Construye un extracto legible alrededor de `[match_start..match_end]` respetando estrictamente
/// los límites de caracteres UTF-8.
fn build_contextual_excerpt(text: &str, match_start: usize, match_end: usize) -> String {
    let safe_start = text.floor_char_boundary_compat(match_start);
    let safe_end = text.ceil_char_boundary_compat(match_end);

    let before_chars: Vec<(usize, char)> = text[..safe_start].char_indices().collect();
    let mut slice_start = if before_chars.len() > EXCERPT_BEFORE_CHARS {
        before_chars[before_chars.len() - EXCERPT_BEFORE_CHARS].0
    } else {
        0
    };

    // Ajustar hacia adelante hasta el inicio de una palabra si cortamos al medio.
    if slice_start > 0 {
        if let Some(rel_ws) = text[slice_start..safe_start].find(char::is_whitespace) {
            let candidate = slice_start + rel_ws;
            if let Some(next_non_ws) = text[candidate..safe_start].find(|c: char| !c.is_whitespace())
            {
                slice_start = candidate + next_non_ws;
            }
        }
    }

    let after_slice = &text[safe_end..];
    let after_chars: Vec<(usize, char)> = after_slice.char_indices().collect();
    let mut slice_end = if after_chars.len() > EXCERPT_AFTER_CHARS {
        safe_end + after_chars[EXCERPT_AFTER_CHARS].0
    } else {
        text.len()
    };

    // Ajustar hacia atrás hasta el final de una palabra si cortamos al medio.
    if slice_end < text.len() {
        if let Some(rel_ws) = text[safe_end..slice_end].rfind(char::is_whitespace) {
            if rel_ws > 0 {
                slice_end = safe_end + rel_ws;
            }
        }
    }

    let core = text[slice_start..slice_end].trim();
    let mut excerpt = String::with_capacity(core.len() + 6);
    if slice_start > 0 {
        excerpt.push('…');
    }
    excerpt.push_str(core);
    if slice_end < text.len() {
        excerpt.push('…');
    }

    if excerpt.chars().count() > EXCERPT_MAX_CHARS {
        let mut truncated: String = excerpt.chars().take(EXCERPT_MAX_CHARS.saturating_sub(1)).collect();
        truncated = truncated.trim_end().to_string();
        truncated.push('…');
        truncated
    } else {
        excerpt
    }
}

fn truncate_excerpt_from_start(text: &str) -> String {
    let trimmed = text.trim();
    if trimmed.chars().count() <= EXCERPT_MAX_CHARS {
        return trimmed.to_string();
    }
    let mut truncated: String = trimmed
        .chars()
        .take(EXCERPT_MAX_CHARS.saturating_sub(1))
        .collect();
    if let Some(last_ws) = truncated.rfind(char::is_whitespace) {
        if last_ws > 40 {
            truncated.truncate(last_ws);
        }
    }
    truncated = truncated.trim_end().to_string();
    truncated.push('…');
    truncated
}

trait StrBoundaryCompat {
    fn floor_char_boundary_compat(&self, idx: usize) -> usize;
    fn ceil_char_boundary_compat(&self, idx: usize) -> usize;
}

impl StrBoundaryCompat for str {
    fn floor_char_boundary_compat(&self, idx: usize) -> usize {
        let mut i = idx.min(self.len());
        while i > 0 && !self.is_char_boundary(i) {
            i -= 1;
        }
        i
    }

    fn ceil_char_boundary_compat(&self, idx: usize) -> usize {
        let mut i = idx.min(self.len());
        while i < self.len() && !self.is_char_boundary(i) {
            i += 1;
        }
        i
    }
}

fn collapse_whitespace(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut pending_space = false;
    for ch in input.chars() {
        if ch.is_whitespace() {
            if !out.is_empty() {
                pending_space = true;
            }
        } else {
            if pending_space {
                out.push(' ');
                pending_space = false;
            }
            out.push(ch);
        }
    }
    out
}

fn strip_fts_sentinels(input: &str) -> String {
    if !input.contains('\u{E000}') && !input.contains('\u{E001}') {
        return input.to_string();
    }
    input
        .chars()
        .filter(|&c| c != '\u{E000}' && c != '\u{E001}')
        .collect()
}

fn current_unix_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .ok()
        .and_then(|d| i64::try_from(d.as_secs()).ok())
        .unwrap_or(0)
}

fn read_file_mtime_secs(path: &Path) -> Option<i64> {
    let metadata = fs::metadata(path).ok()?;
    let modified = metadata.modified().ok()?;
    let duration = modified.duration_since(UNIX_EPOCH).ok()?;
    i64::try_from(duration.as_secs()).ok()
}

/// Formatea segundos Unix como timestamp ISO-8601 UTC (`YYYY-MM-DDTHH:MM:SSZ`) sin dependencias externas.
pub(crate) fn format_unix_timestamp_utc(unix_secs: i64) -> String {
    let clamped = unix_secs.max(0);
    let days = clamped / 86_400;
    let secs_of_day = clamped % 86_400;
    let hour = secs_of_day / 3_600;
    let minute = (secs_of_day % 3_600) / 60;
    let second = secs_of_day % 60;

    // Algoritmo civil_from_days (Howard Hinnant, dominio público).
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = z - era * 146_097; // [0, 146096]
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365; // [0, 399]
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100); // [0, 365]
    let mp = (5 * doy + 2) / 153; // [0, 11]
    let day = doy - (153 * mp + 2) / 5 + 1; // [1, 31]
    let month = mp + if mp < 10 { 3 } else { -9 }; // [1, 12]
    let year = y + i64::from(month <= 2);

    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}Z")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::search::{search_global, SearchFilters};
    use tempfile::tempdir;

    fn init_test_state() -> (tempfile::TempDir, AppState) {
        let dir = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(dir.path().join("data"), dir.path().join("notes")).unwrap();
        (dir, state)
    }

    #[test]
    fn citation_regex_compiles_and_timestamp_formats_correctly() {
        assert!(citation_candidate_regex().is_some());
        assert_eq!(format_unix_timestamp_utc(0), "1970-01-01T00:00:00Z");
        assert_eq!(
            format_unix_timestamp_utc(1_700_000_000),
            "2023-11-14T22:13:20Z"
        );
    }

    #[test]
    fn crud_save_read_list_updates_frontmatter_atomically() {
        let (_dir, state) = init_test_state();

        let body_v1 = "# Sermón de la Gracia\n\nMeditamos en Juan 3:16 y 1ª Corintios 13:4–7.\n";
        let created = save_note(
            &state,
            None,
            "Sermón de la Gracia",
            "sermon",
            &["gracia".to_string(), "evangelio".to_string(), "gracia".to_string()],
            body_v1,
        )
        .unwrap();

        assert!(!created.id.is_empty());
        assert_eq!(created.title, "Sermón de la Gracia");
        assert_eq!(created.note_type, "sermon");
        assert_eq!(created.tags, vec!["gracia", "evangelio"]);
        assert!(created.file_path.ends_with(".md"));

        let disk_path = state.notes_dir().join(&created.file_path);
        assert!(disk_path.is_file());
        let raw_on_disk = fs::read_to_string(&disk_path).unwrap();
        assert!(raw_on_disk.starts_with("---\n"));
        assert!(raw_on_disk.contains("note_type: sermon"));
        assert!(raw_on_disk.contains("title: Sermón de la Gracia"));

        // Leer nota y verificar roundtrip exacto del cuerpo Markdown.
        let detail = read_note(&state, &created.id).unwrap();
        assert_eq!(detail.summary.id, created.id);
        assert_eq!(detail.markdown_body, body_v1);

        // Guardar una segunda nota de tipo "note".
        let note2 = save_note(
            &state,
            None,
            "Estudio de Daniel",
            "note",
            &["profecía".to_string()],
            "Repaso de Dan 8:14 y Apoc 14:6.",
        )
        .unwrap();

        let all = list_notes(&state, None).unwrap();
        assert_eq!(all.len(), 2);

        let sermons = list_notes(&state, Some("sermon")).unwrap();
        assert_eq!(sermons.len(), 1);
        assert_eq!(sermons[0].id, created.id);

        let notes_only = list_notes(&state, Some("note")).unwrap();
        assert_eq!(notes_only.len(), 1);
        assert_eq!(notes_only[0].id, note2.id);

        // Actualizar la nota existente manteniendo su mismo id y file_path.
        let updated = save_note(
            &state,
            Some(&created.id),
            "Sermón de la Gracia (Revisado)",
            "sermon",
            &["amor".to_string()],
            "Nuevo texto con Rom 8:28.",
        )
        .unwrap();
        assert_eq!(updated.id, created.id);
        assert_eq!(updated.file_path, created.file_path);
        assert_eq!(updated.title, "Sermón de la Gracia (Revisado)");
        assert_eq!(updated.tags, vec!["amor"]);

        let detail_v2 = read_note(&state, &created.id).unwrap();
        assert_eq!(detail_v2.markdown_body, "Nuevo texto con Rom 8:28.");

        // Validar rechazo de note_type inválido y lectura de nota inexistente.
        assert!(matches!(
            save_note(&state, None, "Test", "invalido", &[], "hola"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            read_note(&state, "no_existe"),
            Err(CoreError::NoteNotFound(_))
        ));
    }

    #[test]
    fn extracts_spanish_citations_ignores_code_blocks_and_populates_backlinks_and_fts() {
        let (_dir, state) = init_test_state();

        let markdown = r#"# Estudio sobre el Amor

Como dice 1 Juan 4:8, Dios es amor. También meditemos en Jn 3:16-18,
en 1ª Corintios 13:4–7, en Sal 23 y en Jud 24-25.
Además tenemos un enlace [ver Daniel](bible://ref/340/8/14).

La reunión será de 10:30 a 12:00 en la iglesia, no de 3 horas ni en el mar 5.

```markdown
No debe indexar Mateo 5:3 ni Apoc 22:20 dentro de bloques de código.
```

Tampoco debe indexar `Lucas 15:11` dentro de código inline.
"#;

        let saved = save_note(
            &state,
            None,
            "Estudio sobre el Amor",
            "sermon",
            &["amor".to_string()],
            markdown,
        )
        .unwrap();

        // 1 Juan 4:8 (690, 4, 8)
        let bl_1jn = get_backlinks_for_verse(&state, 690, 4, 8).unwrap();
        assert_eq!(bl_1jn.len(), 1);
        assert_eq!(bl_1jn[0].note_id, saved.id);
        assert_eq!(bl_1jn[0].note_type, "sermon");
        assert!(bl_1jn[0].excerpt.contains("1 Juan 4:8"));

        // Rango Jn 3:16-18 -> consultar versículo intermedio 3:17 debe coincidir.
        let bl_jn17 = get_backlinks_for_verse(&state, 500, 3, 17).unwrap();
        assert_eq!(bl_jn17.len(), 1);
        assert_eq!(bl_jn17[0].note_title, "Estudio sobre el Amor");

        // Rango 1ª Corintios 13:4–7 -> consultar 13:6 debe coincidir.
        let bl_1cor = get_backlinks_for_verse(&state, 530, 13, 6).unwrap();
        assert_eq!(bl_1cor.len(), 1);

        // Capítulo completo Sal 23 -> consultar Sal 23:1 y Sal 23:4 deben coincidir.
        let bl_sal = get_backlinks_for_verse(&state, 230, 23, 4).unwrap();
        assert_eq!(bl_sal.len(), 1);

        // Libro de 1 capítulo Jud 24-25 -> consultar Jud 1:25 debe coincidir.
        let bl_jud = get_backlinks_for_verse(&state, 720, 1, 25).unwrap();
        assert_eq!(bl_jud.len(), 1);

        // Enlace URI bible://ref/340/8/14 (Daniel 8:14).
        let bl_dan = get_backlinks_for_verse(&state, 340, 8, 14).unwrap();
        assert_eq!(bl_dan.len(), 1);

        // Bloques de código y código inline NO deben generar backlinks.
        assert!(get_backlinks_for_verse(&state, 470, 5, 3).unwrap().is_empty());
        assert!(get_backlinks_for_verse(&state, 730, 22, 20).unwrap().is_empty());
        assert!(get_backlinks_for_verse(&state, 490, 15, 11).unwrap().is_empty());

        // Falsos positivos en español ("de 10:30", "de 3", "mar 5") NO deben generar backlinks.
        assert!(get_backlinks_for_verse(&state, 50, 10, 30).unwrap().is_empty());
        assert!(get_backlinks_for_verse(&state, 50, 3, 1).unwrap().is_empty());
        assert!(get_backlinks_for_verse(&state, 480, 5, 1).unwrap().is_empty());

        // Búsqueda FTS5 con source_type = "note" (insensible a tildes).
        let hits = search_global(
            &state,
            "corintios",
            &SearchFilters {
                source_types: vec!["note".to_string()],
                source_ids: vec![],
                limit: 10,
                offset: 0,
            },
        )
        .unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_type, "note");
        assert_eq!(hits[0].source_id, saved.id);
        assert_eq!(hits[0].location_key, saved.file_path);
        assert_eq!(hits[0].title_label, "Estudio sobre el Amor");
    }

    #[test]
    fn sync_notes_dir_handles_external_files_without_frontmatter_and_prunes_deleted() {
        let (_dir, state) = init_test_state();

        // Archivo externo sin frontmatter con H1.
        let ext_path = state.notes_dir().join("externo.md");
        fs::write(
            &ext_path,
            "# Bosquejo Externo\n\nAnalizando Romanos 8:28 con alegría y corazón dispuesto.\n",
        )
        .unwrap();

        // Archivo externo en subcarpeta con alias YAML `type: illustration` y sin `id`.
        let sub_dir = state.notes_dir().join("ilustraciones");
        fs::create_dir_all(&sub_dir).unwrap();
        let sub_path = sub_dir.join("ancla.md");
        fs::write(
            &sub_path,
            "---\ntitle: El Ancla\ntype: illustration\ntags: [fe, esperanza]\n---\nVer Heb 6:19.\n",
        )
        .unwrap();

        // Archivo temporal y archivo oculto deben ignorarse.
        fs::write(state.notes_dir().join(".oculto.md"), "# Secreto\nJn 1:1").unwrap();
        fs::write(state.notes_dir().join("borrador.md.tmp"), "# Temp\nJn 1:2").unwrap();

        let count = sync_notes_dir(&state).unwrap();
        assert_eq!(count, 2);

        let notes = list_notes(&state, None).unwrap();
        assert_eq!(notes.len(), 2);

        let ext = notes
            .iter()
            .find(|n| n.file_path == "externo.md")
            .expect("debe indexar externo.md");
        assert_eq!(ext.title, "Bosquejo Externo");
        assert_eq!(ext.note_type, "note");
        let stable_id = ext.id.clone();

        let sub = notes
            .iter()
            .find(|n| n.file_path == "ilustraciones/ancla.md")
            .expect("debe indexar ilustraciones/ancla.md");
        assert_eq!(sub.title, "El Ancla");
        assert_eq!(sub.note_type, "illustration");
        assert_eq!(sub.tags, vec!["fe", "esperanza"]);

        // Re-sincronizar debe mantener el mismo id estable para el archivo sin frontmatter.
        let count_again = sync_notes_dir(&state).unwrap();
        assert_eq!(count_again, 2);
        let ext_again = read_note(&state, &stable_id).unwrap();
        assert_eq!(ext_again.summary.file_path, "externo.md");

        // Verificar backlinks de ambos archivos externos.
        assert_eq!(get_backlinks_for_verse(&state, 520, 8, 28).unwrap().len(), 1);
        assert_eq!(get_backlinks_for_verse(&state, 650, 6, 19).unwrap().len(), 1);

        // Borrar externo.md del disco y sincronizar -> debe podarse de notes_index, backlinks y FTS.
        fs::remove_file(&ext_path).unwrap();
        let count_after_delete = sync_notes_dir(&state).unwrap();
        assert_eq!(count_after_delete, 1);

        assert!(get_backlinks_for_verse(&state, 520, 8, 28).unwrap().is_empty());
        let fts_after = search_global(
            &state,
            "Bosquejo",
            &SearchFilters {
                source_types: vec!["note".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert!(fts_after.is_empty());
    }

    #[test]
    fn rejects_path_traversal_attempts() {
        let (_dir, state) = init_test_state();
        assert!(matches!(
            resolve_safe_note_path(state.notes_dir(), "../escape.md"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_safe_note_path(state.notes_dir(), "/etc/passwd"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            save_note(&state, Some("../hack"), "Hack", "note", &[], "body"),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn contextual_excerpt_handles_multibyte_spanish_utf8_safely() {
        let text = "¡Qué maravillosa declaración de esperanza y restauración encontramos en Génesis 3:15 cuando contemplamos la promesa mesiánica dada en el Edén con énfasis profético y redentor para toda generación futura!";
        let pos = text.find("Génesis 3:15").unwrap();
        let excerpt = build_contextual_excerpt(text, pos, pos + "Génesis 3:15".len());
        assert!(excerpt.contains("Génesis 3:15"));
        assert!(excerpt.chars().count() <= EXCERPT_MAX_CHARS);
    }

    #[test]
    fn reindex_note_file_resolves_relative_paths_against_notes_dir_and_rejects_parent_traversal() {
        let (dir, state) = init_test_state();

        let outside_secret = dir.path().join("secret.md");
        fs::write(&outside_secret, "# Secreto\nContenido confidencial Juan 3:16.\n").unwrap();

        let inside_note = state.notes_dir().join("relativa.md");
        fs::write(&inside_note, "# Nota Relativa\nEstudio de Sal 23:1.\n").unwrap();

        // Ruta relativa válida se resuelve explícitamente contra state.notes_dir() sin depender del CWD.
        let indexed = reindex_note_file(&state, Path::new("relativa.md"))
            .unwrap()
            .expect("debe indexar relativa.md dentro de notes_dir");
        assert_eq!(indexed.file_path, "relativa.md");
        assert_eq!(indexed.title, "Nota Relativa");

        // Ruta relativa con traversal hacia afuera debe ser rechazada.
        let traversal = reindex_note_file(&state, Path::new("../secret.md"));
        assert!(matches!(traversal, Err(CoreError::InvalidInput(_))));

        // Ruta absoluta fuera de notes_dir también debe ser rechazada.
        let outside_abs = reindex_note_file(&state, &outside_secret);
        assert!(matches!(outside_abs, Err(CoreError::InvalidInput(_))));

        let hits = search_global(
            &state,
            "confidencial",
            &SearchFilters {
                source_types: vec!["note".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert!(hits.is_empty());
    }

    #[cfg(unix)]
    #[test]
    fn symlink_file_outside_notes_dir_is_rejected_by_reindex_read_and_save() {
        use std::os::unix::fs::symlink;

        let (dir, state) = init_test_state();
        let outside_dir = dir.path().join("outside");
        fs::create_dir_all(&outside_dir).unwrap();
        let secret_file = outside_dir.join("secret.md");
        let original_secret = "# Secreto Externo\nPalabraSecretaUnica en Juan 3:16.\n";
        fs::write(&secret_file, original_secret).unwrap();

        let evil_link = state.notes_dir().join("evil.md");
        symlink(&secret_file, &evil_link).unwrap();

        // 1. reindex_note_file descarta el symlink sin leer ni indexar nada.
        assert_eq!(reindex_note_file(&state, &evil_link).unwrap(), None);
        assert!(list_notes(&state, None).unwrap().is_empty());
        assert!(get_backlinks_for_verse(&state, 500, 3, 16)
            .unwrap()
            .is_empty());
        let fts_hits = search_global(
            &state,
            "PalabraSecretaUnica",
            &SearchFilters {
                source_types: vec!["note".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert!(fts_hits.is_empty());

        // 2. resolve_safe_note_path rechaza el symlink.
        assert!(matches!(
            resolve_safe_note_path(state.notes_dir(), "evil.md"),
            Err(CoreError::InvalidInput(_))
        ));

        // 3. Simular nota existente en notes_index cuyo archivo fue reemplazado por un symlink:
        //    tanto read_note como save_note deben rechazarlo sin leer ni sobrescribir el destino externo.
        let conn = state.open_user_db().unwrap();
        conn.execute(
            r#"
            INSERT INTO notes_index (id, file_path, title, note_type, tags_json, file_mtime)
            VALUES ('forged_symlink', 'evil.md', 'Forjada', 'note', '[]', 100)
            "#,
            [],
        )
        .unwrap();
        drop(conn);

        assert!(matches!(
            read_note(&state, "forged_symlink"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            save_note(
                &state,
                Some("forged_symlink"),
                "Intento Sobrescritura",
                "note",
                &[],
                "PWNED"
            ),
            Err(CoreError::InvalidInput(_))
        ));
        assert_eq!(fs::read_to_string(&secret_file).unwrap(), original_secret);
    }

    #[cfg(unix)]
    #[test]
    fn symlink_subdir_outside_notes_dir_is_rejected_by_resolve_save_and_reindex() {
        use std::os::unix::fs::symlink;

        let (dir, state) = init_test_state();
        let outside_dir = dir.path().join("external_folder");
        fs::create_dir_all(&outside_dir).unwrap();
        let outside_note = outside_dir.join("inside.md");
        let original = "# Externo\nClaveExternaSubdir en Rom 8:28.\n";
        fs::write(&outside_note, original).unwrap();

        let sub_link = state.notes_dir().join("sub");
        symlink(&outside_dir, &sub_link).unwrap();

        // resolve_safe_note_path debe rechazar tanto archivos existentes como nuevos bajo el subdir symlink.
        assert!(matches!(
            resolve_safe_note_path(state.notes_dir(), "sub/inside.md"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_safe_note_path(state.notes_dir(), "sub/nueva_nota.md"),
            Err(CoreError::InvalidInput(_))
        ));

        // reindex_note_file debe ignorar archivos dentro de un subdir symlinkeado.
        assert_eq!(
            reindex_note_file(&state, &sub_link.join("inside.md")).unwrap(),
            None
        );
        assert_eq!(
            reindex_note_file(&state, Path::new("sub/inside.md")).unwrap(),
            None
        );
        assert!(list_notes(&state, None).unwrap().is_empty());

        // Simular nota registrada apuntando a sub/inside.md: save_note y read_note deben rechazarla.
        let conn = state.open_user_db().unwrap();
        conn.execute(
            r#"
            INSERT INTO notes_index (id, file_path, title, note_type, tags_json, file_mtime)
            VALUES ('forged_subdir', 'sub/inside.md', 'Subdir', 'note', '[]', 100)
            "#,
            [],
        )
        .unwrap();
        drop(conn);

        assert!(matches!(
            read_note(&state, "forged_subdir"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            save_note(
                &state,
                Some("forged_subdir"),
                "Intento Subdir",
                "note",
                &[],
                "SOBRESCRITO"
            ),
            Err(CoreError::InvalidInput(_))
        ));
        assert_eq!(fs::read_to_string(&outside_note).unwrap(), original);
    }
}
