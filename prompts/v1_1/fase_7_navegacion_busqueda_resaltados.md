# Prompts v1.1 — Fase 7: Favoritos, Categorías Personalizadas, Búsqueda y Click Derecho

---

## Prompt 7.1 — Migración DB (Categorías + Favoritos) y Mejora FTS5/BM25 (Core)
**Subagente:** `@rust-core-architect` (Neon)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (secciones 1A, 1B y 2).
> 1. Agrega la migración versionada en `storage/user_db.rs`:
>    - Crea `highlight_categories` (con las 5 categorías iniciales), migra `highlights` a `category_id` preservando subrayados previos.
>    - Crea `favorite_verses(book_number, chapter, verse, short_note, created_at)`.
>    - Implementa CRUD de categorías (`list_highlight_categories`, `upsert_highlight_category`, `delete_highlight_category` con reasignación opcional), `toggle_favorite_verse` y `list_saved_verses(bible_module_id, only_favorites, category_id, sort_by)`.
>    - Enriquece `get_chapter` para incluir `is_favorite` y `highlight_category_id` en cada versículo.
> 2. Mejora `search/fts.rs` (`search_global`): filtros por `book_number`, `testament` (`AT`/`NT`), `exact_phrase`, ranking `ORDER BY bm25(global_fts)` y búsqueda por prefijo segura (`token*`).
> 3. Tests unitarios cubriendo migración desde v1.0, favoritos, categorías personalizadas y BM25. Ejecuta `cd rust && cargo test -p sela_core && cargo clippy -p sela_core -- -D warnings`.

---

## Prompt 7.2 — Exponer Favoritos, Categorías y Búsqueda Mejorada en FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Hydrogen)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (sección 2).
> Actualiza `rust/crates/bridge/src/api/study.rs` y `api/bible.rs` (`VerseDto`).
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

---

## Prompt 7.3 — Sección "Favoritos y Resaltados", Gestor de Categorías y Búsqueda Mejorada (UI)
**Subagente:** `@flutter-ui-craftsman` (Hydrogen)

> 1. **Sección Favoritos y Resaltados (`lib/features/favorites/widgets/favorites_and_highlights_view.dart`):**
>    - Accesible desde el `NavigationRail` M3 (y como panel opcional).
>    - Filtros con `FilterChip` / `SegmentedButton`: **Todos los marcados**, **Solo Favoritos (★)** y un chip por cada categoría (predefinidas y personalizadas con su punto de color).
>    - Buscador interno rápido, selector de orden (Más recientes / Orden bíblico) y botón "+" para gestionar categorías personalizadas (crear, renombrar, cambiar color, eliminar).
>    - Cada tarjeta muestra referencia, texto del versículo, insignia de favorito/categoría, nota breve y al hacer clic abre el versículo en el Link Set activo.
> 2. **Búsqueda de versículos mejorada (`command_palette_dialog.dart`):**
>    - Autocompletado de libros bíblicos al escribir (`"1 co"` -> `"1 Corintios"`).
>    - Filtros Material 3 por Testamento (Todo / AT / NT), Libro, Módulo y "Frase exacta", con salto exacto y breve pulso visual en el versículo destino.
> 3. Ejecuta `dart analyze`.

---

## Prompt 7.4 — Links al Versículo desde Notas y Sermones (UI)
**Subagente:** `@flutter-ui-craftsman` *(Recomendado: `gemini-4-neon`)*

> En `lib/features/notes_sermons/widgets/sermon_editor_panel.dart`:
> 1. Asegurate de que las citas insertadas con comandos `/` (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`) incluyan un enlace Markdown navegable (`[Juan 3:16](bible://ref/500/3/16)`), y detectá referencias bíblicas escritas en el documento para hacerlas clicables.
> 2. Al hacer **clic izquierdo** sobre cualquier enlace `bible://...` en una nota o sermón, navegar en el Link Set activo (o abrir un panel de Biblia si no hay ninguno abierto) hacia ese versículo exacto.
> 3. Ejecuta `dart analyze`.

---

## Prompt 7.5 — Menú Contextual con Click Derecho en Palabras, Versículos y Enlaces (UI)
**Subagente:** `@flutter-ui-craftsman` *(Recomendado: `gemini-4-neon` para detección de palabra bajo cursor)*

> 1. **Click derecho sobre enlaces bíblicos (`lib/shared/widgets/bible_link_context_menu.dart`):** conectar `onSecondaryTapDown` sobre cualquier enlace `bible://...` en notas, comentarios (CBA/EGW), Escuela Sabática, Favoritos y búsqueda con opciones:
>    - Abrir en este Link Set
>    - Abrir en un nuevo panel de Biblia (submenú con versiones instaladas)
>    - Abrir en Comentario (submenú con CBA, EGW, etc.)
>    - Copiar versículo / Copiar referencia
> 2. **Click derecho sobre palabras o versículos en `bible_chapter_view.dart`:**
>    - Detectar la palabra bajo el cursor (o el texto seleccionado) y el versículo correspondiente.
>    - Mostrar menú contextual Material 3 con:
>      - **Buscar "<palabra>" en Diccionario** (respetando `dictionary.open_mode`: popover, panel o ambos; si es un código Strong, consultar el código)
>      - **Agregar / Quitar de Favoritos (★)**
>      - **Resaltar con categoría** (submenú con todas las categorías personalizadas + quitar resaltado)
>      - **Abrir versículo en Comentario / Otra versión**
>      - **Crear nota vinculada a este versículo**
>      - **Copiar texto del versículo** y **Copiar referencia**
> 3. Ejecuta `dart analyze && flutter test`.
