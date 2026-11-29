use std::fs;
use std::io::{Read, Seek};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use epub::doc::EpubDoc;
use regex::Regex;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use tracing::{debug, info};

use crate::error::{CoreError, CoreResult};
use crate::modules::mybible::{
    choose_unique_module_id, compute_file_sha256, consume_until_closing_tag, copy_file_atomically,
    decode_html_entities, derive_short_name, escape_html, normalize_language, parse_tag_header,
    resolve_module_path, slugify_id,
};
use crate::search::{clear_fts_source, index_documents_in_batches, FtsDocument, FTS_BATCH_SIZE};
use crate::state::AppState;
use crate::storage::{
    get_module_by_hash, get_module_by_id, insert_or_update_module, set_module_indexed,
    ModuleSummary, NewModuleRecord, StoredModule,
};

const EGW_REF_PATTERN: &str = r"\{([A-ZÁÉÍÓÚÑ0-9]{1,8}\s+\d+(?:\.\d+)?)\}";
static EGW_REF_RE: OnceLock<Option<Regex>> = OnceLock::new();

/// Ubicación resuelta de un documento PDF o EPUB, alineada con `DocLocationDto` en `ffi_contracts.md`.
///
/// Convención de numeración:
/// - `locator` utiliza numeración **1-based**: `"page=1"` (`"Pág. 1"`) para PDF,
///   `"chapter=1"` (`"Cap. 1"`) para EPUB.
/// - Para cargar el HTML de un capítulo EPUB con [`get_epub_chapter_html`], recordar que
///   `chapter_index` es **0-based** (`chapter=1` -> `chapter_index = 0`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DocLocation {
    pub module_id: String,
    pub module_title: String,
    pub file_path: String,
    pub locator: String,
    pub locator_label: String,
    pub egw_ref_code: Option<String>,
}

/// Fragmento extraído de una página PDF o un capítulo XHTML de EPUB listo para persistencia e indexación.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DocumentChunk {
    pub locator: String,
    pub locator_label: String,
    pub egw_ref_code: Option<String>,
    pub plain_text: String,
}

fn egw_ref_regex() -> Option<&'static Regex> {
    EGW_REF_RE
        .get_or_init(|| Regex::new(EGW_REF_PATTERN).ok())
        .as_ref()
}

/// Normaliza un código de paginación EGW eliminando llaves externas y colapsando espacios internos.
///
/// Ejemplo: `"{CS   423.1}"` -> `"CS 423.1"`.
fn normalize_egw_code(raw: &str) -> String {
    let trimmed = raw
        .trim()
        .trim_start_matches('{')
        .trim_end_matches('}')
        .trim();
    trimmed.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Extrae todos los códigos de paginación EGW (ej. `{CS 423.1}`, `{DTG 152.3}`, `{PP 44.2}`)
/// presentes en `text`, normalizando espacios internos a un solo espacio.
pub fn extract_egw_ref_codes(text: &str) -> Vec<String> {
    let Some(re) = egw_ref_regex() else {
        return Vec::new();
    };

    re.captures_iter(text)
        .filter_map(|caps| caps.get(1).map(|m| normalize_egw_code(m.as_str())))
        .filter(|code| !code.is_empty())
        .collect()
}

/// Devuelve el primer código de paginación EGW detectado en `text`, normalizado (ej. `"CS 423.1"`).
pub fn first_egw_ref_code(text: &str) -> Option<String> {
    let re = egw_ref_regex()?;
    let caps = re.captures(text)?;
    let code = normalize_egw_code(caps.get(1)?.as_str());
    if code.is_empty() {
        None
    } else {
        Some(code)
    }
}

/// Extrae el texto plano de cada página (`1..=N`) de un archivo PDF generando chunks 1-based.
///
/// Cada página genera:
/// - `locator`: `"page=<N>"`
/// - `locator_label`: `"Pág. <N>"`
/// - `egw_ref_code`: primer código EGW detectado en el texto de la página (si existe).
pub fn extract_pdf_chunks(path: &Path) -> CoreResult<Vec<DocumentChunk>> {
    if !path.is_file() {
        return Err(CoreError::ModuleNotFound(path.display().to_string()));
    }

    let pages_attempt = catch_unwind(AssertUnwindSafe(|| pdf_extract::extract_text_by_pages(path)));
    let mut pages = match pages_attempt {
        Ok(Ok(pages)) => pages,
        Ok(Err(err)) => {
            return Err(CoreError::InvalidModule(format!(
                "No se pudo extraer texto del PDF '{}': {err}",
                path.display()
            )));
        }
        Err(_) => {
            return Err(CoreError::InvalidModule(format!(
                "El archivo PDF '{}' está dañado o usa una estructura no soportada",
                path.display()
            )));
        }
    };

    if pages.is_empty() {
        let fallback_attempt = catch_unwind(AssertUnwindSafe(|| pdf_extract::extract_text(path)));
        if let Ok(Ok(full_text)) = fallback_attempt {
            if !full_text.trim().is_empty() {
                pages = full_text.split('\x0C').map(ToString::to_string).collect();
            }
        }
    }

    let mut chunks = Vec::with_capacity(pages.len());
    for (idx, raw_page) in pages.into_iter().enumerate() {
        let page_num = idx + 1;
        let plain_text = normalize_plain_text(&raw_page);
        let egw_ref_code = first_egw_ref_code(&plain_text);
        chunks.push(DocumentChunk {
            locator: format!("page={page_num}"),
            locator_label: format!("Pág. {page_num}"),
            egw_ref_code,
            plain_text,
        });
    }

    Ok(chunks)
}

/// Extrae el texto plano de cada capítulo XHTML del *spine* de un EPUB generando chunks 1-based.
///
/// Cada capítulo (`0..num_chapters` en el spine) genera:
/// - `locator`: `"chapter=<idx + 1>"` (1-based)
/// - `locator_label`: `"Cap. <idx + 1>"`
/// - `egw_ref_code`: primer código EGW detectado en el capítulo (si existe).
pub fn extract_epub_chunks(path: &Path) -> CoreResult<Vec<DocumentChunk>> {
    if !path.is_file() {
        return Err(CoreError::ModuleNotFound(path.display().to_string()));
    }

    let mut doc = EpubDoc::new(path).map_err(|err| {
        CoreError::InvalidModule(format!(
            "No se pudo abrir el archivo EPUB '{}': {err}",
            path.display()
        ))
    })?;

    Ok(extract_epub_chunks_from_doc(&mut doc))
}

fn extract_epub_chunks_from_doc<R: Read + Seek>(doc: &mut EpubDoc<R>) -> Vec<DocumentChunk> {
    let num_chapters = doc.get_num_chapters();
    let mut chunks = Vec::with_capacity(num_chapters);

    for idx in 0..num_chapters {
        if !doc.set_current_chapter(idx) {
            continue;
        }
        let Some((raw_xhtml, _mime)) = doc.get_current_str() else {
            continue;
        };

        let plain_text = xhtml_to_plain_text(&raw_xhtml);
        let egw_ref_code = first_egw_ref_code(&plain_text);
        let chapter_num = idx + 1;

        chunks.push(DocumentChunk {
            locator: format!("chapter={chapter_num}"),
            locator_label: format!("Cap. {chapter_num}"),
            egw_ref_code,
            plain_text,
        });
    }

    chunks
}

/// Ingesta un módulo PDF o EPUB ya registrado en `user_data.sqlite3`:
///
/// 1. Extrae chunks por página (PDF) o por capítulo XHTML del spine (EPUB) detectando códigos EGW.
/// 2. Reemplaza de forma idempotente las filas en `document_chunks` y `global_fts` del módulo.
/// 3. Marca `modules.is_indexed = 1`.
///
/// Retorna el número de chunks persistidos en `document_chunks`.
pub fn ingest_document(state: &AppState, module_id: &str) -> CoreResult<usize> {
    let mut user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    ensure_document_module_type(&module)?;
    let full_path = resolve_document_abs_path(state, &module)?;
    ingest_document_in_conn(&mut user_db, &module, &full_path)
}

/// Variante de [`ingest_document`] sobre una conexión abierta a `user_data.sqlite3`.
///
/// Retorna el número de chunks persistidos en `document_chunks`.
pub fn ingest_document_in_conn(
    user_db: &mut Connection,
    module: &StoredModule,
    full_path: &Path,
) -> CoreResult<usize> {
    ensure_document_module_type(module)?;

    let chunks = match module.module_type.as_str() {
        "pdf" => extract_pdf_chunks(full_path)?,
        "epub" => extract_epub_chunks(full_path)?,
        other => {
            return Err(CoreError::InvalidModule(format!(
                "El módulo '{}' es de tipo '{other}', se esperaba 'pdf' o 'epub'",
                module.id
            )));
        }
    };

    persist_document_chunks_in_conn(user_db, module, &chunks)
}

fn persist_document_chunks_in_conn(
    user_db: &mut Connection,
    module: &StoredModule,
    chunks: &[DocumentChunk],
) -> CoreResult<usize> {
    set_module_indexed(user_db, &module.id, false)?;

    // Reemplazo idempotente en `document_chunks` y `global_fts`.
    {
        let tx = user_db.transaction()?;
        tx.execute(
            "DELETE FROM document_chunks WHERE module_id = ?1",
            params![module.id],
        )?;
        {
            let mut stmt = tx.prepare_cached(
                r#"
                INSERT INTO document_chunks (
                    module_id, locator, locator_label, egw_ref_code, plain_text
                ) VALUES (?1, ?2, ?3, ?4, ?5)
                "#,
            )?;
            for chunk in chunks {
                stmt.execute(params![
                    module.id,
                    chunk.locator,
                    chunk.locator_label,
                    chunk.egw_ref_code,
                    chunk.plain_text,
                ])?;
            }
        }
        tx.commit()?;
    }

    clear_fts_source(user_db, &module.module_type, &module.id)?;

    let fts_docs: Vec<FtsDocument> = chunks
        .iter()
        .filter(|chunk| !chunk.plain_text.trim().is_empty())
        .map(|chunk| {
            let title_label = match &chunk.egw_ref_code {
                Some(egw) if !egw.is_empty() => {
                    format!("{} — {} ({egw})", module.title, chunk.locator_label)
                }
                _ => format!("{} — {}", module.title, chunk.locator_label),
            };
            FtsDocument {
                source_type: module.module_type.clone(),
                source_id: module.id.clone(),
                location_key: chunk.locator.clone(),
                title_label,
                body_text: chunk.plain_text.clone(),
            }
        })
        .collect();

    let indexed_fts = index_documents_in_batches(user_db, fts_docs, FTS_BATCH_SIZE)?;
    set_module_indexed(user_db, &module.id, true)?;

    info!(
        module_id = %module.id,
        module_type = %module.module_type,
        chunks = chunks.len(),
        indexed_fts,
        "Documento ingestado en document_chunks y global_fts"
    );

    Ok(chunks.len())
}

/// Importa un archivo local `.pdf` o `.epub` en `<data_dir>/modules/books/`, lo registra en
/// `user_data.sqlite3` y lo ingesta automáticamente en `document_chunks` y `global_fts`.
pub fn import_document_module(
    state: &AppState,
    source_file_path: &Path,
    requested_type: &str,
) -> CoreResult<ModuleSummary> {
    if !source_file_path.is_file() {
        return Err(CoreError::ModuleNotFound(
            source_file_path.display().to_string(),
        ));
    }

    let doc_type = resolve_import_doc_type(source_file_path, requested_type)?;
    let validated = validate_and_extract_document(source_file_path, doc_type)?;

    let file_hash = compute_file_sha256(source_file_path)?;
    let mut user_db = state.open_user_db()?;

    // Reutilizar módulo existente si el SHA-256 y el tipo coinciden y el archivo sigue presente.
    if let Some(mut existing) = get_module_by_hash(&user_db, &file_hash)? {
        if existing.module_type == doc_type {
            let existing_full = resolve_module_path(state, &existing)?;
            if existing_full.is_file() {
                if !existing.is_indexed {
                    persist_document_chunks_in_conn(&mut user_db, &existing, &validated.chunks)?;
                    existing.is_indexed = true;
                }
                debug!(
                    module_id = %existing.id,
                    file_hash = %file_hash,
                    "Documento ya importado con el mismo SHA-256; reutilizando registro existente"
                );
                return Ok(existing.into_summary());
            }
        }
    }

    let file_stem = clean_doc_file_stem(source_file_path);
    let title = validated
        .title
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&file_stem)
        .to_string();
    let short_name = derive_short_name(&file_stem, &title);
    let language = normalize_language(validated.language.as_deref());
    let author = validated
        .author
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);

    let base_slug = slugify_id(&short_name, &file_stem);
    let module_id = choose_unique_module_id(&user_db, &base_slug, &file_hash)?;

    let rel_file_name = format!("{module_id}.{doc_type}");
    let rel_path = format!("books/{rel_file_name}");
    let dest_dir = state.modules_dir().join("books");
    fs::create_dir_all(&dest_dir)?;
    let dest_path = dest_dir.join(&rel_file_name);

    copy_file_atomically(source_file_path, &dest_path)?;

    let record = NewModuleRecord {
        id: &module_id,
        module_type: doc_type,
        title: &title,
        short_name: &short_name,
        language: &language,
        author: author.as_deref(),
        source_id: None,
        file_path: &rel_path,
        file_hash: &file_hash,
        is_indexed: false,
    };
    insert_or_update_module(&user_db, &record)?;

    let stored = StoredModule {
        id: module_id.clone(),
        module_type: doc_type.to_string(),
        title: title.clone(),
        short_name: short_name.clone(),
        language: language.clone(),
        author,
        source_id: None,
        file_path: rel_path.clone(),
        file_hash,
        is_indexed: false,
    };
    persist_document_chunks_in_conn(&mut user_db, &stored, &validated.chunks)?;

    info!(
        module_id = %module_id,
        module_type = doc_type,
        file_path = %rel_path,
        "Documento PDF/EPUB importado e ingestado correctamente"
    );

    Ok(ModuleSummary {
        id: module_id,
        module_type: doc_type.to_string(),
        title,
        short_name,
        language,
        is_indexed: true,
    })
}

/// Devuelve la ruta absoluta verificada en disco de un módulo PDF o EPUB instalado.
///
/// Valida que el módulo exista, sea de tipo `"pdf"` o `"epub"`, que su ruta relativa esté
/// confinada dentro de `<data_dir>/modules/` (sin path traversal) y que el archivo exista.
pub fn get_document_path(state: &AppState, module_id: &str) -> CoreResult<String> {
    let user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    ensure_document_module_type(&module)?;
    let full_path = resolve_document_abs_path(state, &module)?;
    Ok(full_path.to_string_lossy().into_owned())
}

/// Devuelve el HTML sanitizado de un capítulo XHTML específico de un módulo EPUB.
///
/// **Convención de índice (`chapter_index`):**
/// - `chapter_index` es **0-based** (`0..num_chapters`), donde `0` corresponde al primer capítulo
///   del spine (`locator = "chapter=1"` / `"Cap. 1"`).
///
/// **Sanitización aplicada:**
/// - Extrae el contenido interno de `<body>...</body>` si está presente.
/// - Elimina bloques `<script>`, `<style>`, `<iframe>`, `<object>`, `<embed>`, `<applet>` y `<head>`.
/// - Remueve atributos manejadores de eventos (`on*`) y URLs peligrosas (`javascript:`, `vbscript:`,
///   `data:text/html`) para renderizado seguro en `flutter_widget_from_html_core`.
pub fn get_epub_chapter_html(
    state: &AppState,
    module_id: &str,
    chapter_index: u32,
) -> CoreResult<String> {
    let user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    if module.module_type != "epub" {
        return Err(CoreError::InvalidModule(format!(
            "El módulo '{}' es de tipo '{}', no es un EPUB",
            module.id, module.module_type
        )));
    }

    let full_path = resolve_document_abs_path(state, &module)?;
    let mut doc = EpubDoc::new(&full_path).map_err(|err| {
        CoreError::InvalidModule(format!(
            "No se pudo abrir el EPUB '{}': {err}",
            full_path.display()
        ))
    })?;

    let num_chapters = doc.get_num_chapters();
    let idx = chapter_index as usize;
    if idx >= num_chapters {
        return Err(CoreError::InvalidInput(format!(
            "Índice de capítulo EPUB fuera de rango: {chapter_index} (el módulo '{}' tiene {num_chapters} capítulos, rango válido 0..{num_chapters})",
            module.id
        )));
    }

    if !doc.set_current_chapter(idx) {
        return Err(CoreError::InvalidInput(format!(
            "No se pudo posicionar el EPUB '{}' en el capítulo {chapter_index}",
            module.id
        )));
    }

    let (raw_xhtml, _mime) = doc.get_current_str().ok_or_else(|| {
        CoreError::InvalidModule(format!(
            "No se pudo leer el contenido XHTML del capítulo {chapter_index} en '{}'",
            module.id
        ))
    })?;

    Ok(sanitize_epub_html(&raw_xhtml))
}

/// Resuelve una URI `doc://` hacia una [`DocLocation`] lista para abrir en el lector PDF o EPUB.
///
/// Formatos soportados:
/// - `doc://<module_id>#page=42`
/// - `doc://<module_id>#chapter=24`
/// - `doc://<module_id>#chapter=24&egw=CS%20423.1`
/// - `doc://<module_id>#egw=CS%20423.1`
/// - También tolera `?` además de `#` para parámetros y decodifica percent-encoding UTF-8.
pub fn resolve_doc_uri(state: &AppState, uri: &str) -> CoreResult<DocLocation> {
    let parsed = parse_doc_uri(uri)?;

    let user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, &parsed.module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(parsed.module_id.clone()))?;

    ensure_document_module_type(&module)?;
    let full_path = resolve_document_abs_path(state, &module)?;
    let file_path = full_path.to_string_lossy().into_owned();

    if let Some(page) = parsed.page {
        let target_locator = format!("page={page}");
        let fallback_label = format!("Pág. {page}");
        return resolve_locator_with_chunk_lookup(
            &user_db,
            &module,
            file_path,
            target_locator,
            fallback_label,
            parsed.egw,
        );
    }

    if let Some(chapter) = parsed.chapter {
        let target_locator = format!("chapter={chapter}");
        let fallback_label = format!("Cap. {chapter}");
        return resolve_locator_with_chunk_lookup(
            &user_db,
            &module,
            file_path,
            target_locator,
            fallback_label,
            parsed.egw,
        );
    }

    if let Some(egw_code) = parsed.egw {
        return resolve_by_egw_code(&user_db, &module, file_path, &egw_code);
    }

    Err(CoreError::InvalidInput(format!(
        "La URI '{uri}' no contiene ningún localizador válido ('page', 'chapter' o 'egw')"
    )))
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct ParsedDocUri {
    module_id: String,
    page: Option<u32>,
    chapter: Option<u32>,
    egw: Option<String>,
}

fn parse_doc_uri(uri: &str) -> CoreResult<ParsedDocUri> {
    let trimmed = uri.trim();
    if !trimmed
        .as_bytes()
        .get(..6)
        .is_some_and(|prefix| prefix.eq_ignore_ascii_case(b"doc://"))
    {
        return Err(CoreError::InvalidInput(format!(
            "URI de documento inválida (debe comenzar con 'doc://'): '{uri}'"
        )));
    }

    let rest = &trimmed[6..];
    let delim_idx = rest.find(['#', '?']).ok_or_else(|| {
        CoreError::InvalidInput(format!(
            "URI de documento sin fragmento ni parámetros ('#page=', '#chapter=' o '#egw='): '{uri}'"
        ))
    })?;

    let raw_module_id = rest[..delim_idx].trim().trim_end_matches('/');
    let module_id = percent_decode_utf8(raw_module_id)?;
    let module_id = module_id.trim().to_string();

    if module_id.is_empty()
        || module_id.contains('/')
        || module_id.contains('\\')
        || module_id.contains("..")
    {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de módulo inválido en URI '{uri}'"
        )));
    }

    let params_tail = &rest[delim_idx + 1..];
    let mut page: Option<u32> = None;
    let mut chapter: Option<u32> = None;
    let mut egw: Option<String> = None;

    // Permitir combinaciones con '?' y '#' separando todos los segmentos clave=valor.
    for segment in params_tail.split(['&', '#', '?']) {
        let seg = segment.trim();
        if seg.is_empty() {
            continue;
        }
        let Some((raw_key, raw_val)) = seg.split_once('=') else {
            return Err(CoreError::InvalidInput(format!(
                "Parámetro malformado '{seg}' en URI '{uri}'"
            )));
        };

        let key = raw_key.trim().to_ascii_lowercase();
        let val = percent_decode_utf8(raw_val.trim())?;

        match key.as_str() {
            "page" => {
                let parsed_page = val.trim().parse::<u32>().map_err(|_| {
                    CoreError::InvalidInput(format!(
                        "Número de página inválido '{val}' en URI '{uri}'"
                    ))
                })?;
                if parsed_page == 0 {
                    return Err(CoreError::InvalidInput(format!(
                        "El número de página debe ser >= 1 en URI '{uri}'"
                    )));
                }
                page = Some(parsed_page);
            }
            "chapter" => {
                let parsed_chapter = val.trim().parse::<u32>().map_err(|_| {
                    CoreError::InvalidInput(format!(
                        "Número de capítulo inválido '{val}' en URI '{uri}'"
                    ))
                })?;
                if parsed_chapter == 0 {
                    return Err(CoreError::InvalidInput(format!(
                        "El número de capítulo debe ser >= 1 en URI '{uri}'"
                    )));
                }
                chapter = Some(parsed_chapter);
            }
            "egw" => {
                let normalized = normalize_egw_code(&val);
                if normalized.is_empty() {
                    return Err(CoreError::InvalidInput(format!(
                        "Código EGW vacío en URI '{uri}'"
                    )));
                }
                egw = Some(normalized);
            }
            _ => {
                // Ignorar parámetros desconocidos adicionales sin romper compatibilidad futura.
            }
        }
    }

    if page.is_some() && chapter.is_some() {
        return Err(CoreError::InvalidInput(format!(
            "La URI '{uri}' no puede combinar 'page' y 'chapter' simultáneamente"
        )));
    }

    if page.is_none() && chapter.is_none() && egw.is_none() {
        return Err(CoreError::InvalidInput(format!(
            "La URI '{uri}' debe especificar al menos 'page', 'chapter' o 'egw'"
        )));
    }

    Ok(ParsedDocUri {
        module_id,
        page,
        chapter,
        egw,
    })
}

fn resolve_locator_with_chunk_lookup(
    conn: &Connection,
    module: &StoredModule,
    file_path: String,
    target_locator: String,
    fallback_label: String,
    uri_egw: Option<String>,
) -> CoreResult<DocLocation> {
    let chunk_row: Option<(String, String, Option<String>)> = conn
        .query_row(
            r#"
            SELECT locator, locator_label, egw_ref_code
            FROM document_chunks
            WHERE module_id = ?1 AND locator = ?2
            ORDER BY id ASC
            LIMIT 1
            "#,
            params![module.id, target_locator],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .optional()?;

    let (locator, locator_label, stored_egw) = match chunk_row {
        Some((loc, label, egw)) => (loc, label, egw),
        None => (target_locator, fallback_label, None),
    };

    Ok(DocLocation {
        module_id: module.id.clone(),
        module_title: module.title.clone(),
        file_path,
        locator,
        locator_label,
        egw_ref_code: uri_egw.or(stored_egw),
    })
}

fn resolve_by_egw_code(
    conn: &Connection,
    module: &StoredModule,
    file_path: String,
    egw_code: &str,
) -> CoreResult<DocLocation> {
    let normalized_target = normalize_egw_code(egw_code);
    let target_lower = normalized_target.to_lowercase();

    // 1. Búsqueda rápida por columna indexada `egw_ref_code` (case-insensitive).
    let direct_match: Option<(String, String, Option<String>)> = conn
        .query_row(
            r#"
            SELECT locator, locator_label, egw_ref_code
            FROM document_chunks
            WHERE module_id = ?1 AND lower(egw_ref_code) = lower(?2)
            ORDER BY id ASC
            LIMIT 1
            "#,
            params![module.id, normalized_target],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .optional()?;

    if let Some((locator, locator_label, stored_egw)) = direct_match {
        return Ok(DocLocation {
            module_id: module.id.clone(),
            module_title: module.title.clone(),
            file_path,
            locator,
            locator_label,
            egw_ref_code: stored_egw.or(Some(normalized_target)),
        });
    }

    // 2. Fallback: un capítulo puede contener múltiples códigos EGW además del primero almacenado en `egw_ref_code`.
    let mut stmt = conn.prepare(
        r#"
        SELECT locator, locator_label, plain_text
        FROM document_chunks
        WHERE module_id = ?1
        ORDER BY id ASC
        "#,
    )?;
    let rows = stmt.query_map(params![module.id], |row| {
        let locator: String = row.get(0)?;
        let locator_label: String = row.get(1)?;
        let plain_text: String = row.get(2)?;
        Ok((locator, locator_label, plain_text))
    })?;

    for row in rows {
        let (locator, locator_label, plain_text) = row?;
        let found_code = extract_egw_ref_codes(&plain_text)
            .into_iter()
            .find(|code| code.to_lowercase() == target_lower);
        if let Some(matched_code) = found_code {
            return Ok(DocLocation {
                module_id: module.id.clone(),
                module_title: module.title.clone(),
                file_path,
                locator,
                locator_label,
                egw_ref_code: Some(matched_code),
            });
        }
    }

    Err(CoreError::InvalidInput(format!(
        "No se encontró el código EGW '{normalized_target}' en el módulo '{}'",
        module.id
    )))
}

fn ensure_document_module_type(module: &StoredModule) -> CoreResult<()> {
    if module.module_type == "pdf" || module.module_type == "epub" {
        Ok(())
    } else {
        Err(CoreError::InvalidModule(format!(
            "El módulo '{}' es de tipo '{}', no es un documento PDF/EPUB",
            module.id, module.module_type
        )))
    }
}

fn resolve_document_abs_path(state: &AppState, module: &StoredModule) -> CoreResult<PathBuf> {
    let full_path = resolve_module_path(state, module)?;
    if !full_path.is_file() {
        return Err(CoreError::ModuleNotFound(full_path.display().to_string()));
    }

    let canonical_modules_dir = fs::canonicalize(state.modules_dir())?;
    let canonical_full = fs::canonicalize(&full_path)?;
    if !canonical_full.starts_with(&canonical_modules_dir) {
        return Err(CoreError::InvalidModule(format!(
            "La ruta del módulo '{}' escapa del directorio de módulos permitido",
            module.id
        )));
    }

    Ok(canonical_full)
}

fn resolve_import_doc_type(source_file_path: &Path, requested_type: &str) -> CoreResult<&'static str> {
    let req = requested_type.trim().to_ascii_lowercase();
    let ext = source_file_path
        .extension()
        .and_then(|e| e.to_str())
        .map(str::to_ascii_lowercase);

    match req.as_str() {
        "pdf" => {
            if matches!(ext.as_deref(), Some("epub")) {
                return Err(CoreError::InvalidModule(
                    "Tipo incompatible: se solicitó 'pdf' pero el archivo tiene extensión '.epub'"
                        .to_string(),
                ));
            }
            Ok("pdf")
        }
        "epub" => {
            if matches!(ext.as_deref(), Some("pdf")) {
                return Err(CoreError::InvalidModule(
                    "Tipo incompatible: se solicitó 'epub' pero el archivo tiene extensión '.pdf'"
                        .to_string(),
                ));
            }
            Ok("epub")
        }
        "" | "auto" => match ext.as_deref() {
            Some("pdf") => Ok("pdf"),
            Some("epub") => Ok("epub"),
            _ => Err(CoreError::InvalidModule(format!(
                "No se pudo detectar formato PDF/EPUB para '{}'",
                source_file_path.display()
            ))),
        },
        other => Err(CoreError::InvalidModule(format!(
            "Tipo de documento no soportado: '{other}' (se esperaba 'pdf' o 'epub')"
        ))),
    }
}

struct ValidatedDocument {
    title: Option<String>,
    author: Option<String>,
    language: Option<String>,
    chunks: Vec<DocumentChunk>,
}

fn validate_and_extract_document(
    source_file_path: &Path,
    doc_type: &str,
) -> CoreResult<ValidatedDocument> {
    match doc_type {
        "epub" => {
            let mut doc = EpubDoc::new(source_file_path).map_err(|err| {
                CoreError::InvalidModule(format!(
                    "El archivo '{}' no es un EPUB válido: {err}",
                    source_file_path.display()
                ))
            })?;
            let title = doc.get_title();
            let author = doc.mdata("creator").map(|m| m.value.clone());
            let language = doc.mdata("language").map(|m| m.value.clone());
            let chunks = extract_epub_chunks_from_doc(&mut doc);
            Ok(ValidatedDocument {
                title,
                author,
                language,
                chunks,
            })
        }
        "pdf" => {
            // Extraer una sola vez: valida el PDF y reutiliza los chunks para persistencia e indexación.
            let chunks = extract_pdf_chunks(source_file_path)?;
            Ok(ValidatedDocument {
                title: None,
                author: None,
                language: None,
                chunks,
            })
        }
        other => Err(CoreError::InvalidModule(format!(
            "Tipo de documento no soportado: '{other}'"
        ))),
    }
}

fn clean_doc_file_stem(path: &Path) -> String {
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("documento");
    stem.to_string()
}

/// Decodifica percent-encoding (`%20`, `%C3%A1`, etc.) validando UTF-8 sin causar panics.
fn percent_decode_utf8(input: &str) -> CoreResult<String> {
    if !input.contains('%') {
        return Ok(input.to_string());
    }

    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;

    while i < bytes.len() {
        if bytes[i] == b'%' {
            if i + 2 >= bytes.len() {
                return Err(CoreError::InvalidInput(format!(
                    "Secuencia percent-encoding incompleta en '{input}'"
                )));
            }
            let hi = decode_hex_nibble(bytes[i + 1]).ok_or_else(|| {
                CoreError::InvalidInput(format!(
                    "Secuencia percent-encoding inválida en '{input}'"
                ))
            })?;
            let lo = decode_hex_nibble(bytes[i + 2]).ok_or_else(|| {
                CoreError::InvalidInput(format!(
                    "Secuencia percent-encoding inválida en '{input}'"
                ))
            })?;
            out.push((hi << 4) | lo);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }

    String::from_utf8(out).map_err(|_| {
        CoreError::InvalidInput(format!(
            "Secuencia UTF-8 inválida tras decodificar percent-encoding en '{input}'"
        ))
    })
}

fn decode_hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

/// Sanitiza un capítulo XHTML de EPUB para renderizado seguro en `flutter_widget_from_html_core`.
///
/// - Extrae el contenido interno de `<body>...</body>` si existe.
/// - Elimina comentarios, declaraciones XML/DOCTYPE y bloques `<script>`, `<style>`, `<iframe>`,
///   `<object>`, `<embed>`, `<applet>`, `<head>`, `<meta>`, `<link>`, `<base>`.
/// - Escapa como `&lt;` cualquier `<` malformado o sin cierre válido (p. ej. comillas sin cerrar).
/// - Remueve atributos con nombres inválidos, manejadores de eventos (`on*`), `srcdoc` y URLs
///   `javascript:`, `vbscript:` o `data:` fuera de la allowlist de imágenes raster (`image/png`,
///   `image/jpeg`, `image/gif`, `image/webp`).
pub fn sanitize_epub_html(raw_xhtml: &str) -> String {
    let source = extract_body_inner(raw_xhtml).unwrap_or(raw_xhtml);
    let mut out = String::with_capacity(source.len());
    let bytes = source.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'<' {
            // Comentario HTML/XML: <!-- ... -->
            if source[i..].starts_with("<!--") {
                if let Some(end_rel) = source[i + 4..].find("-->") {
                    i = i + 4 + end_rel + 3;
                } else {
                    break;
                }
                continue;
            }

            // Declaración XML o DOCTYPE: <?...?> / <!...>
            if bytes.get(i + 1).is_some_and(|&b| b == b'?' || b == b'!') {
                if let Some(end_rel) = source[i + 2..].find('>') {
                    i = i + 2 + end_rel + 1;
                } else {
                    break;
                }
                continue;
            }

            let next_byte = bytes.get(i + 1).copied();
            if next_byte.is_some_and(|b| b.is_ascii_alphabetic() || b == b'/') {
                if let Some(close_idx) = find_tag_end(source, i) {
                    let tag_inner = source[i + 1..close_idx].trim();
                    let next_pos = close_idx + 1;
                    let (tag_name, is_closing, is_self_closing, attrs) =
                        parse_tag_header(tag_inner);

                    if is_valid_tag_name(&tag_name) {
                        if !is_closing
                            && matches!(
                                tag_name.as_str(),
                                "script"
                                    | "style"
                                    | "iframe"
                                    | "object"
                                    | "applet"
                                    | "embed"
                                    | "head"
                            )
                        {
                            if is_self_closing {
                                i = next_pos;
                            } else {
                                let (_, after_end) =
                                    consume_until_closing_tag(source, next_pos, &tag_name);
                                i = after_end;
                            }
                            continue;
                        }

                        if matches!(
                            tag_name.as_str(),
                            "script"
                                | "style"
                                | "iframe"
                                | "object"
                                | "applet"
                                | "embed"
                                | "head"
                                | "meta"
                                | "link"
                                | "base"
                                | "html"
                                | "body"
                        ) {
                            i = next_pos;
                            continue;
                        }

                        if is_closing {
                            out.push_str("</");
                            out.push_str(&tag_name);
                            out.push('>');
                        } else {
                            out.push('<');
                            out.push_str(&tag_name);
                            emit_sanitized_attrs(attrs, &mut out);
                            if is_self_closing {
                                out.push_str("/>");
                            } else {
                                out.push('>');
                            }
                        }

                        i = next_pos;
                        continue;
                    }
                }
            }

            // Etiqueta malformada, comilla sin cerrar o '<' suelto: neutralizar escapando '<'.
            out.push_str("&lt;");
            i += 1;
            continue;
        }

        // Segmento de texto literal hasta el próximo '<'.
        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        out.push_str(&source[start..i]);
    }

    out.trim().to_string()
}

fn is_valid_tag_name(name: &str) -> bool {
    let mut bytes = name.bytes();
    let Some(first) = bytes.next() else {
        return false;
    };
    first.is_ascii_alphabetic()
        && bytes.all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b':')
}

/// Extrae el texto plano limpio de un capítulo XHTML (eliminando tags, `<script>`, `<style>`,
/// `<head>` y decodificando entidades HTML comunes).
fn xhtml_to_plain_text(raw_xhtml: &str) -> String {
    let source = extract_body_inner(raw_xhtml).unwrap_or(raw_xhtml);
    let mut raw_plain = String::with_capacity(source.len());
    let bytes = source.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'<' {
            if source[i..].starts_with("<!--") {
                if let Some(end_rel) = source[i + 4..].find("-->") {
                    i = i + 4 + end_rel + 3;
                } else {
                    break;
                }
                continue;
            }

            if bytes.get(i + 1).is_some_and(|&b| b == b'?' || b == b'!') {
                if let Some(end_rel) = source[i + 2..].find('>') {
                    i = i + 2 + end_rel + 1;
                } else {
                    break;
                }
                continue;
            }

            let next_byte = bytes.get(i + 1).copied();
            if next_byte.is_some_and(|b| b.is_ascii_alphabetic() || b == b'/') {
                if let Some(close_idx) = find_tag_end(source, i) {
                    let tag_inner = source[i + 1..close_idx].trim();
                    let next_pos = close_idx + 1;
                    let (tag_name, is_closing, is_self_closing, _attrs) =
                        parse_tag_header(tag_inner);

                    if !is_closing
                        && matches!(
                            tag_name.as_str(),
                            "script" | "style" | "head" | "iframe" | "object" | "noscript"
                        )
                    {
                        if is_self_closing {
                            i = next_pos;
                        } else {
                            let (_, after_end) =
                                consume_until_closing_tag(source, next_pos, &tag_name);
                            i = after_end;
                        }
                        continue;
                    }

                    // Insertar separador en etiquetas de bloque para evitar concatenar palabras.
                    if is_block_tag(&tag_name) && !raw_plain.ends_with(' ') && !raw_plain.is_empty()
                    {
                        raw_plain.push(' ');
                    }

                    i = next_pos;
                    continue;
                }
            }
        }

        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        let decoded = decode_xhtml_entities(&source[start..i]);
        raw_plain.push_str(&decoded);
    }

    normalize_plain_text(&raw_plain)
}

fn is_block_tag(tag_name: &str) -> bool {
    matches!(
        tag_name,
        "p" | "div"
            | "br"
            | "hr"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "li"
            | "ul"
            | "ol"
            | "blockquote"
            | "section"
            | "article"
            | "header"
            | "footer"
            | "tr"
            | "td"
            | "th"
            | "dt"
            | "dd"
            | "pre"
    )
}

fn extract_body_inner(raw: &str) -> Option<&str> {
    let lower = raw.to_ascii_lowercase();
    let mut search_from = 0;

    let body_content_start = loop {
        let rel = lower[search_from..].find("<body")?;
        let tag_start = search_from + rel;
        let after_name = tag_start + 5;
        let boundary_ok = lower
            .as_bytes()
            .get(after_name)
            .is_some_and(|&b| b == b'>' || b.is_ascii_whitespace() || b == b'/');
        if boundary_ok {
            let tag_end = find_tag_end(raw, tag_start)?;
            // Si fuera `<body/>` autocerrado, no tiene cuerpo interno.
            if raw[tag_start..tag_end].trim_end().ends_with('/') {
                return Some("");
            }
            break tag_end + 1;
        }
        search_from = after_name;
    };

    if let Some(close_rel) = lower[body_content_start..].rfind("</body") {
        let close_start = body_content_start + close_rel;
        let after_close = close_start + 6;
        let boundary_ok = lower
            .as_bytes()
            .get(after_close)
            .is_some_and(|&b| b == b'>' || b.is_ascii_whitespace());
        if boundary_ok {
            return Some(&raw[body_content_start..close_start]);
        }
    }

    Some(&raw[body_content_start..])
}

/// Encuentra la posición del `>` de cierre de una etiqueta respetando comillas simples y dobles.
fn find_tag_end(source: &str, open_lt_pos: usize) -> Option<usize> {
    let bytes = source.as_bytes();
    let mut i = open_lt_pos + 1;
    let mut quote: Option<u8> = None;

    while i < bytes.len() {
        let b = bytes[i];
        match quote {
            Some(q) => {
                if b == q {
                    quote = None;
                }
            }
            None => {
                if b == b'"' || b == b'\'' {
                    quote = Some(b);
                } else if b == b'>' {
                    return Some(i);
                }
            }
        }
        i += 1;
    }

    None
}

fn emit_sanitized_attrs(attrs: &str, out: &mut String) {
    let bytes = attrs.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= len {
            break;
        }

        let name_start = i;
        while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' && bytes[i] != b'/' {
            i += 1;
        }
        let attr_name = &attrs[name_start..i];
        if attr_name.is_empty() {
            i += 1;
            continue;
        }

        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }

        let attr_value = if i < len && bytes[i] == b'=' {
            i += 1;
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < len && (bytes[i] == b'"' || bytes[i] == b'\'') {
                let q = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != q {
                    i += 1;
                }
                let val = &attrs[val_start..i];
                if i < len && bytes[i] == q {
                    i += 1;
                }
                Some(val)
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() {
                    i += 1;
                }
                Some(&attrs[val_start..i])
            }
        } else {
            None
        };

        let lower_name = attr_name.to_ascii_lowercase();
        let valid_attr_name = !lower_name.is_empty()
            && lower_name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b':'));
        // Descartar nombres de atributo inválidos, manejadores de eventos (`on*`) y `srcdoc`.
        if !valid_attr_name || lower_name.starts_with("on") || lower_name == "srcdoc" {
            continue;
        }

        if let Some(raw_val) = attr_value {
            if is_url_attribute(&lower_name) && is_unsafe_url_value(raw_val) {
                continue;
            }
            let decoded = decode_xhtml_entities(raw_val);
            out.push(' ');
            out.push_str(&lower_name);
            out.push_str("=\"");
            out.push_str(&escape_html(&decoded));
            out.push('"');
        } else {
            out.push(' ');
            out.push_str(&lower_name);
        }
    }
}

fn is_url_attribute(attr_name_lower: &str) -> bool {
    matches!(
        attr_name_lower,
        "href" | "src" | "xlink:href" | "action" | "formaction" | "poster" | "data"
    )
}

fn is_unsafe_url_value(raw_value: &str) -> bool {
    let decoded = decode_xhtml_entities(raw_value);
    let compact: String = decoded
        .chars()
        .filter(|ch| !ch.is_whitespace() && !ch.is_control())
        .collect::<String>()
        .to_ascii_lowercase();

    if compact.starts_with("javascript:") || compact.starts_with("vbscript:") {
        return true;
    }

    if let Some(after_data) = compact.strip_prefix("data:") {
        let is_allowed_raster_image = ["image/png", "image/jpeg", "image/gif", "image/webp"]
            .iter()
            .any(|mime| {
                after_data
                    .strip_prefix(mime)
                    .is_some_and(|rest| rest.starts_with(';') || rest.starts_with(','))
            });
        return !is_allowed_raster_image;
    }

    false
}

fn decode_xhtml_entities(input: &str) -> String {
    let base = decode_html_entities(input);
    if !base.contains('&') {
        return base;
    }

    let mut out = String::with_capacity(base.len());
    let mut rest = base.as_str();

    while let Some(amp_idx) = rest.find('&') {
        out.push_str(&rest[..amp_idx]);
        let after_amp = &rest[amp_idx..];

        if let Some(semi_idx) = after_amp.find(';') {
            let entity = &after_amp[1..semi_idx];
            if let Some(replacement) = named_xhtml_entity(entity) {
                out.push_str(replacement);
                rest = &after_amp[semi_idx + 1..];
                continue;
            }
        }

        out.push('&');
        rest = &after_amp[1..];
    }

    out.push_str(rest);
    out
}

fn named_xhtml_entity(entity: &str) -> Option<&'static str> {
    match entity {
        "aacute" => Some("á"),
        "eacute" => Some("é"),
        "iacute" => Some("í"),
        "oacute" => Some("ó"),
        "uacute" => Some("ú"),
        "ntilde" => Some("ñ"),
        "uuml" => Some("ü"),
        "Aacute" => Some("Á"),
        "Eacute" => Some("É"),
        "Iacute" => Some("Í"),
        "Oacute" => Some("Ó"),
        "Uacute" => Some("Ú"),
        "Ntilde" => Some("Ñ"),
        "Uuml" => Some("Ü"),
        "iquest" => Some("¿"),
        "iexcl" => Some("¡"),
        "mdash" => Some("—"),
        "ndash" => Some("–"),
        "ldquo" => Some("“"),
        "rdquo" => Some("”"),
        "lsquo" => Some("‘"),
        "rsquo" => Some("’"),
        "laquo" => Some("«"),
        "raquo" => Some("»"),
        "hellip" => Some("…"),
        "copy" => Some("©"),
        "reg" => Some("®"),
        "trade" => Some("™"),
        _ => None,
    }
}

fn normalize_plain_text(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut prev_was_space = true;

    for ch in raw.chars() {
        if ch.is_whitespace() || ch == '\u{00A0}' || ch == '\u{FEFF}' {
            if !prev_was_space {
                out.push(' ');
                prev_was_space = true;
            }
        } else {
            out.push(ch);
            prev_was_space = false;
        }
    }

    out.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::import_module;
    use crate::search::{index_module, search_global, SearchFilters};
    use std::fs::File;
    use std::io::Write;
    use tempfile::tempdir;
    use zip::write::SimpleFileOptions;
    use zip::{CompressionMethod, ZipWriter};

    /// Crea un EPUB 2.0 mínimo y válido en `path` con los capítulos XHTML proporcionados.
    fn create_minimal_epub(path: &Path, title: &str, chapters: &[(&str, &str)]) {
        let file = File::create(path).unwrap();
        let mut zip = ZipWriter::new(file);

        let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
        zip.start_file("mimetype", stored).unwrap();
        zip.write_all(b"application/epub+zip").unwrap();

        let deflated = SimpleFileOptions::default();

        zip.start_file("META-INF/container.xml", deflated).unwrap();
        zip.write_all(
            br#"<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#,
        )
        .unwrap();

        let mut manifest_items = String::new();
        let mut spine_items = String::new();
        for (idx, (file_name, _html)) in chapters.iter().enumerate() {
            let item_id = format!("ch{}", idx + 1);
            manifest_items.push_str(&format!(
                "    <item id=\"{item_id}\" href=\"{file_name}\" media-type=\"application/xhtml+xml\"/>\n"
            ));
            spine_items.push_str(&format!("    <itemref idref=\"{item_id}\"/>\n"));
        }

        let opf = format!(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="BookId" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>{title}</dc:title>
    <dc:creator>Elena G. de White</dc:creator>
    <dc:language>es</dc:language>
    <dc:identifier id="BookId">urn:uuid:sela-test-epub</dc:identifier>
  </metadata>
  <manifest>
{manifest_items}  </manifest>
  <spine>
{spine_items}  </spine>
</package>"#
        );
        zip.start_file("OEBPS/content.opf", deflated).unwrap();
        zip.write_all(opf.as_bytes()).unwrap();

        for (file_name, html) in chapters {
            let entry_path = format!("OEBPS/{file_name}");
            zip.start_file(&entry_path, deflated).unwrap();
            zip.write_all(html.as_bytes()).unwrap();
        }

        zip.finish().unwrap();
    }

    /// Crea un PDF 1.4 mínimo y válido con una página por cada cadena en `page_texts`.
    fn create_minimal_pdf(path: &Path, page_texts: &[&str]) {
        assert!(!page_texts.is_empty());

        let mut pdf = Vec::<u8>::new();
        pdf.extend_from_slice(b"%PDF-1.4\n");

        // Objetos:
        // 1: Catalog
        // 2: Pages
        // 3: Font (/Helvetica)
        // Por cada página i (0..N):
        //   4 + 2*i     : Page
        //   4 + 2*i + 1 : Contents stream
        let num_pages = page_texts.len();
        let total_objects = 3 + num_pages * 2;
        let mut offsets: Vec<usize> = vec![0; total_objects + 1];

        let mut write_obj = |obj_num: usize, body: &[u8]| {
            offsets[obj_num] = pdf.len();
            pdf.extend_from_slice(format!("{obj_num} 0 obj\n").as_bytes());
            pdf.extend_from_slice(body);
            pdf.extend_from_slice(b"\nendobj\n");
        };

        write_obj(1, b"<< /Type /Catalog /Pages 2 0 R >>");

        let kids: String = (0..num_pages)
            .map(|i| format!("{} 0 R", 4 + 2 * i))
            .collect::<Vec<_>>()
            .join(" ");
        let pages_dict = format!("<< /Type /Pages /Kids [{kids}] /Count {num_pages} >>");
        write_obj(2, pages_dict.as_bytes());

        write_obj(
            3,
            b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        );

        for (i, text) in page_texts.iter().enumerate() {
            let page_obj_num = 4 + 2 * i;
            let content_obj_num = page_obj_num + 1;

            let page_dict = format!(
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents {content_obj_num} 0 R >>"
            );
            write_obj(page_obj_num, page_dict.as_bytes());

            let escaped = text
                .replace('\\', "\\\\")
                .replace('(', "\\(")
                .replace(')', "\\)");
            let stream_data = format!("BT /F1 12 Tf 72 720 Td ({escaped}) Tj ET");
            let stream_obj = format!(
                "<< /Length {} >>\nstream\n{}\nendstream",
                stream_data.len(),
                stream_data
            );
            write_obj(content_obj_num, stream_obj.as_bytes());
        }

        let xref_offset = pdf.len();
        pdf.extend_from_slice(format!("xref\n0 {}\n", total_objects + 1).as_bytes());
        pdf.extend_from_slice(b"0000000000 65535 f \n");
        for offset in offsets.iter().skip(1) {
            pdf.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
        }

        let trailer = format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref_offset}\n%%EOF\n",
            total_objects + 1
        );
        pdf.extend_from_slice(trailer.as_bytes());

        fs::write(path, pdf).unwrap();
    }

    #[test]
    fn extracts_egw_ref_codes_with_normalization_and_ignores_false_positives() {
        let sample = concat!(
            "El santuario celestial es el centro de la obra redentora {CS 423.1}. ",
            "Cristo caminó entre los hombres {DTG   152.3} y guió a Israel {PP\t44.2}. ",
            "También existen referencias de página entera {1MS 210} y acentuadas {ÉX 12.4}. ",
            "Falsos positivos: {cs 423.1} {DEMASIADOLARGO 12.1} {CS} {CS 12.3.4} {}"
        );

        let codes = extract_egw_ref_codes(sample);
        assert_eq!(
            codes,
            vec![
                "CS 423.1".to_string(),
                "DTG 152.3".to_string(),
                "PP 44.2".to_string(),
                "1MS 210".to_string(),
                "ÉX 12.4".to_string(),
            ]
        );
        assert_eq!(first_egw_ref_code(sample).as_deref(), Some("CS 423.1"));
        assert_eq!(first_egw_ref_code("Texto sin citas EGW ni llaves"), None);
    }

    #[test]
    fn epub_ingestion_fts5_sanitized_html_and_uri_resolution_end_to_end() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let epub_src = root.path().join("Conflicto_de_los_Siglos.epub");
        let ch1 = r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head>
    <title>Capítulo 1</title>
    <style>body { color: red; }</style>
  </head>
  <body onload="evil()">
    <h1 onclick="steal()">La Destrucción de Jerusalén</h1>
    <p>Introducción histórica al gran conflicto &mdash; con claridad. {CS 17.1}</p>
    <script>alert('xss');</script>
    <iframe src="https://evil.example"></iframe>
    <object data="malware.swf"></object>
    <p><a href="javascript:alert(1)">Enlace malicioso</a> y <a href="https://sela.org">Enlace seguro</a></p>
  </body>
</html>"#;
        let ch2 = r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>Capítulo 2</title></head>
  <body>
    <h2>En el Lugar Santísimo</h2>
    <p>El ministerio de Cristo en el santuario celestial es fundamental. {CS 422.1}</p>
    <p>La purificación del santuario anuncia esperanza eterna. {CS 423.1}</p>
  </body>
</html>"#;

        create_minimal_epub(
            &epub_src,
            "El Conflicto de los Siglos",
            &[("ch1.xhtml", ch1), ("ch2.xhtml", ch2)],
        );

        // Importar vía `import_module` con "auto" debe autodetectar EPUB, copiar a books/ e ingestar.
        let summary = import_module(&state, &epub_src, "auto").unwrap();
        assert_eq!(summary.module_type, "epub");
        assert_eq!(summary.title, "El Conflicto de los Siglos");
        assert!(summary.is_indexed);

        // Verificar `get_document_path`.
        let abs_path = get_document_path(&state, &summary.id).unwrap();
        assert!(Path::new(&abs_path).is_absolute());
        assert!(Path::new(&abs_path).is_file());
        assert!(abs_path.ends_with(".epub"));

        // Verificar chunks en `document_chunks`.
        let conn = state.open_user_db().unwrap();
        let chunk_count: i64 = conn
            .query_row(
                "SELECT count(*) FROM document_chunks WHERE module_id = ?1",
                params![summary.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(chunk_count, 2);

        // Reingestar vía `index_module` debe ser idempotente (no duplicar chunks ni filas FTS5).
        let reingested = index_module(&state, &summary.id).unwrap();
        assert_eq!(reingested, 2);
        let chunk_count_after: i64 = conn
            .query_row(
                "SELECT count(*) FROM document_chunks WHERE module_id = ?1",
                params![summary.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(chunk_count_after, 2);

        // Búsqueda FTS5 sin tildes: "purificacion" encuentra "purificación" en Cap. 2.
        let hits = search_global(
            &state,
            "purificacion santuario",
            &SearchFilters {
                source_types: vec!["epub".to_string()],
                source_ids: vec![],
                limit: 10,
                offset: 0,
            },
        )
        .unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_type, "epub");
        assert_eq!(hits[0].source_id, summary.id);
        assert_eq!(hits[0].location_key, "chapter=2");
        assert!(hits[0].title_label.contains("El Conflicto de los Siglos"));
        assert!(hits[0].title_label.contains("Cap. 2"));
        assert!(hits[0].title_label.contains("(CS 422.1)"));
        assert!(hits[0].snippet_html.contains("<mark>purificación</mark>"));

        // `get_epub_chapter_html` (0-based: 0 -> chapter=1) sanitiza script/style/iframe/object/on*/javascript:.
        let html_ch0 = get_epub_chapter_html(&state, &summary.id, 0).unwrap();
        assert!(html_ch0.contains("La Destrucción de Jerusalén"));
        assert!(html_ch0.contains("{CS 17.1}"));
        assert!(html_ch0.contains("https://sela.org"));
        assert!(!html_ch0.contains("<script"));
        assert!(!html_ch0.contains("alert('xss')"));
        assert!(!html_ch0.contains("<style"));
        assert!(!html_ch0.contains("<iframe"));
        assert!(!html_ch0.contains("<object"));
        assert!(!html_ch0.contains("onclick"));
        assert!(!html_ch0.contains("onload"));
        assert!(!html_ch0.contains("javascript:"));
        assert!(!html_ch0.contains("<body"));

        // `resolve_doc_uri` por `chapter=`.
        let loc_ch2 =
            resolve_doc_uri(&state, &format!("doc://{}#chapter=2", summary.id)).unwrap();
        assert_eq!(loc_ch2.module_id, summary.id);
        assert_eq!(loc_ch2.module_title, "El Conflicto de los Siglos");
        assert_eq!(loc_ch2.file_path, abs_path);
        assert_eq!(loc_ch2.locator, "chapter=2");
        assert_eq!(loc_ch2.locator_label, "Cap. 2");
        assert_eq!(loc_ch2.egw_ref_code.as_deref(), Some("CS 422.1"));

        // `resolve_doc_uri` por `chapter=&egw=` (prioriza el egw explícito de la URI).
        let loc_ch2_egw = resolve_doc_uri(
            &state,
            &format!("doc://{}#chapter=2&egw=CS%20423.1", summary.id),
        )
        .unwrap();
        assert_eq!(loc_ch2_egw.locator, "chapter=2");
        assert_eq!(loc_ch2_egw.locator_label, "Cap. 2");
        assert_eq!(loc_ch2_egw.egw_ref_code.as_deref(), Some("CS 423.1"));

        // `resolve_doc_uri` solo por `egw=` (encuentra tanto el primero como el segundo código del capítulo).
        let loc_egw_first =
            resolve_doc_uri(&state, &format!("doc://{}#egw=cs%2017.1", summary.id)).unwrap();
        assert_eq!(loc_egw_first.locator, "chapter=1");
        assert_eq!(loc_egw_first.egw_ref_code.as_deref(), Some("CS 17.1"));

        let loc_egw_second =
            resolve_doc_uri(&state, &format!("doc://{}?egw=CS%20423.1", summary.id)).unwrap();
        assert_eq!(loc_egw_second.locator, "chapter=2");
        assert_eq!(loc_egw_second.locator_label, "Cap. 2");
        assert_eq!(loc_egw_second.egw_ref_code.as_deref(), Some("CS 423.1"));
    }

    #[test]
    fn pdf_ingestion_fts5_get_document_path_and_uri_resolution() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let pdf_src = root.path().join("Guia_Estudio_Profetico.pdf");
        create_minimal_pdf(
            &pdf_src,
            &[
                "Primera pagina introduccion a Daniel y Apocalipsis.",
                "Segunda pagina sobre esperanza profetica y el santuario {CS 423.1}.",
            ],
        );

        let summary = import_module(&state, &pdf_src, "pdf").unwrap();
        assert_eq!(summary.module_type, "pdf");
        assert!(summary.is_indexed);

        let doc_path = get_document_path(&state, &summary.id).unwrap();
        assert!(Path::new(&doc_path).is_absolute());
        assert!(Path::new(&doc_path).is_file());
        assert!(doc_path.ends_with(".pdf"));

        // Verificar chunks persistidos (2 páginas).
        let conn = state.open_user_db().unwrap();
        let chunk_count: i64 = conn
            .query_row(
                "SELECT count(*) FROM document_chunks WHERE module_id = ?1",
                params![summary.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(chunk_count, 2);

        // Verificar búsqueda FTS5 en PDF.
        let hits = search_global(
            &state,
            "esperanza profetica",
            &SearchFilters {
                source_types: vec!["pdf".to_string()],
                source_ids: vec![],
                limit: 10,
                offset: 0,
            },
        )
        .unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_type, "pdf");
        assert_eq!(hits[0].location_key, "page=2");
        assert!(hits[0].title_label.contains("Pág. 2"));
        assert!(hits[0].title_label.contains("(CS 423.1)"));

        // `resolve_doc_uri` por `page=2`.
        let loc_p2 = resolve_doc_uri(&state, &format!("doc://{}#page=2", summary.id)).unwrap();
        assert_eq!(loc_p2.module_id, summary.id);
        assert_eq!(loc_p2.file_path, doc_path);
        assert_eq!(loc_p2.locator, "page=2");
        assert_eq!(loc_p2.locator_label, "Pág. 2");
        assert_eq!(loc_p2.egw_ref_code.as_deref(), Some("CS 423.1"));

        // `resolve_doc_uri` para página sin chunk previo devuelve fallback válido.
        let loc_p99 = resolve_doc_uri(&state, &format!("doc://{}#page=99", summary.id)).unwrap();
        assert_eq!(loc_p99.locator, "page=99");
        assert_eq!(loc_p99.locator_label, "Pág. 99");
        assert_eq!(loc_p99.egw_ref_code, None);
    }

    #[test]
    fn error_cases_for_invalid_uris_missing_modules_zero_indices_and_out_of_range() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let epub_src = root.path().join("SoloUnCapitulo.epub");
        create_minimal_epub(
            &epub_src,
            "Libro Breve",
            &[(
                "c1.xhtml",
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Hola</p></body></html>",
            )],
        );
        let epub_mod = import_module(&state, &epub_src, "epub").unwrap();

        // URI inválida: esquema incorrecto, sin fragmento, sin params, UTF-8 inválido.
        assert!(matches!(
            resolve_doc_uri(&state, "http://example.com#page=1"),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#egw=%FF%FE", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));

        // chapter=0 y page=0 rechazados.
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#chapter=0", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#page=0", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));

        // page y chapter simultáneos rechazados.
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#page=1&chapter=1", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));

        // Módulo inexistente.
        assert!(matches!(
            get_document_path(&state, "modulo_inexistente"),
            Err(CoreError::ModuleNotFound(_))
        ));
        assert!(matches!(
            get_epub_chapter_html(&state, "modulo_inexistente", 0),
            Err(CoreError::ModuleNotFound(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, "doc://modulo_inexistente#page=1"),
            Err(CoreError::ModuleNotFound(_))
        ));

        // chapter_index fuera de rango (el EPUB solo tiene 1 capítulo -> índice válido: 0).
        assert!(matches!(
            get_epub_chapter_html(&state, &epub_mod.id, 1),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            get_epub_chapter_html(&state, &epub_mod.id, 99),
            Err(CoreError::InvalidInput(_))
        ));

        // Código EGW inexistente en el módulo.
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#egw=CS%20999.9", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));

        // Secuencias percent-encoding incompletas o inválidas.
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#egw=CS%2", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            resolve_doc_uri(&state, &format!("doc://{}#egw=CS%ZZ", epub_mod.id)),
            Err(CoreError::InvalidInput(_))
        ));

        // Rechazar importación de PDF y EPUB corruptos antes de registrarlos.
        let corrupt_pdf = root.path().join("corrupto.pdf");
        fs::write(&corrupt_pdf, b"esto no es un pdf valido").unwrap();
        assert!(matches!(
            import_module(&state, &corrupt_pdf, "pdf"),
            Err(CoreError::InvalidModule(_))
        ));

        let corrupt_epub = root.path().join("corrupto.epub");
        fs::write(&corrupt_epub, b"esto no es un epub valido").unwrap();
        assert!(matches!(
            import_module(&state, &corrupt_epub, "epub"),
            Err(CoreError::InvalidModule(_))
        ));

        // `get_epub_chapter_html` sobre un módulo PDF debe rechazarse con InvalidModule.
        let valid_pdf = root.path().join("valido.pdf");
        create_minimal_pdf(&valid_pdf, &["Contenido de pagina uno."]);
        let pdf_mod = import_module(&state, &valid_pdf, "pdf").unwrap();
        assert!(matches!(
            get_epub_chapter_html(&state, &pdf_mod.id, 0),
            Err(CoreError::InvalidModule(_))
        ));

        // Sanitización frente a ofuscación de `javascript:` y atributos `on*` sin comillas.
        let dirty = r#"<p onmouseover=alert(1)><a href="java&#115;cript:alert(2)">Link</a></p>"#;
        let clean = sanitize_epub_html(dirty);
        assert!(!clean.contains("onmouseover"));
        assert!(!clean.contains("javascript:"));
        assert!(clean.contains("Link"));
    }

    #[test]
    fn parse_doc_uri_handles_multibyte_utf8_crossing_byte_6_without_panic() {
        for invalid in ["caféía", "aááá", "🎉🎉", "ññññ", "é"] {
            assert!(
                matches!(parse_doc_uri(invalid), Err(CoreError::InvalidInput(_))),
                "Debe rechazar '{invalid}' con InvalidInput sin panic UTF-8"
            );
        }
    }

    #[test]
    fn sanitize_epub_html_blocks_malformed_tags_unsafe_data_uris_and_invalid_attrs() {
        // 1. Etiqueta malformada con comilla sin cerrar: nunca debe pasar `<img` crudo.
        let unclosed_img = r#"<img src=x onerror="alert(1)>"#;
        let clean_img = sanitize_epub_html(unclosed_img);
        assert!(
            !clean_img.contains("<img"),
            "No debe emitir etiqueta <img sin cerrar: {clean_img}"
        );
        assert!(clean_img.starts_with("&lt;"));

        // 2. `<script>` con comilla sin cerrar: nunca debe dejar `<script` ni `</script>`.
        let unclosed_script = r#"<script title="x>alert(1)</script><p>Seguro</p>"#;
        let clean_script = sanitize_epub_html(unclosed_script);
        assert!(
            !clean_script.contains("<script") && !clean_script.contains("</script"),
            "No debe quedar etiqueta script: {clean_script}"
        );
        assert!(clean_script.contains("<p>Seguro</p>"));

        // 3. `data:` allowlist estricta: bloquea SVG / XHTML / JS, permite PNG/JPEG/GIF/WEBP.
        let svg_link = r#"<a href="data:image/svg+xml,<svg onload=alert(1)>">SVG</a>"#;
        let clean_svg = sanitize_epub_html(svg_link);
        assert!(!clean_svg.contains("data:image/svg+xml"));
        assert!(clean_svg.contains("SVG"));

        let xhtml_link = r#"<a href="data:application/xhtml+xml,%3Cscript%3E%3C/script%3E">XHTML</a>"#;
        let clean_xhtml = sanitize_epub_html(xhtml_link);
        assert!(!clean_xhtml.contains("data:application/xhtml+xml"));

        let js_link = r#"<a href="data:text/javascript,alert(1)">JS</a>"#;
        let clean_js = sanitize_epub_html(js_link);
        assert!(!clean_js.contains("data:text/javascript"));

        let png_img = r#"<img src="data:image/png;base64,iVBORw0KGgo=" alt="Portada"/>"#;
        let clean_png = sanitize_epub_html(png_img);
        assert!(clean_png.contains("src=\"data:image/png;base64,iVBORw0KGgo=\""));
        assert!(clean_png.contains("alt=\"Portada\""));

        // 4. Atributos con caracteres fuera de [a-zA-Z0-9-_:] son descartados.
        let bad_attr = r#"<p bad$attr="1" ok-attr="ok" data_x="2" xml:lang="es">Texto</p>"#;
        let clean_attr = sanitize_epub_html(bad_attr);
        assert!(!clean_attr.contains("bad$attr"));
        assert!(clean_attr.contains("ok-attr=\"ok\""));
        assert!(clean_attr.contains("data_x=\"2\""));
        assert!(clean_attr.contains("xml:lang=\"es\""));
    }

    #[cfg(unix)]
    #[test]
    fn get_document_path_rejects_symlink_escaping_modules_dir() {
        use std::os::unix::fs::symlink;

        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let outside_pdf = root.path().join("secreto_externo.pdf");
        create_minimal_pdf(&outside_pdf, &["Secreto fuera del sandbox."]);

        let link_path = state.modules_dir().join("books").join("escape.pdf");
        symlink(&outside_pdf, &link_path).unwrap();

        let conn = state.open_user_db().unwrap();
        insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "escape_pdf",
                module_type: "pdf",
                title: "Escape",
                short_name: "ESC",
                language: "es",
                author: None,
                source_id: None,
                file_path: "books/escape.pdf",
                file_hash: "11223344",
                is_indexed: false,
            },
        )
        .unwrap();

        assert!(matches!(
            get_document_path(&state, "escape_pdf"),
            Err(CoreError::InvalidModule(_))
        ));
    }
}
