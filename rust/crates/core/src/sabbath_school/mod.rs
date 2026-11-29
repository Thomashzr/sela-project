pub mod render;

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Component, Path, PathBuf};
use std::time::Duration;

use futures_util::stream::{self, StreamExt};
use reqwest::StatusCode;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use tracing::{debug, info, warn};
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::registry::{build_http_client, validate_http_url};
use crate::search::{clear_fts_source, index_documents_in_batches, FtsDocument, FTS_BATCH_SIZE};
use crate::state::AppState;

pub use render::{
    autolink_bible_citations_in_html, markdown_to_plain_text, render_lesson_markdown_to_html,
};

use render::{
    collapse_whitespace, deserialize_optional_scalar_string, extract_first_h1, parse_yaml_document,
    split_lesson_frontmatter,
};

/// `source_type` usado al indexar lecciones de Escuela Sabática en `global_fts`.
pub const SABBATH_SCHOOL_FTS_SOURCE_TYPE: &str = "sabbath_school";

/// Base pública oficial del API JSON v2 de Adventech para listar trimestres.
pub const ADVENTECH_API_BASE_URL: &str = "https://sabbath-school.adventech.io/api/v2";

/// Base pública oficial del repositorio abierto `Adventech/sabbath-school-lessons`.
pub const ADVENTECH_RAW_BASE_URL: &str =
    "https://raw.githubusercontent.com/Adventech/sabbath-school-lessons/master/src";

/// Cantidad máxima de semanas por trimestre soportada por el motor.
pub const MAX_LESSONS_PER_QUARTERLY: u32 = 14;

/// Cantidad máxima de días por semana (sábado a viernes).
pub const MAX_DAYS_PER_LESSON: u32 = 7;

const MAX_INDEX_JSON_BYTES: usize = 10 * 1024 * 1024;
const MAX_LESSON_FILE_BYTES: usize = 2 * 1024 * 1024;
const HTTP_CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const HTTP_TOTAL_TIMEOUT: Duration = Duration::from_secs(30);
const HTTP_READ_TIMEOUT: Duration = Duration::from_secs(20);
const DOWNLOAD_CONCURRENCY_PER_WEEK: usize = 8;

/// Resumen de un trimestre de Escuela Sabática, alineado con `QuarterlySummaryDto`
/// en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuarterlySummary {
    pub id: String,
    pub title: String,
    pub human_date: String,
    pub cover_url: Option<String>,
    pub is_downloaded: bool,
}

/// Contenido diario renderizado de una lección de Escuela Sabática, alineado con
/// `LessonDayDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LessonDay {
    pub lesson_id: String,
    pub day_index: u32,
    pub title: String,
    pub date_label: String,
    pub html_content: String,
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum AdventechQuarterliesPayload {
    List(Vec<AdventechQuarterlyEntry>),
    Wrapped {
        quarterlies: Vec<AdventechQuarterlyEntry>,
    },
}

#[derive(Debug, Deserialize)]
struct AdventechQuarterlyEntry {
    id: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    human_date: Option<String>,
    #[serde(default)]
    cover: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
struct QuarterlyInfoYaml {
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    title: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    description: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    human_date: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    cover: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    start_date: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    end_date: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
struct LessonInfoYaml {
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    title: Option<String>,
}

/// Valida y normaliza un código de idioma (ej. `"es"`, `"en"`, `"pt-br"`), previniendo path traversal.
pub fn validate_language_code(language: &str) -> CoreResult<String> {
    let normalized = language.trim().to_ascii_lowercase();
    if normalized.len() < 2 || normalized.len() > 16 {
        return Err(CoreError::InvalidInput(format!(
            "Código de idioma inválido: '{language}'"
        )));
    }

    if normalized.contains("..")
        || normalized.contains('/')
        || normalized.contains('\\')
        || normalized.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidInput(format!(
            "Código de idioma inseguro: '{language}'"
        )));
    }

    let mut bytes = normalized.bytes();
    let first_is_alpha = bytes.next().is_some_and(|b| b.is_ascii_lowercase());
    let rest_valid = bytes.all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_');
    if !first_is_alpha || !rest_valid || is_windows_reserved_name(&normalized) {
        return Err(CoreError::InvalidInput(format!(
            "Código de idioma inválido: '{language}'"
        )));
    }

    Ok(normalized)
}

/// Valida estrictamente un identificador de trimestre con formato `<lang>/<quarter_slug>`
/// (ej. `"es/2026-04"`), rechazando secuencias de path traversal, barras invertidas o profundidad extra.
///
/// Retorna `(normalized_id, language, quarter_slug)`.
pub fn validate_quarterly_id(quarterly_id: &str) -> CoreResult<(String, String, String)> {
    let trimmed = quarterly_id.trim();
    if trimmed.is_empty()
        || trimmed.contains('\\')
        || trimmed.contains("..")
        || trimmed.starts_with('/')
        || trimmed.ends_with('/')
        || trimmed.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de trimestre inválido o inseguro: '{quarterly_id}'"
        )));
    }

    let mut segments = trimmed.split('/');
    let Some(raw_lang) = segments.next() else {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de trimestre incompleto: '{quarterly_id}'"
        )));
    };
    let Some(raw_quarter) = segments.next() else {
        return Err(CoreError::InvalidInput(format!(
            "El identificador de trimestre debe tener formato '<idioma>/<trimestre>': '{quarterly_id}'"
        )));
    };
    if segments.next().is_some() {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de trimestre con profundidad inválida: '{quarterly_id}'"
        )));
    }

    let lang = validate_language_code(raw_lang)?;
    let quarter = validate_quarter_slug(raw_quarter)?;
    let normalized_id = format!("{lang}/{quarter}");

    Ok((normalized_id, lang, quarter))
}

fn validate_quarter_slug(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.len() > 64
        || trimmed.starts_with('.')
        || trimmed.starts_with('-')
        || trimmed.contains("..")
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidInput(format!(
            "Slug de trimestre inválido o inseguro: '{raw}'"
        )));
    }

    if !trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(CoreError::InvalidInput(format!(
            "Slug de trimestre contiene caracteres no permitidos: '{raw}'"
        )));
    }

    let lower = trimmed.to_ascii_lowercase();
    if is_windows_reserved_name(&lower) {
        return Err(CoreError::InvalidInput(format!(
            "Slug de trimestre reservado no permitido: '{raw}'"
        )));
    }

    Ok(trimmed.to_string())
}

fn validate_lesson_and_day(lesson_index: u32, day_index: u32) -> CoreResult<()> {
    if !(1..=MAX_LESSONS_PER_QUARTERLY).contains(&lesson_index) {
        return Err(CoreError::InvalidInput(format!(
            "Número de lección fuera de rango (1..={MAX_LESSONS_PER_QUARTERLY}): {lesson_index}"
        )));
    }
    if !(1..=MAX_DAYS_PER_LESSON).contains(&day_index) {
        return Err(CoreError::InvalidInput(format!(
            "Número de día fuera de rango (1..={MAX_DAYS_PER_LESSON}): {day_index}"
        )));
    }
    Ok(())
}

fn is_windows_reserved_name(lower_name: &str) -> bool {
    matches!(
        lower_name,
        "con"
            | "prn"
            | "aux"
            | "nul"
            | "com1"
            | "com2"
            | "com3"
            | "com4"
            | "com5"
            | "com6"
            | "com7"
            | "com8"
            | "com9"
            | "lpt1"
            | "lpt2"
            | "lpt3"
            | "lpt4"
            | "lpt5"
            | "lpt6"
            | "lpt7"
            | "lpt8"
            | "lpt9"
    )
}

/// Parsea el JSON del índice público de trimestres de Adventech
/// (`https://sabbath-school.adventech.io/api/v2/{lang}/quarterlies/index.json`).
///
/// Normaliza cada identificador al formato `"{lang}/{raw_id}"` cuando no incluye prefijo
/// de idioma y descarta entradas con identificadores inseguros.
pub fn parse_adventech_quarterlies_index(
    language: &str,
    json_str: &str,
) -> CoreResult<Vec<QuarterlySummary>> {
    let lang = validate_language_code(language)?;
    let payload: AdventechQuarterliesPayload = serde_json::from_str(json_str).map_err(|err| {
        CoreError::InvalidInput(format!(
            "Índice JSON de Escuela Sabática inválido: {err}"
        ))
    })?;

    let entries = match payload {
        AdventechQuarterliesPayload::List(list) => list,
        AdventechQuarterliesPayload::Wrapped { quarterlies } => quarterlies,
    };

    let mut out = Vec::with_capacity(entries.len());
    let mut seen_ids = HashSet::with_capacity(entries.len());

    for entry in entries {
        let raw_id = entry.id.trim();
        if raw_id.is_empty() {
            continue;
        }

        let candidate_id = if raw_id.contains('/') {
            raw_id.to_string()
        } else {
            format!("{lang}/{raw_id}")
        };

        let (normalized_id, _entry_lang, quarter_slug) = match validate_quarterly_id(&candidate_id) {
            Ok(parts) => parts,
            Err(err) => {
                warn!(
                    raw_id,
                    error = %err,
                    "Entrada de trimestre remoto descartada por ID inválido"
                );
                continue;
            }
        };

        if !seen_ids.insert(normalized_id.clone()) {
            continue;
        }

        let title = entry
            .title
            .as_deref()
            .map(collapse_whitespace)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| quarter_slug.clone());

        let human_date = entry
            .human_date
            .as_deref()
            .map(collapse_whitespace)
            .unwrap_or_default();

        let cover_url = entry
            .cover
            .as_deref()
            .and_then(|raw| validate_http_url(raw).ok());

        out.push(QuarterlySummary {
            id: normalized_id,
            title,
            human_date,
            cover_url,
            is_downloaded: false,
        });
    }

    Ok(out)
}

/// Cruza el catálogo remoto de trimestres con los trimestres descargados localmente:
/// - Marca `is_downloaded = true` para los presentes en la base local.
/// - Conserva también los trimestres locales que ya no aparezcan en el índice remoto.
pub fn merge_quarterlies(
    remote: Vec<QuarterlySummary>,
    local: Vec<QuarterlySummary>,
) -> Vec<QuarterlySummary> {
    let mut local_map: HashMap<String, QuarterlySummary> = HashMap::with_capacity(local.len());
    let mut local_order: Vec<String> = Vec::with_capacity(local.len());

    for mut item in local {
        item.is_downloaded = true;
        if !local_map.contains_key(&item.id) {
            local_order.push(item.id.clone());
            local_map.insert(item.id.clone(), item);
        }
    }

    let mut merged = Vec::with_capacity(remote.len() + local_order.len());
    let mut seen_ids = HashSet::with_capacity(remote.len() + local_order.len());

    for mut item in remote {
        if !seen_ids.insert(item.id.clone()) {
            continue;
        }
        if let Some(local_item) = local_map.remove(&item.id) {
            item.is_downloaded = true;
            if item.cover_url.is_none() {
                item.cover_url = local_item.cover_url;
            }
            if item.human_date.is_empty() {
                item.human_date = local_item.human_date;
            }
            if item.title.is_empty() {
                item.title = local_item.title;
            }
        } else {
            item.is_downloaded = false;
        }
        merged.push(item);
    }

    for local_id in local_order {
        if let Some(local_only) = local_map.remove(&local_id) {
            if seen_ids.insert(local_only.id.clone()) {
                merged.push(local_only);
            }
        }
    }

    merged
}

/// Lista únicamente los trimestres de Escuela Sabática ya descargados localmente para `language`.
pub fn list_local_quarterlies(
    state: &AppState,
    language: &str,
) -> CoreResult<Vec<QuarterlySummary>> {
    let lang = validate_language_code(language)?;
    let conn = state.open_user_db()?;
    list_local_quarterlies_in_conn(&conn, &lang)
}

fn list_local_quarterlies_in_conn(
    conn: &Connection,
    language: &str,
) -> CoreResult<Vec<QuarterlySummary>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, title, human_date, cover_url
        FROM sabbath_school_quarterlies
        WHERE language = ?1
        ORDER BY id DESC
        "#,
    )?;
    let rows = stmt.query_map(params![language], |row| {
        Ok(QuarterlySummary {
            id: row.get(0)?,
            title: row.get(1)?,
            human_date: row.get(2)?,
            cover_url: row.get(3)?,
            is_downloaded: true,
        })
    })?;

    let mut out = Vec::new();
    for row in rows {
        out.push(row?);
    }
    Ok(out)
}

/// Lista los trimestres de Escuela Sabática disponibles para `language`.
///
/// - Siempre lee primero los trimestres descargados en `sabbath_school_quarterlies` (en `spawn_blocking`).
/// - Cuando `refresh_remote == true`, consulta el índice remoto público de Adventech y lo cruza
///   con los trimestres locales, marcando `is_downloaded = true` donde corresponda y conservando
///   los locales que ya no estén en el remoto.
pub async fn list_quarterlies(
    state: &AppState,
    language: &str,
    refresh_remote: bool,
) -> CoreResult<Vec<QuarterlySummary>> {
    let lang = validate_language_code(language)?;
    let state_clone = state.clone();
    let lang_for_db = lang.clone();

    let local = tokio::task::spawn_blocking(move || {
        list_local_quarterlies(&state_clone, &lang_for_db)
    })
    .await
    .map_err(|err| CoreError::InvalidInput(format!("Error interno al consultar SQLite: {err}")))??;

    if !refresh_remote {
        return Ok(local);
    }

    let url = format!("{ADVENTECH_API_BASE_URL}/{lang}/quarterlies/index.json");
    let client = build_http_client(
        HTTP_CONNECT_TIMEOUT,
        Some(HTTP_TOTAL_TIMEOUT),
        Some(HTTP_READ_TIMEOUT),
    )?;
    let json_text = fetch_required_text(&client, &url, MAX_INDEX_JSON_BYTES).await?;
    let remote = parse_adventech_quarterlies_index(&lang, &json_text)?;

    Ok(merge_quarterlies(remote, local))
}

/// Descarga todos los archivos de un trimestre (`<lang>/<quarter_slug>`, ej. `"es/2026-04"`)
/// desde `Adventech/sabbath-school-lessons` hacia `<data_dir>/modules/sabbath_school/<lang>/<quarter>/`,
/// persiste su registro en `sabbath_school_quarterlies` y re-indexa sus lecciones en `global_fts`.
pub async fn download_quarterly(state: &AppState, quarterly_id: &str) -> CoreResult<()> {
    download_quarterly_from_base_url(state, quarterly_id, ADVENTECH_RAW_BASE_URL).await
}

/// Variante interna/testable de [`download_quarterly`] con URL base inyectable.
pub(crate) async fn download_quarterly_from_base_url(
    state: &AppState,
    quarterly_id: &str,
    raw_base_url: &str,
) -> CoreResult<()> {
    let (normalized_id, lang, quarter_slug) = validate_quarterly_id(quarterly_id)?;
    let base_clean = validate_http_url(raw_base_url)?
        .trim_end_matches('/')
        .to_string();

    let client = build_http_client(
        HTTP_CONNECT_TIMEOUT,
        Some(HTTP_TOTAL_TIMEOUT),
        Some(HTTP_READ_TIMEOUT),
    )?;

    let quarter_base_url = format!("{base_clean}/{lang}/{quarter_slug}");
    let quarterly_info_url = format!("{quarter_base_url}/info.yml");
    let quarterly_info_yaml =
        fetch_optional_text(&client, &quarterly_info_url, MAX_LESSON_FILE_BYTES).await?;

    let mut fetched_files: Vec<(String, String)> = Vec::new();
    if let Some(info_content) = quarterly_info_yaml {
        fetched_files.push(("info.yml".to_string(), info_content));
    }

    let mut downloaded_day_count: usize = 0;

    for lesson_idx in 1..=MAX_LESSONS_PER_QUARTERLY {
        let mut week_targets: Vec<(String, String)> = Vec::with_capacity(8);
        let lesson_info_rel = format!("{lesson_idx:02}/info.yml");
        week_targets.push((
            lesson_info_rel.clone(),
            format!("{quarter_base_url}/{lesson_info_rel}"),
        ));

        for day_idx in 1..=MAX_DAYS_PER_LESSON {
            let day_rel = format!("{lesson_idx:02}/{day_idx:02}.md");
            week_targets.push((day_rel.clone(), format!("{quarter_base_url}/{day_rel}")));
        }

        let results: Vec<(String, CoreResult<Option<String>>)> = stream::iter(week_targets)
            .map(|(rel_path, url)| {
                let http = client.clone();
                async move {
                    let res = fetch_optional_text(&http, &url, MAX_LESSON_FILE_BYTES).await;
                    (rel_path, res)
                }
            })
            .buffer_unordered(DOWNLOAD_CONCURRENCY_PER_WEEK)
            .collect()
            .await;

        let mut week_found_any = false;
        for (rel_path, res) in results {
            if let Some(content) = res? {
                week_found_any = true;
                if rel_path.ends_with(".md") {
                    downloaded_day_count += 1;
                }
                fetched_files.push((rel_path, content));
            }
        }

        if !week_found_any && lesson_idx >= 13 && downloaded_day_count > 0 {
            break;
        }
    }

    if downloaded_day_count == 0 {
        return Err(CoreError::ModuleNotFound(format!(
            "No se encontraron lecciones válidas para el trimestre '{normalized_id}'"
        )));
    }

    let state_clone = state.clone();
    let id_clone = normalized_id.clone();

    tokio::task::spawn_blocking(move || {
        materialize_quarterly_files(&state_clone, &id_clone, &fetched_files)?;
        let indexed_days = index_local_quarterly(&state_clone, &id_clone, None)?;
        info!(
            quarterly_id = %id_clone,
            indexed_days,
            "Trimestre de Escuela Sabática descargado e indexado"
        );
        Ok(())
    })
    .await
    .map_err(|err| CoreError::InvalidInput(format!("Error interno al guardar trimestre: {err}")))?
}

/// Registra o actualiza en `sabbath_school_quarterlies` un trimestre ya materializado en
/// `<data_dir>/modules/sabbath_school/<lang>/<quarter>/` y re-indexa todas sus lecciones
/// en `global_fts` de forma idempotente.
///
/// Retorna el número de días indexados en `global_fts`.
pub fn index_local_quarterly(
    state: &AppState,
    quarterly_id: &str,
    cover_url_override: Option<&str>,
) -> CoreResult<usize> {
    let (normalized_id, lang, quarter_slug) = validate_quarterly_id(quarterly_id)?;
    let root = sabbath_school_root(state)?;
    let quarterly_dir = resolve_safe_sabbath_school_path(&root, &normalized_id)?;

    match fs::symlink_metadata(&quarterly_dir) {
        Ok(meta) if meta.file_type().is_symlink() => {
            return Err(CoreError::InvalidInput(format!(
                "Symlink no permitido en directorio de trimestre: '{normalized_id}'"
            )));
        }
        Ok(meta) if meta.file_type().is_dir() => {}
        Ok(_) | Err(_) => {
            return Err(CoreError::ModuleNotFound(format!(
                "Directorio local del trimestre no encontrado: '{normalized_id}'"
            )));
        }
    }

    let quarterly_info = read_optional_yaml::<QuarterlyInfoYaml>(&root, &quarterly_dir.join("info.yml"))?;

    let title = quarterly_info
        .title
        .as_deref()
        .map(collapse_whitespace)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| quarter_slug.clone());

    let description = quarterly_info
        .description
        .as_deref()
        .map(collapse_whitespace)
        .filter(|s| !s.is_empty());

    let human_date = quarterly_info
        .human_date
        .as_deref()
        .map(collapse_whitespace)
        .filter(|s| !s.is_empty())
        .or_else(|| {
            match (
                quarterly_info.start_date.as_deref().map(str::trim).filter(|s| !s.is_empty()),
                quarterly_info.end_date.as_deref().map(str::trim).filter(|s| !s.is_empty()),
            ) {
                (Some(start), Some(end)) => Some(format!("{start} – {end}")),
                (Some(start), None) => Some(start.to_string()),
                _ => None,
            }
        })
        .unwrap_or_else(|| quarter_slug.clone());

    let validated_cover = cover_url_override
        .and_then(|raw| validate_http_url(raw).ok())
        .or_else(|| {
            quarterly_info
                .cover
                .as_deref()
                .and_then(|raw| validate_http_url(raw).ok())
        });

    let mut fts_docs: Vec<FtsDocument> = Vec::new();
    let mut found_days: usize = 0;

    for lesson_idx in 1..=MAX_LESSONS_PER_QUARTERLY {
        let lesson_dir = quarterly_dir.join(format!("{lesson_idx:02}"));
        let lesson_is_dir = match fs::symlink_metadata(&lesson_dir) {
            Ok(meta) if meta.file_type().is_symlink() => {
                warn!(
                    quarterly_id = %normalized_id,
                    lesson_idx,
                    "Subdirectorio symlink ignorado al indexar Escuela Sabática"
                );
                continue;
            }
            Ok(meta) => meta.file_type().is_dir(),
            Err(_) => false,
        };
        if !lesson_is_dir {
            continue;
        }

        let lesson_info =
            read_optional_yaml::<LessonInfoYaml>(&root, &lesson_dir.join("info.yml"))?;
        let lesson_title = lesson_info
            .title
            .as_deref()
            .map(collapse_whitespace)
            .filter(|s| !s.is_empty());

        for day_idx in 1..=MAX_DAYS_PER_LESSON {
            let day_path = lesson_dir.join(format!("{day_idx:02}.md"));
            let safe_day_path = resolve_safe_sabbath_school_path(
                &root,
                &format!("{normalized_id}/{lesson_idx:02}/{day_idx:02}.md"),
            )?;

            match fs::symlink_metadata(&safe_day_path) {
                Ok(meta) if meta.file_type().is_symlink() => {
                    warn!(
                        path = %day_path.display(),
                        "Archivo symlink ignorado al indexar Escuela Sabática"
                    );
                    continue;
                }
                Ok(meta) if meta.file_type().is_file() => {}
                Ok(_) | Err(_) => continue,
            }

            let raw_md = fs::read_to_string(&safe_day_path)?;
            found_days += 1;

            let (frontmatter, body_md) = split_lesson_frontmatter(&raw_md);
            let day_title = frontmatter
                .title
                .as_deref()
                .map(collapse_whitespace)
                .filter(|s| !s.is_empty())
                .or_else(|| extract_first_h1(body_md))
                .unwrap_or_else(|| format!("Día {day_idx}"));

            let title_label = match lesson_title.as_deref() {
                Some(l_title) if !l_title.eq_ignore_ascii_case(&day_title) => {
                    format!("{day_title} — {l_title}")
                }
                _ => day_title,
            };

            let body_text = markdown_to_plain_text(&raw_md);
            fts_docs.push(FtsDocument {
                source_type: SABBATH_SCHOOL_FTS_SOURCE_TYPE.to_string(),
                source_id: normalized_id.clone(),
                location_key: format!("{normalized_id}/{lesson_idx:02}/{day_idx:02}"),
                title_label,
                body_text,
            });
        }
    }

    if found_days == 0 {
        return Err(CoreError::ModuleNotFound(format!(
            "No se encontraron archivos diarios .md válidos en el trimestre '{normalized_id}'"
        )));
    }

    let mut conn = state.open_user_db()?;

    let existing_cover: Option<String> = conn
        .query_row(
            "SELECT cover_url FROM sabbath_school_quarterlies WHERE id = ?1",
            params![&normalized_id],
            |row| row.get(0),
        )
        .optional()?
        .flatten();
    let final_cover = validated_cover.or(existing_cover);

    conn.execute(
        r#"
        INSERT INTO sabbath_school_quarterlies (
            id, language, title, description, human_date, cover_url, local_dir, downloaded_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, datetime('now'))
        ON CONFLICT(id) DO UPDATE SET
            language      = excluded.language,
            title         = excluded.title,
            description   = excluded.description,
            human_date    = excluded.human_date,
            cover_url     = COALESCE(excluded.cover_url, sabbath_school_quarterlies.cover_url),
            local_dir     = excluded.local_dir,
            downloaded_at = datetime('now')
        "#,
        params![
            &normalized_id,
            &lang,
            &title,
            description.as_deref(),
            &human_date,
            final_cover.as_deref(),
            &normalized_id,
        ],
    )?;

    clear_fts_source(&conn, SABBATH_SCHOOL_FTS_SOURCE_TYPE, &normalized_id)?;
    let indexed = index_documents_in_batches(&mut conn, fts_docs, FTS_BATCH_SIZE)?;

    debug!(
        quarterly_id = %normalized_id,
        found_days,
        indexed,
        "Trimestre de Escuela Sabática persistido e indexado en global_fts"
    );

    Ok(indexed)
}

/// Lee y renderiza un día concreto de una lección de Escuela Sabática descargada offline.
///
/// - Valida `quarterly_id`, `lesson_index` (`1..=14`) y `day_index` (`1..=7`).
/// - Verifica contención estricta dentro de `<data_dir>/modules/sabbath_school/` sin symlinks.
/// - Parsea frontmatter YAML (`title`, `date`), renderiza Markdown a HTML sanitizado y
///   convierte citas bíblicas en español a `<a href="bible://ref/<book>/<chapter>[/<verse>]">...</a>`.
pub fn get_day_lesson(
    state: &AppState,
    quarterly_id: &str,
    lesson_index: u32,
    day_index: u32,
) -> CoreResult<LessonDay> {
    let (normalized_id, _lang, _quarter) = validate_quarterly_id(quarterly_id)?;
    validate_lesson_and_day(lesson_index, day_index)?;

    let conn = state.open_user_db()?;
    let stored_local_dir: Option<String> = conn
        .query_row(
            "SELECT local_dir FROM sabbath_school_quarterlies WHERE id = ?1",
            params![&normalized_id],
            |row| row.get(0),
        )
        .optional()?;

    let local_dir_rel = stored_local_dir.as_deref().unwrap_or(&normalized_id);
    let root = sabbath_school_root(state)?;
    let rel_file = format!("{local_dir_rel}/{lesson_index:02}/{day_index:02}.md");
    let full_path = resolve_safe_sabbath_school_path(&root, &rel_file)?;

    match fs::symlink_metadata(&full_path) {
        Ok(meta) if meta.file_type().is_symlink() => {
            return Err(CoreError::InvalidInput(format!(
                "Symlink no permitido al leer lección de Escuela Sabática: '{rel_file}'"
            )));
        }
        Ok(meta) if meta.file_type().is_file() => {}
        Ok(_) => {
            return Err(CoreError::ModuleNotFound(format!(
                "Lección no encontrada: {normalized_id}/{lesson_index:02}/{day_index:02}"
            )));
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            return Err(CoreError::ModuleNotFound(format!(
                "Lección no encontrada: {normalized_id}/{lesson_index:02}/{day_index:02}"
            )));
        }
        Err(err) => return Err(CoreError::Io(err)),
    }

    let raw_md = fs::read_to_string(&full_path)?;
    let (frontmatter, body_md) = split_lesson_frontmatter(&raw_md);

    let title = frontmatter
        .title
        .as_deref()
        .map(collapse_whitespace)
        .filter(|s| !s.is_empty())
        .or_else(|| extract_first_h1(body_md))
        .unwrap_or_else(|| format!("Día {day_index}"));

    let date_label = frontmatter
        .date
        .as_deref()
        .map(collapse_whitespace)
        .unwrap_or_default();

    let html_content = render_lesson_markdown_to_html(body_md);

    Ok(LessonDay {
        lesson_id: format!("{normalized_id}/{lesson_index:02}"),
        day_index,
        title,
        date_label,
        html_content,
    })
}

fn sabbath_school_root(state: &AppState) -> CoreResult<PathBuf> {
    let root = state.modules_dir().join("sabbath_school");
    fs::create_dir_all(&root)?;
    Ok(root)
}

fn materialize_quarterly_files(
    state: &AppState,
    normalized_id: &str,
    files: &[(String, String)],
) -> CoreResult<()> {
    let root = sabbath_school_root(state)?;
    for (rel_inside_quarterly, content) in files {
        let rel_path = format!("{normalized_id}/{rel_inside_quarterly}");
        let dest = resolve_safe_sabbath_school_path(&root, &rel_path)?;
        write_file_atomically_under_root(&root, &dest, content.as_bytes())?;
    }
    Ok(())
}

fn read_optional_yaml<T: serde::de::DeserializeOwned + Default>(
    root: &Path,
    path: &Path,
) -> CoreResult<T> {
    let safe_path = ensure_contained_no_symlinks(root, path)?;
    match fs::symlink_metadata(&safe_path) {
        Ok(meta) if meta.file_type().is_symlink() => {
            return Err(CoreError::InvalidInput(format!(
                "Symlink no permitido al leer YAML: '{}'",
                safe_path.display()
            )));
        }
        Ok(meta) if meta.file_type().is_file() => {}
        Ok(_) => return Ok(T::default()),
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(T::default()),
        Err(err) => return Err(CoreError::Io(err)),
    }

    let raw = fs::read_to_string(&safe_path)?;
    match parse_yaml_document::<T>(&raw) {
        Ok(parsed) => Ok(parsed),
        Err(err) => {
            warn!(
                path = %safe_path.display(),
                error = %err,
                "Archivo info.yml malformado en Escuela Sabática; usando metadatos por defecto"
            );
            Ok(T::default())
        }
    }
}

fn resolve_safe_sabbath_school_path(root: &Path, rel_path: &str) -> CoreResult<PathBuf> {
    let trimmed = rel_path.trim();
    if trimmed.is_empty() || trimmed.contains('\\') || trimmed.chars().any(char::is_control) {
        return Err(CoreError::InvalidInput(format!(
            "Ruta relativa de Escuela Sabática inválida: '{rel_path}'"
        )));
    }

    let rel = Path::new(trimmed);
    if rel.is_absolute()
        || rel
            .components()
            .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
        || !rel.components().any(|c| matches!(c, Component::Normal(_)))
    {
        return Err(CoreError::InvalidInput(format!(
            "Ruta relativa de Escuela Sabática inválida (posible path traversal): '{rel_path}'"
        )));
    }

    let candidate = root.join(rel);
    ensure_contained_no_symlinks(root, &candidate)
}

fn ensure_contained_no_symlinks(root: &Path, candidate: &Path) -> CoreResult<PathBuf> {
    let canon_root = fs::canonicalize(root)?;
    let rel = candidate
        .strip_prefix(root)
        .or_else(|_| candidate.strip_prefix(&canon_root))
        .map_err(|_| {
            CoreError::InvalidInput(format!(
                "La ruta '{}' escapa del directorio de Escuela Sabática",
                candidate.display()
            ))
        })?;

    if rel
        .components()
        .any(|c| matches!(c, Component::ParentDir | Component::RootDir | Component::Prefix(_)))
    {
        return Err(CoreError::InvalidInput(format!(
            "Ruta inválida (posible path traversal): '{}'",
            candidate.display()
        )));
    }

    let mut current = root.to_path_buf();
    let mut deepest_existing = root.to_path_buf();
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
                                "Symlink no permitido en directorio de Escuela Sabática: '{}'",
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
                    "Ruta inválida en Escuela Sabática: '{}'",
                    candidate.display()
                )));
            }
        }
    }

    let canon_existing = fs::canonicalize(&deepest_existing)?;
    if !canon_existing.starts_with(&canon_root) {
        return Err(CoreError::InvalidInput(format!(
            "Ruta resuelta fuera del directorio de Escuela Sabática: '{}'",
            candidate.display()
        )));
    }

    let mut safe_path = canon_existing;
    for part in remaining_components {
        safe_path.push(part);
    }
    Ok(safe_path)
}

fn write_file_atomically_under_root(root: &Path, dest: &Path, content: &[u8]) -> CoreResult<()> {
    let safe_dest = ensure_contained_no_symlinks(root, dest)?;

    if let Some(parent) = safe_dest.parent() {
        fs::create_dir_all(parent)?;
        let _ = ensure_contained_no_symlinks(root, parent)?;
    }

    let tmp_name = format!(".sela_ss_{}.tmp", Uuid::new_v4().simple());
    let tmp_path = safe_dest.with_file_name(tmp_name);

    let write_res: CoreResult<()> = (|| {
        let mut file = File::create(&tmp_path)?;
        file.write_all(content)?;
        file.sync_all()?;
        Ok(())
    })();

    if let Err(err) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    if let Err(err) = ensure_contained_no_symlinks(root, &safe_dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    if let Err(err) = fs::rename(&tmp_path, &safe_dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(CoreError::Io(err));
    }

    Ok(())
}

async fn fetch_required_text(
    client: &reqwest::Client,
    url: &str,
    max_bytes: usize,
) -> CoreResult<String> {
    let Some(text) = fetch_optional_text(client, url, max_bytes).await? else {
        return Err(CoreError::Network(format!(
            "Recurso remoto no encontrado (HTTP 404): '{url}'"
        )));
    };
    Ok(text)
}

async fn fetch_optional_text(
    client: &reqwest::Client,
    url: &str,
    max_bytes: usize,
) -> CoreResult<Option<String>> {
    let valid_url = validate_http_url(url)?;
    let response = client
        .get(&valid_url)
        .send()
        .await
        .map_err(|err| CoreError::Network(format!("Error HTTP al consultar '{valid_url}': {err}")))?;

    let status = response.status();
    if status == StatusCode::NOT_FOUND {
        return Ok(None);
    }
    if !status.is_success() {
        return Err(CoreError::Network(format!(
            "Respuesta HTTP {} al consultar '{valid_url}'",
            status.as_u16()
        )));
    }

    if let Some(content_len) = response.content_length() {
        if content_len > max_bytes as u64 {
            return Err(CoreError::Network(format!(
                "El recurso '{valid_url}' excede el límite permitido de {max_bytes} bytes"
            )));
        }
    }

    let mut buffer = Vec::new();
    let mut stream = response.bytes_stream();
    while let Some(chunk_res) = stream.next().await {
        let chunk = chunk_res.map_err(|err| {
            CoreError::Network(format!(
                "Error leyendo cuerpo HTTP de '{valid_url}': {err}"
            ))
        })?;
        if buffer.len().saturating_add(chunk.len()) > max_bytes {
            return Err(CoreError::Network(format!(
                "El recurso '{valid_url}' excede el límite permitido de {max_bytes} bytes"
            )));
        }
        buffer.extend_from_slice(&chunk);
    }

    let text = String::from_utf8(buffer).map_err(|err| {
        CoreError::InvalidModule(format!(
            "El archivo descargado de '{valid_url}' no es UTF-8 válido: {err}"
        ))
    })?;

    Ok(Some(text))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::search::{search_global, SearchFilters};
    use tempfile::tempdir;

    const SAMPLE_ADVENTECH_INDEX_JSON: &str = r#"[
        {
            "title": "El Gran Conflicto",
            "description": "Un estudio sobre el conflicto cósmico entre el bien y el mal.",
            "human_date": "Octubre · Noviembre · Diciembre 2026",
            "cover": "https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png",
            "id": "2026-04",
            "index": "es-2026-04"
        },
        {
            "title": "El libro de los Salmos",
            "description": "Oraciones e himnos del pueblo de Dios.",
            "human_date": "Julio · Agosto · Septiembre 2026",
            "cover": "https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-03/cover.png",
            "id": "es/2026-03"
        },
        {
            "title": "Entrada maliciosa ignorada",
            "human_date": "2026",
            "cover": "javascript:alert(1)",
            "id": "../../etc/passwd"
        }
    ]"#;

    const SAMPLE_QUARTERLY_INFO_YML: &str = r#"---
  title: "El Gran Conflicto"
  description: "Un estudio bíblico del conflicto cósmico y la esperanza final."
  human_date: "Octubre · Noviembre · Diciembre 2026"
  start_date: "26/09/2026"
  end_date: "25/12/2026"
  cover: "https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png"
"#;

    const SAMPLE_LESSON_01_INFO_YML: &str = r#"---
  title: "La guerra detrás de todas las guerras"
  start_date: "26/09/2026"
  end_date: "02/10/2026"
"#;

    const SAMPLE_DAY_03_MD: &str = "---\r\n\
title:  El amor vence al conflicto\r\n\
date:   28/09/2026\r\n\
---\r\n\
\r\n\
### Estudio del día\r\n\
\r\n\
Lee Génesis 1:1, Éxodo 20:8-11 y Sal. 23:1-4 para meditar en el cuidado del Creador.\r\n\
\r\n\
> Porque de tal manera amó Dios al mundo (Jn. 3:16; Juan 3,16).\r\n\
\r\n\
El apóstol Pablo describe el amor en 1 Cor. 13:4-7 y también en 1ª Corintios 13:4–7.\r\n\
El mensaje final resuena en Apoc. 14:6-12, mientras que la doxología brilla en Jud 24 y Judas 24.\r\n\
\r\n\
También puedes consultar el capítulo completo en Salmos 23 y visitar [el enlace de Juan 3:16](https://ejemplo.org/estudio) sin duplicar anclas.\r\n\
\r\n\
Código literal que no debe enlazarse: `Jn. 3:16`.\r\n\
\r\n\
<script>alert('xss')</script>\r\n\
<iframe src=\"https://malicioso.test\"></iframe>\r\n\
<img src=\"https://ejemplo.org/img.png\" onerror=\"alert(1)\" />\r\n\
<a href=\"javascript:alert(2)\">enlace crudo</a>\r\n\
\r\n\
[clic inseguro](javascript:alert(1))\r\n";

    fn init_test_state() -> (tempfile::TempDir, AppState) {
        let dir = tempdir().unwrap();
        let (state, _, _) = AppState::init(dir.path().join("data"), dir.path().join("notes")).unwrap();
        (dir, state)
    }

    fn seed_local_quarterly(state: &AppState, quarterly_id: &str) {
        let (_norm, lang, quarter) = validate_quarterly_id(quarterly_id).unwrap();
        let base = state
            .modules_dir()
            .join("sabbath_school")
            .join(&lang)
            .join(&quarter);
        let lesson1 = base.join("01");
        fs::create_dir_all(&lesson1).unwrap();

        fs::write(base.join("info.yml"), SAMPLE_QUARTERLY_INFO_YML).unwrap();
        fs::write(lesson1.join("info.yml"), SAMPLE_LESSON_01_INFO_YML).unwrap();
        fs::write(
            lesson1.join("01.md"),
            "---\ntitle: Sábado de preparación\ndate: 26/09/2026\n---\n\nLee Apoc. 12:7-9 para iniciar la semana.\n",
        )
        .unwrap();
        fs::write(lesson1.join("03.md"), SAMPLE_DAY_03_MD).unwrap();
    }

    #[test]
    fn get_day_lesson_parses_frontmatter_sanitizes_html_and_autolinks_spanish_citations() {
        let (_dir, state) = init_test_state();
        seed_local_quarterly(&state, "es/2026-04");
        let indexed = index_local_quarterly(&state, "es/2026-04", None).unwrap();
        assert_eq!(indexed, 2);

        let day = get_day_lesson(&state, "es/2026-04", 1, 3).unwrap();
        assert_eq!(day.lesson_id, "es/2026-04/01");
        assert_eq!(day.day_index, 3);
        assert_eq!(day.title, "El amor vence al conflicto");
        assert_eq!(day.date_label, "28/09/2026");

        let html = &day.html_content;
        assert!(html.contains("<h3>Estudio del día</h3>"));
        assert!(html.contains("<blockquote>"));

        // Citas con nombres completos con tildes, abreviaturas con punto, ordinales, coma y 1 capítulo:
        assert!(
            html.contains("<a href=\"bible://ref/10/1/1\">Génesis 1:1</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/20/20/8\">Éxodo 20:8-11</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/230/23/1\">Sal. 23:1-4</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/500/3/16\">Jn. 3:16</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/500/3/16\">Juan 3,16</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/530/13/4\">1 Cor. 13:4-7</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/530/13/4\">1ª Corintios 13:4–7</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/730/14/6\">Apoc. 14:6-12</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/720/1/24\">Jud 24</a>"),
            "HTML:\n{html}"
        );
        assert!(
            html.contains("<a href=\"bible://ref/720/1/24\">Judas 24</a>"),
            "HTML:\n{html}"
        );
        // Capítulo completo sin versículo:
        assert!(
            html.contains("<a href=\"bible://ref/230/23\">Salmos 23</a>"),
            "HTML:\n{html}"
        );

        // No debe romper enlaces existentes ni crear <a> anidados:
        assert!(
            html.contains("<a href=\"https://ejemplo.org/estudio\">el enlace de Juan 3:16</a>"),
            "Enlace existente alterado:\n{html}"
        );
        assert!(
            !html.contains("<a href=\"https://ejemplo.org/estudio\">el enlace de <a"),
            "No debe anidar <a> dentro de <a>:\n{html}"
        );

        // No debe enlazar dentro de <code>:
        assert!(
            html.contains("<code>Jn. 3:16</code>"),
            "No debe autolinkar dentro de <code>:\n{html}"
        );

        // Sanitización estricta contra XSS:
        let lower = html.to_ascii_lowercase();
        assert!(!lower.contains("<script"), "Se coló <script>:\n{html}");
        assert!(!lower.contains("alert("), "Se coló payload JS:\n{html}");
        assert!(!lower.contains("<iframe"), "Se coló <iframe>:\n{html}");
        assert!(!lower.contains("onerror"), "Se coló onerror:\n{html}");
        assert!(!lower.contains("javascript:"), "Se coló javascript::\n{html}");
    }

    #[test]
    fn get_day_lesson_tolerates_missing_frontmatter_and_uses_h1_fallback() {
        let (_dir, state) = init_test_state();
        let day_dir = state
            .modules_dir()
            .join("sabbath_school")
            .join("es")
            .join("2026-01")
            .join("02");
        fs::create_dir_all(&day_dir).unwrap();
        fs::write(
            day_dir.join("05.md"),
            "# Promesa de descanso\n\nRecordemos Mateo 11:28.\n",
        )
        .unwrap();

        let day = get_day_lesson(&state, "es/2026-01", 2, 5).unwrap();
        assert_eq!(day.lesson_id, "es/2026-01/02");
        assert_eq!(day.day_index, 5);
        assert_eq!(day.title, "Promesa de descanso");
        assert_eq!(day.date_label, "");
        assert!(day
            .html_content
            .contains("<a href=\"bible://ref/470/11/28\">Mateo 11:28</a>"));
    }

    #[test]
    fn parse_adventech_index_and_merge_with_local_quarterlies() {
        let remote = parse_adventech_quarterlies_index("es", SAMPLE_ADVENTECH_INDEX_JSON).unwrap();
        assert_eq!(remote.len(), 2);
        assert_eq!(remote[0].id, "es/2026-04");
        assert_eq!(remote[0].title, "El Gran Conflicto");
        assert_eq!(
            remote[0].human_date,
            "Octubre · Noviembre · Diciembre 2026"
        );
        assert_eq!(
            remote[0].cover_url.as_deref(),
            Some("https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png")
        );
        assert!(!remote[0].is_downloaded);
        assert_eq!(remote[1].id, "es/2026-03");
        assert!(!remote[1].is_downloaded);

        let local = vec![
            QuarterlySummary {
                id: "es/2026-04".to_string(),
                title: "El Gran Conflicto".to_string(),
                human_date: "Octubre · Noviembre · Diciembre 2026".to_string(),
                cover_url: None,
                is_downloaded: true,
            },
            QuarterlySummary {
                id: "es/2024-01".to_string(),
                title: "Trimestre archivado local".to_string(),
                human_date: "Enero · Febrero · Marzo 2024".to_string(),
                cover_url: None,
                is_downloaded: true,
            },
        ];

        let merged = merge_quarterlies(remote, local);
        assert_eq!(merged.len(), 3);

        // El que está en ambos queda marcado como descargado y conserva la portada remota:
        assert_eq!(merged[0].id, "es/2026-04");
        assert!(merged[0].is_downloaded);
        assert!(merged[0].cover_url.is_some());

        // El remoto no descargado sigue con is_downloaded = false:
        assert_eq!(merged[1].id, "es/2026-03");
        assert!(!merged[1].is_downloaded);

        // El local archivado que ya no está en remoto se conserva con is_downloaded = true:
        assert_eq!(merged[2].id, "es/2024-01");
        assert!(merged[2].is_downloaded);
    }

    #[tokio::test]
    async fn list_quarterlies_offline_and_fts5_search_integration() {
        let (_dir, state) = init_test_state();
        seed_local_quarterly(&state, "es/2026-04");

        // Persistir e indexar en sabbath_school_quarterlies + global_fts (idempotente).
        let first_count = index_local_quarterly(&state, "es/2026-04", None).unwrap();
        let second_count = index_local_quarterly(&state, "es/2026-04", None).unwrap();
        assert_eq!(first_count, 2);
        assert_eq!(second_count, 2);

        // `list_quarterlies(refresh_remote = false)` funciona 100% offline.
        let local_list = list_quarterlies(&state, "es", false).await.unwrap();
        assert_eq!(local_list.len(), 1);
        assert_eq!(local_list[0].id, "es/2026-04");
        assert_eq!(local_list[0].title, "El Gran Conflicto");
        assert_eq!(
            local_list[0].human_date,
            "Octubre · Noviembre · Diciembre 2026"
        );
        assert!(local_list[0].is_downloaded);

        // Otro idioma no debe devolver trimestres de "es".
        let en_list = list_quarterlies(&state, "en", false).await.unwrap();
        assert!(en_list.is_empty());

        // Búsqueda FTS5 filtrando por source_types = ["sabbath_school"], sin tildes ("doxologia" -> "doxología").
        let hits = search_global(
            &state,
            "doxologia",
            &SearchFilters {
                source_types: vec!["sabbath_school".to_string()],
                source_ids: vec![],
                limit: 20,
                offset: 0,
            },
        )
        .unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_type, "sabbath_school");
        assert_eq!(hits[0].source_id, "es/2026-04");
        assert_eq!(hits[0].location_key, "es/2026-04/01/03");
        assert!(hits[0].title_label.contains("El amor vence al conflicto"));
        assert!(hits[0].snippet_html.contains("<mark>doxología</mark>"));

        // Verificar que ni el frontmatter YAML ni el <script> fueron indexados en global_fts.
        let script_hits = search_global(
            &state,
            "xss",
            &SearchFilters {
                source_types: vec!["sabbath_school".to_string()],
                source_ids: vec![],
                limit: 20,
                offset: 0,
            },
        )
        .unwrap();
        assert!(script_hits.is_empty());
    }

    #[tokio::test]
    async fn security_rejects_malicious_ids_and_out_of_range_indices() {
        let (_dir, state) = init_test_state();

        for bad_id in [
            "",
            "   ",
            "../etc",
            "es/../../x",
            "es/2026-04/extra",
            "es\\2026-04",
            "/es/2026-04",
            "es/2026-04/",
            "es/.hidden",
            "es/con",
            "2026-04",
            "../es/2026-04",
            "es/2026 04",
        ] {
            assert!(
                matches!(validate_quarterly_id(bad_id), Err(CoreError::InvalidInput(_))),
                "validate_quarterly_id debía rechazar: '{bad_id}'"
            );
            assert!(
                matches!(
                    get_day_lesson(&state, bad_id, 1, 1),
                    Err(CoreError::InvalidInput(_))
                ),
                "get_day_lesson debía rechazar quarterly_id: '{bad_id}'"
            );
            assert!(
                matches!(
                    download_quarterly(&state, bad_id).await,
                    Err(CoreError::InvalidInput(_))
                ),
                "download_quarterly debía rechazar quarterly_id: '{bad_id}'"
            );
        }

        for bad_lang in ["", "../es", "es/en", "e", "es\\pt", "con"] {
            assert!(
                matches!(
                    list_quarterlies(&state, bad_lang, false).await,
                    Err(CoreError::InvalidInput(_))
                ),
                "list_quarterlies debía rechazar language: '{bad_lang}'"
            );
        }

        // Índices fuera de rango.
        assert!(matches!(
            get_day_lesson(&state, "es/2026-04", 0, 1),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            get_day_lesson(&state, "es/2026-04", 15, 1),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            get_day_lesson(&state, "es/2026-04", 1, 0),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            get_day_lesson(&state, "es/2026-04", 1, 8),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn autolink_avoids_common_spanish_false_positives() {
        let html = "<p>La reunión es de 10:30 a 11:00 en el mar 3, pero lee Sal. 23:1 y Juan 99:1.</p>";
        let linked = autolink_bible_citations_in_html(html);
        assert!(linked.contains("de 10:30"));
        assert!(!linked.contains("bible://ref/50/10"));
        assert!(linked.contains("el mar 3"));
        assert!(!linked.contains("bible://ref/480/3"));
        assert!(linked.contains("<a href=\"bible://ref/230/23/1\">Sal. 23:1</a>"));
        // Juan solo tiene 21 capítulos -> Juan 99:1 no debe enlazarse.
        assert!(!linked.contains("bible://ref/500/99"));
    }

    #[test]
    fn markdown_to_plain_text_strips_frontmatter_markdown_and_html_safely() {
        let plain = markdown_to_plain_text(SAMPLE_DAY_03_MD);
        assert!(!plain.contains("date:"));
        assert!(!plain.contains("28/09/2026"));
        assert!(!plain.contains("###"));
        assert!(!plain.contains("https://ejemplo.org"));
        assert!(!plain.contains("<script"));
        assert!(!plain.contains("alert"));
        assert!(!plain.contains("javascript:"));
        assert!(plain.contains("Estudio del día"));
        assert!(plain.contains("Génesis 1:1"));
        assert!(plain.contains("doxología brilla en Jud 24"));
    }
}
