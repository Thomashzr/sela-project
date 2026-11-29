use anyhow::Context;

use crate::api::app::app_state;

/// Ubicación resuelta de un documento PDF o EPUB almacenado en la biblioteca.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocLocationDto {
    pub module_id: String,
    pub module_title: String,
    pub file_path: String,
    pub locator: String,
    pub locator_label: String,
    pub egw_ref_code: Option<String>,
}

impl From<sela_core::DocLocation> for DocLocationDto {
    fn from(value: sela_core::DocLocation) -> Self {
        Self {
            module_id: value.module_id,
            module_title: value.module_title,
            file_path: value.file_path,
            locator: value.locator,
            locator_label: value.locator_label,
            egw_ref_code: value.egw_ref_code,
        }
    }
}

/// Obtiene la ruta absoluta en disco de un documento PDF o EPUB registrado en la biblioteca.
pub async fn get_document_path(module_id: String) -> anyhow::Result<String> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::get_document_path(&state, &module_id)
            .context("Error al obtener la ruta del documento")
    })
    .await
    .context("Fallo en la tarea bloqueante de get_document_path")?
}

/// Extrae y sanitiza el HTML de un capítulo EPUB (índice 0-based: `0` corresponde a `Cap. 1`).
pub async fn get_epub_chapter_html(
    module_id: String,
    chapter_index: u32,
) -> anyhow::Result<String> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::get_epub_chapter_html(&state, &module_id, chapter_index)
            .context("Error al obtener el HTML del capítulo EPUB")
    })
    .await
    .context("Fallo en la tarea bloqueante de get_epub_chapter_html")?
}

/// Resuelve una URI `doc://<module_id>#page=N|chapter=N|egw=...` a una ubicación concreta.
pub async fn resolve_doc_uri(uri: String) -> anyhow::Result<DocLocationDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let location = sela_core::resolve_doc_uri(&state, &uri)
            .context("Error al resolver la URI del documento")?;
        Ok(DocLocationDto::from(location))
    })
    .await
    .context("Fallo en la tarea bloqueante de resolve_doc_uri")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn doc_location_dto_conversion_preserves_all_fields() {
        let core_with_egw = sela_core::DocLocation {
            module_id: "cs-egw".to_string(),
            module_title: "El Conflicto de los Siglos".to_string(),
            file_path: "/data/books/cs-egw.epub".to_string(),
            locator: "chapter=2".to_string(),
            locator_label: "Cap. 2".to_string(),
            egw_ref_code: Some("CS 423.1".to_string()),
        };

        assert_eq!(
            DocLocationDto::from(core_with_egw),
            DocLocationDto {
                module_id: "cs-egw".to_string(),
                module_title: "El Conflicto de los Siglos".to_string(),
                file_path: "/data/books/cs-egw.epub".to_string(),
                locator: "chapter=2".to_string(),
                locator_label: "Cap. 2".to_string(),
                egw_ref_code: Some("CS 423.1".to_string()),
            }
        );

        let core_without_egw = sela_core::DocLocation {
            module_id: "guia-pdf".to_string(),
            module_title: "Guía Profética".to_string(),
            file_path: "/data/books/guia.pdf".to_string(),
            locator: "page=4".to_string(),
            locator_label: "Pág. 4".to_string(),
            egw_ref_code: None,
        };

        assert_eq!(
            DocLocationDto::from(core_without_egw),
            DocLocationDto {
                module_id: "guia-pdf".to_string(),
                module_title: "Guía Profética".to_string(),
                file_path: "/data/books/guia.pdf".to_string(),
                locator: "page=4".to_string(),
                locator_label: "Pág. 4".to_string(),
                egw_ref_code: None,
            }
        );
    }
}
