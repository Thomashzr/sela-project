use anyhow::Context;

use crate::api::app::app_state;

/// Registro histórico de predicación asociado a una nota o sermón en `notes_index`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PreachingRecordDto {
    pub id: i64,
    pub note_id: String,
    pub preached_date: String,
    pub location: String,
    pub audience_notes: Option<String>,
    pub duration_mins: Option<i32>,
}

impl From<sela_core::PreachingRecord> for PreachingRecordDto {
    fn from(value: sela_core::PreachingRecord) -> Self {
        Self {
            id: value.id,
            note_id: value.note_id,
            preached_date: value.preached_date,
            location: value.location,
            audience_notes: value.audience_notes,
            duration_mins: value.duration_mins,
        }
    }
}

/// Resultado de generar o exportar a disco una presentación HTML 16:9 autocontenida.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SlideDeckExportDto {
    pub title: String,
    pub slide_count: u32,
    pub html_document: String,
    pub output_path: Option<String>,
}

impl From<sela_core::SlideDeckExport> for SlideDeckExportDto {
    fn from(value: sela_core::SlideDeckExport) -> Self {
        Self {
            title: value.title,
            slide_count: value.slide_count,
            html_document: value.html_document,
            output_path: value.output_path,
        }
    }
}

/// Lista el historial de predicación ordenado por fecha descendente, filtrando opcionalmente por `note_id`.
pub async fn list_preaching_history(
    note_id: Option<String>,
) -> anyhow::Result<Vec<PreachingRecordDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let records = sela_core::list_preaching_history(&state, note_id.as_deref())
            .context("Error al listar el historial de predicación")?;
        Ok(records.into_iter().map(PreachingRecordDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_preaching_history")?
}

/// Crea un nuevo registro de predicación para la nota indicada.
pub async fn create_preaching_record(
    note_id: String,
    preached_date: String,
    location: String,
    audience_notes: Option<String>,
    duration_mins: Option<i32>,
) -> anyhow::Result<PreachingRecordDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let record = sela_core::create_preaching_record(
            &state,
            &note_id,
            &preached_date,
            &location,
            audience_notes.as_deref(),
            duration_mins,
        )
        .context("Error al crear el registro de predicación")?;
        Ok(PreachingRecordDto::from(record))
    })
    .await
    .context("Fallo en la tarea bloqueante de create_preaching_record")?
}

/// Actualiza un registro de predicación existente identificado por `id`.
pub async fn update_preaching_record(
    id: i64,
    preached_date: String,
    location: String,
    audience_notes: Option<String>,
    duration_mins: Option<i32>,
) -> anyhow::Result<PreachingRecordDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let record = sela_core::update_preaching_record(
            &state,
            id,
            &preached_date,
            &location,
            audience_notes.as_deref(),
            duration_mins,
        )
        .context("Error al actualizar el registro de predicación")?;
        Ok(PreachingRecordDto::from(record))
    })
    .await
    .context("Fallo en la tarea bloqueante de update_preaching_record")?
}

/// Elimina un registro de predicación por su identificador `id`.
pub async fn delete_preaching_record(id: i64) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::delete_preaching_record(&state, id)
            .context("Error al eliminar el registro de predicación")
    })
    .await
    .context("Fallo en la tarea bloqueante de delete_preaching_record")?
}

/// Genera en memoria una presentación HTML 16:9 autocontenida a partir del título y Markdown de un sermón.
pub async fn generate_sermon_slides_html(
    title: String,
    markdown_body: String,
) -> anyhow::Result<SlideDeckExportDto> {
    tokio::task::spawn_blocking(move || {
        let export = sela_core::generate_sermon_slides_html(&title, &markdown_body)
            .context("Error al generar las diapositivas HTML del sermón")?;
        Ok(SlideDeckExportDto::from(export))
    })
    .await
    .context("Fallo en la tarea bloqueante de generate_sermon_slides_html")?
}

/// Genera y exporta a disco una presentación HTML 16:9 autocontenida en `output_path`.
pub async fn export_sermon_slides_html(
    title: String,
    markdown_body: String,
    output_path: String,
) -> anyhow::Result<SlideDeckExportDto> {
    tokio::task::spawn_blocking(move || {
        let export = sela_core::export_sermon_slides_html(&title, &markdown_body, &output_path)
            .context("Error al exportar las diapositivas HTML del sermón")?;
        Ok(SlideDeckExportDto::from(export))
    })
    .await
    .context("Fallo en la tarea bloqueante de export_sermon_slides_html")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let full_record = sela_core::PreachingRecord {
            id: 42,
            note_id: "sermon-esperanza".to_string(),
            preached_date: "2026-11-28".to_string(),
            location: "Iglesia Central".to_string(),
            audience_notes: Some("Congregación receptiva; énfasis en Jn 3:16".to_string()),
            duration_mins: Some(38),
        };
        assert_eq!(
            PreachingRecordDto::from(full_record),
            PreachingRecordDto {
                id: 42,
                note_id: "sermon-esperanza".to_string(),
                preached_date: "2026-11-28".to_string(),
                location: "Iglesia Central".to_string(),
                audience_notes: Some("Congregación receptiva; énfasis en Jn 3:16".to_string()),
                duration_mins: Some(38),
            }
        );

        let minimal_record = sela_core::PreachingRecord {
            id: 7,
            note_id: "sermon-gracia".to_string(),
            preached_date: "2026-10-10".to_string(),
            location: "Capilla Norte".to_string(),
            audience_notes: None,
            duration_mins: None,
        };
        assert_eq!(
            PreachingRecordDto::from(minimal_record),
            PreachingRecordDto {
                id: 7,
                note_id: "sermon-gracia".to_string(),
                preached_date: "2026-10-10".to_string(),
                location: "Capilla Norte".to_string(),
                audience_notes: None,
                duration_mins: None,
            }
        );

        let generated_deck = sela_core::SlideDeckExport {
            title: "La Esperanza Bienaventurada".to_string(),
            slide_count: 3,
            html_document: "<!DOCTYPE html><html><body>...</body></html>".to_string(),
            output_path: None,
        };
        assert_eq!(
            SlideDeckExportDto::from(generated_deck),
            SlideDeckExportDto {
                title: "La Esperanza Bienaventurada".to_string(),
                slide_count: 3,
                html_document: "<!DOCTYPE html><html><body>...</body></html>".to_string(),
                output_path: None,
            }
        );

        let exported_deck = sela_core::SlideDeckExport {
            title: "La Esperanza Bienaventurada".to_string(),
            slide_count: 3,
            html_document: "<!DOCTYPE html><html><body>...</body></html>".to_string(),
            output_path: Some("/tmp/esperanza.html".to_string()),
        };
        assert_eq!(
            SlideDeckExportDto::from(exported_deck),
            SlideDeckExportDto {
                title: "La Esperanza Bienaventurada".to_string(),
                slide_count: 3,
                html_document: "<!DOCTYPE html><html><body>...</body></html>".to_string(),
                output_path: Some("/tmp/esperanza.html".to_string()),
            }
        );
    }
}
