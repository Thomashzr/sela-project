use anyhow::Context;

use crate::api::app::app_state;

/// Resumen de un trimestre de Escuela Sabática disponible local o remotamente.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QuarterlySummaryDto {
    pub id: String, // ej: "es/2026-04"
    pub title: String,
    pub human_date: String,
    pub cover_url: Option<String>,
    pub is_downloaded: bool,
}

impl From<sela_core::QuarterlySummary> for QuarterlySummaryDto {
    fn from(value: sela_core::QuarterlySummary) -> Self {
        Self {
            id: value.id,
            title: value.title,
            human_date: value.human_date,
            cover_url: value.cover_url,
            is_downloaded: value.is_downloaded,
        }
    }
}

/// Contenido renderizado de un día específico de lección de Escuela Sabática.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LessonDayDto {
    pub lesson_id: String,
    pub day_index: u32,
    pub title: String,
    pub date_label: String,
    pub html_content: String, // Con citas convertidas a bible://ref/...
}

impl From<sela_core::LessonDay> for LessonDayDto {
    fn from(value: sela_core::LessonDay) -> Self {
        Self {
            lesson_id: value.lesson_id,
            day_index: value.day_index,
            title: value.title,
            date_label: value.date_label,
            html_content: value.html_content,
        }
    }
}

/// Lista los trimestres de Escuela Sabática disponibles para `language`.
pub async fn list_sabbath_school_quarterlies(
    language: String,
    refresh_remote: bool,
) -> anyhow::Result<Vec<QuarterlySummaryDto>> {
    let state = app_state()?;
    let quarterlies = sela_core::list_quarterlies(&state, &language, refresh_remote)
        .await
        .context("Error al listar los trimestres de Escuela Sabática")?;
    Ok(quarterlies
        .into_iter()
        .map(QuarterlySummaryDto::from)
        .collect())
}

/// Descarga e indexa offline un trimestre completo de Escuela Sabática (ej. `"es/2026-04"`).
pub async fn download_quarterly(quarterly_id: String) -> anyhow::Result<()> {
    let state = app_state()?;
    sela_core::download_quarterly(&state, &quarterly_id)
        .await
        .context("Error al descargar el trimestre de Escuela Sabática")
}

/// Obtiene y renderiza un día concreto (`1..=7`) de una lección (`1..=14`) ya descargada.
pub async fn get_sabbath_school_day(
    quarterly_id: String,
    lesson_index: u32,
    day_index: u32,
) -> anyhow::Result<LessonDayDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let day = sela_core::get_day_lesson(&state, &quarterly_id, lesson_index, day_index)
            .context("Error al obtener la lección del día de Escuela Sabática")?;
        Ok(LessonDayDto::from(day))
    })
    .await
    .context("Fallo en la tarea bloqueante de get_sabbath_school_day")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let downloaded = sela_core::QuarterlySummary {
            id: "es/2026-04".to_string(),
            title: "El Gran Conflicto".to_string(),
            human_date: "Octubre · Noviembre · Diciembre 2026".to_string(),
            cover_url: Some(
                "https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png"
                    .to_string(),
            ),
            is_downloaded: true,
        };
        assert_eq!(
            QuarterlySummaryDto::from(downloaded),
            QuarterlySummaryDto {
                id: "es/2026-04".to_string(),
                title: "El Gran Conflicto".to_string(),
                human_date: "Octubre · Noviembre · Diciembre 2026".to_string(),
                cover_url: Some(
                    "https://sabbath-school.adventech.io/api/v2/es/quarterlies/2026-04/cover.png"
                        .to_string(),
                ),
                is_downloaded: true,
            }
        );

        let remote_only = sela_core::QuarterlySummary {
            id: "es/2026-03".to_string(),
            title: "Estudios sobre Romanos".to_string(),
            human_date: "Julio · Agosto · Septiembre 2026".to_string(),
            cover_url: None,
            is_downloaded: false,
        };
        assert_eq!(
            QuarterlySummaryDto::from(remote_only),
            QuarterlySummaryDto {
                id: "es/2026-03".to_string(),
                title: "Estudios sobre Romanos".to_string(),
                human_date: "Julio · Agosto · Septiembre 2026".to_string(),
                cover_url: None,
                is_downloaded: false,
            }
        );

        let lesson_day = sela_core::LessonDay {
            lesson_id: "es/2026-04/01".to_string(),
            day_index: 3,
            title: "El amor vence al conflicto".to_string(),
            date_label: "28/09/2026".to_string(),
            html_content: "<p>Lee <a href=\"bible://ref/500/3/16\">Jn. 3:16</a>.</p>".to_string(),
        };
        assert_eq!(
            LessonDayDto::from(lesson_day),
            LessonDayDto {
                lesson_id: "es/2026-04/01".to_string(),
                day_index: 3,
                title: "El amor vence al conflicto".to_string(),
                date_label: "28/09/2026".to_string(),
                html_content: "<p>Lee <a href=\"bible://ref/500/3/16\">Jn. 3:16</a>.</p>"
                    .to_string(),
            }
        );
    }
}
