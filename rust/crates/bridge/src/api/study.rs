use anyhow::Context;

use crate::api::app::app_state;

/// Entrada de comentario bíblico (CBA, EGW, etc.) para un versículo o rango.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CommentaryEntryDto {
    pub module_id: String,
    pub module_short_name: String,
    pub range_label: String,
    pub html_content: String,
}

impl From<sela_core::CommentaryEntry> for CommentaryEntryDto {
    fn from(value: sela_core::CommentaryEntry) -> Self {
        Self {
            module_id: value.module_id,
            module_short_name: value.module_short_name,
            range_label: value.range_label,
            html_content: value.html_content,
        }
    }
}

/// Filtros para la búsqueda global unificada en FTS5.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SearchFiltersDto {
    pub source_types: Vec<String>,
    pub source_ids: Vec<String>,
    pub limit: u32,
    pub offset: u32,
}

impl From<SearchFiltersDto> for sela_core::SearchFilters {
    fn from(value: SearchFiltersDto) -> Self {
        Self {
            source_types: value.source_types,
            source_ids: value.source_ids,
            limit: value.limit,
            offset: value.offset,
        }
    }
}

impl From<sela_core::SearchFilters> for SearchFiltersDto {
    fn from(value: sela_core::SearchFilters) -> Self {
        Self {
            source_types: value.source_types,
            source_ids: value.source_ids,
            limit: value.limit,
            offset: value.offset,
        }
    }
}

/// Resultado individual devuelto por la búsqueda global FTS5.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SearchHitDto {
    pub source_type: String,
    pub source_id: String,
    pub location_key: String,
    pub title_label: String,
    pub snippet_html: String,
}

impl From<sela_core::SearchHit> for SearchHitDto {
    fn from(value: sela_core::SearchHit) -> Self {
        Self {
            source_type: value.source_type,
            source_id: value.source_id,
            location_key: value.location_key,
            title_label: value.title_label,
            snippet_html: value.snippet_html,
        }
    }
}

/// Obtiene los comentarios aplicables a un versículo específico desde los módulos solicitados.
pub async fn get_commentaries_for_verse(
    module_ids: Vec<String>,
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> anyhow::Result<Vec<CommentaryEntryDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let entries =
            sela_core::get_commentaries_for_verse(&state, &module_ids, book_number, chapter, verse)
                .context("Error al obtener comentarios para el versículo")?;
        Ok(entries.into_iter().map(CommentaryEntryDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de get_commentaries_for_verse")?
}

/// Crea o actualiza un subrayado semántico para un versículo en `user_data.sqlite3`.
pub async fn upsert_highlight(
    book_number: i32,
    chapter: i32,
    verse: i32,
    category: String,
    color_hex: String,
    short_note: Option<String>,
) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::upsert_highlight(
            &state,
            book_number,
            chapter,
            verse,
            &category,
            &color_hex,
            short_note.as_deref(),
        )
        .context("Error al guardar subrayado del versículo")
    })
    .await
    .context("Fallo en la tarea bloqueante de upsert_highlight")?
}

/// Elimina el subrayado de un versículo en `user_data.sqlite3`.
pub async fn remove_highlight(
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::remove_highlight(&state, book_number, chapter, verse)
            .context("Error al eliminar subrayado del versículo")
    })
    .await
    .context("Fallo en la tarea bloqueante de remove_highlight")?
}

/// Ejecuta una búsqueda global FTS5 sobre módulos y contenidos indexados.
pub async fn search_global(
    query: String,
    filters: SearchFiltersDto,
) -> anyhow::Result<Vec<SearchHitDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let core_filters = sela_core::SearchFilters::from(filters);
        let hits = sela_core::search_global(&state, &query, &core_filters)
            .context("Error al ejecutar búsqueda global FTS5")?;
        Ok(hits.into_iter().map(SearchHitDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de search_global")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let core_entry = sela_core::CommentaryEntry {
            module_id: "cba_es".to_string(),
            module_short_name: "CBA".to_string(),
            range_label: "Juan 3:16-17".to_string(),
            html_content: "<p>Comentario sobre <a href=\"bible://ref/500/3/16\">Jn 3:16</a>.</p>"
                .to_string(),
        };
        let dto_entry = CommentaryEntryDto::from(core_entry);
        assert_eq!(
            dto_entry,
            CommentaryEntryDto {
                module_id: "cba_es".to_string(),
                module_short_name: "CBA".to_string(),
                range_label: "Juan 3:16-17".to_string(),
                html_content:
                    "<p>Comentario sobre <a href=\"bible://ref/500/3/16\">Jn 3:16</a>.</p>"
                        .to_string(),
            }
        );

        let dto_filters = SearchFiltersDto {
            source_types: vec!["bible".to_string(), "commentary".to_string()],
            source_ids: vec!["rvr60".to_string()],
            limit: 25,
            offset: 10,
        };
        let core_filters = sela_core::SearchFilters::from(dto_filters.clone());
        assert_eq!(
            core_filters,
            sela_core::SearchFilters {
                source_types: vec!["bible".to_string(), "commentary".to_string()],
                source_ids: vec!["rvr60".to_string()],
                limit: 25,
                offset: 10,
            }
        );
        assert_eq!(SearchFiltersDto::from(core_filters), dto_filters);

        let core_hit = sela_core::SearchHit {
            source_type: "bible".to_string(),
            source_id: "rvr60".to_string(),
            location_key: "500:3:16".to_string(),
            title_label: "Juan 3:16".to_string(),
            snippet_html: "Porque de tal manera <mark>amo</mark> Dios al mundo".to_string(),
        };
        let dto_hit = SearchHitDto::from(core_hit);
        assert_eq!(
            dto_hit,
            SearchHitDto {
                source_type: "bible".to_string(),
                source_id: "rvr60".to_string(),
                location_key: "500:3:16".to_string(),
                title_label: "Juan 3:16".to_string(),
                snippet_html: "Porque de tal manera <mark>amo</mark> Dios al mundo".to_string(),
            }
        );
    }
}
