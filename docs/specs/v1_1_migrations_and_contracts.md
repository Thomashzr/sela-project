# Especificación Técnica — Sela v1.1

> Complementa `docs/specs/db_schema.sql` y `docs/specs/ffi_contracts.md` sin romper compatibilidad con los datos existentes de v1.0.

## 1. Migración de Base de Datos (`user_data.sqlite3` — `PRAGMA user_version`)

### A. Categorías de resaltado personalizadas
En v1.0, `highlights.category` tenía un `CHECK` fijo. En la migración v1.1:
1. Crear tabla `highlight_categories`:
```sql
CREATE TABLE IF NOT EXISTS highlight_categories (
    id          TEXT PRIMARY KEY,          -- ej: "promesa", "cat_uuid"
    name        TEXT NOT NULL,             -- ej: "Promesa", "Cristología"
    color_hex   TEXT NOT NULL,             -- ej: "#4ADE80"
    sort_order  INTEGER NOT NULL DEFAULT 0,
    is_default  INTEGER NOT NULL DEFAULT 0,
    created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
```
2. Precargar las 5 categorías iniciales (`promesa`, `profecia`, `doctrina`, `aplicacion`, `investigar`).
3. Migrar `highlights` (recrear tabla en transacción segura) reemplazando `category CHECK(...)` por `category_id TEXT NOT NULL REFERENCES highlight_categories(id) ON DELETE RESTRICT`, preservando todos los subrayados previos.

### B. Versículos Favoritos (`favorite_verses`)
Permite marcar versículos como favoritos de forma independiente o combinada con las categorías de resaltado:
```sql
CREATE TABLE IF NOT EXISTS favorite_verses (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    book_number INTEGER NOT NULL,
    chapter     INTEGER NOT NULL,
    verse       INTEGER NOT NULL,
    short_note  TEXT,
    created_at  TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(book_number, chapter, verse)
);
CREATE INDEX IF NOT EXISTS idx_favorites_ref ON favorite_verses(book_number, chapter, verse);
```

### C. Configuración persistente (`app_settings`)
Usar la tabla existente `app_settings(key, value_json)` con claves estandarizadas:
- `ui.theme_mode`: `"system" | "light" | "dark"`
- `ui.seed_color`: `"#3F51B5"` (hex para `ColorScheme.fromSeed` en Material 3)
- `ui.locale`: `"es" | "en"`
- `reading.font_family`: `"Literata" | "Merriweather" | "Inter" | "System"`
- `reading.font_size`: `17.0`
- `reading.line_height`: `1.65`
- `reading.default_bible_id`: `"rv1909"`
- `reading.commentary_scroll_sync`: `true`
- `dictionary.open_mode`: `"popover" | "panel" | "both"` (comportamiento al hacer clic en Strong o buscar palabra desde el lector)
- `editor.autosave_ms`: `800`

---

## 2. Nuevos Contratos FFI (`rust/crates/bridge/src/api/`)

### `api/dictionary.rs` — Módulo de Diccionarios (`.dictionary.SQLite3`)
```rust
pub struct DictionaryEntryDto {
    pub module_id: String,
    pub module_short_name: String,
    pub topic: String,          // ej: "G2316" o "Santuario"
    pub definition_html: String,
}

pub async fn lookup_dictionary(
    query: String,
    module_ids: Vec<String>,    // vacío = todos los diccionarios instalados
) -> anyhow::Result<Vec<DictionaryEntryDto>>;

pub async fn search_dictionary_topics(
    prefix: String,
    module_id: Option<String>,
    limit: u32,
) -> anyhow::Result<Vec<String>>;
```

### `api/study.rs` — Ampliaciones v1.1 (Categorías, Favoritos y Búsqueda BM25)
```rust
pub struct HighlightCategoryDto {
    pub id: String,
    pub name: String,
    pub color_hex: String,
    pub sort_order: i32,
    pub is_default: bool,               // true = categoría sembrada inicialmente (también se puede eliminar)
}

pub struct SavedVerseItemDto {
    pub book_number: i32,
    pub chapter: i32,
    pub verse: i32,
    pub reference_label: String,        // ej: "Juan 3:16"
    pub verse_text: String,             // resuelto desde la Biblia solicitada/por defecto
    pub is_favorite: bool,
    pub category_id: Option<String>,
    pub category_name: Option<String>,
    pub color_hex: Option<String>,
    pub short_note: Option<String>,
    pub updated_at: String,
}

pub async fn list_highlight_categories() -> anyhow::Result<Vec<HighlightCategoryDto>>;
pub async fn upsert_highlight_category(id: Option<String>, name: String, color_hex: String, sort_order: i32) -> anyhow::Result<HighlightCategoryDto>;
pub async fn delete_highlight_category(id: String, reassign_to_id: Option<String>) -> anyhow::Result<()>;

pub async fn toggle_favorite_verse(book_number: i32, chapter: i32, verse: i32, short_note: Option<String>) -> anyhow::Result<bool>;
pub async fn list_saved_verses(
    bible_module_id: String,
    only_favorites: bool,
    category_id: Option<String>,
    sort_by: String,                    // "recent" | "canonical"
) -> anyhow::Result<Vec<SavedVerseItemDto>>;

// Ampliar VerseDto existente con:
// pub is_favorite: bool,
// pub highlight_category_id: Option<String>,

// Ampliar SearchFiltersDto existente con:
// pub book_number: Option<i32>,
// pub testament: Option<String>,       // "AT" | "NT"
// pub exact_phrase: bool,
```

### `api/settings.rs` — Configuración persistente
```rust
pub async fn get_all_settings() -> anyhow::Result<String>; // JSON serializado
pub async fn set_setting(key: String, value_json: String) -> anyhow::Result<()>;
```

---

## 3. Esquema Interno de Diccionarios MyBible (`.dictionary.SQLite3`)
- `info(name TEXT, value TEXT)`
- `dictionary(topic TEXT, definition TEXT)` (verificar columnas reales con `PRAGMA table_info(dictionary)`).
- Códigos Strong: buscar tanto exacto (`G2316`) como normalizado sin ceros a la izquierda (`G02316` <-> `G2316`) e insensible a mayúsculas (`COLLATE NOCASE`).
- Palabras sueltas desde click derecho: limpiar signos de puntuación (`,`, `.`, `;`, `:`, `¿`, `?`, `¡`, `!`, `«`, `»`, `"`) antes de consultar y hacer fallback a búsqueda por prefijo si no hay coincidencia exacta.

---

## 4. Política de Actualización de Dependencias (Prompt 6.0)
Antes de codificar v1.1, el agente debe auditar y actualizar a la versión estable más reciente y compatible:
- **Rust:** `rustup update stable`, evaluar compatibilidad de crates en `rust/Cargo.toml` (`rusqlite`, `tokio`, `reqwest`, `flutter_rust_bridge` v2, `pulldown-cmark`, `zip`, `notify`, `regex`, `thiserror`, `anyhow`, `epub`, `pdf-extract`) usando `cargo update` + `context7` MCP para evitar breaking changes no resueltos.
- **Flutter / Dart:** `flutter --version`, `flutter pub outdated`, actualizar `pubspec.yaml` (`flutter_riverpod`, `flutter_rust_bridge`, `multi_split_view`, `appflowy_editor`, `pdfrx`, `flutter_widget_from_html_core`, `window_manager`, `file_picker`, `path_provider`) manteniendo **exacta sincronización** entre la versión del crate `flutter_rust_bridge` en Cargo y el paquete `flutter_rust_bridge` en `pubspec.yaml` + CLI `flutter_rust_bridge_codegen`.
