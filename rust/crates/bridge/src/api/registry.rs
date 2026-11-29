use anyhow::Context;

use crate::api::app::app_state;

/// Repositorio remoto de módulos persistido en `user_data.sqlite3`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModuleSourceDto {
    pub id: String,
    pub name: String,
    pub url: String,
    pub source_format: String, // "sela_v1" | "mybible_registry"
    pub enabled: bool,
    pub last_synced_at: Option<String>,
}

impl From<sela_core::ModuleSource> for ModuleSourceDto {
    fn from(value: sela_core::ModuleSource) -> Self {
        Self {
            id: value.id,
            name: value.name,
            url: value.url,
            source_format: value.source_format,
            enabled: value.enabled,
            last_synced_at: value.last_synced_at,
        }
    }
}

/// Módulo disponible en un repositorio remoto.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RemoteModuleDto {
    pub id: String,
    pub source_id: String,
    pub module_type: String,
    pub short_name: String,
    pub title: String,
    pub author: Option<String>,
    pub language: String,
    pub format: String, // "mybible_zip" | "sqlite3" | "epub" | "pdf"
    pub download_url: String,
    pub sha256: Option<String>,
    pub size_bytes: Option<u64>,
    pub is_installed: bool,
}

impl From<sela_core::RemoteModule> for RemoteModuleDto {
    fn from(value: sela_core::RemoteModule) -> Self {
        Self {
            id: value.id,
            source_id: value.source_id,
            module_type: value.module_type,
            short_name: value.short_name,
            title: value.title,
            author: value.author,
            language: value.language,
            format: value.format,
            download_url: value.download_url,
            sha256: value.sha256,
            size_bytes: value.size_bytes,
            is_installed: value.is_installed,
        }
    }
}

impl From<RemoteModuleDto> for sela_core::RemoteModule {
    fn from(value: RemoteModuleDto) -> Self {
        Self {
            id: value.id,
            source_id: value.source_id,
            module_type: value.module_type,
            short_name: value.short_name,
            title: value.title,
            author: value.author,
            language: value.language,
            format: value.format,
            download_url: value.download_url,
            sha256: value.sha256,
            size_bytes: value.size_bytes,
            is_installed: value.is_installed,
        }
    }
}

/// Evento de progreso emitido durante la descarga e instalación de un módulo.
#[derive(Debug, Clone, PartialEq)]
pub struct DownloadProgressDto {
    pub module_id: String,
    pub stage: String,     // "downloading" | "verifying" | "extracting" | "indexing" | "done" | "error"
    pub progress_pct: f32, // 0.0 .. 100.0
    pub message: String,
}

impl From<sela_core::DownloadProgress> for DownloadProgressDto {
    fn from(value: sela_core::DownloadProgress) -> Self {
        Self {
            module_id: value.module_id,
            stage: value.stage,
            progress_pct: value.progress_pct,
            message: value.message,
        }
    }
}

/// Lista todos los repositorios de módulos registrados en `user_data.sqlite3`.
pub async fn list_module_sources() -> anyhow::Result<Vec<ModuleSourceDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let sources = sela_core::list_module_sources(&state)
            .context("Error al listar repositorios de módulos")?;
        Ok(sources.into_iter().map(ModuleSourceDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_module_sources")?
}

/// Registra un nuevo repositorio remoto en `user_data.sqlite3`.
pub async fn add_module_source(
    name: String,
    url: String,
    source_format: String,
) -> anyhow::Result<ModuleSourceDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let source = sela_core::add_module_source(&state, &name, &url, &source_format)
            .context("Error al agregar repositorio de módulos")?;
        Ok(ModuleSourceDto::from(source))
    })
    .await
    .context("Fallo en la tarea bloqueante de add_module_source")?
}

/// Elimina un repositorio remoto registrado por su `source_id`.
pub async fn remove_module_source(source_id: String) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::remove_module_source(&state, &source_id)
            .context("Error al eliminar repositorio de módulos")
    })
    .await
    .context("Fallo en la tarea bloqueante de remove_module_source")?
}

/// Descarga y parsea el catálogo remoto de uno o todos los repositorios habilitados.
pub async fn fetch_remote_catalog(
    source_id: Option<String>,
) -> anyhow::Result<Vec<RemoteModuleDto>> {
    let state = app_state()?;
    let modules = sela_core::fetch_remote_catalog(&state, source_id.as_deref())
        .await
        .context("Error al obtener catálogo remoto de módulos")?;
    Ok(modules.into_iter().map(RemoteModuleDto::from).collect())
}

/// Descarga, verifica, extrae, instala e indexa un módulo remoto reportando progreso vía `StreamSink`.
pub async fn download_and_install_module(
    remote: RemoteModuleDto,
    sink: crate::frb_generated::StreamSink<DownloadProgressDto>,
) -> anyhow::Result<()> {
    let state = app_state()?;
    let core_remote = sela_core::RemoteModule::from(remote);
    sela_core::download_and_install_module(&state, &core_remote, move |progress| {
        let _ = sink.add(DownloadProgressDto::from(progress));
    })
    .await
    .context("Error al descargar e instalar el módulo")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let core_source = sela_core::ModuleSource {
            id: "official_public".to_string(),
            name: "Catálogo Público".to_string(),
            url: "https://example.org/registry.json".to_string(),
            source_format: "sela_v1".to_string(),
            enabled: true,
            last_synced_at: Some("2026-11-28T00:00:00Z".to_string()),
        };
        let dto_source = ModuleSourceDto::from(core_source);
        assert_eq!(
            dto_source,
            ModuleSourceDto {
                id: "official_public".to_string(),
                name: "Catálogo Público".to_string(),
                url: "https://example.org/registry.json".to_string(),
                source_format: "sela_v1".to_string(),
                enabled: true,
                last_synced_at: Some("2026-11-28T00:00:00Z".to_string()),
            }
        );

        let core_remote = sela_core::RemoteModule {
            id: "rvr1909".to_string(),
            source_id: "official_public".to_string(),
            module_type: "bible".to_string(),
            short_name: "RV1909".to_string(),
            title: "Reina Valera 1909".to_string(),
            author: Some("Casiodoro de Reina".to_string()),
            language: "es".to_string(),
            format: "mybible_zip".to_string(),
            download_url: "https://example.org/rvr1909.zip".to_string(),
            sha256: Some("abc123".to_string()),
            size_bytes: Some(1_048_576),
            is_installed: false,
        };
        let dto_remote = RemoteModuleDto::from(core_remote.clone());
        assert_eq!(
            dto_remote,
            RemoteModuleDto {
                id: "rvr1909".to_string(),
                source_id: "official_public".to_string(),
                module_type: "bible".to_string(),
                short_name: "RV1909".to_string(),
                title: "Reina Valera 1909".to_string(),
                author: Some("Casiodoro de Reina".to_string()),
                language: "es".to_string(),
                format: "mybible_zip".to_string(),
                download_url: "https://example.org/rvr1909.zip".to_string(),
                sha256: Some("abc123".to_string()),
                size_bytes: Some(1_048_576),
                is_installed: false,
            }
        );
        assert_eq!(sela_core::RemoteModule::from(dto_remote), core_remote);

        let core_progress = sela_core::DownloadProgress {
            module_id: "rvr1909".to_string(),
            stage: "downloading".to_string(),
            progress_pct: 42.5,
            message: "Descargando módulo...".to_string(),
        };
        let dto_progress = DownloadProgressDto::from(core_progress);
        assert_eq!(
            dto_progress,
            DownloadProgressDto {
                module_id: "rvr1909".to_string(),
                stage: "downloading".to_string(),
                progress_pct: 42.5,
                message: "Descargando módulo...".to_string(),
            }
        );
    }
}
