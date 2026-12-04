use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::{BufReader, Read};
use std::path::{Component, Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex};

use rusqlite::{params, Connection, OpenFlags};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tracing::{debug, info};

use crate::error::{CoreError, CoreResult};
use crate::parser::book_by_number;
use crate::state::AppState;
use crate::storage::{
    get_chapter_favorites_in_conn, get_highlights_for_chapter_in_conn, get_module_by_hash,
    get_module_by_id, insert_or_update_module, list_stored_modules, ModuleSummary, NewModuleRecord,
    StoredModule,
};

const SHA256_BUF_SIZE: usize = 64 * 1024;

/// Tipo de módulo MyBible detectado por inspección de `sqlite_master`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MyBibleModuleType {
    Bible,
    Commentary,
    Dictionary,
}

impl MyBibleModuleType {
    /// Identificador de tipo compatible con `user_data.sqlite3` y `ffi_contracts.md`.
    pub const fn as_str(&self) -> &'static str {
        match self {
            Self::Bible => "bible",
            Self::Commentary => "commentary",
            Self::Dictionary => "dictionary",
        }
    }

    /// Subdirectorio dentro de `<data_dir>/modules/` donde se almacena este tipo de módulo.
    pub const fn subdir(&self) -> &'static str {
        match self {
            Self::Bible => "bibles",
            Self::Commentary => "commentaries",
            Self::Dictionary => "dictionaries",
        }
    }

    /// Sufijo de nombre de archivo estandarizado para el módulo copiado.
    pub const fn file_suffix(&self) -> &'static str {
        match self {
            Self::Bible => ".SQLite3",
            Self::Commentary => ".commentaries.SQLite3",
            Self::Dictionary => ".dictionary.SQLite3",
        }
    }
}

/// Metadatos extraídos de la tabla `info` de un módulo MyBible.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct MyBibleInfo {
    pub description: Option<String>,
    pub short_name: Option<String>,
    pub language: Option<String>,
    pub detailed_info: Option<String>,
    pub author: Option<String>,
    pub raw: HashMap<String, String>,
}

/// Información de un libro presente en un módulo bíblico, alineada con `BookInfo` en `ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BookInfo {
    pub book_number: i32,
    pub short_name: String,
    pub long_name: String,
    pub chapter_count: i32,
}

/// Versículo bíblico limpio e hidratado con subrayados y favoritos, alineado con `VerseDto`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Verse {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub plain_text: String,
    pub rich_html: String,
    pub highlight_category: Option<String>,
    pub highlight_color: Option<String>,
    pub is_favorite: bool,
    pub highlight_category_id: Option<String>,
}

/// Resultado de normalizar el marcado MyBible de un versículo.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CleanedVerseText {
    pub plain_text: String,
    pub rich_html: String,
}

/// Abre un módulo externo MyBible en modo estrictamente solo lectura y sin mutex global.
pub fn open_mybible_ro(path: &Path) -> CoreResult<Connection> {
    if !path.is_file() {
        return Err(CoreError::ModuleNotFound(path.display().to_string()));
    }

    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    Connection::open_with_flags(path, flags).map_err(|err| {
        CoreError::InvalidModule(format!(
            "No se pudo abrir el archivo SQLite '{}': {err}",
            path.display()
        ))
    })
}

/// Capacidad máxima del caché LRU de conexiones RO a módulos MyBible.
pub const MYBIBLE_CONN_CACHE_CAPACITY: usize = 10;

struct CachedConn {
    path: PathBuf,
    stamp: Option<(u64, std::time::SystemTime)>,
    conn: Arc<Mutex<Connection>>,
}

static CONN_CACHE: LazyLock<Mutex<Vec<CachedConn>>> = LazyLock::new(|| Mutex::new(Vec::new()));

fn file_stamp(path: &Path) -> Option<(u64, std::time::SystemTime)> {
    let meta = std::fs::metadata(path).ok()?;
    Some((meta.len(), meta.modified().ok()?))
}

/// Ejecuta `f` con una conexión RO cacheada (LRU acotado) al módulo. Se invalida si el archivo cambia.
pub fn with_cached_mybible_conn<T>(
    path: &Path,
    f: impl FnOnce(&Connection) -> CoreResult<T>,
) -> CoreResult<T> {
    let stamp = file_stamp(path);
    let shared = {
        let mut cache = CONN_CACHE.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(pos) = cache.iter().position(|c| c.path == path) {
            let entry = cache.remove(pos);
            if stamp.is_some() && entry.stamp == stamp {
                let conn = Arc::clone(&entry.conn);
                cache.push(entry);
                Some(conn)
            } else {
                None
            }
        } else {
            None
        }
    };
    let shared = match shared {
        Some(c) => c,
        None => {
            let conn = Arc::new(Mutex::new(open_mybible_ro(path)?));
            let mut cache = CONN_CACHE.lock().unwrap_or_else(|e| e.into_inner());
            cache.retain(|c| c.path != path);
            cache.push(CachedConn {
                path: path.to_path_buf(),
                stamp,
                conn: Arc::clone(&conn),
            });
            while cache.len() > MYBIBLE_CONN_CACHE_CAPACITY {
                cache.remove(0);
            }
            conn
        }
    };
    let guard = shared.lock().unwrap_or_else(|e| e.into_inner());
    f(&guard)
}

/// Descarta todas las conexiones cacheadas (p. ej. antes de borrar o reemplazar módulos).
pub fn clear_mybible_conn_cache() {
    CONN_CACHE.lock().unwrap_or_else(|e| e.into_inner()).clear();
}

/// Autodetecta el tipo de un módulo MyBible consultando las tablas existentes en `sqlite_master`.
pub fn detect_mybible_type(conn: &Connection) -> CoreResult<MyBibleModuleType> {
    let tables = list_sqlite_tables(conn)?;

    if tables.contains("verses") {
        Ok(MyBibleModuleType::Bible)
    } else if tables.contains("commentaries") {
        Ok(MyBibleModuleType::Commentary)
    } else if tables.contains("dictionary") {
        Ok(MyBibleModuleType::Dictionary)
    } else {
        Err(CoreError::InvalidModule(
            "El archivo SQLite no contiene un esquema .SQLite3 reconocible (se esperaba tabla 'verses', 'commentaries' o 'dictionary')".to_string(),
        ))
    }
}

/// Lee la tabla `info` de un módulo MyBible de forma tolerante a ausencias o variantes de casing.
pub fn read_mybible_info(conn: &Connection) -> CoreResult<MyBibleInfo> {
    let tables = list_sqlite_tables(conn)?;
    if !tables.contains("info") {
        return Ok(MyBibleInfo::default());
    }

    let mut stmt = conn
        .prepare("SELECT name, value FROM info")
        .map_err(|err| {
            CoreError::InvalidModule(format!("Tabla 'info' inválida en módulo .SQLite3: {err}"))
        })?;

    let rows = stmt
        .query_map([], |row| {
            let name: Option<String> = row.get(0)?;
            let value: Option<String> = row.get(1)?;
            Ok((name, value))
        })
        .map_err(|err| {
            CoreError::InvalidModule(format!("Error al leer tabla 'info' de módulo .SQLite3: {err}"))
        })?;

    let mut raw = HashMap::new();
    for row in rows {
        let (name_opt, value_opt) = row?;
        if let Some(name) = name_opt {
            let key = name.trim().to_ascii_lowercase();
            let val = value_opt.unwrap_or_default().trim().to_string();
            if !key.is_empty() && !val.is_empty() {
                raw.insert(key, val);
            }
        }
    }

    let description = raw.get("description").or_else(|| raw.get("title")).cloned();
    let short_name = raw
        .get("short_name")
        .or_else(|| raw.get("abbreviation"))
        .cloned();
    let language = raw.get("language").cloned();
    let detailed_info = raw.get("detailed_info").cloned();
    let author = raw.get("author").cloned();

    Ok(MyBibleInfo {
        description,
        short_name,
        language,
        detailed_info,
        author,
        raw,
    })
}

/// Lee la lista de libros presentes en una conexión RO de Biblia MyBible con su conteo real de capítulos.
pub fn read_books_from_conn(conn: &Connection) -> CoreResult<Vec<BookInfo>> {
    let tables = list_sqlite_tables(conn)?;
    if !tables.contains("verses") {
        return Err(CoreError::InvalidModule(
            "El módulo no contiene la tabla 'verses' requerida para leer libros".to_string(),
        ));
    }

    let book_names = read_books_table_names(conn, &tables)?;

    let mut stmt = conn.prepare(
        r#"
        SELECT book_number, COUNT(DISTINCT chapter) AS chapter_count
        FROM verses
        GROUP BY book_number
        ORDER BY book_number ASC
        "#,
    )?;

    let rows = stmt.query_map([], |row| {
        let book_number: i32 = row.get(0)?;
        let chapter_count: i32 = row.get(1)?;
        Ok((book_number, chapter_count))
    })?;

    let mut books = Vec::new();
    for row in rows {
        let (book_number, chapter_count) = row?;
        let canonical = book_by_number(book_number);
        let (table_short, table_long) = book_names
            .get(&book_number)
            .cloned()
            .unwrap_or((None, None));

        let short_name = table_short
            .filter(|s| !s.is_empty())
            .or_else(|| canonical.map(|b| b.short_name.to_string()))
            .unwrap_or_else(|| format!("Libro {book_number}"));

        let long_name = table_long
            .filter(|s| !s.is_empty())
            .or_else(|| canonical.map(|b| b.canonical_name.to_string()))
            .unwrap_or_else(|| short_name.clone());

        books.push(BookInfo {
            book_number,
            short_name,
            long_name,
            chapter_count,
        });
    }

    Ok(books)
}

/// Lee los versículos de un capítulo desde una conexión RO de Biblia MyBible ordenados por versículo.
pub fn read_chapter_from_conn(
    conn: &Connection,
    book_number: i32,
    chapter: i32,
) -> CoreResult<Vec<Verse>> {
    if book_number <= 0 || chapter <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "book_number ({book_number}) y chapter ({chapter}) deben ser mayores que 0"
        )));
    }

    let mut stmt = conn.prepare_cached(
        r#"
        SELECT book_number, chapter, verse, text
        FROM verses
        WHERE book_number = ?1 AND chapter = ?2
        ORDER BY verse ASC
        "#,
    )?;

    let rows = stmt.query_map(params![book_number, chapter], |row| {
        let bnum: i32 = row.get(0)?;
        let ch: i32 = row.get(1)?;
        let verse: i32 = row.get(2)?;
        let raw_text: Option<String> = row.get(3)?;
        Ok((bnum, ch, verse, raw_text.unwrap_or_default()))
    })?;

    let mut verses = Vec::new();
    for row in rows {
        let (bnum, ch, verse, raw_text) = row?;
        let cleaned = clean_mybible_text(&raw_text);
        verses.push(Verse {
            book_number: bnum,
            chapter: ch,
            verse,
            plain_text: cleaned.plain_text,
            rich_html: cleaned.rich_html,
            highlight_category: None,
            highlight_color: None,
            is_favorite: false,
            highlight_category_id: None,
        });
    }

    Ok(verses)
}

/// Calcula el hash SHA-256 en hexadecimal minúscula leyendo el archivo en streaming.
pub fn compute_file_sha256(path: &Path) -> CoreResult<String> {
    let file = File::open(path)?;
    let mut reader = BufReader::new(file);
    let mut hasher = Sha256::new();
    let mut buf = [0u8; SHA256_BUF_SIZE];

    loop {
        let read_bytes = reader.read(&mut buf)?;
        if read_bytes == 0 {
            break;
        }
        hasher.update(&buf[..read_bytes]);
    }

    Ok(hex::encode(hasher.finalize()))
}

/// Lista los módulos instalados registrados en `user_data.sqlite3`.
pub fn list_modules(state: &AppState, module_type: Option<&str>) -> CoreResult<Vec<ModuleSummary>> {
    let conn = state.open_user_db()?;
    list_stored_modules(&conn, module_type)
}

/// Importa un archivo `.SQLite3` de MyBible o un libro `.pdf`/`.epub` en `<data_dir>/modules/` y lo registra en `user_data.sqlite3`.
pub fn import_module(
    state: &AppState,
    source_file_path: &Path,
    module_type: &str,
) -> CoreResult<ModuleSummary> {
    if !source_file_path.is_file() {
        return Err(CoreError::ModuleNotFound(
            source_file_path.display().to_string(),
        ));
    }

    let requested = module_type.trim().to_ascii_lowercase();
    let ext_lower = source_file_path
        .extension()
        .and_then(|ext| ext.to_str())
        .map(str::to_ascii_lowercase);

    if matches!(requested.as_str(), "pdf" | "epub")
        || ((requested.is_empty() || requested == "auto")
            && matches!(ext_lower.as_deref(), Some("pdf" | "epub")))
    {
        return crate::docs::import_document_module(state, source_file_path, &requested);
    }

    // 1. Abrir en modo RO, autodetectar tipo y extraer metadatos `info`.
    let (detected_type, info) = {
        let conn = open_mybible_ro(source_file_path)?;
        let detected = detect_mybible_type(&conn)?;
        let meta = read_mybible_info(&conn)?;
        (detected, meta)
    };

    // 2. Validar compatibilidad con `module_type` solicitado (permitiendo `"auto"` o vacío).
    if !requested.is_empty() && requested != "auto" && requested != detected_type.as_str() {
        return Err(CoreError::InvalidModule(format!(
            "Tipo de módulo incompatible: se solicitó '{requested}', pero el archivo es '{}'",
            detected_type.as_str()
        )));
    }

    // 3. Calcular SHA-256 en streaming.
    let file_hash = compute_file_sha256(source_file_path)?;

    // 4. Derivar metadatos con fallback seguro al nombre de archivo.
    let file_stem = clean_file_stem(source_file_path);
    let title = info
        .description
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&file_stem)
        .to_string();
    let short_name = info
        .short_name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
        .unwrap_or_else(|| derive_short_name(&file_stem, &title));
    let language = normalize_language(info.language.as_deref());
    let author = info
        .author
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);

    let user_db = state.open_user_db()?;

    // Si ya existe un módulo idéntico por SHA-256 y su archivo sigue presente, actualizar y devolverlo.
    if let Some(existing) = get_module_by_hash(&user_db, &file_hash)? {
        let existing_full = resolve_module_path(state, &existing)?;
        if existing_full.is_file() && existing.module_type == detected_type.as_str() {
            debug!(
                module_id = %existing.id,
                file_hash = %file_hash,
                "Módulo ya importado con el mismo SHA-256; reutilizando registro existente"
            );
            return Ok(existing.into_summary());
        }
    }

    // 5. Generar ID limpio y único.
    let base_slug = slugify_id(&short_name, &file_stem);
    let module_id = choose_unique_module_id(&user_db, &base_slug, &file_hash)?;

    // 6. Copiar atómicamente hacia `<data_dir>/modules/<subdir>/`.
    let rel_file_name = format!("{module_id}{}", detected_type.file_suffix());
    let rel_path = format!("{}/{rel_file_name}", detected_type.subdir());
    let dest_dir = state.modules_dir().join(detected_type.subdir());
    fs::create_dir_all(&dest_dir)?;

    let dest_path = dest_dir.join(&rel_file_name);
    copy_file_atomically(source_file_path, &dest_path)?;
    clear_mybible_conn_cache();

    // 7. Registrar en `user_data.sqlite3`.
    let record = NewModuleRecord {
        id: &module_id,
        module_type: detected_type.as_str(),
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

    info!(
        module_id = %module_id,
        module_type = detected_type.as_str(),
        file_path = %rel_path,
        "Módulo MyBible importado correctamente"
    );

    Ok(ModuleSummary {
        id: module_id,
        module_type: detected_type.as_str().to_string(),
        title,
        short_name,
        language,
        is_indexed: false,
    })
}

/// Obtiene la lista de libros (con `chapter_count` real) de un módulo bíblico instalado.
pub fn get_books(state: &AppState, module_id: &str) -> CoreResult<Vec<BookInfo>> {
    let user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    if module.module_type != MyBibleModuleType::Bible.as_str() {
        return Err(CoreError::InvalidModule(format!(
            "El módulo '{}' es de tipo '{}', no es una Biblia",
            module.id, module.module_type
        )));
    }

    let full_path = resolve_module_path(state, &module)?;
    with_cached_mybible_conn(&full_path, read_books_from_conn)
}

/// Obtiene los versículos de un capítulo desde un módulo bíblico RO, hidratando subrayados desde `user_data.sqlite3`.
pub fn get_chapter(
    state: &AppState,
    module_id: &str,
    book_number: i32,
    chapter: i32,
) -> CoreResult<Vec<Verse>> {
    if book_number <= 0 || chapter <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "book_number ({book_number}) y chapter ({chapter}) deben ser mayores que 0"
        )));
    }

    let user_db = state.open_user_db()?;
    let module = get_module_by_id(&user_db, module_id)?
        .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

    if module.module_type != MyBibleModuleType::Bible.as_str() {
        return Err(CoreError::InvalidModule(format!(
            "El módulo '{}' es de tipo '{}', no es una Biblia",
            module.id, module.module_type
        )));
    }

    let full_path = resolve_module_path(state, &module)?;
    let mut verses = with_cached_mybible_conn(&full_path, |c| {
        read_chapter_from_conn(c, book_number, chapter)
    })?;
    let highlights = get_highlights_for_chapter_in_conn(&user_db, book_number, chapter)?;
    let favorites = get_chapter_favorites_in_conn(&user_db, book_number, chapter)?;

    for verse in &mut verses {
        verse.is_favorite = favorites.contains(&verse.verse);
        if let Some(record) = highlights.get(&verse.verse) {
            verse.highlight_category = Some(record.category.clone());
            verse.highlight_category_id = Some(record.category.clone());
            verse.highlight_color = Some(record.color_hex.clone());
        }
    }

    Ok(verses)
}

/// Limpia etiquetas MyBible produciendo simultáneamente `plain_text` limpio y `rich_html` seguro.
///
/// Reglas de normalización:
/// - `<pb/>` / `<br/>` -> `<br/>` en HTML, espacio en texto plano.
/// - `<J>...</J>` -> `<span class="jesus">...</span>` en HTML, texto conservado en plano.
/// - `<S>H1234</S>` -> `<a class="strong" href="strong://H1234">H1234</a>` en HTML, oculto en plano.
/// - `<f>[1]</f>` -> `<sup class="footnote">[1]</sup>` en HTML, oculto en plano.
/// - `<t>...</t>`, `<i>...</i>`, `<em>...</em>`, `<e>...</e>` -> `<em>...</em>`.
/// - `<b>...</b>`, `<strong>...</strong>` -> `<strong>...</strong>`.
/// - `<a href='B:490 3:16'>...</a>` -> `<a href="bible://ref/490/3/16">...</a>`.
pub fn clean_mybible_text(raw: &str) -> CleanedVerseText {
    let mut plain = String::with_capacity(raw.len());
    let mut html = String::with_capacity(raw.len() + 32);
    let mut open_tags: Vec<&'static str> = Vec::new();
    let mut just_skipped_hidden = false;

    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'<' {
            let next_byte = bytes.get(i + 1).copied();
            let looks_like_tag =
                next_byte.is_some_and(|b| b.is_ascii_alphabetic() || b == b'/' || b == b'!');

            if looks_like_tag {
                if let Some(close_rel) = raw[i + 1..].find('>') {
                    let close_idx = i + 1 + close_rel;
                    let tag_inner = raw[i + 1..close_idx].trim();
                    let next_pos = close_idx + 1;

                    let (tag_name, is_closing, is_self_closing, attrs) =
                        parse_tag_header(tag_inner);

                    if !is_closing {
                        match tag_name.as_str() {
                            "s" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "s");
                                let code = decode_html_entities(content.trim());
                                if !code.is_empty() {
                                    let esc = escape_html(&code);
                                    html.push_str(&format!(
                                        "<a class=\"strong\" href=\"strong://{esc}\">{esc}</a>"
                                    ));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "f" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "f");
                                let note = decode_html_entities(content.trim());
                                if !note.is_empty() {
                                    let esc = escape_html(&note);
                                    html.push_str(&format!("<sup class=\"footnote\">{esc}</sup>"));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "m" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "m");
                                let morph = decode_html_entities(content.trim());
                                if !morph.is_empty() {
                                    let esc = escape_html(&morph);
                                    html.push_str(&format!("<span class=\"morph\">{esc}</span>"));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "n" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "n");
                                let note = decode_html_entities(content.trim());
                                if !note.is_empty() {
                                    let esc = escape_html(&note);
                                    html.push_str(&format!("<span class=\"note\">{esc}</span>"));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "script" | "style" => {
                                let (_, after_end) =
                                    consume_until_closing_tag(raw, next_pos, &tag_name);
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "pb" | "br" => {
                                html.push_str("<br/>");
                                push_plain_space(&mut plain);
                                just_skipped_hidden = false;
                                i = next_pos;
                                continue;
                            }
                            "j" => {
                                if !is_self_closing {
                                    html.push_str("<span class=\"jesus\">");
                                    open_tags.push("span");
                                }
                                i = next_pos;
                                continue;
                            }
                            "h" => {
                                if !is_self_closing {
                                    html.push_str("<span class=\"heading\">");
                                    open_tags.push("span");
                                }
                                i = next_pos;
                                continue;
                            }
                            "t" | "i" | "em" | "e" => {
                                if !is_self_closing {
                                    html.push_str("<em>");
                                    open_tags.push("em");
                                }
                                i = next_pos;
                                continue;
                            }
                            "b" | "strong" => {
                                if !is_self_closing {
                                    html.push_str("<strong>");
                                    open_tags.push("strong");
                                }
                                i = next_pos;
                                continue;
                            }
                            "a" => {
                                if !is_self_closing {
                                    if let Some(safe_href) =
                                        extract_href(attrs).and_then(|h| normalize_href(&h))
                                    {
                                        let esc_href = escape_html(&safe_href);
                                        html.push_str(&format!("<a href=\"{esc_href}\">"));
                                        open_tags.push("a");
                                    }
                                }
                                i = next_pos;
                                continue;
                            }
                            _ => {
                                // Etiqueta desconocida: descartar marcador pero conservar contenido interno.
                                i = next_pos;
                                continue;
                            }
                        }
                    } else {
                        let target_html_tag = match tag_name.as_str() {
                            "j" | "h" => Some("span"),
                            "t" | "i" | "em" | "e" => Some("em"),
                            "b" | "strong" => Some("strong"),
                            "a" => Some("a"),
                            _ => None,
                        };
                        if let Some(target) = target_html_tag {
                            close_matching_tag(&mut open_tags, target, &mut html);
                        }
                        i = next_pos;
                        continue;
                    }
                }
            }
        }

        // Segmento de texto literal hasta el próximo '<' (o fin de cadena).
        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        let chunk = &raw[start..i];
        let decoded = decode_html_entities(chunk);
        append_plain_chunk(&mut plain, &decoded, &mut just_skipped_hidden);
        html.push_str(&escape_html(&decoded));
    }

    // Cerrar cualquier etiqueta abierta por marcado malformado en el módulo de origen.
    while let Some(tag) = open_tags.pop() {
        html.push_str("</");
        html.push_str(tag);
        html.push('>');
    }

    CleanedVerseText {
        plain_text: plain.trim().to_string(),
        rich_html: html.trim().to_string(),
    }
}

pub(crate) fn list_sqlite_tables(conn: &Connection) -> CoreResult<HashSet<String>> {
    let mut stmt = conn
        .prepare("SELECT lower(name) FROM sqlite_master WHERE type IN ('table', 'view')")
        .map_err(|err| {
            CoreError::InvalidModule(format!(
                "El archivo no es una base SQLite válida o está dañado: {err}"
            ))
        })?;

    let rows = stmt
        .query_map([], |row| row.get::<_, String>(0))
        .map_err(|err| {
            CoreError::InvalidModule(format!(
                "No se pudo inspeccionar el esquema SQLite del módulo: {err}"
            ))
        })?;

    let mut tables = HashSet::new();
    for row in rows {
        tables.insert(row?);
    }
    Ok(tables)
}

type BookNameMap = HashMap<i32, (Option<String>, Option<String>)>;

fn read_books_table_names(conn: &Connection, tables: &HashSet<String>) -> CoreResult<BookNameMap> {
    let mut map = HashMap::new();
    if !tables.contains("books") {
        return Ok(map);
    }

    let mut col_stmt = conn.prepare("PRAGMA table_info(books)")?;
    let col_rows = col_stmt.query_map([], |row| row.get::<_, String>(1))?;
    let mut cols = HashSet::new();
    for col in col_rows {
        cols.insert(col?.to_ascii_lowercase());
    }

    if !cols.contains("book_number") {
        return Ok(map);
    }

    let select_sql = match (cols.contains("short_name"), cols.contains("long_name")) {
        (true, true) => "SELECT book_number, short_name, long_name FROM books",
        (true, false) => "SELECT book_number, short_name, NULL FROM books",
        (false, true) => "SELECT book_number, NULL, long_name FROM books",
        (false, false) => return Ok(map),
    };

    let mut stmt = conn.prepare(select_sql)?;
    let rows = stmt.query_map([], |row| {
        let book_number: i32 = row.get(0)?;
        let short_name: Option<String> = row.get(1)?;
        let long_name: Option<String> = row.get(2)?;
        Ok((book_number, short_name, long_name))
    })?;

    for row in rows {
        let (bnum, short_opt, long_opt) = row?;
        let short_clean = short_opt
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let long_clean = long_opt
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        map.insert(bnum, (short_clean, long_clean));
    }

    Ok(map)
}

pub(crate) fn resolve_module_path(state: &AppState, module: &StoredModule) -> CoreResult<PathBuf> {
    let rel = Path::new(&module.file_path);
    if rel.is_absolute()
        || rel.components().any(|c| {
            matches!(
                c,
                Component::ParentDir | Component::RootDir | Component::Prefix(_)
            )
        })
    {
        return Err(CoreError::InvalidModule(format!(
            "Ruta relativa de módulo inválida: '{}'",
            module.file_path
        )));
    }
    Ok(state.modules_dir().join(rel))
}

pub(crate) fn copy_file_atomically(source: &Path, dest: &Path) -> CoreResult<()> {
    if source == dest {
        return Ok(());
    }
    let tmp_name = format!(
        ".{}.tmp",
        dest.file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("module")
    );
    let tmp_path = dest.with_file_name(tmp_name);
    fs::copy(source, &tmp_path)?;
    if let Err(err) = fs::rename(&tmp_path, dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(CoreError::Io(err));
    }
    Ok(())
}

pub(crate) fn choose_unique_module_id(
    conn: &Connection,
    base_slug: &str,
    file_hash: &str,
) -> CoreResult<String> {
    if get_module_by_id(conn, base_slug)?.is_none() {
        return Ok(base_slug.to_string());
    }

    let short_hash = file_hash.get(..8).unwrap_or(file_hash);
    let candidate = format!("{base_slug}_{short_hash}");
    if get_module_by_id(conn, &candidate)?.is_none() {
        return Ok(candidate);
    }

    let mut counter: u32 = 2;
    loop {
        let numbered = format!("{base_slug}_{short_hash}_{counter}");
        if get_module_by_id(conn, &numbered)?.is_none() {
            return Ok(numbered);
        }
        counter = counter.saturating_add(1);
    }
}

fn clean_file_stem(path: &Path) -> String {
    let name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("module");

    let mut stem = name.to_string();
    for suffix in [
        ".commentaries.sqlite3",
        ".dictionary.sqlite3",
        ".subheadings.sqlite3",
        ".sqlite3",
        ".sqlite",
        ".db",
    ] {
        let lower = stem.to_ascii_lowercase();
        if lower.ends_with(suffix) {
            let new_len = stem.len().saturating_sub(suffix.len());
            stem.truncate(new_len);
            break;
        }
    }

    let trimmed = stem.trim();
    if trimmed.is_empty() {
        "module".to_string()
    } else {
        trimmed.to_string()
    }
}

pub(crate) fn derive_short_name(file_stem: &str, title: &str) -> String {
    let candidate = if !file_stem.is_empty() && file_stem.chars().count() <= 16 {
        file_stem
    } else {
        title
    };
    let clean: String = candidate.trim().chars().take(16).collect();
    if clean.is_empty() {
        "MOD".to_string()
    } else {
        clean
    }
}

pub(crate) fn normalize_language(lang: Option<&str>) -> String {
    let Some(raw) = lang.map(str::trim).filter(|s| !s.is_empty()) else {
        return "es".to_string();
    };
    raw.to_ascii_lowercase()
}

pub(crate) fn slugify_id(primary: &str, fallback: &str) -> String {
    let attempt = slugify_str(primary);
    if !attempt.is_empty() {
        return attempt;
    }
    let attempt_fallback = slugify_str(fallback);
    if !attempt_fallback.is_empty() {
        return attempt_fallback;
    }
    "module".to_string()
}

fn slugify_str(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut last_was_sep = true;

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
            last_was_sep = false;
        } else if !last_was_sep {
            out.push('_');
            last_was_sep = true;
        }
    }

    while out.ends_with('_') {
        out.pop();
    }

    if out.len() > 48 {
        out.truncate(48);
        while out.ends_with('_') {
            out.pop();
        }
    }

    out
}

pub(crate) fn parse_tag_header(tag_inner: &str) -> (String, bool, bool, &str) {
    let mut s = tag_inner.trim();
    let is_closing = if let Some(rest) = s.strip_prefix('/') {
        s = rest.trim_start();
        true
    } else {
        false
    };

    let is_self_closing = if let Some(rest) = s.strip_suffix('/') {
        s = rest.trim_end();
        true
    } else {
        false
    };

    let name_end = s
        .find(|c: char| c.is_whitespace() || c == '/')
        .unwrap_or(s.len());
    let name = s[..name_end].to_ascii_lowercase();
    let attrs = s[name_end..].trim();

    (name, is_closing, is_self_closing, attrs)
}

pub(crate) fn consume_until_closing_tag<'a>(
    raw: &'a str,
    start: usize,
    tag_name: &str,
) -> (&'a str, usize) {
    let tail = &raw[start..];
    let lower_tail = tail.to_ascii_lowercase();
    let needle = format!("</{tag_name}");

    let mut search_from = 0;
    while let Some(rel) = lower_tail[search_from..].find(&needle) {
        let candidate_idx = search_from + rel;
        let after_name = candidate_idx + needle.len();
        let tail_bytes = lower_tail.as_bytes();
        let valid_boundary = tail_bytes
            .get(after_name)
            .is_some_and(|&b| b == b'>' || b.is_ascii_whitespace());
        if valid_boundary {
            if let Some(gt_rel) = lower_tail[after_name..].find('>') {
                let end_pos = start + after_name + gt_rel + 1;
                return (&raw[start..start + candidate_idx], end_pos);
            }
        }
        search_from = after_name;
    }

    // Sin etiqueta de cierre: consumir el resto para evitar filtrar contenido oculto.
    (tail, raw.len())
}

pub(crate) fn close_matching_tag(
    open_tags: &mut Vec<&'static str>,
    target: &str,
    html: &mut String,
) {
    if let Some(pos) = open_tags.iter().rposition(|&t| t == target) {
        while open_tags.len() > pos {
            if let Some(tag) = open_tags.pop() {
                html.push_str("</");
                html.push_str(tag);
                html.push('>');
            }
        }
    }
}

pub(crate) fn extract_href(attrs: &str) -> Option<String> {
    let lower = attrs.to_ascii_lowercase();
    let href_pos = lower.find("href")?;
    let after_key = attrs[href_pos + 4..].trim_start();
    let after_eq = after_key.strip_prefix('=')?.trim_start();

    if let Some(rest) = after_eq.strip_prefix('\'') {
        let end = rest.find('\'')?;
        Some(decode_html_entities(rest[..end].trim()))
    } else if let Some(rest) = after_eq.strip_prefix('"') {
        let end = rest.find('"')?;
        Some(decode_html_entities(rest[..end].trim()))
    } else {
        let end = after_eq.find(char::is_whitespace).unwrap_or(after_eq.len());
        let val = after_eq[..end].trim();
        if val.is_empty() {
            None
        } else {
            Some(decode_html_entities(val))
        }
    }
}

pub(crate) fn normalize_href(href: &str) -> Option<String> {
    let trimmed = href.trim();
    if trimmed.is_empty() {
        return None;
    }

    // Enlace de referencia bíblica MyBible: ej. "B:490 3:16" o "B:490 3:16-18".
    if let Some(rest) = trimmed
        .strip_prefix("B:")
        .or_else(|| trimmed.strip_prefix("b:"))
    {
        return parse_mybible_b_href(rest);
    }

    // Enlace Strong/Diccionario MyBible: ej. "S:G2316" o "D:H0430".
    if let Some(rest) = trimmed
        .strip_prefix("S:")
        .or_else(|| trimmed.strip_prefix("s:"))
        .or_else(|| trimmed.strip_prefix("D:"))
        .or_else(|| trimmed.strip_prefix("d:"))
    {
        if let Some(strong) = crate::modules::dictionary::normalize_strong_code(rest) {
            return Some(format!("strong://{strong}"));
        }
    }

    let lower = trimmed.to_ascii_lowercase();
    if lower.starts_with("bible://")
        || lower.starts_with("strong://")
        || lower.starts_with("doc://")
        || lower.starts_with("http://")
        || lower.starts_with("https://")
    {
        Some(trimmed.to_string())
    } else {
        None
    }
}

pub(crate) fn parse_mybible_b_href(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    let mut tokens = trimmed.split_whitespace();
    let first = tokens.next()?;

    // Soportar tanto "490 3:16" / "490 3:16-18" / "490 3" como "490:3:16".
    let (book_str, ch_v) = if let Some(second) = tokens.next() {
        (first, second)
    } else if let Some((book_part, rest)) = first.split_once(':') {
        (book_part, rest)
    } else {
        return None;
    };

    let book_num: i32 = book_str.parse().ok()?;
    if book_num <= 0 {
        return None;
    }

    if let Some((ch_str, v_part)) = ch_v.split_once(':') {
        let chapter: i32 = ch_str.parse().ok()?;
        let verse_start_str = v_part.split(['-', '–', ',']).next().unwrap_or(v_part);
        let verse: i32 = verse_start_str.parse().ok()?;
        if chapter > 0 && verse > 0 {
            return Some(format!("bible://ref/{book_num}/{chapter}/{verse}"));
        }
    } else {
        let chapter: i32 = ch_v.parse().ok()?;
        if chapter > 0 {
            return Some(format!("bible://ref/{book_num}/{chapter}"));
        }
    }

    None
}

pub(crate) fn push_plain_space(plain: &mut String) {
    if !plain.is_empty() && !plain.ends_with(' ') {
        plain.push(' ');
    }
}

pub(crate) fn append_plain_chunk(plain: &mut String, text: &str, just_skipped_hidden: &mut bool) {
    for ch in text.chars() {
        if ch.is_whitespace() {
            push_plain_space(plain);
            continue;
        }

        if *just_skipped_hidden
            && matches!(ch, ',' | '.' | ';' | ':' | '!' | '?')
            && plain.ends_with(' ')
        {
            plain.pop();
        }
        *just_skipped_hidden = false;
        plain.push(ch);
    }
}

pub(crate) fn decode_html_entities(input: &str) -> String {
    if !input.contains('&') {
        return input.to_string();
    }

    let mut out = String::with_capacity(input.len());
    let mut rest = input;

    while let Some(amp_idx) = rest.find('&') {
        out.push_str(&rest[..amp_idx]);
        let after_amp = &rest[amp_idx..];

        if let Some(semi_idx) = after_amp.find(';') {
            let entity = &after_amp[1..semi_idx];
            let decoded_char = match entity {
                "amp" => Some('&'),
                "lt" => Some('<'),
                "gt" => Some('>'),
                "quot" => Some('"'),
                "apos" | "#39" | "#x27" => Some('\''),
                "nbsp" | "#160" | "#xA0" | "#xa0" => Some(' '),
                _ => decode_numeric_entity(entity),
            };

            if let Some(ch) = decoded_char {
                out.push(ch);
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

fn decode_numeric_entity(entity: &str) -> Option<char> {
    let rest = entity.strip_prefix('#')?;
    let code = if let Some(hex_str) = rest.strip_prefix('x').or_else(|| rest.strip_prefix('X')) {
        u32::from_str_radix(hex_str, 16).ok()?
    } else {
        rest.parse::<u32>().ok()?
    };
    char::from_u32(code)
}

pub(crate) fn escape_html(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            other => out.push(other),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn create_synthetic_bible(path: &Path, include_books_table: bool) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info (name, value) VALUES
                ('description', 'Reina-Valera 1909 (Sintética)'),
                ('short_name', 'RV1909'),
                ('language', 'es'),
                ('detailed_info', 'Dominio público');

            CREATE TABLE verses (
                book_number INTEGER NOT NULL,
                chapter INTEGER NOT NULL,
                verse INTEGER NOT NULL,
                text TEXT NOT NULL
            );

            INSERT INTO verses (book_number, chapter, verse, text) VALUES
                (10, 1, 1, 'En el principio<S>H7225</S> creó Dios<S>H430</S> los cielos y la tierra.'),
                (10, 1, 2, '<pb/>Y la tierra estaba <t>desordenada y vacía</t><f>[1]</f>.'),
                (10, 2, 1, 'Fueron, pues, acabados los cielos y la tierra.'),
                (500, 3, 16, '<pb/><J>Porque de tal manera amó<S>G25</S> Dios al mundo<f>[a]</f>, <t>que ha dado</t> a su Hijo <a href=''B:490 3:16''>Luc 3:16</a>.</J>'),
                (500, 3, 17, '<J>Porque no envió Dios a su Hijo al mundo para condenar al mundo.</J>');
            "#,
        )
        .unwrap();

        if include_books_table {
            conn.execute_batch(
                r#"
                CREATE TABLE books (
                    book_number INTEGER NOT NULL,
                    short_name TEXT,
                    long_name TEXT
                );
                INSERT INTO books (book_number, short_name, long_name) VALUES
                    (10, 'Gén', 'Génesis'),
                    (500, 'Jn', 'San Juan');
                "#,
            )
            .unwrap();
        }
    }

    fn create_synthetic_commentary(path: &Path) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info (name, value) VALUES
                ('description', 'Comentario Sintético CBA'),
                ('short_name', 'CBA'),
                ('language', 'es');
            CREATE TABLE commentaries (
                book_number INTEGER,
                chapter_number_from INTEGER,
                verse_number_from INTEGER,
                chapter_number_to INTEGER,
                verse_number_to INTEGER,
                marker TEXT,
                text TEXT
            );
            INSERT INTO commentaries VALUES (500, 3, 16, 0, 0, '', '<p>Nota exegética</p>');
            "#,
        )
        .unwrap();
    }

    fn create_synthetic_dictionary(path: &Path) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info (name, value) VALUES
                ('description', 'Diccionario Strong Sintético'),
                ('language', 'es');
            CREATE TABLE dictionary (
                topic TEXT,
                definition TEXT
            );
            INSERT INTO dictionary VALUES ('G25', 'agapao: amar incondicionalmente');
            "#,
        )
        .unwrap();
    }

    #[test]
    fn opens_mybible_strictly_read_only_and_rejects_writes() {
        let dir = tempdir().unwrap();
        let bible_path = dir.path().join("rv1909.SQLite3");
        create_synthetic_bible(&bible_path, true);

        let ro_conn = open_mybible_ro(&bible_path).unwrap();
        let write_attempt = ro_conn.execute(
            "INSERT INTO verses (book_number, chapter, verse, text) VALUES (10, 1, 99, 'fail')",
            [],
        );
        assert!(
            write_attempt.is_err(),
            "Una conexión RO no debe permitir escrituras"
        );
    }

    #[test]
    fn autodetects_bible_commentary_dictionary_and_rejects_invalid_files() {
        let dir = tempdir().unwrap();

        let bible_path = dir.path().join("b.SQLite3");
        create_synthetic_bible(&bible_path, true);
        let conn_b = open_mybible_ro(&bible_path).unwrap();
        assert_eq!(
            detect_mybible_type(&conn_b).unwrap(),
            MyBibleModuleType::Bible
        );

        let comm_path = dir.path().join("c.commentaries.SQLite3");
        create_synthetic_commentary(&comm_path);
        let conn_c = open_mybible_ro(&comm_path).unwrap();
        assert_eq!(
            detect_mybible_type(&conn_c).unwrap(),
            MyBibleModuleType::Commentary
        );

        let dict_path = dir.path().join("d.dictionary.SQLite3");
        create_synthetic_dictionary(&dict_path);
        let conn_d = open_mybible_ro(&dict_path).unwrap();
        assert_eq!(
            detect_mybible_type(&conn_d).unwrap(),
            MyBibleModuleType::Dictionary
        );

        // SQLite válido pero sin tablas MyBible.
        let unknown_sqlite = dir.path().join("unknown.SQLite3");
        {
            let c = Connection::open(&unknown_sqlite).unwrap();
            c.execute("CREATE TABLE arbitrary (id INTEGER)", [])
                .unwrap();
        }
        let conn_u = open_mybible_ro(&unknown_sqlite).unwrap();
        assert!(matches!(
            detect_mybible_type(&conn_u),
            Err(CoreError::InvalidModule(_))
        ));

        // Archivo que ni siquiera es SQLite.
        let not_sqlite = dir.path().join("corrupt.SQLite3");
        fs::write(&not_sqlite, b"esto no es una base de datos sqlite").unwrap();
        let conn_bad = open_mybible_ro(&not_sqlite).unwrap();
        assert!(matches!(
            detect_mybible_type(&conn_bad),
            Err(CoreError::InvalidModule(_))
        ));
    }

    #[test]
    fn cleans_mybible_tags_into_plain_text_and_safe_rich_html() {
        let raw = "<pb/><J>Porque de tal manera amó<S>G25</S> Dios<S>G2316</S> al mundo<f>[1]</f>, <t>que ha dado</t> a su Hijo <a href='B:490 3:16'>Luc 3:16</a>.</J>";
        let cleaned = clean_mybible_text(raw);

        assert_eq!(
            cleaned.plain_text,
            "Porque de tal manera amó Dios al mundo, que ha dado a su Hijo Luc 3:16."
        );
        assert!(cleaned.rich_html.starts_with("<br/><span class=\"jesus\">"));
        assert!(cleaned
            .rich_html
            .contains("<a class=\"strong\" href=\"strong://G25\">G25</a>"));
        assert!(cleaned
            .rich_html
            .contains("<sup class=\"footnote\">[1]</sup>"));
        assert!(cleaned.rich_html.contains("<em>que ha dado</em>"));
        assert!(cleaned
            .rich_html
            .contains("<a href=\"bible://ref/490/3/16\">Luc 3:16</a>"));
        assert!(cleaned.rich_html.ends_with("</span>"));
    }

    #[test]
    fn strips_unsafe_scripts_and_javascript_links_while_closing_malformed_tags() {
        let raw =
            "<J>Texto seguro<script>alert(1)</script> y <a href='javascript:evil()'>enlace</a>";
        let cleaned = clean_mybible_text(raw);

        assert_eq!(cleaned.plain_text, "Texto seguro y enlace");
        assert!(!cleaned.rich_html.contains("<script"));
        assert!(!cleaned.rich_html.contains("alert(1)"));
        assert!(!cleaned.rich_html.contains("javascript:"));
        assert_eq!(
            cleaned.rich_html,
            "<span class=\"jesus\">Texto seguro y enlace</span>"
        );
    }

    #[test]
    fn import_module_copies_hashes_registers_and_supports_get_books_and_get_chapter() {
        let root = tempdir().unwrap();
        let data_dir = root.path().join("data");
        let notes_dir = root.path().join("notes");
        let (state, _, _) = AppState::init(data_dir, notes_dir).unwrap();

        let src_bible = root.path().join("RV1909.SQLite3");
        create_synthetic_bible(&src_bible, true);
        let expected_hash = compute_file_sha256(&src_bible).unwrap();

        let summary = import_module(&state, &src_bible, "bible").unwrap();
        assert_eq!(summary.id, "rv1909");
        assert_eq!(summary.module_type, "bible");
        assert_eq!(summary.title, "Reina-Valera 1909 (Sintética)");
        assert_eq!(summary.short_name, "RV1909");
        assert_eq!(summary.language, "es");
        assert!(!summary.is_indexed);

        // Verificar registro en user_data.sqlite3 (ruta relativa y SHA-256).
        let user_db = state.open_user_db().unwrap();
        let stored = get_module_by_id(&user_db, "rv1909").unwrap().unwrap();
        assert_eq!(stored.file_path, "bibles/rv1909.SQLite3");
        assert_eq!(stored.file_hash, expected_hash);
        assert!(state.modules_dir().join(&stored.file_path).is_file());

        // Importar comentario con "auto" y diccionario.
        let src_comm = root.path().join("CBA.commentaries.SQLite3");
        create_synthetic_commentary(&src_comm);
        let comm_summary = import_module(&state, &src_comm, "auto").unwrap();
        assert_eq!(comm_summary.module_type, "commentary");

        // Rechazar tipo incompatible (diccionario como biblia).
        let src_dict = root.path().join("Strong.dictionary.SQLite3");
        create_synthetic_dictionary(&src_dict);
        let mismatch = import_module(&state, &src_dict, "bible");
        assert!(matches!(mismatch, Err(CoreError::InvalidModule(_))));

        // list_modules filtrado y sin filtro.
        assert_eq!(list_modules(&state, None).unwrap().len(), 2);
        assert_eq!(list_modules(&state, Some("bible")).unwrap().len(), 1);
        assert_eq!(list_modules(&state, Some("commentary")).unwrap().len(), 1);

        // get_books con chapter_count real calculado desde verses.
        let books = get_books(&state, "rv1909").unwrap();
        assert_eq!(books.len(), 2);
        assert_eq!(books[0].book_number, 10);
        assert_eq!(books[0].short_name, "Gén");
        assert_eq!(books[0].long_name, "Génesis");
        assert_eq!(books[0].chapter_count, 2);
        assert_eq!(books[1].book_number, 500);
        assert_eq!(books[1].long_name, "San Juan");
        assert_eq!(books[1].chapter_count, 1);

        // Insertar un subrayado y un favorito en Juan 3:16 para verificar hidratación en get_chapter.
        user_db
            .execute(
                r#"
                INSERT INTO highlights (book_number, chapter, verse, category_id, color_hex, short_note)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                "#,
                params![500, 3, 16, "promesa", "#FACC15", "Versículo clave"],
            )
            .unwrap();
        user_db
            .execute(
                "INSERT INTO favorite_verses (book_number, chapter, verse) VALUES (?1, ?2, ?3)",
                params![500, 3, 16],
            )
            .unwrap();

        let verses = get_chapter(&state, "rv1909", 500, 3).unwrap();
        assert_eq!(verses.len(), 2);

        assert_eq!(verses[0].verse, 16);
        assert_eq!(
            verses[0].plain_text,
            "Porque de tal manera amó Dios al mundo, que ha dado a su Hijo Luc 3:16."
        );
        assert!(verses[0].rich_html.contains("strong://G25"));
        assert!(verses[0].rich_html.contains("bible://ref/490/3/16"));
        assert_eq!(verses[0].highlight_category.as_deref(), Some("promesa"));
        assert_eq!(verses[0].highlight_category_id.as_deref(), Some("promesa"));
        assert_eq!(verses[0].highlight_color.as_deref(), Some("#FACC15"));
        assert!(verses[0].is_favorite);

        assert_eq!(verses[1].verse, 17);
        assert_eq!(verses[1].highlight_category, None);
        assert_eq!(verses[1].highlight_category_id, None);
        assert_eq!(verses[1].highlight_color, None);
        assert!(!verses[1].is_favorite);
    }

    #[test]
    fn get_books_falls_back_to_canonical_spanish_names_when_books_table_is_missing() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let src = root.path().join("SinTablaBooks.SQLite3");
        create_synthetic_bible(&src, false);
        let summary = import_module(&state, &src, "bible").unwrap();

        let books = get_books(&state, &summary.id).unwrap();
        assert_eq!(books.len(), 2);
        assert_eq!(books[0].book_number, 10);
        assert_eq!(books[0].short_name, "Gén");
        assert_eq!(books[0].long_name, "Génesis");
        assert_eq!(books[0].chapter_count, 2);

        assert_eq!(books[1].book_number, 500);
        assert_eq!(books[1].short_name, "Jn");
        assert_eq!(books[1].long_name, "Juan");
        assert_eq!(books[1].chapter_count, 1);
    }

    #[test]
    fn get_books_and_get_chapter_reject_non_bible_or_missing_modules() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let src_comm = root.path().join("CBA.commentaries.SQLite3");
        create_synthetic_commentary(&src_comm);
        let comm = import_module(&state, &src_comm, "commentary").unwrap();

        assert!(matches!(
            get_books(&state, "no_existe"),
            Err(CoreError::ModuleNotFound(_))
        ));
        assert!(matches!(
            get_books(&state, &comm.id),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(matches!(
            get_chapter(&state, &comm.id, 500, 3),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(matches!(
            get_chapter(&state, &comm.id, 0, 1),
            Err(CoreError::InvalidReference(_))
        ));
    }
}
