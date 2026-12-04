pub mod downloader;
pub mod manifest;
pub mod sources;

use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::error::{CoreError, CoreResult};

const MAX_HTTP_REDIRECTS: usize = 5;

pub use downloader::{
    download_and_install_module, extract_sqlite_from_zip_safely, install_downloaded_file,
    verify_sha256_file, MAX_DOWNLOAD_BYTES, MAX_UNCOMPRESSED_MODULE_BYTES, MAX_ZIP_ENTRIES,
};
pub use manifest::{
    fetch_remote_catalog, hydrate_installed_flags, parse_ebible_catalog_csv, parse_manifest,
    parse_mybible_registry_manifest, parse_sela_v1_manifest,
};
pub use sources::{
    add_module_source, add_module_source_in_conn, ensure_default_module_source,
    get_module_source_by_id_in_conn, list_module_sources, list_module_sources_in_conn,
    normalize_legacy_default_source_names, remove_module_source, remove_module_source_in_conn,
    touch_module_source_synced,
};

/// Definición estática de un repositorio público precargado (100% libre / dominio público).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DefaultPublicSource {
    pub id: &'static str,
    pub name: &'static str,
    pub url: &'static str,
    pub source_format: &'static str,
}

/// ID estable del repositorio oficial por defecto (solo dominio público / licencia abierta).
pub const DEFAULT_PUBLIC_SOURCE_ID: &str = "official_public";

/// Nombre visible del repositorio público oficial por defecto.
pub const DEFAULT_PUBLIC_SOURCE_NAME: &str =
    "eBible.org — Biblias Abiertas y Dominio Público";

/// URL pública oficial por defecto (catálogo real de eBible.org, solo dominio público / redistribuible).
pub const DEFAULT_PUBLIC_SOURCE_URL: &str =
    "https://ebible.org/Scriptures/translations.csv";

/// Formato por defecto del catálogo público oficial.
pub const DEFAULT_PUBLIC_SOURCE_FORMAT: &str = "ebible_catalog";

/// URL placeholder histórica previa a la migración v8 (usada para actualizar bases existentes).
pub(crate) const LEGACY_PLACEHOLDER_SOURCE_URL: &str =
    "https://sela-project.github.io/sela-catalog/registry.json";

/// Repositorios públicos verificados y precargados por defecto (100% abiertos / dominio público).
pub const DEFAULT_PUBLIC_SOURCES: &[DefaultPublicSource] = &[
    DefaultPublicSource {
        id: DEFAULT_PUBLIC_SOURCE_ID,
        name: DEFAULT_PUBLIC_SOURCE_NAME,
        url: DEFAULT_PUBLIC_SOURCE_URL,
        source_format: DEFAULT_PUBLIC_SOURCE_FORMAT,
    },
    DefaultPublicSource {
        id: "public_tkju_mybible",
        name: "TKJU — Timeless King James Update",
        url: "https://tkjubible.com/wp-content/uploads/TKJUmyBible.registry.json",
        source_format: "mybible_registry",
    },
    DefaultPublicSource {
        id: "public_pearl_mybible",
        name: "Pearl Bible NT",
        url: "https://pearl-bible.com/mybible/registry.json",
        source_format: "mybible_registry",
    },
];

/// Formatos de repositorio soportados en `module_sources.source_format`.
pub const VALID_SOURCE_FORMATS: &[&str] = &["sela_v1", "mybible_registry", "ebible_catalog"];

/// Tipos de módulo soportados por el motor y los manifiestos.
pub const VALID_MODULE_TYPES: &[&str] = &["bible", "commentary", "dictionary", "pdf", "epub"];

/// Formatos de descarga soportados por el instalador de módulos.
pub const VALID_MODULE_FORMATS: &[&str] = &[
    "mybible_zip",
    "sqlite3",
    "epub",
    "pdf",
    "ebible_vpl_zip",
];

/// Etapas estandarizadas de progreso de descarga e instalación.
pub const STAGE_DOWNLOADING: &str = "downloading";
pub const STAGE_VERIFYING: &str = "verifying";
pub const STAGE_EXTRACTING: &str = "extracting";
pub const STAGE_INDEXING: &str = "indexing";
pub const STAGE_DONE: &str = "done";
pub const STAGE_ERROR: &str = "error";

/// Repositorio remoto de módulos persistido en `module_sources`.
///
/// Alineado con `ModuleSourceDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModuleSource {
    pub id: String,
    pub name: String,
    pub url: String,
    pub source_format: String,
    pub enabled: bool,
    pub last_synced_at: Option<String>,
}

/// Módulo disponible en un repositorio remoto.
///
/// Alineado con `RemoteModuleDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteModule {
    pub id: String,
    pub source_id: String,
    pub module_type: String,
    pub short_name: String,
    pub title: String,
    pub author: Option<String>,
    pub language: String,
    pub format: String,
    pub download_url: String,
    pub sha256: Option<String>,
    pub size_bytes: Option<u64>,
    pub is_installed: bool,
}

/// Evento de progreso emitido durante la descarga e instalación de un módulo.
///
/// Alineado con `DownloadProgressDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DownloadProgress {
    pub module_id: String,
    pub stage: String,
    pub progress_pct: f32,
    pub message: String,
}

impl DownloadProgress {
    /// Construye un evento de progreso acotando `progress_pct` al rango `0.0..=100.0`.
    pub fn new(
        module_id: impl Into<String>,
        stage: &'static str,
        progress_pct: f32,
        message: impl Into<String>,
    ) -> Self {
        Self {
            module_id: module_id.into(),
            stage: stage.to_string(),
            progress_pct: progress_pct.clamp(0.0, 100.0),
            message: message.into(),
        }
    }
}

/// Valida que una URL sea sintácticamente válida, posea host y utilice esquema `http` o `https`.
pub fn validate_http_url(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "La URL no puede estar vacía".to_string(),
        ));
    }
    if trimmed.chars().any(char::is_control) {
        return Err(CoreError::InvalidInput(
            "La URL contiene caracteres de control no permitidos".to_string(),
        ));
    }

    let parsed = reqwest::Url::parse(trimmed)
        .map_err(|err| CoreError::InvalidInput(format!("URL inválida '{trimmed}': {err}")))?;

    match parsed.scheme() {
        "http" | "https" => {}
        scheme => {
            return Err(CoreError::InvalidInput(format!(
                "Esquema de URL no permitido '{scheme}': solo se permiten 'http' y 'https'"
            )));
        }
    }

    if !parsed.has_host() || parsed.host_str().is_none_or(str::is_empty) {
        return Err(CoreError::InvalidInput(format!(
            "La URL '{trimmed}' debe incluir un host válido"
        )));
    }

    Ok(trimmed.to_string())
}

/// Valida y normaliza el formato de repositorio (`sela_v1` o `mybible_registry`).
pub fn validate_source_format(raw: &str) -> CoreResult<String> {
    let normalized = raw.trim().to_ascii_lowercase();
    if VALID_SOURCE_FORMATS.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Formato de repositorio inválido '{raw}': valores permitidos {:?}",
            VALID_SOURCE_FORMATS
        )))
    }
}

/// Valida y normaliza un tipo de módulo contra `VALID_MODULE_TYPES`.
pub fn validate_module_type(raw: &str) -> CoreResult<String> {
    let normalized = raw.trim().to_ascii_lowercase();
    if VALID_MODULE_TYPES.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Tipo de módulo inválido '{raw}': valores permitidos {:?}",
            VALID_MODULE_TYPES
        )))
    }
}

/// Valida y normaliza un formato de descarga contra `VALID_MODULE_FORMATS`.
pub fn validate_module_format(raw: &str) -> CoreResult<String> {
    let normalized = raw.trim().to_ascii_lowercase();
    if VALID_MODULE_FORMATS.contains(&normalized.as_str()) {
        Ok(normalized)
    } else {
        Err(CoreError::InvalidInput(format!(
            "Formato de descarga inválido '{raw}': valores permitidos {:?}",
            VALID_MODULE_FORMATS
        )))
    }
}

/// Valida y sanitiza un identificador de módulo para que sea seguro como nombre de archivo.
///
/// Rechaza explícitamente separadores de ruta (`/`, `\`), secuencias `..`, puntos iniciales
/// y caracteres de control.
pub fn sanitize_module_id(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador de módulo no puede estar vacío".to_string(),
        ));
    }

    if trimmed.starts_with('.')
        || trimmed.contains("..")
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidInput(format!(
            "Identificador de módulo inseguro o inválido: '{trimmed}'"
        )));
    }

    let slug = slugify_identifier(trimmed);
    if slug.is_empty() {
        return Err(CoreError::InvalidInput(format!(
            "El identificador de módulo '{trimmed}' no contiene caracteres válidos"
        )));
    }

    if is_windows_reserved_name(&slug) {
        Ok(format!("mod_{slug}"))
    } else {
        Ok(slug)
    }
}

fn is_windows_reserved_name(slug: &str) -> bool {
    matches!(
        slug,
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

pub(crate) fn build_http_client(
    connect_timeout: Duration,
    total_timeout: Option<Duration>,
    read_timeout: Option<Duration>,
) -> CoreResult<reqwest::Client> {
    let policy = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() >= MAX_HTTP_REDIRECTS {
            return attempt.error("Demasiadas redirecciones HTTP (máximo 5)");
        }
        let next_scheme = attempt.url().scheme().to_string();
        if next_scheme != "http" && next_scheme != "https" {
            return attempt.error(format!(
                "Esquema de redirección no permitido: '{next_scheme}'"
            ));
        }
        if attempt
            .previous()
            .iter()
            .any(|prev| prev.scheme() == "https")
            && next_scheme != "https"
        {
            return attempt.error("Redirección bloqueada: downgrade de HTTPS a HTTP");
        }
        attempt.follow()
    });

    let mut builder = reqwest::Client::builder()
        .user_agent(format!("Sela/{}", crate::APP_VERSION))
        .redirect(policy)
        .connect_timeout(connect_timeout);

    if let Some(t) = total_timeout {
        builder = builder.timeout(t);
    }
    if let Some(rt) = read_timeout {
        builder = builder.read_timeout(rt);
    }

    builder
        .build()
        .map_err(|err| CoreError::Network(format!("No se pudo inicializar el cliente HTTP: {err}")))
}

pub(crate) fn validate_sha256_hex(raw: &str) -> Result<String, ()> {
    let normalized = raw.trim().to_ascii_lowercase();
    if normalized.len() == 64 && normalized.bytes().all(|b| b.is_ascii_hexdigit()) {
        Ok(normalized)
    } else {
        Err(())
    }
}

pub(crate) fn slugify_identifier(input: &str) -> String {
    let mut out = String::with_capacity(input.len().min(64));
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
        } else if (mapped == '_' || mapped == '-') && !last_was_sep {
            out.push(mapped);
            last_was_sep = true;
        } else if !last_was_sep {
            out.push('_');
            last_was_sep = true;
        }
    }

    while out.ends_with('_') || out.ends_with('-') {
        out.pop();
    }

    if out.len() > 64 {
        out.truncate(64);
        while out.ends_with('_') || out.ends_with('-') {
            out.pop();
        }
    }

    out
}

pub(crate) fn normalize_language(raw: Option<&str>) -> String {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        Some(lang) => lang.to_ascii_lowercase(),
        None => "es".to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_module_id_prefixes_windows_reserved_names() {
        assert_eq!(sanitize_module_id("con").unwrap(), "mod_con");
        assert_eq!(sanitize_module_id("CON").unwrap(), "mod_con");
        assert_eq!(sanitize_module_id("nul").unwrap(), "mod_nul");
        assert_eq!(sanitize_module_id("AUX").unwrap(), "mod_aux");
        assert_eq!(sanitize_module_id("prn").unwrap(), "mod_prn");
        assert_eq!(sanitize_module_id("com1").unwrap(), "mod_com1");
        assert_eq!(sanitize_module_id("LPT9").unwrap(), "mod_lpt9");
        assert_eq!(sanitize_module_id("rv1909").unwrap(), "rv1909");
        assert_eq!(sanitize_module_id("concordancia").unwrap(), "concordancia");
    }
}
