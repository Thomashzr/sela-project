use rusqlite::types::Value;
use rusqlite::{params, params_from_iter, Connection};
use serde::{Deserialize, Serialize};
use tracing::{debug, info};

use crate::error::{CoreError, CoreResult};
use crate::modules::commentary::{clean_commentary_text, format_commentary_range_label};
use crate::modules::dictionary::inspect_dictionary_schema;
use crate::modules::mybible::{
    clean_mybible_text, escape_html, list_sqlite_tables, open_mybible_ro, resolve_module_path,
    MyBibleModuleType,
};
use crate::parser::canonical_book_name;
use crate::state::AppState;
use crate::storage::{get_module_by_id, set_module_indexed};

/// Tamaño de lote estándar para inserciones transaccionales en `global_fts`.
pub const FTS_BATCH_SIZE: usize = 2000;

/// Límite por defecto y máximo de resultados en `search_global`.
pub const DEFAULT_SEARCH_LIMIT: u32 = 50;
pub const MAX_SEARCH_LIMIT: u32 = 500;

/// Primer `book_number` del Nuevo Testamento en numeración MyBible (Mateo = 470).
pub const NEW_TESTAMENT_START_BOOK: i32 = 470;

const MAX_FTS_TOKENS: usize = 24;
const SNIPPET_MARK_START: &str = "\u{E000}";
const SNIPPET_MARK_END: &str = "\u{E001}";

/// Documento plano listo para indexarse en la tabla virtual `global_fts`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FtsDocument {
    pub source_type: String,
    pub source_id: String,
    pub location_key: String,
    pub title_label: String,
    pub body_text: String,
}

/// Filtros para `search_global`, alineados con `SearchFiltersDto` en `v1_1_migrations_and_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchFilters {
    pub source_types: Vec<String>,
    pub source_ids: Vec<String>,
    pub limit: u32,
    pub offset: u32,
    pub book_number: Option<i32>,
    pub testament: Option<String>,
    pub exact_phrase: bool,
}

impl Default for SearchFilters {
    fn default() -> Self {
        Self {
            source_types: Vec::new(),
            source_ids: Vec::new(),
            limit: DEFAULT_SEARCH_LIMIT,
            offset: 0,
            book_number: None,
            testament: None,
            exact_phrase: false,
        }
    }
}

/// Resultado de búsqueda FTS5, alineado con `SearchHitDto` en `ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchHit {
    pub source_type: String,
    pub source_id: String,
    pub location_key: String,
    pub title_label: String,
    pub snippet_html: String,
}

/// Elimina todas las filas indexadas en `global_fts` para un `(source_type, source_id)` dado.
pub fn clear_fts_source(
    conn: &Connection,
    source_type: &str,
    source_id: &str,
) -> CoreResult<usize> {
    let deleted = conn.execute(
        "DELETE FROM global_fts WHERE source_type = ?1 AND source_id = ?2",
        params![source_type, source_id],
    )?;
    debug!(
        source_type,
        source_id, deleted, "Entradas previas eliminadas de global_fts"
    );
    Ok(deleted)
}

/// Inserta un iterador de `FtsDocument` en `global_fts` agrupando en transacciones de `batch_size` filas.
///
/// Retorna el número total de filas efectivamente insertadas.
pub fn index_documents_in_batches<I>(
    conn: &mut Connection,
    docs: I,
    batch_size: usize,
) -> CoreResult<usize>
where
    I: IntoIterator<Item = FtsDocument>,
{
    let effective_batch_size = batch_size.max(1);
    let mut batch: Vec<FtsDocument> = Vec::with_capacity(effective_batch_size);
    let mut total_inserted: usize = 0;

    for doc in docs {
        let clean_body = strip_sentinel_chars(doc.body_text.trim());
        let clean_title = strip_sentinel_chars(doc.title_label.trim());
        if clean_body.is_empty() && clean_title.is_empty() {
            continue;
        }

        batch.push(FtsDocument {
            source_type: doc.source_type,
            source_id: doc.source_id,
            location_key: doc.location_key,
            title_label: clean_title,
            body_text: clean_body,
        });

        if batch.len() >= effective_batch_size {
            total_inserted += flush_fts_batch(conn, &mut batch)?;
        }
    }

    if !batch.is_empty() {
        total_inserted += flush_fts_batch(conn, &mut batch)?;
    }

    Ok(total_inserted)
}

fn flush_fts_batch(conn: &mut Connection, batch: &mut Vec<FtsDocument>) -> CoreResult<usize> {
    if batch.is_empty() {
        return Ok(0);
    }

    let tx = conn.transaction()?;
    {
        let mut stmt = tx.prepare_cached(
            r#"
            INSERT INTO global_fts (
                source_type, source_id, location_key, title_label, body_text
            ) VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
        )?;

        for doc in batch.iter() {
            stmt.execute(params![
                doc.source_type,
                doc.source_id,
                doc.location_key,
                doc.title_label,
                doc.body_text,
            ])?;
        }
    }
    tx.commit()?;

    let count = batch.len();
    batch.clear();
    Ok(count)
}

/// Indexa todos los versículos de un módulo bíblico MyBible en `global_fts` en lotes de 2000 filas.
///
/// Limpia entradas previas del mismo módulo (reindexado idempotente) y marca `modules.is_indexed = 1`
/// si existe el registro correspondiente en `modules`.
pub fn index_bible_module(
    user_db: &mut Connection,
    bible_conn: &Connection,
    module_id: &str,
    module_short_name: &str,
) -> CoreResult<usize> {
    let tables = list_sqlite_tables(bible_conn)?;
    if !tables.contains("verses") {
        return Err(CoreError::InvalidModule(format!(
            "El módulo bíblico '{module_id}' no contiene la tabla 'verses'"
        )));
    }

    clear_fts_source(user_db, MyBibleModuleType::Bible.as_str(), module_id)?;
    set_module_indexed(user_db, module_id, false)?;

    let mut stmt = bible_conn.prepare(
        r#"
        SELECT book_number, chapter, verse, text
        FROM verses
        ORDER BY book_number ASC, chapter ASC, verse ASC
        "#,
    )?;

    let rows = stmt.query_map([], |row| {
        let book_number: i32 = row.get(0)?;
        let chapter: i32 = row.get(1)?;
        let verse: i32 = row.get(2)?;
        let raw_text: Option<String> = row.get(3)?;
        Ok((book_number, chapter, verse, raw_text.unwrap_or_default()))
    })?;

    let mut batch: Vec<FtsDocument> = Vec::with_capacity(FTS_BATCH_SIZE);
    let mut total_indexed: usize = 0;

    for row in rows {
        let (book_number, chapter, verse, raw_text) = row?;
        let cleaned = clean_mybible_text(&raw_text);
        let body = strip_sentinel_chars(cleaned.plain_text.trim());
        if body.is_empty() {
            continue;
        }

        let book_name = canonical_book_name(book_number)
            .map(str::to_string)
            .unwrap_or_else(|| format!("Libro {book_number}"));

        batch.push(FtsDocument {
            source_type: MyBibleModuleType::Bible.as_str().to_string(),
            source_id: module_id.to_string(),
            location_key: format!("{book_number}:{chapter}:{verse}"),
            title_label: format!("{book_name} {chapter}:{verse} ({module_short_name})"),
            body_text: body,
        });

        if batch.len() >= FTS_BATCH_SIZE {
            total_indexed += flush_fts_batch(user_db, &mut batch)?;
        }
    }

    if !batch.is_empty() {
        total_indexed += flush_fts_batch(user_db, &mut batch)?;
    }

    set_module_indexed(user_db, module_id, true)?;
    info!(
        module_id,
        total_indexed, "Módulo bíblico indexado en global_fts"
    );
    Ok(total_indexed)
}

/// Indexa todas las entradas de un módulo de comentario MyBible en `global_fts` en lotes de 2000 filas.
///
/// Limpia entradas previas del mismo módulo (reindexado idempotente) y marca `modules.is_indexed = 1`
/// si existe el registro correspondiente en `modules`.
pub fn index_commentary_module(
    user_db: &mut Connection,
    commentary_conn: &Connection,
    module_id: &str,
    module_short_name: &str,
) -> CoreResult<usize> {
    let tables = list_sqlite_tables(commentary_conn)?;
    if !tables.contains("commentaries") {
        return Err(CoreError::InvalidModule(format!(
            "El módulo de comentario '{module_id}' no contiene la tabla 'commentaries'"
        )));
    }

    clear_fts_source(user_db, MyBibleModuleType::Commentary.as_str(), module_id)?;
    set_module_indexed(user_db, module_id, false)?;

    let mut stmt = commentary_conn.prepare(
        r#"
        SELECT
            book_number,
            COALESCE(chapter_number_from, 0) AS ch_from,
            COALESCE(verse_number_from, 0) AS v_from,
            COALESCE(NULLIF(chapter_number_to, 0), COALESCE(chapter_number_from, 0)) AS ch_to,
            CASE
                WHEN COALESCE(NULLIF(chapter_number_to, 0), COALESCE(chapter_number_from, 0)) = COALESCE(chapter_number_from, 0)
                THEN COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0))
                ELSE COALESCE(verse_number_to, 0)
            END AS v_to,
            text
        FROM commentaries
        ORDER BY book_number ASC, ch_from ASC, v_from ASC, rowid ASC
        "#,
    )?;

    let rows = stmt.query_map([], |row| {
        let book_number: i32 = row.get(0)?;
        let ch_from: i32 = row.get(1)?;
        let v_from: i32 = row.get(2)?;
        let ch_to: i32 = row.get(3)?;
        let v_to: i32 = row.get(4)?;
        let raw_text: Option<String> = row.get(5)?;
        Ok((
            book_number,
            ch_from,
            v_from,
            ch_to,
            v_to,
            raw_text.unwrap_or_default(),
        ))
    })?;

    let mut batch: Vec<FtsDocument> = Vec::with_capacity(FTS_BATCH_SIZE);
    let mut total_indexed: usize = 0;

    for row in rows {
        let (book_number, ch_from, v_from, ch_to, v_to, raw_text) = row?;
        let cleaned = clean_commentary_text(&raw_text);
        let body = strip_sentinel_chars(cleaned.plain_text.trim());
        if body.is_empty() {
            continue;
        }

        let (location_key, title_label) = if ch_from > 0 {
            let range_label =
                format_commentary_range_label(book_number, ch_from, v_from, ch_to, v_to);
            let loc_verse = if v_from > 0 { v_from } else { 1 };
            (
                format!("{book_number}:{ch_from}:{loc_verse}"),
                format!("{range_label} ({module_short_name})"),
            )
        } else {
            let book_name = canonical_book_name(book_number)
                .map(str::to_string)
                .unwrap_or_else(|| format!("Libro {book_number}"));
            (
                format!("{book_number}:1:1"),
                format!("{book_name} ({module_short_name})"),
            )
        };

        batch.push(FtsDocument {
            source_type: MyBibleModuleType::Commentary.as_str().to_string(),
            source_id: module_id.to_string(),
            location_key,
            title_label,
            body_text: body,
        });

        if batch.len() >= FTS_BATCH_SIZE {
            total_indexed += flush_fts_batch(user_db, &mut batch)?;
        }
    }

    if !batch.is_empty() {
        total_indexed += flush_fts_batch(user_db, &mut batch)?;
    }

    set_module_indexed(user_db, module_id, true)?;
    info!(
        module_id,
        total_indexed, "Módulo de comentarios indexado en global_fts"
    );
    Ok(total_indexed)
}

/// Indexa todas las entradas de un módulo de diccionario MyBible en `global_fts` (`source_type = 'dictionary'`).
///
/// Limpia entradas previas del mismo módulo (reindexado idempotente) y marca `modules.is_indexed = 1`.
pub fn index_dictionary_module(
    user_db: &mut Connection,
    dict_conn: &Connection,
    module_id: &str,
    module_short_name: &str,
) -> CoreResult<usize> {
    let cols = inspect_dictionary_schema(dict_conn)?;

    clear_fts_source(user_db, MyBibleModuleType::Dictionary.as_str(), module_id)?;
    set_module_indexed(user_db, module_id, false)?;

    let sql = format!(
        "SELECT {topic}, {def} FROM dictionary ORDER BY rowid ASC",
        topic = cols.topic_col,
        def = cols.definition_col,
    );
    let mut stmt = dict_conn.prepare(&sql)?;
    let rows = stmt.query_map([], |row| {
        let topic: Option<String> = row.get(0)?;
        let raw_def: Option<String> = row.get(1)?;
        Ok((topic.unwrap_or_default(), raw_def.unwrap_or_default()))
    })?;

    let mut batch: Vec<FtsDocument> = Vec::with_capacity(FTS_BATCH_SIZE);
    let mut total_indexed: usize = 0;

    for row in rows {
        let (raw_topic, raw_def) = row?;
        let topic = strip_sentinel_chars(raw_topic.trim());
        if topic.is_empty() {
            continue;
        }
        let cleaned = clean_commentary_text(&raw_def);
        let body = strip_sentinel_chars(cleaned.plain_text.trim());
        if body.is_empty() {
            continue;
        }

        batch.push(FtsDocument {
            source_type: MyBibleModuleType::Dictionary.as_str().to_string(),
            source_id: module_id.to_string(),
            location_key: topic.clone(),
            title_label: format!("{topic} ({module_short_name})"),
            body_text: body,
        });

        if batch.len() >= FTS_BATCH_SIZE {
            total_indexed += flush_fts_batch(user_db, &mut batch)?;
        }
    }

    if !batch.is_empty() {
        total_indexed += flush_fts_batch(user_db, &mut batch)?;
    }

    set_module_indexed(user_db, module_id, true)?;
    info!(
        module_id,
        total_indexed, "Módulo de diccionario indexado en global_fts"
    );
    Ok(total_indexed)
}

/// Indexa un módulo instalado (Biblia, Comentario, Diccionario, PDF o EPUB) en `global_fts` resolviéndolo vía `AppState`.
pub fn index_module(state: &AppState, module_id: &str) -> CoreResult<usize> {
    let mut user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    match module.module_type.as_str() {
        "pdf" | "epub" => {
            drop(user_db);
            crate::docs::ingest_document(state, &module.id)
        }
        "bible" => {
            let full_path = resolve_module_path(state, &module)?;
            let ro_conn = open_mybible_ro(&full_path)?;
            index_bible_module(&mut user_db, &ro_conn, &module.id, &module.short_name)
        }
        "commentary" => {
            let full_path = resolve_module_path(state, &module)?;
            let ro_conn = open_mybible_ro(&full_path)?;
            index_commentary_module(&mut user_db, &ro_conn, &module.id, &module.short_name)
        }
        "dictionary" => {
            let full_path = resolve_module_path(state, &module)?;
            let ro_conn = open_mybible_ro(&full_path)?;
            index_dictionary_module(&mut user_db, &ro_conn, &module.id, &module.short_name)
        }
        other => Err(CoreError::InvalidModule(format!(
            "El tipo de módulo '{other}' ('{}') aún no soporta indexado FTS5 automático",
            module.id
        ))),
    }
}

/// Sanitiza una consulta libre de usuario en una expresión FTS5 segura y libre de errores de sintaxis.
///
/// - Restringe la coincidencia a las columnas `{title_label body_text}` (evitando falsos positivos
///   contra metadatos como `source_type` o `source_id`).
/// - Cuando `exact_phrase` es `true`, busca la secuencia exacta de términos sanitizados entre
///   comillas dobles (`"token1 token2"`).
/// - Cuando `exact_phrase` es `false`:
///   - Preserva frases exactas entre comillas balanceadas (ej. `"de tal manera"`).
///   - Envuelve cada término en comillas dobles (neutralizando operadores FTS5 como `AND`/`OR`/`NOT`/`NEAR`
///     y caracteres especiales como `:`, `*`, `^`, `(`, `)`, `-`).
///   - Aplica búsqueda por prefijo (`*`) en tokens individuales de 3+ caracteres para mejorar
///     coincidencias en español (singular/plural y escritura incremental en `Ctrl+K`).
pub fn build_fts5_query(raw: &str, exact_phrase: bool) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    if exact_phrase {
        let mut words = extract_alnum_tokens(trimmed);
        if words.is_empty() {
            return None;
        }
        words.truncate(MAX_FTS_TOKENS);
        return Some(format!(
            "{{title_label body_text}} : \"{}\"",
            words.join(" ")
        ));
    }

    let mut clauses: Vec<String> = Vec::new();
    let quote_count = trimmed.chars().filter(|&c| c == '"').count();

    if quote_count >= 2 && quote_count % 2 == 0 {
        for (idx, segment) in trimmed.split('"').enumerate() {
            if clauses.len() >= MAX_FTS_TOKENS {
                break;
            }
            if idx % 2 == 1 {
                // Segmento dentro de comillas balanceadas: frase exacta.
                let words = extract_alnum_tokens(segment);
                if !words.is_empty() {
                    clauses.push(format!("\"{}\"", words.join(" ")));
                }
            } else {
                push_word_clauses(segment, &mut clauses);
            }
        }
    } else {
        push_word_clauses(trimmed, &mut clauses);
    }

    if clauses.is_empty() {
        return None;
    }

    if clauses.len() == 1 {
        Some(format!("{{title_label body_text}} : {}", clauses[0]))
    } else {
        Some(format!(
            "{{title_label body_text}} : ({})",
            clauses.join(" AND ")
        ))
    }
}

/// Versión por defecto de `build_fts5_query` (`exact_phrase = false`).
pub fn sanitize_fts5_query(raw: &str) -> Option<String> {
    build_fts5_query(raw, false)
}

fn push_word_clauses(segment: &str, clauses: &mut Vec<String>) {
    for token in extract_alnum_tokens(segment) {
        if clauses.len() >= MAX_FTS_TOKENS {
            break;
        }
        let char_len = token.chars().count();
        let is_all_digits = token.bytes().all(|b| b.is_ascii_digit());
        if char_len >= 3 && !is_all_digits {
            clauses.push(format!("\"{token}\"*"));
        } else {
            clauses.push(format!("\"{token}\""));
        }
    }
}

fn extract_alnum_tokens(input: &str) -> Vec<String> {
    let mut tokens = Vec::new();
    let mut current = String::new();

    for ch in input.chars() {
        if ch.is_alphanumeric() {
            current.push(ch);
        } else if !current.is_empty() {
            tokens.push(std::mem::take(&mut current));
        }
    }
    if !current.is_empty() {
        tokens.push(current);
    }

    tokens
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum TestamentFilter {
    OldTestament,
    NewTestament,
}

fn parse_testament_filter(raw: Option<&str>) -> CoreResult<Option<TestamentFilter>> {
    let Some(trimmed) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };

    match trimmed.to_ascii_uppercase().as_str() {
        "AT" | "OT" => Ok(Some(TestamentFilter::OldTestament)),
        "NT" => Ok(Some(TestamentFilter::NewTestament)),
        "ALL" | "TODO" | "TODOS" => Ok(None),
        _ => Err(CoreError::InvalidInput(format!(
            "Filtro de testamento inválido: '{trimmed}'. Use 'AT' o 'NT'"
        ))),
    }
}

/// Ejecuta una búsqueda global FTS5 sobre una conexión abierta a `user_data.sqlite3`.
pub fn search_global_in_conn(
    conn: &Connection,
    query: &str,
    filters: &SearchFilters,
) -> CoreResult<Vec<SearchHit>> {
    if let Some(book_number) = filters.book_number {
        if book_number <= 0 {
            return Err(CoreError::InvalidReference(format!(
                "book_number inválido en SearchFilters: {book_number}"
            )));
        }
    }
    let testament = parse_testament_filter(filters.testament.as_deref())?;

    let Some(fts_query) = build_fts5_query(query, filters.exact_phrase) else {
        return Ok(Vec::new());
    };

    let limit = if filters.limit == 0 {
        DEFAULT_SEARCH_LIMIT
    } else {
        filters.limit.min(MAX_SEARCH_LIMIT)
    };
    let offset = filters.offset;

    let clean_types: Vec<String> = filters
        .source_types
        .iter()
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty())
        .collect();

    let clean_ids: Vec<String> = filters
        .source_ids
        .iter()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();

    let mut sql = String::from(
        r#"
        SELECT
            source_type,
            source_id,
            location_key,
            title_label,
            snippet(global_fts, 4, ?2, ?3, '…', 20) AS raw_snippet
        FROM global_fts
        WHERE global_fts MATCH ?1
        "#,
    );

    let mut params_vec: Vec<Value> = vec![
        Value::Text(fts_query),
        Value::Text(SNIPPET_MARK_START.to_string()),
        Value::Text(SNIPPET_MARK_END.to_string()),
    ];

    if !clean_types.is_empty() {
        let placeholders = build_placeholders(params_vec.len() + 1, clean_types.len());
        sql.push_str(&format!(" AND source_type IN ({placeholders})"));
        for t in clean_types {
            params_vec.push(Value::Text(t));
        }
    }

    if !clean_ids.is_empty() {
        let placeholders = build_placeholders(params_vec.len() + 1, clean_ids.len());
        sql.push_str(&format!(" AND source_id IN ({placeholders})"));
        for id in clean_ids {
            params_vec.push(Value::Text(id));
        }
    }

    if filters.book_number.is_some() || testament.is_some() {
        sql.push_str(
            " AND instr(location_key, ':') > 1 \
              AND substr(location_key, 1, instr(location_key, ':') - 1) NOT GLOB '*[^0-9]*'",
        );
    }

    if let Some(book_number) = filters.book_number {
        let idx = params_vec.len() + 1;
        sql.push_str(&format!(
            " AND CAST(substr(location_key, 1, instr(location_key, ':') - 1) AS INTEGER) = ?{idx}"
        ));
        params_vec.push(Value::Integer(i64::from(book_number)));
    }

    match testament {
        Some(TestamentFilter::OldTestament) => {
            let min_idx = params_vec.len() + 1;
            let max_idx = params_vec.len() + 2;
            sql.push_str(&format!(
                " AND CAST(substr(location_key, 1, instr(location_key, ':') - 1) AS INTEGER) >= ?{min_idx} \
                  AND CAST(substr(location_key, 1, instr(location_key, ':') - 1) AS INTEGER) < ?{max_idx}"
            ));
            params_vec.push(Value::Integer(1));
            params_vec.push(Value::Integer(i64::from(NEW_TESTAMENT_START_BOOK)));
        }
        Some(TestamentFilter::NewTestament) => {
            let min_idx = params_vec.len() + 1;
            sql.push_str(&format!(
                " AND CAST(substr(location_key, 1, instr(location_key, ':') - 1) AS INTEGER) >= ?{min_idx}"
            ));
            params_vec.push(Value::Integer(i64::from(NEW_TESTAMENT_START_BOOK)));
        }
        None => {}
    }

    let limit_idx = params_vec.len() + 1;
    let offset_idx = params_vec.len() + 2;
    sql.push_str(&format!(
        " ORDER BY bm25(global_fts, 0.0, 0.0, 0.0, 2.0, 1.0) ASC LIMIT ?{limit_idx} OFFSET ?{offset_idx}"
    ));
    params_vec.push(Value::Integer(i64::from(limit)));
    params_vec.push(Value::Integer(i64::from(offset)));

    let mut stmt = conn.prepare_cached(&sql)?;
    let rows = stmt.query_map(params_from_iter(params_vec.iter()), |row| {
        let source_type: String = row.get(0)?;
        let source_id: String = row.get(1)?;
        let location_key: String = row.get(2)?;
        let title_label: String = row.get(3)?;
        let raw_snippet: Option<String> = row.get(4)?;
        Ok((
            source_type,
            source_id,
            location_key,
            title_label,
            raw_snippet.unwrap_or_default(),
        ))
    })?;

    let mut hits = Vec::new();
    for row in rows {
        let (source_type, source_id, location_key, title_label, raw_snippet) = row?;
        hits.push(SearchHit {
            source_type,
            source_id,
            location_key,
            title_label,
            snippet_html: format_safe_snippet(&raw_snippet),
        });
    }

    Ok(hits)
}

/// Ejecuta una búsqueda global FTS5 en `user_data.sqlite3` usando `AppState`.
pub fn search_global(
    state: &AppState,
    query: &str,
    filters: &SearchFilters,
) -> CoreResult<Vec<SearchHit>> {
    let conn = state.open_user_db()?;
    search_global_in_conn(&conn, query, filters)
}

fn build_placeholders(start_index: usize, count: usize) -> String {
    (start_index..start_index + count)
        .map(|i| format!("?{i}"))
        .collect::<Vec<_>>()
        .join(", ")
}

fn strip_sentinel_chars(input: &str) -> String {
    if !input.contains('\u{E000}') && !input.contains('\u{E001}') {
        return input.to_string();
    }
    input
        .chars()
        .filter(|&c| c != '\u{E000}' && c != '\u{E001}')
        .collect()
}

fn format_safe_snippet(raw_snippet: &str) -> String {
    let escaped = escape_html(raw_snippet);
    escaped
        .replace(SNIPPET_MARK_START, "<mark>")
        .replace(SNIPPET_MARK_END, "</mark>")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::import_module;
    use crate::storage::{get_module_by_id, open_in_memory_user_db};
    use tempfile::tempdir;

    #[test]
    fn sanitize_fts5_query_handles_special_chars_quotes_and_operators() {
        assert_eq!(sanitize_fts5_query(""), None);
        assert_eq!(sanitize_fts5_query("   ??? --- ***  "), None);
        assert_eq!(
            sanitize_fts5_query("corazon").as_deref(),
            Some("{title_label body_text} : \"corazon\"*")
        );
        assert_eq!(
            sanitize_fts5_query("espiritu santo").as_deref(),
            Some("{title_label body_text} : (\"espiritu\"* AND \"santo\"*)")
        );
        assert_eq!(
            sanitize_fts5_query("\"de tal manera\" Dios").as_deref(),
            Some("{title_label body_text} : (\"de tal manera\" AND \"Dios\"*)")
        );
        // Comillas desbalanceadas y operadores reservados FTS5 nunca deben romper la sintaxis.
        let weird = sanitize_fts5_query("\"amor AND OR NOT NEAR (test): [x]*").unwrap();
        assert!(weird.contains("\"amor\"*"));
        assert!(weird.contains("\"AND\"*"));
        assert!(weird.contains("\"NOT\"*"));
    }

    #[test]
    fn batch_indexing_over_2000_rows_and_accent_insensitive_search() {
        let mut conn = open_in_memory_user_db().unwrap();

        // Generar 2,500 documentos (> FTS_BATCH_SIZE = 2000) para validar múltiples transacciones por lote.
        let mut docs = Vec::with_capacity(2500);
        for idx in 1..=2498 {
            docs.push(FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: format!("230:1:{idx}"),
                title_label: format!("Salmos 1:{idx} (RV1909)"),
                body_text: format!("Versículo sintético número {idx} de prueba."),
            });
        }
        docs.push(FtsDocument {
            source_type: "bible".to_string(),
            source_id: "rv1909".to_string(),
            location_key: "230:51:10".to_string(),
            title_label: "Salmos 51:10 (RV1909)".to_string(),
            body_text: "Crea en mí, oh Dios, un corazón limpio, y renueva un espíritu recto dentro de mí.".to_string(),
        });
        docs.push(FtsDocument {
            source_type: "commentary".to_string(),
            source_id: "cba_es".to_string(),
            location_key: "500:3:16".to_string(),
            title_label: "Juan 3:16 (CBA)".to_string(),
            body_text: "El Espíritu obra en el corazón humano <con amor & gracia>.".to_string(),
        });

        let indexed = index_documents_in_batches(&mut conn, docs, FTS_BATCH_SIZE).unwrap();
        assert_eq!(indexed, 2500);

        let total_rows: i64 = conn
            .query_row("SELECT count(*) FROM global_fts", [], |r| r.get(0))
            .unwrap();
        assert_eq!(total_rows, 2500);

        // Búsqueda sin tildes: "corazon" encuentra "corazón".
        let hits = search_global_in_conn(&conn, "corazon", &SearchFilters::default()).unwrap();
        assert_eq!(hits.len(), 2);
        assert!(hits
            .iter()
            .all(|h| h.snippet_html.contains("<mark>corazón</mark>")));

        // Búsqueda sin tildes y case-insensitive: "espiritu" encuentra "Espíritu" y "espíritu".
        let hits_esp = search_global_in_conn(&conn, "espiritu", &SearchFilters::default()).unwrap();
        assert_eq!(hits_esp.len(), 2);

        // Verificar que caracteres HTML en body_text se escapan pero <mark> se conserva.
        let cba_hit = hits_esp
            .iter()
            .find(|h| h.source_id == "cba_es")
            .expect("debe encontrar comentario CBA");
        assert!(cba_hit.snippet_html.contains("<mark>Espíritu</mark>"));
        assert!(cba_hit.snippet_html.contains("&lt;con amor &amp; gracia&gt;"));
        assert!(!cba_hit.snippet_html.contains("<con amor"));
    }

    #[test]
    fn filters_by_source_types_source_ids_limit_offset_and_special_queries() {
        let mut conn = open_in_memory_user_db().unwrap();
        let docs = vec![
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "500:3:16".to_string(),
                title_label: "Juan 3:16 (RV1909)".to_string(),
                body_text: "Porque de tal manera amó Dios al mundo.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "nvi".to_string(),
                location_key: "500:3:16".to_string(),
                title_label: "Juan 3:16 (NVI)".to_string(),
                body_text: "Porque tanto amó Dios al mundo que dio a su Hijo.".to_string(),
            },
            FtsDocument {
                source_type: "commentary".to_string(),
                source_id: "cba_es".to_string(),
                location_key: "500:3:16".to_string(),
                title_label: "Juan 3:16 (CBA)".to_string(),
                body_text: "El mundo entero es objeto del amor divino.".to_string(),
            },
            FtsDocument {
                source_type: "note".to_string(),
                source_id: "sermon_1".to_string(),
                location_key: "sermon_1.md".to_string(),
                title_label: "Sermón del amor al mundo".to_string(),
                body_text: "Notas personales sobre el mundo y la redención.".to_string(),
            },
        ];

        index_documents_in_batches(&mut conn, docs, FTS_BATCH_SIZE).unwrap();

        // Filtrar por source_types = ["bible"].
        let only_bibles = search_global_in_conn(
            &conn,
            "mundo",
            &SearchFilters {
                source_types: vec!["bible".to_string()],
                limit: 10,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(only_bibles.len(), 2);
        assert!(only_bibles.iter().all(|h| h.source_type == "bible"));

        // Filtrar por source_ids = ["nvi", "cba_es"].
        let by_ids = search_global_in_conn(
            &conn,
            "mundo",
            &SearchFilters {
                source_ids: vec!["nvi".to_string(), "cba_es".to_string()],
                limit: 10,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(by_ids.len(), 2);
        assert!(by_ids
            .iter()
            .all(|h| h.source_id == "nvi" || h.source_id == "cba_es"));

        // Paginación: limit y offset.
        let page1 = search_global_in_conn(
            &conn,
            "mundo",
            &SearchFilters {
                limit: 2,
                offset: 0,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        let page2 = search_global_in_conn(
            &conn,
            "mundo",
            &SearchFilters {
                limit: 2,
                offset: 2,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(page1.len(), 2);
        assert_eq!(page2.len(), 2);
        assert_ne!(page1[0].source_id, page2[0].source_id);

        // Consultas con caracteres especiales o sintaxis rota FTS5 no deben fallar.
        for tricky in [
            "\"mundo",
            "mundo AND OR NOT NEAR",
            "mundo: (test) ^ [1] * - +",
            "!!! ??? \"\"",
            "bible", // No debe devolver coincidencias por la columna source_type!
        ] {
            let res = search_global_in_conn(&conn, tricky, &SearchFilters::default()).unwrap();
            if tricky == "bible" || tricky == "!!! ??? \"\"" {
                assert!(
                    res.is_empty(),
                    "La consulta '{tricky}' no debe devolver falsos positivos"
                );
            }
        }
    }

    #[test]
    fn index_module_indexes_bible_and_commentary_idempotently_and_marks_is_indexed() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let bible_src = root.path().join("RV_FTS.SQLite3");
        {
            let c = Connection::open(&bible_src).unwrap();
            c.execute_batch(
                r#"
                CREATE TABLE info (name TEXT, value TEXT);
                INSERT INTO info VALUES ('description', 'Reina-Valera'), ('short_name', 'RV'), ('language', 'es');
                CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);
                INSERT INTO verses VALUES
                    (230, 51, 10, 'Crea en mí, oh Dios, un <t>corazón</t> limpio<S>H3820</S>.'),
                    (500, 3, 16, '<J>Porque de tal manera amó Dios al mundo.</J>');
                "#,
            )
            .unwrap();
        }

        let comm_src = root.path().join("CBA_FTS.commentaries.SQLite3");
        {
            let c = Connection::open(&comm_src).unwrap();
            c.execute_batch(
                r#"
                CREATE TABLE info (name TEXT, value TEXT);
                INSERT INTO info VALUES ('description', 'CBA Test'), ('short_name', 'CBA'), ('language', 'es');
                CREATE TABLE commentaries (
                    book_number INTEGER,
                    chapter_number_from INTEGER,
                    verse_number_from INTEGER,
                    chapter_number_to INTEGER,
                    verse_number_to INTEGER,
                    marker TEXT,
                    text TEXT
                );
                INSERT INTO commentaries VALUES
                    (230, 51, 10, 0, 0, '', '<p>El corazón renovado por el Espíritu en <a href="B:500 3:16">Jn 3:16</a>.</p>');
                "#,
            )
            .unwrap();
        }

        let bible_mod = import_module(&state, &bible_src, "bible").unwrap();
        let comm_mod = import_module(&state, &comm_src, "commentary").unwrap();
        assert!(!bible_mod.is_indexed);
        assert!(!comm_mod.is_indexed);

        // Indexar ambos módulos.
        assert_eq!(index_module(&state, &bible_mod.id).unwrap(), 2);
        assert_eq!(index_module(&state, &comm_mod.id).unwrap(), 1);

        // Reindexar no debe duplicar filas.
        assert_eq!(index_module(&state, &bible_mod.id).unwrap(), 2);

        let user_db = state.open_user_db().unwrap();
        assert!(get_module_by_id(&user_db, &bible_mod.id)
            .unwrap()
            .unwrap()
            .is_indexed);
        assert!(get_module_by_id(&user_db, &comm_mod.id)
            .unwrap()
            .unwrap()
            .is_indexed);

        let hits = search_global(&state, "corazon", &SearchFilters::default()).unwrap();
        assert_eq!(hits.len(), 2);
        assert!(hits
            .iter()
            .any(|h| h.source_type == "bible" && h.location_key == "230:51:10"));
        assert!(hits
            .iter()
            .any(|h| h.source_type == "commentary" && h.location_key == "230:51:10"));

        // Códigos Strong (<S>H3820</S>) no deben ensuciar el índice de texto plano.
        let strong_hits = search_global(&state, "H3820", &SearchFilters::default()).unwrap();
        assert!(strong_hits.is_empty());

        // Indexar diccionario en global_fts con source_type = 'dictionary'.
        let dict_src = root.path().join("Strong_FTS.dictionary.SQLite3");
        {
            let c = Connection::open(&dict_src).unwrap();
            c.execute_batch(
                r#"
                CREATE TABLE info (name TEXT, value TEXT);
                INSERT INTO info VALUES ('description', 'Diccionario FTS'), ('short_name', 'DicES'), ('language', 'es');
                CREATE TABLE dictionary (topic TEXT, definition TEXT);
                INSERT INTO dictionary VALUES
                    ('G2316', '<p><b>Theós</b>: Dios supremo y creador.</p>'),
                    ('Santuario', '<p>Lugar sagrado consagrado al culto.</p>');
                "#,
            )
            .unwrap();
        }
        let dict_mod = import_module(&state, &dict_src, "dictionary").unwrap();
        assert_eq!(index_module(&state, &dict_mod.id).unwrap(), 2);

        let dict_hits = search_global(
            &state,
            "G2316",
            &SearchFilters {
                source_types: vec!["dictionary".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(dict_hits.len(), 1);
        assert_eq!(dict_hits[0].source_type, "dictionary");
        assert_eq!(dict_hits[0].source_id, dict_mod.id);
        assert_eq!(dict_hits[0].location_key, "G2316");
    }

    #[test]
    fn reindexing_failure_resets_is_indexed_to_false() {
        let mut user_db = open_in_memory_user_db().unwrap();
        crate::storage::insert_or_update_module(
            &user_db,
            &crate::storage::NewModuleRecord {
                id: "broken_bible",
                module_type: "bible",
                title: "Broken",
                short_name: "BRK",
                language: "es",
                author: None,
                source_id: None,
                file_path: "bibles/broken_bible.SQLite3",
                file_hash: "deadbeef",
                is_indexed: true,
            },
        )
        .unwrap();

        // Tabla `verses` sin las columnas esperadas para forzar fallo tras `clear_fts_source`.
        let broken_conn = Connection::open_in_memory().unwrap();
        broken_conn
            .execute("CREATE TABLE verses (only_id INTEGER)", [])
            .unwrap();

        let err = index_bible_module(&mut user_db, &broken_conn, "broken_bible", "BRK");
        assert!(err.is_err());
        assert!(!get_module_by_id(&user_db, "broken_bible")
            .unwrap()
            .unwrap()
            .is_indexed);
    }

    #[test]
    fn filters_by_book_number_testament_exact_phrase_prefix_and_ranks_by_bm25() {
        let mut conn = open_in_memory_user_db().unwrap();
        let docs = vec![
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "10:1:1".to_string(),
                title_label: "Génesis 1:1 (RV1909)".to_string(),
                body_text: "En el principio creó Dios los cielos y la tierra.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "50:6:5".to_string(),
                title_label: "Deuteronomio 6:5 (RV1909)".to_string(),
                body_text: "Y amarás a Jehová tu Dios de todo tu corazón.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "460:4:2".to_string(),
                title_label: "Malaquías 4:2 (RV1909)".to_string(),
                body_text: "Mas a vosotros los que teméis mi nombre nacerá el Sol de justicia."
                    .to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "470:1:1".to_string(),
                title_label: "Mateo 1:1 (RV1909)".to_string(),
                body_text: "Libro de la genealogía de Jesucristo, hijo de David en el principio."
                    .to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "500:1:1".to_string(),
                title_label: "Juan 1:1 (RV1909)".to_string(),
                body_text: "En el principio era el Verbo, y el Verbo era con Dios.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "500:3:16".to_string(),
                title_label: "Juan 3:16 (RV1909)".to_string(),
                body_text: "Porque de tal manera amó Dios al mundo.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "500:3:17".to_string(),
                title_label: "Juan 3:17 (RV1909)".to_string(),
                body_text: "Dios envió al mundo de manera tal que sea salvo.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "520:5:20".to_string(),
                title_label: "Romanos 5:20 (RV1909)".to_string(),
                body_text: "Sobreabundó la gracia, la gracia divina y más gracia.".to_string(),
            },
            FtsDocument {
                source_type: "bible".to_string(),
                source_id: "rv1909".to_string(),
                location_key: "560:2:8".to_string(),
                title_label: "Efesios 2:8 (RV1909)".to_string(),
                body_text: "Porque por gracia sois salvos por medio de la fe y esto no de vosotros pues es don de Dios para que nadie se gloríe.".to_string(),
            },
            FtsDocument {
                source_type: "note".to_string(),
                source_id: "nota_principio".to_string(),
                location_key: "principio.md".to_string(),
                title_label: "Nota sobre el principio".to_string(),
                body_text: "Reflexión sobre el principio y la gracia.".to_string(),
            },
        ];
        index_documents_in_batches(&mut conn, docs, FTS_BATCH_SIZE).unwrap();

        // 1. Búsqueda por prefijo segura ("princi" encuentra "principio").
        let prefix_hits =
            search_global_in_conn(&conn, "princi", &SearchFilters::default()).unwrap();
        assert_eq!(prefix_hits.len(), 4);

        // 2. Filtro por testamento AT (10..469): incluye Génesis (10), excluye Mateo (470), Juan (500) y notas.
        let at_hits = search_global_in_conn(
            &conn,
            "princi",
            &SearchFilters {
                testament: Some("AT".to_string()),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(at_hits.len(), 1);
        assert_eq!(at_hits[0].location_key, "10:1:1");

        // Verificar frontera exacta AT/NT: Malaquías (460) es AT, Mateo (470) es NT.
        let at_mal = search_global_in_conn(
            &conn,
            "justicia",
            &SearchFilters {
                testament: Some("at".to_string()),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(at_mal.len(), 1);
        assert_eq!(at_mal[0].location_key, "460:4:2");

        let nt_hits = search_global_in_conn(
            &conn,
            "princi",
            &SearchFilters {
                testament: Some("NT".to_string()),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(nt_hits.len(), 2);
        assert!(nt_hits
            .iter()
            .all(|h| h.location_key == "470:1:1" || h.location_key == "500:1:1"));

        // 3. Filtro por book_number exacto: 50 (Deuteronomio) no debe colisionar con 500 (Juan).
        let book_50 = search_global_in_conn(
            &conn,
            "Dios",
            &SearchFilters {
                book_number: Some(50),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(book_50.len(), 1);
        assert_eq!(book_50[0].location_key, "50:6:5");

        let book_500 = search_global_in_conn(
            &conn,
            "Dios",
            &SearchFilters {
                book_number: Some(500),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(book_500.len(), 3);
        assert!(book_500.iter().all(|h| h.location_key.starts_with("500:")));

        // 4. Combinación contradictoria (book_number NT + testament AT) devuelve vacío.
        let contradiction = search_global_in_conn(
            &conn,
            "Dios",
            &SearchFilters {
                book_number: Some(500),
                testament: Some("AT".to_string()),
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert!(contradiction.is_empty());

        // 5. exact_phrase = true: "de tal manera" encuentra Juan 3:16 pero NO Juan 3:17 ("de manera tal").
        let exact_hits = search_global_in_conn(
            &conn,
            "de tal manera",
            &SearchFilters {
                exact_phrase: true,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(exact_hits.len(), 1);
        assert_eq!(exact_hits[0].location_key, "500:3:16");

        // Con exact_phrase = false, ambos (3:16 y 3:17) coinciden porque tienen las 3 palabras.
        let non_exact_hits = search_global_in_conn(
            &conn,
            "de tal manera",
            &SearchFilters {
                exact_phrase: false,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(non_exact_hits.len(), 2);

        // exact_phrase con caracteres especiales FTS5 nunca debe fallar.
        let safe_exact = search_global_in_conn(
            &conn,
            "\"de tal: (manera)* ^",
            &SearchFilters {
                exact_phrase: true,
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(safe_exact.len(), 1);
        assert_eq!(safe_exact[0].location_key, "500:3:16");

        // 6. Ranking BM25: Romanos 5:20 (3 menciones de "gracia" en texto corto) debe rankear
        //    antes que Efesios 2:8 (1 mención en texto largo).
        let bm25_hits = search_global_in_conn(
            &conn,
            "gracia",
            &SearchFilters {
                source_types: vec!["bible".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert_eq!(bm25_hits.len(), 2);
        assert_eq!(bm25_hits[0].location_key, "520:5:20");
        assert_eq!(bm25_hits[1].location_key, "560:2:8");

        // 7. Validación de filtros inválidos.
        assert!(matches!(
            search_global_in_conn(
                &conn,
                "Dios",
                &SearchFilters {
                    testament: Some("INVALIDO".to_string()),
                    ..SearchFilters::default()
                }
            ),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            search_global_in_conn(
                &conn,
                "Dios",
                &SearchFilters {
                    book_number: Some(0),
                    ..SearchFilters::default()
                }
            ),
            Err(CoreError::InvalidReference(_))
        ));
    }
}
