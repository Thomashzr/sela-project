# Contratos FFI — Sela (`rust/crates/bridge/src/api/`)

> **Regla:** Actualizar estos contratos en Rust antes de generar código Dart. Usar exclusivamente `flutter_rust_bridge` v2.

## 1. `api/app.rs` (Fase 0)
```rust
pub struct AppInfo {
    pub app_version: String,
    pub sqlite_version: String,
    pub fts5_enabled: bool,
    pub data_dir: String,
    pub notes_dir: String,
}
pub async fn init_app(data_dir: String, notes_dir: String) -> anyhow::Result<AppInfo>;
```

## 2. `api/bible.rs` (Fase 1)
```rust
pub struct ModuleSummary {
    pub id: String,
    pub module_type: String, // "bible" | "commentary" | "dictionary" | "pdf" | "epub"
    pub title: String,
    pub short_name: String,
    pub language: String,
    pub is_indexed: bool,
}
pub struct BookInfo {
    pub book_number: i32,
    pub short_name: String,
    pub long_name: String,
    pub chapter_count: i32,
}
pub struct VerseDto {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub plain_text: String,
    pub rich_html: String,
    pub highlight_category: Option<String>,
    pub highlight_color: Option<String>,
}
pub struct ParsedReferenceDto {
    pub book_number: i32,
    pub chapter: i32,
    pub verse_start: Option<i32>,
    pub verse_end: Option<i32>,
    pub normalized_label: String,
}
pub async fn list_modules(module_type: Option<String>) -> anyhow::Result<Vec<ModuleSummary>>;
pub async fn import_module(source_file_path: String, module_type: String) -> anyhow::Result<ModuleSummary>;
pub async fn get_books(module_id: String) -> anyhow::Result<Vec<BookInfo>>;
pub async fn get_chapter(module_id: String, book_number: i32, chapter: i32) -> anyhow::Result<Vec<VerseDto>>;
#[flutter_rust_bridge::frb(sync)]
pub fn parse_reference(input: String) -> anyhow::Result<ParsedReferenceDto>;
```

## 3. `api/study.rs` (Fase 2)
```rust
pub struct CommentaryEntryDto {
    pub module_id: String,
    pub module_short_name: String,
    pub range_label: String,
    pub html_content: String,
}
pub struct SearchFiltersDto {
    pub source_types: Vec<String>,
    pub source_ids: Vec<String>,
    pub limit: u32,
    pub offset: u32,
}
pub struct SearchHitDto {
    pub source_type: String,
    pub source_id: String,
    pub location_key: String,
    pub title_label: String,
    pub snippet_html: String,
}
pub async fn get_commentaries_for_verse(module_ids: Vec<String>, book_number: i32, chapter: i32, verse: i32) -> anyhow::Result<Vec<CommentaryEntryDto>>;
pub async fn upsert_highlight(book_number: i32, chapter: i32, verse: i32, category: String, color_hex: String, short_note: Option<String>) -> anyhow::Result<()>;
pub async fn remove_highlight(book_number: i32, chapter: i32, verse: i32) -> anyhow::Result<()>;
pub async fn search_global(query: String, filters: SearchFiltersDto) -> anyhow::Result<Vec<SearchHitDto>>;
```

## 4. `api/registry.rs` — Repositorios y Descarga de Módulos (Fase 2)
```rust
pub struct ModuleSourceDto {
    pub id: String,
    pub name: String,
    pub url: String,
    pub source_format: String, // "sela_v1" | "mybible_registry"
    pub enabled: bool,
    pub last_synced_at: Option<String>,
}
pub struct RemoteModuleDto {
    pub id: String,
    pub source_id: String,
    pub module_type: String,
    pub short_name: String,
    pub title: String,
    pub author: Option<String>,
    pub language: String,
    pub format: String,        // "mybible_zip" | "sqlite3" | "epub" | "pdf"
    pub download_url: String,
    pub sha256: Option<String>,
    pub size_bytes: Option<u64>,
    pub is_installed: bool,
}
pub struct DownloadProgressDto {
    pub module_id: String,
    pub stage: String,         // "downloading" | "verifying" | "extracting" | "indexing" | "done" | "error"
    pub progress_pct: f32,     // 0.0 .. 100.0
    pub message: String,
}
pub async fn list_module_sources() -> anyhow::Result<Vec<ModuleSourceDto>>;
pub async fn add_module_source(name: String, url: String, source_format: String) -> anyhow::Result<ModuleSourceDto>;
pub async fn remove_module_source(source_id: String) -> anyhow::Result<()>;
pub async fn fetch_remote_catalog(source_id: Option<String>) -> anyhow::Result<Vec<RemoteModuleDto>>;
pub async fn download_and_install_module(
    remote: RemoteModuleDto,
    sink: crate::frb_generated::StreamSink<DownloadProgressDto>,
) -> anyhow::Result<()>;
```

## 5. `api/notes.rs` (Fase 3)
```rust
pub struct NoteSummaryDto {
    pub id: String,
    pub title: String,
    pub note_type: String,
    pub file_path: String,
    pub tags: Vec<String>,
    pub updated_at: String,
}
pub struct NoteDetailDto {
    pub summary: NoteSummaryDto,
    pub markdown_body: String,
}
pub struct BacklinkDto {
    pub note_id: String,
    pub note_title: String,
    pub note_type: String,
    pub excerpt: String,
}
pub struct CitationResolutionDto {
    pub header_label: String,
    pub content_markdown: String,
    pub source_uri: String,
}
pub async fn list_notes(note_type: Option<String>) -> anyhow::Result<Vec<NoteSummaryDto>>;
pub async fn read_note(note_id: String) -> anyhow::Result<NoteDetailDto>;
pub async fn save_note(note_id: Option<String>, title: String, note_type: String, tags: Vec<String>, markdown_body: String) -> anyhow::Result<NoteSummaryDto>;
pub async fn get_backlinks_for_verse(book_number: i32, chapter: i32, verse: i32) -> anyhow::Result<Vec<BacklinkDto>>;
pub async fn resolve_citation_command(command: String, default_bible_id: String) -> anyhow::Result<CitationResolutionDto>;
```

## 6. `api/library.rs` y `api/sabbath_school.rs` (Fase 4)
```rust
// api/library.rs
pub struct DocLocationDto {
    pub module_id: String,
    pub module_title: String,
    pub file_path: String,
    pub locator: String,
    pub locator_label: String,
    pub egw_ref_code: Option<String>,
}
pub async fn get_document_path(module_id: String) -> anyhow::Result<String>;
pub async fn get_epub_chapter_html(module_id: String, chapter_index: u32) -> anyhow::Result<String>;
pub async fn resolve_doc_uri(uri: String) -> anyhow::Result<DocLocationDto>;

// api/sabbath_school.rs
pub struct QuarterlySummaryDto {
    pub id: String,            // ej: "es/2026-04"
    pub title: String,
    pub human_date: String,
    pub cover_url: Option<String>,
    pub is_downloaded: bool,
}
pub struct LessonDayDto {
    pub lesson_id: String,
    pub day_index: u32,
    pub title: String,
    pub date_label: String,
    pub html_content: String,  // Con citas convertidas a bible://ref/...
}
pub async fn list_sabbath_school_quarterlies(language: String, refresh_remote: bool) -> anyhow::Result<Vec<QuarterlySummaryDto>>;
pub async fn download_quarterly(quarterly_id: String) -> anyhow::Result<()>;
pub async fn get_sabbath_school_day(quarterly_id: String, lesson_index: u32, day_index: u32) -> anyhow::Result<LessonDayDto>;
```
