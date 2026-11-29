use anyhow::Context;

use crate::api::app::app_state;

/// Resumen de una nota, sermón o ilustración almacenado en `<notes_dir>/`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NoteSummaryDto {
    pub id: String,
    pub title: String,
    pub note_type: String,
    pub file_path: String,
    pub tags: Vec<String>,
    pub updated_at: String,
}

impl From<sela_core::NoteSummary> for NoteSummaryDto {
    fn from(value: sela_core::NoteSummary) -> Self {
        Self {
            id: value.id,
            title: value.title,
            note_type: value.note_type,
            file_path: value.file_path,
            tags: value.tags,
            updated_at: value.updated_at,
        }
    }
}

/// Detalle completo de una nota, incluyendo sus metadatos y el cuerpo Markdown sin frontmatter.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NoteDetailDto {
    pub summary: NoteSummaryDto,
    pub markdown_body: String,
}

impl From<sela_core::NoteDetail> for NoteDetailDto {
    fn from(value: sela_core::NoteDetail) -> Self {
        Self {
            summary: NoteSummaryDto::from(value.summary),
            markdown_body: value.markdown_body,
        }
    }
}

/// Referencia inversa (*backlink*) de una nota/sermón que cita un versículo bíblico.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BacklinkDto {
    pub note_id: String,
    pub note_title: String,
    pub note_type: String,
    pub excerpt: String,
}

impl From<sela_core::Backlink> for BacklinkDto {
    fn from(value: sela_core::Backlink) -> Self {
        Self {
            note_id: value.note_id,
            note_title: value.note_title,
            note_type: value.note_type,
            excerpt: value.excerpt,
        }
    }
}

/// Resultado de resolver un comando slash (`/jn 3:16`, `/cba dn 8:14`, `/egw ...`) a Markdown citable.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CitationResolutionDto {
    pub header_label: String,
    pub content_markdown: String,
    pub source_uri: String,
}

impl From<sela_core::CitationResolution> for CitationResolutionDto {
    fn from(value: sela_core::CitationResolution) -> Self {
        Self {
            header_label: value.header_label,
            content_markdown: value.content_markdown,
            source_uri: value.source_uri,
        }
    }
}

/// Lista las notas indexadas en `user_data.sqlite3`, filtrando opcionalmente por `note_type`.
pub async fn list_notes(note_type: Option<String>) -> anyhow::Result<Vec<NoteSummaryDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let notes = sela_core::list_notes(&state, note_type.as_deref())
            .context("Error al listar las notas")?;
        Ok(notes.into_iter().map(NoteSummaryDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_notes")?
}

/// Lee el detalle completo (resumen + cuerpo Markdown) de una nota por su identificador.
pub async fn read_note(note_id: String) -> anyhow::Result<NoteDetailDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let detail = sela_core::read_note(&state, &note_id)
            .context("Error al leer el detalle de la nota")?;
        Ok(NoteDetailDto::from(detail))
    })
    .await
    .context("Fallo en la tarea bloqueante de read_note")?
}

/// Crea o actualiza una nota Markdown en disco de forma atómica e indexa sus backlinks y FTS5.
pub async fn save_note(
    note_id: Option<String>,
    title: String,
    note_type: String,
    tags: Vec<String>,
    markdown_body: String,
) -> anyhow::Result<NoteSummaryDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let summary = sela_core::save_note(
            &state,
            note_id.as_deref(),
            &title,
            &note_type,
            &tags,
            &markdown_body,
        )
        .context("Error al guardar la nota")?;
        Ok(NoteSummaryDto::from(summary))
    })
    .await
    .context("Fallo en la tarea bloqueante de save_note")?
}

/// Obtiene los *backlinks* de notas/sermones que citan el versículo indicado.
pub async fn get_backlinks_for_verse(
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> anyhow::Result<Vec<BacklinkDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let backlinks = sela_core::get_backlinks_for_verse(&state, book_number, chapter, verse)
            .context("Error al consultar backlinks para el versículo")?;
        Ok(backlinks.into_iter().map(BacklinkDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de get_backlinks_for_verse")?
}

/// Resuelve un comando slash bíblico o de comentario (`/jn 3:16`, `/cba dn 8:14`, `/egw ...`).
pub async fn resolve_citation_command(
    command: String,
    default_bible_id: String,
) -> anyhow::Result<CitationResolutionDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let resolved =
            sela_core::resolve_citation_command(&state, &command, &default_bible_id)
                .context("Error al resolver el comando de cita")?;
        Ok(CitationResolutionDto::from(resolved))
    })
    .await
    .context("Fallo en la tarea bloqueante de resolve_citation_command")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let core_summary = sela_core::NoteSummary {
            id: "note-123".to_string(),
            title: "Sermón sobre Juan 3:16".to_string(),
            note_type: "sermon".to_string(),
            file_path: "sermon-sobre-juan-3-16.md".to_string(),
            tags: vec!["evangelio".to_string(), "gracia".to_string()],
            updated_at: "2026-11-29T12:00:00Z".to_string(),
        };
        let dto_summary = NoteSummaryDto::from(core_summary.clone());
        assert_eq!(
            dto_summary,
            NoteSummaryDto {
                id: "note-123".to_string(),
                title: "Sermón sobre Juan 3:16".to_string(),
                note_type: "sermon".to_string(),
                file_path: "sermon-sobre-juan-3-16.md".to_string(),
                tags: vec!["evangelio".to_string(), "gracia".to_string()],
                updated_at: "2026-11-29T12:00:00Z".to_string(),
            }
        );

        let core_detail = sela_core::NoteDetail {
            summary: core_summary,
            markdown_body: "## Introducción\n\nTexto basado en Juan 3:16.".to_string(),
        };
        let dto_detail = NoteDetailDto::from(core_detail);
        assert_eq!(dto_detail.summary, dto_summary);
        assert_eq!(
            dto_detail.markdown_body,
            "## Introducción\n\nTexto basado en Juan 3:16."
        );

        let core_backlink = sela_core::Backlink {
            note_id: "note-123".to_string(),
            note_title: "Sermón sobre Juan 3:16".to_string(),
            note_type: "sermon".to_string(),
            excerpt: "Texto basado en Juan 3:16.".to_string(),
        };
        let dto_backlink = BacklinkDto::from(core_backlink);
        assert_eq!(
            dto_backlink,
            BacklinkDto {
                note_id: "note-123".to_string(),
                note_title: "Sermón sobre Juan 3:16".to_string(),
                note_type: "sermon".to_string(),
                excerpt: "Texto basado en Juan 3:16.".to_string(),
            }
        );

        let core_resolution = sela_core::CitationResolution {
            header_label: "Juan 3:16 (RVR60)".to_string(),
            content_markdown: "> Porque de tal manera amó Dios al mundo...".to_string(),
            source_uri: "bible://ref/500/3/16".to_string(),
        };
        let dto_resolution = CitationResolutionDto::from(core_resolution);
        assert_eq!(
            dto_resolution,
            CitationResolutionDto {
                header_label: "Juan 3:16 (RVR60)".to_string(),
                content_markdown: "> Porque de tal manera amó Dios al mundo...".to_string(),
                source_uri: "bible://ref/500/3/16".to_string(),
            }
        );
    }
}
