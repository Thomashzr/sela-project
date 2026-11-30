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
    pub book_number: Option<i32>,
    pub testament: Option<String>,
    pub exact_phrase: bool,
}

impl From<SearchFiltersDto> for sela_core::SearchFilters {
    fn from(value: SearchFiltersDto) -> Self {
        Self {
            source_types: value.source_types,
            source_ids: value.source_ids,
            limit: value.limit,
            offset: value.offset,
            book_number: value.book_number,
            testament: value.testament,
            exact_phrase: value.exact_phrase,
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
            book_number: value.book_number,
            testament: value.testament,
            exact_phrase: value.exact_phrase,
        }
    }
}

/// Categoría de resaltado (predefinida o personalizada).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HighlightCategoryDto {
    pub id: String,
    pub name: String,
    pub color_hex: String,
    pub sort_order: i32,
    pub is_default: bool,
}

impl From<sela_core::HighlightCategory> for HighlightCategoryDto {
    fn from(value: sela_core::HighlightCategory) -> Self {
        Self {
            id: value.id,
            name: value.name,
            color_hex: value.color_hex,
            sort_order: value.sort_order,
            is_default: value.is_default,
        }
    }
}

/// Versículo guardado (favorito y/o resaltado) con referencia legible y texto bíblico resuelto.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SavedVerseItemDto {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub reference_label: String,
    pub verse_text: String,
    pub is_favorite: bool,
    pub category_id: Option<String>,
    pub category_name: Option<String>,
    pub color_hex: Option<String>,
    pub short_note: Option<String>,
    pub updated_at: String,
}

impl From<sela_core::SavedVerseItem> for SavedVerseItemDto {
    fn from(value: sela_core::SavedVerseItem) -> Self {
        Self {
            book_number: value.book_number,
            chapter: value.chapter,
            verse: value.verse,
            reference_label: value.reference_label,
            verse_text: value.verse_text,
            is_favorite: value.is_favorite,
            category_id: value.category_id,
            category_name: value.category_name,
            color_hex: value.color_hex,
            short_note: value.short_note,
            updated_at: value.updated_at,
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

/// Lista las categorías de resaltado registradas en `user_data.sqlite3`.
pub async fn list_highlight_categories() -> anyhow::Result<Vec<HighlightCategoryDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let categories = sela_core::list_highlight_categories(&state)
            .context("Error al listar categorías de resaltado")?;
        Ok(categories
            .into_iter()
            .map(HighlightCategoryDto::from)
            .collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_highlight_categories")?
}

/// Crea o actualiza una categoría de resaltado en `user_data.sqlite3`.
pub async fn upsert_highlight_category(
    id: Option<String>,
    name: String,
    color_hex: String,
    sort_order: i32,
) -> anyhow::Result<HighlightCategoryDto> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let category = sela_core::upsert_highlight_category(
            &state,
            id.as_deref(),
            &name,
            &color_hex,
            sort_order,
        )
        .context("Error al guardar categoría de resaltado")?;
        Ok(HighlightCategoryDto::from(category))
    })
    .await
    .context("Fallo en la tarea bloqueante de upsert_highlight_category")?
}

/// Elimina una categoría de resaltado, reasignando opcionalmente sus subrayados.
pub async fn delete_highlight_category(
    id: String,
    reassign_to_id: Option<String>,
) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::delete_highlight_category(&state, &id, reassign_to_id.as_deref())
            .context("Error al eliminar categoría de resaltado")
    })
    .await
    .context("Fallo en la tarea bloqueante de delete_highlight_category")?
}

/// Alterna el estado de favorito de un versículo y devuelve si quedó marcado.
pub async fn toggle_favorite_verse(
    book_number: i32,
    chapter: i32,
    verse: i32,
    short_note: Option<String>,
) -> anyhow::Result<bool> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::toggle_favorite_verse(
            &state,
            book_number,
            chapter,
            verse,
            short_note.as_deref(),
        )
        .context("Error al alternar versículo favorito")
    })
    .await
    .context("Fallo en la tarea bloqueante de toggle_favorite_verse")?
}

/// Lista los versículos guardados (favoritos y/o resaltados) hidratando su texto bíblico.
pub async fn list_saved_verses(
    bible_module_id: String,
    only_favorites: bool,
    category_id: Option<String>,
    sort_by: String,
) -> anyhow::Result<Vec<SavedVerseItemDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let items = sela_core::list_saved_verses(
            &state,
            &bible_module_id,
            only_favorites,
            category_id.as_deref(),
            &sort_by,
        )
        .context("Error al listar versículos guardados")?;
        Ok(items.into_iter().map(SavedVerseItemDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_saved_verses")?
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
            book_number: Some(500),
            testament: Some("NT".to_string()),
            exact_phrase: true,
        };
        let core_filters = sela_core::SearchFilters::from(dto_filters.clone());
        assert_eq!(
            core_filters,
            sela_core::SearchFilters {
                source_types: vec!["bible".to_string(), "commentary".to_string()],
                source_ids: vec!["rvr60".to_string()],
                limit: 25,
                offset: 10,
                book_number: Some(500),
                testament: Some("NT".to_string()),
                exact_phrase: true,
            }
        );
        assert_eq!(SearchFiltersDto::from(core_filters), dto_filters);

        let core_category = sela_core::HighlightCategory {
            id: "cristologia".to_string(),
            name: "Cristología".to_string(),
            color_hex: "#60A5FA".to_string(),
            sort_order: 6,
            is_default: false,
        };
        assert_eq!(
            HighlightCategoryDto::from(core_category),
            HighlightCategoryDto {
                id: "cristologia".to_string(),
                name: "Cristología".to_string(),
                color_hex: "#60A5FA".to_string(),
                sort_order: 6,
                is_default: false,
            }
        );

        let core_saved = sela_core::SavedVerseItem {
            book_number: 500,
            chapter: 3,
            verse: 16,
            reference_label: "Juan 3:16".to_string(),
            verse_text: "Porque de tal manera amó Dios al mundo.".to_string(),
            is_favorite: true,
            category_id: Some("promesa".to_string()),
            category_name: Some("Promesa".to_string()),
            color_hex: Some("#FDE68A".to_string()),
            short_note: Some("Texto áureo".to_string()),
            updated_at: "2026-11-30 16:00:00".to_string(),
        };
        assert_eq!(
            SavedVerseItemDto::from(core_saved),
            SavedVerseItemDto {
                book_number: 500,
                chapter: 3,
                verse: 16,
                reference_label: "Juan 3:16".to_string(),
                verse_text: "Porque de tal manera amó Dios al mundo.".to_string(),
                is_favorite: true,
                category_id: Some("promesa".to_string()),
                category_name: Some("Promesa".to_string()),
                color_hex: Some("#FDE68A".to_string()),
                short_note: Some("Texto áureo".to_string()),
                updated_at: "2026-11-30 16:00:00".to_string(),
            }
        );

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
