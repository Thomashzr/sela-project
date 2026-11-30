use std::collections::{HashMap, HashSet};
use std::io::{Cursor, Read};
use std::time::Duration;

use futures_util::StreamExt;
use rusqlite::Connection;
use serde::Deserialize;
use tracing::{debug, warn};
use zip::ZipArchive;

use crate::error::{CoreError, CoreResult};
use crate::registry::downloader::{validate_zip_entry_safety, MAX_ZIP_ENTRIES};
use crate::registry::sources::{
    get_module_source_by_id_in_conn, list_module_sources_in_conn, touch_module_source_synced,
};
use crate::registry::{
    build_http_client, normalize_language, sanitize_module_id, slugify_identifier,
    validate_http_url, validate_module_format, validate_module_type, validate_sha256_hex,
    ModuleSource, RemoteModule,
};
use crate::state::AppState;

/// Límite máximo de tamaño para un archivo JSON/CSV de manifiesto remoto (20 MiB).
const MAX_MANIFEST_BYTES: usize = 20 * 1024 * 1024;
const ZIP_LOCAL_FILE_HEADER_MAGIC: &[u8; 4] = b"PK\x03\x04";
const MAX_AUTHOR_CHARS: usize = 120;

#[derive(Debug, Deserialize)]
struct SelaV1Manifest {
    #[serde(default)]
    #[allow(dead_code)]
    registry_name: Option<String>,
    #[serde(default)]
    version: Option<u32>,
    modules: Vec<SelaV1ModuleEntry>,
}

#[derive(Debug, Deserialize)]
struct SelaV1ModuleEntry {
    id: String,
    #[serde(rename = "type", alias = "module_type")]
    module_type: String,
    short_name: String,
    title: String,
    #[serde(default)]
    author: Option<String>,
    #[serde(default)]
    language: Option<String>,
    format: String,
    #[serde(rename = "url", alias = "download_url")]
    url: String,
    #[serde(default)]
    sha256: Option<String>,
    #[serde(default)]
    size_bytes: Option<u64>,
}

#[derive(Debug, Deserialize)]
struct MyBibleRegistryManifest {
    #[serde(default)]
    hosts: Vec<MyBibleHostEntry>,
    #[serde(default)]
    downloads: Option<Vec<MyBibleDownloadEntry>>,
    #[serde(default)]
    modules: Option<Vec<MyBibleExtraModuleEntry>>,
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum StringOrVec {
    One(String),
    Many(Vec<String>),
}

impl StringOrVec {
    fn as_slice_iter(&self) -> Vec<&str> {
        match self {
            Self::One(s) => vec![s.as_str()],
            Self::Many(list) => list.iter().map(String::as_str).collect(),
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum MyBibleHostEntry {
    Object {
        #[serde(default)]
        alias: Option<String>,
        path: String,
        #[serde(default)]
        priority: Option<i32>,
    },
    PlainUrl(String),
}

#[derive(Debug, Clone)]
struct NormalizedHost {
    alias: Option<String>,
    path: String,
    priority: i32,
}

#[derive(Debug, Deserialize)]
struct MyBibleDownloadEntry {
    #[serde(default)]
    abr: Option<String>,
    #[serde(default)]
    des: Option<String>,
    #[serde(default)]
    lng: Option<String>,
    #[serde(default)]
    fil: Option<String>,
    #[serde(default)]
    url: Option<StringOrVec>,
    #[serde(default)]
    urls: Vec<String>,
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    siz: Option<serde_json::Value>,
    #[serde(default)]
    size: Option<serde_json::Value>,
    #[serde(default)]
    size_bytes: Option<serde_json::Value>,
    #[serde(default)]
    sha256: Option<String>,
    #[serde(default)]
    aut: Option<String>,
    #[serde(default)]
    author: Option<String>,
    #[serde(default)]
    hid: Option<bool>,
}

/// Entrada de MyBible Extra Module Registry (`*.registry.json` v5.5+, ej. TKJU, Pearl Bible).
#[derive(Debug, Deserialize)]
struct MyBibleExtraModuleEntry {
    #[serde(default, alias = "url")]
    download_url: Option<String>,
    #[serde(default, alias = "fil")]
    file_name: Option<String>,
    #[serde(default, alias = "language", alias = "lng")]
    language_code: Option<String>,
    #[serde(default, alias = "title", alias = "des")]
    description: Option<String>,
    #[serde(default, alias = "abr", alias = "short_name")]
    abbreviation: Option<String>,
    #[serde(default, alias = "aut")]
    author: Option<String>,
    #[serde(default)]
    size: Option<serde_json::Value>,
    #[serde(default)]
    size_bytes: Option<serde_json::Value>,
    #[serde(default)]
    siz: Option<serde_json::Value>,
    #[serde(default)]
    sha256: Option<String>,
    #[serde(default)]
    #[allow(dead_code)]
    update_date: Option<String>,
    #[serde(default)]
    #[allow(dead_code)]
    update_info: Option<String>,
}

/// Parsea un manifiesto JSON en formato `sela_v1` validando tipos, formatos y URLs (`http`/`https`).
pub fn parse_sela_v1_manifest(source_id: &str, json_str: &str) -> CoreResult<Vec<RemoteModule>> {
    let clean_json = strip_utf8_bom(json_str);
    let manifest: SelaV1Manifest = serde_json::from_str(clean_json).map_err(|err| {
        CoreError::InvalidInput(format!("Manifiesto sela_v1 inválido (JSON): {err}"))
    })?;

    if let Some(version) = manifest.version {
        if version != 1 {
            return Err(CoreError::InvalidInput(format!(
                "Versión de manifiesto sela_v1 no soportada: {version}"
            )));
        }
    }

    let mut result = Vec::with_capacity(manifest.modules.len());
    for (idx, entry) in manifest.modules.into_iter().enumerate() {
        let id = sanitize_module_id(&entry.id).map_err(|err| {
            CoreError::InvalidInput(format!("Módulo #{idx} con id inválido: {err}"))
        })?;
        let module_type = validate_module_type(&entry.module_type).map_err(|err| {
            CoreError::InvalidInput(format!("Módulo '{id}' con tipo inválido: {err}"))
        })?;
        let format = validate_module_format(&entry.format).map_err(|err| {
            CoreError::InvalidInput(format!("Módulo '{id}' con formato inválido: {err}"))
        })?;
        let download_url = validate_http_url(&entry.url).map_err(|err| {
            CoreError::InvalidInput(format!("Módulo '{id}' con URL inválida: {err}"))
        })?;

        let short_name = entry.short_name.trim().to_string();
        if short_name.is_empty() {
            return Err(CoreError::InvalidInput(format!(
                "Módulo '{id}' requiere 'short_name' no vacío"
            )));
        }

        let title = entry.title.trim().to_string();
        if title.is_empty() {
            return Err(CoreError::InvalidInput(format!(
                "Módulo '{id}' requiere 'title' no vacío"
            )));
        }

        let author = entry
            .author
            .map(|a| a.trim().to_string())
            .filter(|a| !a.is_empty());
        let language = normalize_language(entry.language.as_deref());
        let sha256 = match entry.sha256 {
            Some(raw) => Some(validate_sha256_hex(&raw).map_err(|()| {
                CoreError::InvalidInput(format!(
                    "Módulo '{id}' con 'sha256' inválido (se requieren 64 caracteres hexadecimales)"
                ))
            })?),
            None => None,
        };

        result.push(RemoteModule {
            id,
            source_id: source_id.to_string(),
            module_type,
            short_name,
            title,
            author,
            language,
            format,
            download_url,
            sha256,
            size_bytes: entry.size_bytes,
            is_installed: false,
        });
    }

    Ok(result)
}

/// Parsea un manifiesto comunitario compatible con MyBible (`*.registry.json` o `registry.json`).
///
/// Soporta ambos formatos reales de MyBible:
/// 1. MyBible Extra Module Registry (`modules` con `download_url`, `file_name`, `language_code`, `description`).
/// 2. MyBible Core Registry (`hosts` + `downloads`, con `url` como string o arreglo `Vec<String>` y `urls`).
///
/// Infiere el tipo de módulo por sufijo de archivo, omite tipos auxiliares no soportados
/// (`.devotions`, `.crossreferences`, `.subheadings`, `.plan`, `.tts`, `.bundle`) y descarta URLs no http/https.
pub fn parse_mybible_registry_manifest(
    source_id: &str,
    json_str: &str,
) -> CoreResult<Vec<RemoteModule>> {
    let clean_json = strip_utf8_bom(json_str);
    let manifest: MyBibleRegistryManifest = serde_json::from_str(clean_json).map_err(|err| {
        CoreError::InvalidInput(format!(
            "Manifiesto mybible_registry inválido (JSON): {err}"
        ))
    })?;

    if manifest.downloads.is_none() && manifest.modules.is_none() {
        return Err(CoreError::InvalidInput(
            "Manifiesto mybible_registry inválido: debe incluir 'downloads' o 'modules'".to_string(),
        ));
    }

    let mut hosts: Vec<NormalizedHost> = manifest
        .hosts
        .into_iter()
        .filter_map(|entry| match entry {
            MyBibleHostEntry::Object {
                alias,
                path,
                priority,
            } => {
                let clean_path = path.trim().to_string();
                if clean_path.is_empty() {
                    return None;
                }
                Some(NormalizedHost {
                    alias: alias.map(|a| a.trim().to_string()).filter(|a| !a.is_empty()),
                    path: clean_path,
                    priority: priority.unwrap_or(0),
                })
            }
            MyBibleHostEntry::PlainUrl(url) => {
                let clean_path = url.trim().to_string();
                if clean_path.is_empty() {
                    return None;
                }
                Some(NormalizedHost {
                    alias: None,
                    path: clean_path,
                    priority: 0,
                })
            }
        })
        .collect();

    hosts.sort_by_key(|h| std::cmp::Reverse(h.priority));

    let host_by_alias: HashMap<String, String> = hosts
        .iter()
        .filter_map(|h| h.alias.as_ref().map(|a| (a.clone(), h.path.clone())))
        .collect();

    let mut used_ids: HashSet<String> = HashSet::new();
    let mut modules = Vec::new();

    // 1. Formato MyBible Core Registry (`downloads`).
    for entry in manifest.downloads.unwrap_or_default() {
        if entry.hid == Some(true) {
            continue;
        }

        let Some(download_url) = resolve_mybible_entry_url(&entry, &hosts, &host_by_alias) else {
            warn!(
                source_id,
                abr = ?entry.abr,
                fil = ?entry.fil,
                "Entrada de mybible_registry omitida por no tener una URL http/https válida"
            );
            continue;
        };

        let fil_ref = entry.fil.as_deref().map(str::trim).unwrap_or("");
        let Some(module_type) = infer_mybible_module_type(fil_ref, &download_url) else {
            debug!(
                source_id,
                fil = fil_ref,
                url = %download_url,
                "Entrada auxiliar de mybible_registry omitida (tipo no soportado)"
            );
            continue;
        };

        let short_name = entry
            .abr
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| derive_short_name_from_fil(fil_ref, &download_url));

        let title = entry
            .des
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| short_name.clone());

        let language = normalize_iso_language(entry.lng.as_deref());
        let author = entry
            .aut
            .or(entry.author)
            .map(|a| a.trim().to_string())
            .filter(|a| !a.is_empty());

        let format = infer_mybible_download_format(fil_ref, &download_url);
        let size_bytes = entry
            .size_bytes
            .as_ref()
            .and_then(parse_size_value)
            .or_else(|| entry.size.as_ref().and_then(parse_size_value))
            .or_else(|| entry.siz.as_ref().and_then(parse_size_value));
        let sha256 = match entry.sha256 {
            Some(raw) => Some(validate_sha256_hex(&raw).map_err(|()| {
                CoreError::InvalidInput(format!(
                    "Módulo '{short_name}' con 'sha256' inválido (se requieren 64 caracteres hexadecimales)"
                ))
            })?),
            None => None,
        };

        let base_id_seed = if !short_name.is_empty() {
            short_name.as_str()
        } else {
            fil_ref
        };
        let mut base_slug = slugify_identifier(base_id_seed);
        if base_slug.is_empty() {
            base_slug = "mybible_mod".to_string();
        }
        let id = ensure_unique_manifest_id(&mut used_ids, &base_slug);

        modules.push(RemoteModule {
            id,
            source_id: source_id.to_string(),
            module_type: module_type.to_string(),
            short_name,
            title,
            author,
            language,
            format: format.to_string(),
            download_url,
            sha256,
            size_bytes,
            is_installed: false,
        });
    }

    // 2. Formato MyBible Extra Module Registry (`modules` v5.5+).
    for entry in manifest.modules.unwrap_or_default() {
        let Some(raw_url) = entry
            .download_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            warn!(
                source_id,
                file_name = ?entry.file_name,
                "Entrada 'modules' de mybible_registry omitida por faltar download_url"
            );
            continue;
        };

        let expanded_url = expand_host_alias(raw_url, &host_by_alias);
        let Ok(download_url) = validate_http_url(&expanded_url) else {
            warn!(
                source_id,
                raw_url,
                "Entrada 'modules' de mybible_registry omitida por URL http/https inválida"
            );
            continue;
        };

        let file_name = entry.file_name.as_deref().map(str::trim).unwrap_or("");
        let Some(module_type) = infer_mybible_module_type(file_name, &download_url) else {
            debug!(
                source_id,
                file_name,
                url = %download_url,
                "Entrada auxiliar 'modules' de mybible_registry omitida (tipo no soportado)"
            );
            continue;
        };

        let short_name = entry
            .abbreviation
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| derive_short_name_from_fil(file_name, &download_url));

        let title = entry
            .description
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| short_name.clone());

        let language = normalize_iso_language(entry.language_code.as_deref());
        let author = entry
            .author
            .map(|a| a.trim().to_string())
            .filter(|a| !a.is_empty());

        let format = infer_mybible_download_format(file_name, &download_url);
        let size_bytes = entry
            .size_bytes
            .as_ref()
            .and_then(parse_size_value)
            .or_else(|| entry.size.as_ref().and_then(parse_size_value))
            .or_else(|| entry.siz.as_ref().and_then(parse_size_value));
        let sha256 = match entry.sha256 {
            Some(raw) if !raw.trim().is_empty() => Some(validate_sha256_hex(&raw).map_err(|()| {
                CoreError::InvalidInput(format!(
                    "Módulo '{short_name}' con 'sha256' inválido (se requieren 64 caracteres hexadecimales)"
                ))
            })?),
            _ => None,
        };

        let base_id_seed = if !short_name.is_empty() {
            short_name.as_str()
        } else {
            file_name
        };
        let mut base_slug = slugify_identifier(base_id_seed);
        if base_slug.is_empty() {
            base_slug = "mybible_mod".to_string();
        }
        let id = ensure_unique_manifest_id(&mut used_ids, &base_slug);

        modules.push(RemoteModule {
            id,
            source_id: source_id.to_string(),
            module_type: module_type.to_string(),
            short_name,
            title,
            author,
            language,
            format: format.to_string(),
            download_url,
            sha256,
            size_bytes,
            is_installed: false,
        });
    }

    Ok(modules)
}

/// Parsea el catálogo CSV oficial de eBible.org (`translations.csv`) en modo estricto.
///
/// Filtra exclusivamente traducciones abiertas/redistribuibles y descargables (`Redistributable=True`,
/// `downloadable=True`, `OTbooks + NTbooks > 0`), normaliza códigos ISO-639-3 a ISO-639-1 y genera
/// módulos de formato `ebible_vpl_zip`.
pub fn parse_ebible_catalog_csv(source_id: &str, csv_str: &str) -> CoreResult<Vec<RemoteModule>> {
    let clean_csv = strip_utf8_bom(csv_str);
    let records = parse_csv_records(clean_csv);
    let Some(header_row) = records.first() else {
        return Err(CoreError::InvalidInput(
            "El catálogo eBible.org (CSV) está vacío".to_string(),
        ));
    };

    let mut col_idx: HashMap<String, usize> = HashMap::new();
    for (idx, col) in header_row.iter().enumerate() {
        let key = col.trim().to_ascii_lowercase();
        if !key.is_empty() {
            col_idx.insert(key, idx);
        }
    }

    let Some(&idx_translation_id) = col_idx.get("translationid") else {
        return Err(CoreError::InvalidInput(
            "El CSV de eBible.org no contiene la columna requerida 'translationId'".to_string(),
        ));
    };
    let Some(&idx_language_code) = col_idx.get("languagecode") else {
        return Err(CoreError::InvalidInput(
            "El CSV de eBible.org no contiene la columna requerida 'languageCode'".to_string(),
        ));
    };
    let Some(&idx_redistributable) = col_idx.get("redistributable") else {
        return Err(CoreError::InvalidInput(
            "El CSV de eBible.org no contiene la columna requerida 'Redistributable'".to_string(),
        ));
    };
    let Some(&idx_downloadable) = col_idx.get("downloadable") else {
        return Err(CoreError::InvalidInput(
            "El CSV de eBible.org no contiene la columna requerida 'downloadable'".to_string(),
        ));
    };

    let idx_title = col_idx.get("title").copied();
    let idx_short_title = col_idx.get("shorttitle").copied();
    let idx_description = col_idx.get("description").copied();
    let idx_copyright = col_idx.get("copyright").copied();
    let idx_ot_books = col_idx.get("otbooks").copied();
    let idx_nt_books = col_idx.get("ntbooks").copied();

    let mut used_ids: HashSet<String> = HashSet::new();
    let mut modules = Vec::new();

    for row in records.iter().skip(1) {
        let redistributable = cell_at(row, idx_redistributable);
        if !redistributable.eq_ignore_ascii_case("true") {
            continue;
        }

        let downloadable = cell_at(row, idx_downloadable);
        if !downloadable.eq_ignore_ascii_case("true") {
            continue;
        }

        let ot_books: u32 = idx_ot_books
            .and_then(|i| cell_at(row, i).parse::<u32>().ok())
            .unwrap_or(0);
        let nt_books: u32 = idx_nt_books
            .and_then(|i| cell_at(row, i).parse::<u32>().ok())
            .unwrap_or(0);
        if ot_books.saturating_add(nt_books) == 0 {
            continue;
        }

        let translation_id = cell_at(row, idx_translation_id);
        if !is_safe_translation_id(translation_id) {
            continue;
        }

        let language = normalize_iso_language(Some(cell_at(row, idx_language_code)));
        let title_raw = idx_title.map(|i| cell_at(row, i)).unwrap_or("");
        let short_title_raw = idx_short_title.map(|i| cell_at(row, i)).unwrap_or("");
        let description_raw = idx_description.map(|i| cell_at(row, i)).unwrap_or("");

        let title = if !title_raw.is_empty() {
            title_raw.to_string()
        } else if !short_title_raw.is_empty() {
            short_title_raw.to_string()
        } else if !description_raw.is_empty() {
            description_raw.to_string()
        } else {
            translation_id.to_string()
        };

        let author = idx_copyright
            .map(|i| cell_at(row, i))
            .filter(|s| !s.is_empty())
            .map(format_ebible_author);

        let slug = slugify_identifier(translation_id);
        let base_id = if slug.is_empty() {
            "ebible_mod".to_string()
        } else {
            format!("ebible_{slug}")
        };
        let id = ensure_unique_manifest_id(&mut used_ids, &base_id);

        modules.push(RemoteModule {
            id,
            source_id: source_id.to_string(),
            module_type: "bible".to_string(),
            short_name: translation_id.to_string(),
            title,
            author,
            language,
            format: "ebible_vpl_zip".to_string(),
            download_url: format!("https://ebible.org/Scriptures/{translation_id}_vpl.zip"),
            sha256: None,
            size_bytes: None,
            is_installed: false,
        });
    }

    Ok(modules)
}

/// Despacha el parseo del manifiesto según `source_format` (`sela_v1`, `mybible_registry` o `ebible_catalog`).
pub fn parse_manifest(
    source_id: &str,
    source_format: &str,
    raw_content: &str,
) -> CoreResult<Vec<RemoteModule>> {
    match source_format.trim().to_ascii_lowercase().as_str() {
        "sela_v1" => parse_sela_v1_manifest(source_id, raw_content),
        "mybible_registry" => parse_mybible_registry_manifest(source_id, raw_content),
        "ebible_catalog" => parse_ebible_catalog_csv(source_id, raw_content),
        other => Err(CoreError::InvalidInput(format!(
            "Formato de manifiesto no soportado: '{other}'"
        ))),
    }
}

/// Hidrata el campo `is_installed` de un catálogo remoto consultando la tabla `modules`.
///
/// Marca como instalado si coincide `id` o si `sha256` coincide con `modules.file_hash`.
pub fn hydrate_installed_flags(conn: &Connection, modules: &mut [RemoteModule]) -> CoreResult<()> {
    let mut stmt = conn.prepare("SELECT id, file_hash FROM modules")?;
    let rows = stmt.query_map([], |row| {
        let id: String = row.get(0)?;
        let hash: String = row.get(1)?;
        Ok((id, hash))
    })?;

    let mut installed_ids: HashSet<String> = HashSet::new();
    let mut installed_hashes: HashSet<String> = HashSet::new();

    for row in rows {
        let (id, hash) = row?;
        installed_ids.insert(id);
        let norm_hash = hash.trim().to_ascii_lowercase();
        if !norm_hash.is_empty() {
            installed_hashes.insert(norm_hash);
        }
    }

    for module in modules {
        let matches_id = installed_ids.contains(&module.id);
        let matches_hash = module
            .sha256
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .is_some_and(|h| installed_hashes.contains(&h.to_ascii_lowercase()));

        module.is_installed = matches_id || matches_hash;
    }

    Ok(())
}

/// Descarga y parsea el catálogo remoto de uno o todos los repositorios habilitados.
///
/// Actualiza `last_synced_at` en `module_sources` e hidrata `is_installed` contra `modules`.
pub async fn fetch_remote_catalog(
    state: &AppState,
    source_id: Option<&str>,
) -> CoreResult<Vec<RemoteModule>> {
    let requested_id = match source_id {
        Some(raw) => {
            let trimmed = raw.trim();
            if trimmed.is_empty() {
                return Err(CoreError::InvalidInput(
                    "El identificador de repositorio no puede estar vacío".to_string(),
                ));
            }
            Some(trimmed.to_string())
        }
        None => None,
    };

    let state_for_read = state.clone();
    let requested_id_for_read = requested_id.clone();
    let target_sources: Vec<ModuleSource> =
        tokio::task::spawn_blocking(move || -> CoreResult<Vec<ModuleSource>> {
            let conn = state_for_read.open_user_db()?;
            if let Some(ref sid) = requested_id_for_read {
                let source = get_module_source_by_id_in_conn(&conn, sid)?.ok_or_else(|| {
                    CoreError::ModuleNotFound(format!("Repositorio no encontrado: '{sid}'"))
                })?;
                Ok(vec![source])
            } else {
                let all = list_module_sources_in_conn(&conn)?;
                Ok(all.into_iter().filter(|s| s.enabled).collect())
            }
        })
        .await
        .map_err(|err| CoreError::Network(format!("Error interno al leer repositorios: {err}")))??;

    if target_sources.is_empty() {
        return Ok(Vec::new());
    }

    let client = build_http_client(Duration::from_secs(15), Some(Duration::from_secs(60)), None)?;
    let single_source_mode = requested_id.is_some() || target_sources.len() == 1;

    let mut all_modules: Vec<RemoteModule> = Vec::new();
    let mut synced_source_ids: Vec<String> = Vec::new();
    let mut first_error: Option<CoreError> = None;

    for source in target_sources {
        match fetch_and_parse_single_source(&client, &source).await {
            Ok(mut parsed_modules) => {
                debug!(
                    source_id = %source.id,
                    count = parsed_modules.len(),
                    "Catálogo remoto sincronizado"
                );
                synced_source_ids.push(source.id);
                all_modules.append(&mut parsed_modules);
            }
            Err(err) => {
                if single_source_mode {
                    return Err(err);
                }
                warn!(
                    source_id = %source.id,
                    url = %source.url,
                    error = %err,
                    "Error al sincronizar uno de los repositorios; continuando con los restantes"
                );
                if first_error.is_none() {
                    first_error = Some(err);
                }
            }
        }
    }

    if synced_source_ids.is_empty() {
        if let Some(err) = first_error {
            return Err(err);
        }
    }

    let state_for_write = state.clone();
    let mut all_modules = tokio::task::spawn_blocking(move || -> CoreResult<Vec<RemoteModule>> {
        let conn = state_for_write.open_user_db()?;
        for sid in &synced_source_ids {
            touch_module_source_synced(&conn, sid)?;
        }
        hydrate_installed_flags(&conn, &mut all_modules)?;
        Ok(all_modules)
    })
    .await
    .map_err(|err| {
        CoreError::Network(format!(
            "Error interno al actualizar estado de catálogo: {err}"
        ))
    })??;

    sort_catalog_modules(&mut all_modules);

    Ok(all_modules)
}

async fn fetch_and_parse_single_source(
    client: &reqwest::Client,
    source: &ModuleSource,
) -> CoreResult<Vec<RemoteModule>> {
    let valid_url = validate_http_url(&source.url)?;
    let response = client
        .get(&valid_url)
        .send()
        .await
        .map_err(|err| CoreError::Network(format!("Error al conectar con '{valid_url}': {err}")))?;

    let status = response.status();
    if !status.is_success() {
        return Err(CoreError::Network(format!(
            "El repositorio '{valid_url}' respondió con estado HTTP {status}"
        )));
    }

    let mut body_bytes: Vec<u8> = Vec::new();
    let mut stream = response.bytes_stream();
    while let Some(chunk_res) = stream.next().await {
        let chunk = chunk_res.map_err(|err| {
            CoreError::Network(format!("Error al leer respuesta de '{valid_url}': {err}"))
        })?;
        if body_bytes.len().saturating_add(chunk.len()) > MAX_MANIFEST_BYTES {
            return Err(CoreError::Network(format!(
                "El manifiesto de '{valid_url}' excede el límite máximo de {} bytes",
                MAX_MANIFEST_BYTES
            )));
        }
        body_bytes.extend_from_slice(&chunk);
    }

    let source_id = source.id.clone();
    let source_format = source.source_format.clone();
    let url_label = valid_url.clone();
    tokio::task::spawn_blocking(move || {
        let body_text = decode_manifest_bytes(&body_bytes, &source_format, &url_label)?;
        parse_manifest(&source_id, &source_format, &body_text)
    })
    .await
    .map_err(|err| CoreError::InvalidInput(format!("Error interno al parsear manifiesto: {err}")))?
}

fn decode_manifest_bytes(
    raw_bytes: &[u8],
    source_format: &str,
    url_label: &str,
) -> CoreResult<String> {
    let payload_bytes = if raw_bytes.starts_with(ZIP_LOCAL_FILE_HEADER_MAGIC) {
        extract_manifest_from_zip_bytes(raw_bytes, source_format, url_label)?
    } else {
        raw_bytes.to_vec()
    };

    let text = String::from_utf8(payload_bytes).map_err(|err| {
        CoreError::InvalidInput(format!(
            "El manifiesto de '{url_label}' no es UTF-8 válido: {err}"
        ))
    })?;

    Ok(strip_utf8_bom(&text).to_string())
}

fn extract_manifest_from_zip_bytes(
    zip_bytes: &[u8],
    source_format: &str,
    url_label: &str,
) -> CoreResult<Vec<u8>> {
    let mut archive = ZipArchive::new(Cursor::new(zip_bytes)).map_err(|err| {
        CoreError::InvalidInput(format!(
            "El manifiesto ZIP de '{url_label}' es inválido: {err}"
        ))
    })?;

    if archive.len() > MAX_ZIP_ENTRIES {
        return Err(CoreError::InvalidInput(format!(
            "El manifiesto ZIP de '{url_label}' contiene demasiadas entradas ({} > {})",
            archive.len(),
            MAX_ZIP_ENTRIES
        )));
    }

    let prefer_csv = source_format.trim().eq_ignore_ascii_case("ebible_catalog");
    let mut preferred_candidate: Option<(usize, String)> = None;
    let mut fallback_candidate: Option<(usize, String)> = None;

    // Pasada 1: auditar TODAS las entradas contra Zip Slip, symlinks y tamaño máximo.
    for idx in 0..archive.len() {
        let entry = archive.by_index(idx).map_err(|err| {
            CoreError::InvalidInput(format!(
                "No se pudo leer la entrada ZIP #{idx} del manifiesto '{url_label}': {err}"
            ))
        })?;

        let raw_name = entry.name().map_err(|err| {
            CoreError::InvalidModule(format!(
                "Entrada ZIP #{idx} con nombre inválido en el manifiesto '{url_label}': {err}"
            ))
        })?;
        validate_zip_entry_safety(&entry, raw_name.as_ref())?;

        if !entry.is_file() {
            continue;
        }

        let enclosed = entry.enclosed_name().ok_or_else(|| {
            CoreError::InvalidModule(format!(
                "Entrada ZIP insegura detectada (Zip Slip): '{raw_name}'"
            ))
        })?;

        let Some(file_name) = enclosed.file_name().and_then(|n| n.to_str()) else {
            continue;
        };

        let lower = file_name.to_ascii_lowercase();
        let is_json = lower.ends_with(".json");
        let is_csv = lower.ends_with(".csv");
        if !is_json && !is_csv {
            continue;
        }

        if entry.size() > MAX_MANIFEST_BYTES as u64 {
            return Err(CoreError::InvalidInput(format!(
                "La entrada '{file_name}' del manifiesto ZIP excede el límite máximo ({MAX_MANIFEST_BYTES} bytes)"
            )));
        }

        let matches_preferred = (prefer_csv && is_csv) || (!prefer_csv && is_json);
        if matches_preferred && preferred_candidate.is_none() {
            preferred_candidate = Some((idx, file_name.to_string()));
        } else if fallback_candidate.is_none() {
            fallback_candidate = Some((idx, file_name.to_string()));
        }
    }

    let Some((target_idx, target_name)) = preferred_candidate.or(fallback_candidate) else {
        return Err(CoreError::InvalidInput(format!(
            "El manifiesto ZIP de '{url_label}' no contiene ningún archivo .json ni .csv válido"
        )));
    };

    // Pasada 2: leer entrada acotada con Read::take (anti zip-bomb).
    let mut entry = archive.by_index(target_idx).map_err(|err| {
        CoreError::InvalidInput(format!(
            "No se pudo abrir la entrada '{target_name}' del manifiesto ZIP: {err}"
        ))
    })?;

    let mut out = Vec::new();
    let max_plus_one = (MAX_MANIFEST_BYTES as u64).saturating_add(1);
    (&mut entry).take(max_plus_one).read_to_end(&mut out)?;

    if out.len() > MAX_MANIFEST_BYTES {
        return Err(CoreError::InvalidInput(format!(
            "La entrada descomprimida '{target_name}' del manifiesto ZIP excede el límite máximo ({MAX_MANIFEST_BYTES} bytes)"
        )));
    }
    if out.is_empty() {
        return Err(CoreError::InvalidInput(format!(
            "La entrada '{target_name}' del manifiesto ZIP está vacía"
        )));
    }

    Ok(out)
}

fn resolve_mybible_entry_url(
    entry: &MyBibleDownloadEntry,
    hosts: &[NormalizedHost],
    host_by_alias: &HashMap<String, String>,
) -> Option<String> {
    let explicit_url_candidates: Vec<&str> = entry
        .url
        .as_ref()
        .map(StringOrVec::as_slice_iter)
        .unwrap_or_default()
        .into_iter()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();
    let has_explicit_url = !explicit_url_candidates.is_empty();
    let has_explicit_urls = entry.urls.iter().any(|u| !u.trim().is_empty());

    // 1. Campo directo `url` (string o arreglo de strings con `{alias}`).
    for raw_url in explicit_url_candidates {
        let expanded = expand_host_alias(raw_url, host_by_alias);
        if let Ok(valid) = validate_http_url(&expanded) {
            return Some(valid);
        }
    }

    // 2. Arreglo `urls` (estándar MyBible con `{alias}` o URLs directas).
    for raw_url in &entry.urls {
        let trimmed = raw_url.trim();
        if trimmed.is_empty() {
            continue;
        }
        let expanded = expand_host_alias(trimmed, host_by_alias);
        if let Ok(valid) = validate_http_url(&expanded) {
            return Some(valid);
        }
    }

    // Si la entrada declaró explícitamente `url` o `urls` y ninguna fue http/https válida,
    // no debemos ignorar esa declaración cayendo en `hosts` + `fil`.
    if has_explicit_url || has_explicit_urls {
        return None;
    }

    // 3. Resolución vía `hosts` + `path` (o `fil`).
    let target = entry
        .path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| entry.fil.as_deref().map(str::trim).filter(|s| !s.is_empty()))?;

    // Si `path` ya es una URL absoluta http/https.
    if let Ok(valid) = validate_http_url(target) {
        return Some(valid);
    }

    for host in hosts {
        let candidate = apply_host_template(&host.path, target);
        if let Ok(valid) = validate_http_url(&candidate) {
            return Some(valid);
        }
    }

    None
}

fn expand_host_alias(raw: &str, host_by_alias: &HashMap<String, String>) -> String {
    if let Some(rest) = raw.strip_prefix('{') {
        if let Some(end_brace) = rest.find('}') {
            let alias = &rest[..end_brace];
            let remainder = &rest[end_brace + 1..];
            if let Some(host_template) = host_by_alias.get(alias) {
                let target = remainder.trim_start_matches('/');
                return apply_host_template(host_template, target);
            }
        }
    }
    raw.to_string()
}

fn apply_host_template(template: &str, target: &str) -> String {
    let clean_target = target.trim_start_matches('/');
    if template.contains("{file_name}") {
        template.replace("{file_name}", clean_target)
    } else if template.contains("{fil}") {
        template.replace("{fil}", clean_target)
    } else if template.contains("%s") {
        template.replacen("%s", clean_target, 1)
    } else if template.ends_with('/') {
        format!("{template}{clean_target}")
    } else {
        format!("{template}/{clean_target}")
    }
}

fn infer_mybible_module_type(fil: &str, download_url: &str) -> Option<&'static str> {
    let candidate = if !fil.is_empty() {
        fil
    } else {
        url_path_without_query(download_url)
    };

    let lower = candidate.trim().to_ascii_lowercase();
    let without_zip = lower.strip_suffix(".zip").unwrap_or(&lower);
    let without_sqlite = without_zip.strip_suffix(".sqlite3").unwrap_or(without_zip);

    if without_zip.ends_with(".commentaries.sqlite3")
        || without_zip.ends_with(".commentary.sqlite3")
        || without_zip.ends_with(".commentaries")
        || without_zip.ends_with(".commentary")
    {
        Some("commentary")
    } else if without_zip.ends_with(".dictionary.sqlite3")
        || without_zip.ends_with(".dictionaries.sqlite3")
        || without_zip.ends_with(".dictionary")
        || without_zip.ends_with(".dictionaries")
    {
        Some("dictionary")
    } else if without_sqlite.ends_with(".devotions")
        || without_sqlite.ends_with(".devotion")
        || without_sqlite.ends_with(".crossreferences")
        || without_sqlite.ends_with(".crossreference")
        || without_sqlite.ends_with(".subheadings")
        || without_sqlite.ends_with(".subheading")
        || without_sqlite.ends_with(".plan")
        || without_sqlite.ends_with(".readingplan")
        || without_sqlite.ends_with(".tts")
        || without_sqlite.ends_with(".bundle")
    {
        None
    } else {
        Some("bible")
    }
}

fn strip_utf8_bom(input: &str) -> &str {
    input.strip_prefix('\u{feff}').unwrap_or(input)
}

fn sort_catalog_modules(modules: &mut [RemoteModule]) {
    modules.sort_by(|a, b| {
        language_sort_priority(&a.language)
            .cmp(&language_sort_priority(&b.language))
            .then_with(|| a.title.to_lowercase().cmp(&b.title.to_lowercase()))
    });
}

fn language_sort_priority(language: &str) -> u8 {
    match language.trim().to_ascii_lowercase().as_str() {
        "es" => 0,
        "en" => 1,
        _ => 2,
    }
}

fn normalize_iso_language(raw: Option<&str>) -> String {
    let base = normalize_language(raw);
    match base.as_str() {
        "spa" => "es".to_string(),
        "eng" => "en".to_string(),
        "por" => "pt".to_string(),
        "fra" => "fr".to_string(),
        "deu" => "de".to_string(),
        "ita" => "it".to_string(),
        "rus" => "ru".to_string(),
        "grc" | "ell" => "el".to_string(),
        "heb" | "hbo" => "he".to_string(),
        "zho" | "cmn" => "zh".to_string(),
        "kor" => "ko".to_string(),
        "jpn" => "ja".to_string(),
        "ara" => "ar".to_string(),
        "hin" => "hi".to_string(),
        "ukr" => "uk".to_string(),
        "pol" => "pl".to_string(),
        "ron" => "ro".to_string(),
        "nld" => "nl".to_string(),
        "swe" => "sv".to_string(),
        "ces" => "cs".to_string(),
        "hun" => "hu".to_string(),
        "tur" => "tr".to_string(),
        "ind" => "id".to_string(),
        "tgl" => "tl".to_string(),
        "swa" => "sw".to_string(),
        _ => base,
    }
}

fn is_safe_translation_id(raw: &str) -> bool {
    !raw.is_empty()
        && raw
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn cell_at(row: &[String], idx: usize) -> &str {
    row.get(idx).map(|s| s.trim()).unwrap_or("")
}

fn format_ebible_author(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.to_ascii_lowercase().contains("public domain") {
        return "Dominio público".to_string();
    }
    let char_count = trimmed.chars().count();
    if char_count <= MAX_AUTHOR_CHARS {
        trimmed.to_string()
    } else {
        let prefix: String = trimmed.chars().take(MAX_AUTHOR_CHARS - 3).collect();
        format!("{}...", prefix.trim_end())
    }
}

/// Parser CSV compatible con RFC-4180 (comillas dobles, `""`, comas/saltos dentro de comillas, CRLF/LF).
fn parse_csv_records(input: &str) -> Vec<Vec<String>> {
    let mut records: Vec<Vec<String>> = Vec::new();
    let mut current_row: Vec<String> = Vec::new();
    let mut current_field = String::new();
    let mut in_quotes = false;
    let mut chars = input.chars().peekable();

    while let Some(ch) = chars.next() {
        if in_quotes {
            if ch == '"' {
                if chars.peek() == Some(&'"') {
                    chars.next();
                    current_field.push('"');
                } else {
                    in_quotes = false;
                }
            } else {
                current_field.push(ch);
            }
        } else {
            match ch {
                '"' if current_field.is_empty() => {
                    in_quotes = true;
                }
                ',' => {
                    current_row.push(std::mem::take(&mut current_field));
                }
                '\r' => {
                    if chars.peek() == Some(&'\n') {
                        chars.next();
                    }
                    current_row.push(std::mem::take(&mut current_field));
                    if !(current_row.len() == 1 && current_row[0].trim().is_empty()) {
                        records.push(std::mem::take(&mut current_row));
                    } else {
                        current_row.clear();
                    }
                }
                '\n' => {
                    current_row.push(std::mem::take(&mut current_field));
                    if !(current_row.len() == 1 && current_row[0].trim().is_empty()) {
                        records.push(std::mem::take(&mut current_row));
                    } else {
                        current_row.clear();
                    }
                }
                other => {
                    current_field.push(other);
                }
            }
        }
    }

    if !current_field.is_empty() || !current_row.is_empty() {
        current_row.push(current_field);
        if !(current_row.len() == 1 && current_row[0].trim().is_empty()) {
            records.push(current_row);
        }
    }

    records
}

fn infer_mybible_download_format(fil: &str, download_url: &str) -> &'static str {
    let url_path_lower = url_path_without_query(download_url).to_ascii_lowercase();
    let fil_lower = fil.trim().to_ascii_lowercase();
    if url_path_lower.ends_with(".zip") || fil_lower.ends_with(".zip") {
        "mybible_zip"
    } else {
        "sqlite3"
    }
}

fn url_path_without_query(url: &str) -> &str {
    let without_frag = url.split('#').next().unwrap_or(url);
    without_frag.split('?').next().unwrap_or(without_frag)
}

fn derive_short_name_from_fil(fil: &str, download_url: &str) -> String {
    let raw = if !fil.is_empty() {
        fil
    } else {
        url_path_without_query(download_url)
            .rsplit('/')
            .next()
            .unwrap_or("MOD")
    };

    let mut stem = raw.trim().to_string();
    for suffix in [
        ".zip",
        ".commentaries.sqlite3",
        ".commentary.sqlite3",
        ".dictionary.sqlite3",
        ".sqlite3",
    ] {
        let lower = stem.to_ascii_lowercase();
        if lower.ends_with(suffix) {
            let new_len = stem.len().saturating_sub(suffix.len());
            stem.truncate(new_len);
        }
    }

    let clean = stem.trim();
    if clean.is_empty() {
        "MOD".to_string()
    } else {
        clean.to_string()
    }
}

fn parse_size_value(val: &serde_json::Value) -> Option<u64> {
    match val {
        serde_json::Value::Number(n) => n
            .as_u64()
            .or_else(|| n.as_f64().filter(|f| *f >= 0.0).map(|f| f as u64)),
        serde_json::Value::String(s) => parse_human_size(s),
        _ => None,
    }
}

fn parse_human_size(raw: &str) -> Option<u64> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    if let Ok(direct) = trimmed.parse::<u64>() {
        return Some(direct);
    }

    let upper = trimmed.to_ascii_uppercase();
    let (num_part, multiplier): (&str, f64) = if let Some(n) = upper.strip_suffix("GB") {
        (n, 1024.0 * 1024.0 * 1024.0)
    } else if let Some(n) = upper.strip_suffix('G') {
        (n, 1024.0 * 1024.0 * 1024.0)
    } else if let Some(n) = upper.strip_suffix("MB") {
        (n, 1024.0 * 1024.0)
    } else if let Some(n) = upper.strip_suffix('M') {
        (n, 1024.0 * 1024.0)
    } else if let Some(n) = upper.strip_suffix("KB") {
        (n, 1024.0)
    } else if let Some(n) = upper.strip_suffix('K') {
        (n, 1024.0)
    } else {
        let n = upper.strip_suffix('B')?;
        (n, 1.0)
    };

    let number = num_part.trim().replace(',', ".").parse::<f64>().ok()?;
    if !number.is_finite() || number < 0.0 {
        return None;
    }
    Some((number * multiplier).round() as u64)
}

fn ensure_unique_manifest_id(used: &mut HashSet<String>, base: &str) -> String {
    if used.insert(base.to_string()) {
        return base.to_string();
    }
    let mut counter: u32 = 2;
    loop {
        let candidate = format!("{base}_{counter}");
        if used.insert(candidate.clone()) {
            return candidate;
        }
        counter = counter.saturating_add(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::{insert_or_update_module, open_in_memory_user_db, NewModuleRecord};

    #[test]
    fn parse_sela_v1_manifest_parses_full_and_optional_fields() {
        let json = r#"
        {
            "registry_name": "Catálogo de Estudio Español",
            "version": 1,
            "modules": [
                {
                    "id": "rv1909",
                    "type": "bible",
                    "short_name": "RV1909",
                    "title": "Reina-Valera 1909 (Dominio Público)",
                    "author": "Casiodoro de Reina",
                    "language": "ES",
                    "format": "mybible_zip",
                    "url": "https://ejemplo.org/RV1909.SQLite3.zip",
                    "sha256": "E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855",
                    "size_bytes": 1843200
                },
                {
                    "id": "egw_cs_es",
                    "type": "epub",
                    "short_name": "CS",
                    "title": "El Conflicto de los Siglos",
                    "language": "es",
                    "format": "epub",
                    "url": "https://ejemplo.org/cs.epub"
                }
            ]
        }
        "#;

        let modules = parse_sela_v1_manifest("official_public", json).unwrap();
        assert_eq!(modules.len(), 2);

        assert_eq!(modules[0].id, "rv1909");
        assert_eq!(modules[0].source_id, "official_public");
        assert_eq!(modules[0].module_type, "bible");
        assert_eq!(modules[0].short_name, "RV1909");
        assert_eq!(modules[0].author.as_deref(), Some("Casiodoro de Reina"));
        assert_eq!(modules[0].language, "es");
        assert_eq!(modules[0].format, "mybible_zip");
        assert_eq!(
            modules[0].sha256.as_deref(),
            Some("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        );
        assert_eq!(modules[0].size_bytes, Some(1843200));
        assert!(!modules[0].is_installed);

        assert_eq!(modules[1].id, "egw_cs_es");
        assert_eq!(modules[1].module_type, "epub");
        assert_eq!(modules[1].author, None);
        assert_eq!(modules[1].sha256, None);
        assert_eq!(modules[1].size_bytes, None);
    }

    #[test]
    fn parse_sela_v1_manifest_rejects_invalid_urls_types_formats_and_versions() {
        let bad_url = r#"{
            "version": 1,
            "modules": [{
                "id": "bad",
                "type": "bible",
                "short_name": "BAD",
                "title": "Bad",
                "language": "es",
                "format": "sqlite3",
                "url": "file:///etc/passwd"
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", bad_url),
            Err(CoreError::InvalidInput(_))
        ));

        let bad_type = r#"{
            "version": 1,
            "modules": [{
                "id": "bad",
                "type": "exe",
                "short_name": "BAD",
                "title": "Bad",
                "language": "es",
                "format": "sqlite3",
                "url": "https://example.org/a.sqlite3"
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", bad_type),
            Err(CoreError::InvalidInput(_))
        ));

        let bad_format = r#"{
            "version": 1,
            "modules": [{
                "id": "bad",
                "type": "bible",
                "short_name": "BAD",
                "title": "Bad",
                "language": "es",
                "format": "tar_gz",
                "url": "https://example.org/a.tar.gz"
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", bad_format),
            Err(CoreError::InvalidInput(_))
        ));

        let bad_version = r#"{ "version": 99, "modules": [] }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", bad_version),
            Err(CoreError::InvalidInput(_))
        ));

        let bad_id = r#"{
            "version": 1,
            "modules": [{
                "id": "../../evil",
                "type": "bible",
                "short_name": "BAD",
                "title": "Bad",
                "language": "es",
                "format": "sqlite3",
                "url": "https://example.org/a.sqlite3"
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", bad_id),
            Err(CoreError::InvalidInput(_))
        ));

        let blank_sha = r#"{
            "version": 1,
            "modules": [{
                "id": "ok_id",
                "type": "bible",
                "short_name": "OK",
                "title": "Ok",
                "language": "es",
                "format": "sqlite3",
                "url": "https://example.org/a.sqlite3",
                "sha256": "   "
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", blank_sha),
            Err(CoreError::InvalidInput(_))
        ));

        let short_sha = r#"{
            "version": 1,
            "modules": [{
                "id": "ok_id",
                "type": "bible",
                "short_name": "OK",
                "title": "Ok",
                "language": "es",
                "format": "sqlite3",
                "url": "https://example.org/a.sqlite3",
                "sha256": "deadbeef"
            }]
        }"#;
        assert!(matches!(
            parse_sela_v1_manifest("src", short_sha),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn parse_mybible_registry_resolves_direct_urls_hosts_templates_and_infers_types() {
        let json = r#"
        {
            "hosts": [
                {
                    "alias": "main",
                    "path": "https://cdn.example.org/mybible/{file_name}",
                    "priority": 10
                },
                {
                    "alias": "backup",
                    "path": "https://backup.example.org/files/%s",
                    "priority": 5
                }
            ],
            "downloads": [
                {
                    "abr": "RV1909",
                    "des": "Reina-Valera 1909",
                    "lng": "es",
                    "fil": "RV1909.SQLite3.zip",
                    "url": "https://direct.example.org/RV1909.SQLite3.zip",
                    "siz": "1.5M",
                    "aut": "Casiodoro de Reina"
                },
                {
                    "abr": "CBA",
                    "des": "Comentario Bíblico Adventista",
                    "lng": "es",
                    "fil": "CBA.commentaries.SQLite3.zip",
                    "path": "CBA.commentaries.SQLite3.zip",
                    "size": 12500000
                },
                {
                    "abr": "StrongES",
                    "des": "Diccionario Strong Español",
                    "lng": "es",
                    "fil": "StrongES.dictionary.SQLite3",
                    "urls": ["ftp://ignored.example.org/StrongES.SQLite3", "{backup}/StrongES.dictionary.SQLite3"],
                    "siz": "512K"
                },
                {
                    "abr": "BadOnlyFtp",
                    "des": "No permitido",
                    "lng": "es",
                    "fil": "Bad.SQLite3",
                    "url": "ftp://bad.example.org/Bad.SQLite3"
                }
            ]
        }
        "#;

        let modules = parse_mybible_registry_manifest("custom_mb", json).unwrap();
        assert_eq!(modules.len(), 3, "La entrada solo-FTP debe filtrarse");

        assert_eq!(modules[0].short_name, "RV1909");
        assert_eq!(modules[0].module_type, "bible");
        assert_eq!(modules[0].format, "mybible_zip");
        assert_eq!(
            modules[0].download_url,
            "https://direct.example.org/RV1909.SQLite3.zip"
        );
        assert_eq!(modules[0].author.as_deref(), Some("Casiodoro de Reina"));
        assert_eq!(modules[0].size_bytes, Some(1_572_864));

        assert_eq!(modules[1].short_name, "CBA");
        assert_eq!(modules[1].module_type, "commentary");
        assert_eq!(modules[1].format, "mybible_zip");
        assert_eq!(
            modules[1].download_url,
            "https://cdn.example.org/mybible/CBA.commentaries.SQLite3.zip"
        );
        assert_eq!(modules[1].size_bytes, Some(12_500_000));

        assert_eq!(modules[2].short_name, "StrongES");
        assert_eq!(modules[2].module_type, "dictionary");
        assert_eq!(modules[2].format, "sqlite3");
        assert_eq!(
            modules[2].download_url,
            "https://backup.example.org/files/StrongES.dictionary.SQLite3"
        );
        assert_eq!(modules[2].size_bytes, Some(524_288));
    }

    #[test]
    fn hydrate_installed_flags_matches_by_id_or_sha256() {
        let conn = open_in_memory_user_db().unwrap();
        insert_or_update_module(
            &conn,
            &NewModuleRecord {
                id: "rv1909",
                module_type: "bible",
                title: "RV1909",
                short_name: "RV1909",
                language: "es",
                author: None,
                source_id: None,
                file_path: "bibles/rv1909.SQLite3",
                file_hash: "aaaa1111bbbb2222",
                is_indexed: true,
            },
        )
        .unwrap();

        let mut catalog = vec![
            RemoteModule {
                id: "rv1909".to_string(),
                source_id: "official_public".to_string(),
                module_type: "bible".to_string(),
                short_name: "RV1909".to_string(),
                title: "RV1909".to_string(),
                author: None,
                language: "es".to_string(),
                format: "mybible_zip".to_string(),
                download_url: "https://example.org/rv1909.zip".to_string(),
                sha256: None,
                size_bytes: None,
                is_installed: false,
            },
            RemoteModule {
                id: "rv1909_mirror".to_string(),
                source_id: "custom_1".to_string(),
                module_type: "bible".to_string(),
                short_name: "RV1909".to_string(),
                title: "RV1909 Mirror".to_string(),
                author: None,
                language: "es".to_string(),
                format: "sqlite3".to_string(),
                download_url: "https://example.org/rv1909.SQLite3".to_string(),
                sha256: Some("AAAA1111BBBB2222".to_string()),
                size_bytes: None,
                is_installed: false,
            },
            RemoteModule {
                id: "otra".to_string(),
                source_id: "official_public".to_string(),
                module_type: "bible".to_string(),
                short_name: "OTRA".to_string(),
                title: "Otra".to_string(),
                author: None,
                language: "es".to_string(),
                format: "sqlite3".to_string(),
                download_url: "https://example.org/otra.SQLite3".to_string(),
                sha256: Some("deadbeef".to_string()),
                size_bytes: None,
                is_installed: false,
            },
        ];

        hydrate_installed_flags(&conn, &mut catalog).unwrap();
        assert!(catalog[0].is_installed);
        assert!(catalog[1].is_installed);
        assert!(!catalog[2].is_installed);
    }

    #[tokio::test]
    async fn fetch_remote_catalog_validates_missing_or_empty_source_id() {
        let root = tempfile::tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let empty_err = fetch_remote_catalog(&state, Some("   ")).await;
        assert!(matches!(empty_err, Err(CoreError::InvalidInput(_))));

        let missing_err = fetch_remote_catalog(&state, Some("nonexistent_source")).await;
        assert!(matches!(missing_err, Err(CoreError::ModuleNotFound(_))));
    }

    #[test]
    fn parse_mybible_extra_registry_and_core_url_array_and_skip_auxiliary_types() {
        // 1. Formato MyBible Extra Module Registry (v5.5+, ej. TKJU / Pearl Bible).
        let extra_json = "\u{feff}{\
            \"url\": \"https://tkjubible.com/wp-content/uploads/TKJUmyBible.registry.json\",\
            \"file_name\": \"TKJUmyBible.registry.json\",\
            \"description\": \"TKJU Bible\",\
            \"modules\": [\
                {\
                    \"download_url\": \"https://tkjubible.com/wp-content/uploads/TKJU.zip\",\
                    \"file_name\": \"TKJU.zip\",\
                    \"language_code\": \"eng\",\
                    \"description\": \"Timeless King James Update (TKJU) Bible\",\
                    \"update_date\": \"2026-10-23\",\
                    \"update_info\": \"v3.0\"\
                },\
                {\
                    \"download_url\": \"https://tkjubible.com/wp-content/uploads/TKJU.subheadings.zip\",\
                    \"file_name\": \"TKJU.subheadings.zip\",\
                    \"language_code\": \"en\",\
                    \"description\": \"Subheadings auxiliares\"\
                }\
            ]\
        }";

        let extra_mods = parse_mybible_registry_manifest("public_tkju_mybible", extra_json).unwrap();
        assert_eq!(extra_mods.len(), 1);
        assert_eq!(extra_mods[0].short_name, "TKJU");
        assert_eq!(extra_mods[0].title, "Timeless King James Update (TKJU) Bible");
        assert_eq!(extra_mods[0].language, "en");
        assert_eq!(extra_mods[0].module_type, "bible");
        assert_eq!(extra_mods[0].format, "mybible_zip");
        assert_eq!(
            extra_mods[0].download_url,
            "https://tkjubible.com/wp-content/uploads/TKJU.zip"
        );

        // 2. Formato MyBible Core Registry con `url` como arreglo + `{alias}archivo.zip` y tipos auxiliares descartados.
        let core_json = r#"
        {
            "hosts": [
                { "alias": "mph", "path": "https://cdn.example.org/modules/%s", "priority": 10 }
            ],
            "downloads": [
                {
                    "abr": "RV1909",
                    "des": "Reina Valera 1909",
                    "lng": "spa",
                    "fil": "RV1909.SQLite3.zip",
                    "url": ["{mph}RV1909.SQLite3.zip", "https://backup.example.org/RV1909.zip"]
                },
                {
                    "abr": "Dev1",
                    "des": "Devocional Diario",
                    "lng": "es",
                    "fil": "Daily.devotions.SQLite3.zip",
                    "url": ["{mph}Daily.devotions.SQLite3.zip"]
                },
                {
                    "abr": "XRef",
                    "des": "Referencias Cruzadas",
                    "lng": "es",
                    "fil": "TSK.crossreferences.SQLite3.zip",
                    "url": ["{mph}TSK.crossreferences.SQLite3.zip"]
                },
                {
                    "abr": "Plan1",
                    "des": "Plan Anual",
                    "lng": "es",
                    "fil": "Year.readingplan.SQLite3.zip",
                    "url": ["{mph}Year.readingplan.SQLite3.zip"]
                },
                {
                    "abr": "Voice",
                    "des": "TTS Pack",
                    "lng": "es",
                    "fil": "Spanish.tts.zip",
                    "url": ["{mph}Spanish.tts.zip"]
                },
                {
                    "abr": "Pack",
                    "des": "Bundle",
                    "lng": "es",
                    "fil": "All.bundle.zip",
                    "url": ["{mph}All.bundle.zip"]
                }
            ]
        }
        "#;

        let core_mods = parse_mybible_registry_manifest("core_mb", core_json).unwrap();
        assert_eq!(core_mods.len(), 1);
        assert_eq!(core_mods[0].short_name, "RV1909");
        assert_eq!(core_mods[0].language, "es");
        assert_eq!(
            core_mods[0].download_url,
            "https://cdn.example.org/modules/RV1909.SQLite3.zip"
        );
    }

    #[test]
    fn decode_manifest_bytes_extracts_zip_strips_bom_and_blocks_zip_slip() {
        use std::io::Write;
        use zip::write::SimpleFileOptions;
        use zip::ZipWriter;

        let inner_json = "\u{feff}{\"modules\":[{\"download_url\":\"https://example.org/B.zip\",\"file_name\":\"B.zip\",\"language_code\":\"es\",\"description\":\"Biblia ZIP\"}]}";
        let mut buf = Cursor::new(Vec::new());
        {
            let mut writer = ZipWriter::new(&mut buf);
            writer
                .start_file("registry.json", SimpleFileOptions::default())
                .unwrap();
            writer.write_all(inner_json.as_bytes()).unwrap();
            writer.finish().unwrap();
        }

        let decoded = decode_manifest_bytes(
            buf.get_ref(),
            "mybible_registry",
            "https://example.org/registry.zip",
        )
        .unwrap();
        assert!(!decoded.starts_with('\u{feff}'));
        let parsed = parse_manifest("mb_zip", "mybible_registry", &decoded).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].title, "Biblia ZIP");

        // ZIP malicioso con Zip Slip debe ser rechazado.
        let mut evil_buf = Cursor::new(Vec::new());
        {
            let mut writer = ZipWriter::new(&mut evil_buf);
            writer
                .start_file("../../evil.json", SimpleFileOptions::default())
                .unwrap();
            writer.write_all(b"{}").unwrap();
            writer.finish().unwrap();
        }
        assert!(decode_manifest_bytes(
            evil_buf.get_ref(),
            "mybible_registry",
            "https://example.org/evil.zip"
        )
        .is_err());
    }

    #[test]
    fn parse_ebible_catalog_csv_handles_rfc4180_filters_and_normalizes_languages() {
        let csv = concat!(
            "\u{feff}",
            "languageCode,translationId,languageName,title,description,Redistributable,Copyright,OTbooks,NTbooks,downloadable,shortTitle\r\n",
            "spa,spaRV1909,Spanish,\"Reina-Valera 1909, Edición Clásica\",\"Biblia \"\"clásica\"\"\",True,\"Public Domain\",39,27,True,RV1909\r\n",
            "eng,eng-kjv2006,English,\"King James Version\",KJV,true,\"PUBLIC DOMAIN\",39,27,true,KJV\r\n",
            "spa,spaPrivate,Spanish,Privada,Con copyright,False,\"© Editorial\",39,27,True,PRIV\r\n",
            "fra,fraLSG,French,Louis Segond,LSG,True,\"Domaine public\",39,27,False,LSG\r\n",
            "por,porEmpty,Portuguese,Sin libros,Vacia,True,\"Public Domain\",0,0,True,EMPTY\r\n",
            "por,../evil,Portuguese,Malicioso,Bad,True,\"Public Domain\",39,27,True,BAD\r\n",
            "grc,grcSBL,Greek,\"SBL Greek NT\",NT,True,\"Creative Commons Attribution 4.0 International License - Society of Biblical Literature (very long copyright statement exceeding 120 characters for truncation test)\",0,27,True,SBLGNT\r\n"
        );

        let mut mods = parse_manifest("official_public", "ebible_catalog", csv).unwrap();
        assert_eq!(mods.len(), 3);

        assert_eq!(mods[0].id, "ebible_sparv1909");
        assert_eq!(mods[0].language, "es");
        assert_eq!(mods[0].short_name, "spaRV1909");
        assert_eq!(mods[0].title, "Reina-Valera 1909, Edición Clásica");
        assert_eq!(mods[0].author.as_deref(), Some("Dominio público"));
        assert_eq!(mods[0].format, "ebible_vpl_zip");
        assert_eq!(
            mods[0].download_url,
            "https://ebible.org/Scriptures/spaRV1909_vpl.zip"
        );

        assert_eq!(mods[1].id, "ebible_eng-kjv2006");
        assert_eq!(mods[1].language, "en");
        assert_eq!(mods[1].author.as_deref(), Some("Dominio público"));

        assert_eq!(mods[2].id, "ebible_grcsbl");
        assert_eq!(mods[2].language, "el");
        let grc_author = mods[2].author.as_deref().unwrap();
        assert!(grc_author.chars().count() <= MAX_AUTHOR_CHARS);
        assert!(grc_author.ends_with("..."));

        // Probar ordenación amigable: es primero, en segundo, resto después.
        mods.reverse();
        sort_catalog_modules(&mut mods);
        assert_eq!(mods[0].language, "es");
        assert_eq!(mods[1].language, "en");
        assert_eq!(mods[2].language, "el");
    }
}
