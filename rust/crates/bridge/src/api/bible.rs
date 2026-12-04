use std::path::PathBuf;

use anyhow::Context;

use crate::api::app::app_state;

/// Resumen público de un módulo instalado.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModuleSummary {
    pub id: String,
    pub module_type: String,
    pub title: String,
    pub short_name: String,
    pub language: String,
    pub is_indexed: bool,
}

impl From<sela_core::ModuleSummary> for ModuleSummary {
    fn from(value: sela_core::ModuleSummary) -> Self {
        Self {
            id: value.id,
            module_type: value.module_type,
            title: value.title,
            short_name: value.short_name,
            language: value.language,
            is_indexed: value.is_indexed,
        }
    }
}

/// Información de un libro presente en un módulo bíblico.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BookInfo {
    pub book_number: i32,
    pub short_name: String,
    pub long_name: String,
    pub chapter_count: i32,
}

impl From<sela_core::BookInfo> for BookInfo {
    fn from(value: sela_core::BookInfo) -> Self {
        Self {
            book_number: value.book_number,
            short_name: value.short_name,
            long_name: value.long_name,
            chapter_count: value.chapter_count,
        }
    }
}

/// Versículo bíblico hidratado con texto plano, HTML enriquecido, subrayados y favoritos.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerseDto {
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

impl From<sela_core::Verse> for VerseDto {
    fn from(value: sela_core::Verse) -> Self {
        Self {
            book_number: value.book_number,
            chapter: value.chapter,
            verse: value.verse,
            plain_text: value.plain_text,
            rich_html: value.rich_html,
            highlight_category: value.highlight_category,
            highlight_color: value.highlight_color,
            is_favorite: value.is_favorite,
            highlight_category_id: value.highlight_category_id,
        }
    }
}

/// Referencia bíblica parseada y normalizada.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedReferenceDto {
    pub book_number: i32,
    pub chapter: i32,
    pub verse_start: Option<i32>,
    pub verse_end: Option<i32>,
    pub normalized_label: String,
}

impl From<sela_core::ParsedReference> for ParsedReferenceDto {
    fn from(value: sela_core::ParsedReference) -> Self {
        Self {
            book_number: value.book_number,
            chapter: value.chapter,
            verse_start: value.verse_start,
            verse_end: value.verse_end,
            normalized_label: value.normalized_label,
        }
    }
}

/// Lista los módulos instalados registrados en `user_data.sqlite3`.
pub async fn list_modules(module_type: Option<String>) -> anyhow::Result<Vec<ModuleSummary>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let modules = sela_core::list_modules(&state, module_type.as_deref())
            .context("Error al listar módulos instalados")?;
        Ok(modules.into_iter().map(ModuleSummary::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de list_modules")?
}

/// Importa un archivo `.SQLite3` de MyBible y lo registra en `user_data.sqlite3`.
pub async fn import_module(
    source_file_path: String,
    module_type: String,
) -> anyhow::Result<ModuleSummary> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let source_path = PathBuf::from(source_file_path);
        let summary = sela_core::import_module(&state, &source_path, &module_type)
            .context("Error al importar módulo .SQLite3")?;
        Ok(ModuleSummary::from(summary))
    })
    .await
    .context("Fallo en la tarea bloqueante de import_module")?
}

/// Obtiene la lista de libros de un módulo bíblico instalado.
pub async fn get_books(module_id: String) -> anyhow::Result<Vec<BookInfo>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let books = sela_core::get_books(&state, &module_id)
            .context("Error al obtener libros del módulo bíblico")?;
        Ok(books.into_iter().map(BookInfo::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de get_books")?
}

/// Obtiene los versículos de un capítulo desde un módulo bíblico hidratando subrayados.
pub async fn get_chapter(
    module_id: String,
    book_number: i32,
    chapter: i32,
) -> anyhow::Result<Vec<VerseDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let verses = sela_core::get_chapter(&state, &module_id, book_number, chapter)
            .context("Error al obtener versículos del capítulo")?;
        Ok(verses.into_iter().map(VerseDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de get_chapter")?
}

/// Parsea una referencia bíblica en español (ej. `"Jn 3:16"`, `"1 Co 13:4-7"`, `"Jud 24"`).
#[flutter_rust_bridge::frb(sync)]
pub fn parse_reference(input: String) -> anyhow::Result<ParsedReferenceDto> {
    let parsed = sela_core::parse_reference(&input).context("Error al parsear referencia bíblica")?;
    Ok(ParsedReferenceDto::from(parsed))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let core_module = sela_core::ModuleSummary {
            id: "rvr60".to_string(),
            module_type: "bible".to_string(),
            title: "Reina-Valera 1960".to_string(),
            short_name: "RVR60".to_string(),
            language: "es".to_string(),
            is_indexed: true,
        };
        let dto_module = ModuleSummary::from(core_module);
        assert_eq!(
            dto_module,
            ModuleSummary {
                id: "rvr60".to_string(),
                module_type: "bible".to_string(),
                title: "Reina-Valera 1960".to_string(),
                short_name: "RVR60".to_string(),
                language: "es".to_string(),
                is_indexed: true,
            }
        );

        let core_book = sela_core::BookInfo {
            book_number: 500,
            short_name: "Jn".to_string(),
            long_name: "Juan".to_string(),
            chapter_count: 21,
        };
        let dto_book = BookInfo::from(core_book);
        assert_eq!(
            dto_book,
            BookInfo {
                book_number: 500,
                short_name: "Jn".to_string(),
                long_name: "Juan".to_string(),
                chapter_count: 21,
            }
        );

        let core_verse = sela_core::Verse {
            book_number: 500,
            chapter: 3,
            verse: 16,
            plain_text: "Porque de tal manera amó Dios al mundo...".to_string(),
            rich_html: "<p>Porque de tal manera amó Dios al mundo...</p>".to_string(),
            highlight_category: Some("promesa".to_string()),
            highlight_color: Some("#FDE68A".to_string()),
            is_favorite: true,
            highlight_category_id: Some("promesa".to_string()),
        };
        let dto_verse = VerseDto::from(core_verse);
        assert_eq!(
            dto_verse,
            VerseDto {
                book_number: 500,
                chapter: 3,
                verse: 16,
                plain_text: "Porque de tal manera amó Dios al mundo...".to_string(),
                rich_html: "<p>Porque de tal manera amó Dios al mundo...</p>".to_string(),
                highlight_category: Some("promesa".to_string()),
                highlight_color: Some("#FDE68A".to_string()),
                is_favorite: true,
                highlight_category_id: Some("promesa".to_string()),
            }
        );

        let core_ref = sela_core::ParsedReference {
            book_number: 530,
            chapter: 13,
            verse_start: Some(4),
            verse_end: Some(7),
            normalized_label: "1 Corintios 13:4-7".to_string(),
        };
        let dto_ref = ParsedReferenceDto::from(core_ref);
        assert_eq!(
            dto_ref,
            ParsedReferenceDto {
                book_number: 530,
                chapter: 13,
                verse_start: Some(4),
                verse_end: Some(7),
                normalized_label: "1 Corintios 13:4-7".to_string(),
            }
        );
    }

    #[test]
    fn parse_reference_parses_valid_spanish_citations() {
        let single = parse_reference("Jn 3:16".to_string()).expect("referencia válida");
        assert_eq!(single.book_number, 500);
        assert_eq!(single.chapter, 3);
        assert_eq!(single.verse_start, Some(16));
        assert_eq!(single.verse_end, None);
        assert_eq!(single.normalized_label, "Juan 3:16");

        let range = parse_reference("1 Co 13:4-7".to_string()).expect("rango válido");
        assert_eq!(range.book_number, 530);
        assert_eq!(range.chapter, 13);
        assert_eq!(range.verse_start, Some(4));
        assert_eq!(range.verse_end, Some(7));
        assert_eq!(range.normalized_label, "1 Corintios 13:4-7");

        let single_chapter = parse_reference("Jud 24".to_string()).expect("libro de 1 capítulo");
        assert_eq!(single_chapter.book_number, 720);
        assert_eq!(single_chapter.chapter, 1);
        assert_eq!(single_chapter.verse_start, Some(24));
        assert_eq!(single_chapter.verse_end, None);
        assert_eq!(single_chapter.normalized_label, "Judas 1:24");
    }

    #[test]
    fn parse_reference_rejects_invalid_input() {
        assert!(parse_reference(String::new()).is_err());
        assert!(parse_reference("LibroInexistente 1:1".to_string()).is_err());
    }
}
