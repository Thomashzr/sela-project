# Prompts — Fase 2: Estudio Sincronizado, Búsqueda FTS5 y Descarga de Módulos

## Prompt 2.1 — Comentarios MyBible (CBA/EGW), Subrayados y FTS5 (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` y `.agent/skills/mybible-sqlite-parser/SKILL.md`.
> 1. Implementa `rust/crates/core/src/modules/commentary.rs` con consulta de rangos usando `COALESCE(NULLIF(..., 0), ...)` y normalización de links `B:490 3:16` -> `bible://ref/490/3/16`.
> 2. Implementa `storage/highlights.rs` (enriqueciendo `get_chapter`) y `search/fts.rs` (`global_fts` con `unicode61 remove_diacritics 2`, indexado por lotes de 2000 filas y `search_global` con snippets `<mark>`).
> 3. Tests unitarios (rangos multi-versículo, búsqueda sin tildes y filtros). Ejecuta `cargo test -p sela_core`.

## Prompt 2.2 — Gestor de Repositorios y Descarga Streaming de Módulos (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` (`module_sources`) y `.agent/skills/module-registries-and-egw/SKILL.md` (secciones 1 y 2).
> Implementa `rust/crates/core/src/registry/mod.rs`:
> 1. CRUD de `module_sources` (incluyendo un repositorio por defecto con fuentes de dominio público).
> 2. Parser para manifiestos `sela_v1` (`registry.json`) y compatibilidad con `mybible_registry` (`*.registry.json`).
> 3. Descargador streaming con `reqwest` (`rustls-tls`) que reporte progreso vía callback (`downloading` -> `verifying` SHA-256 -> `extracting` con protección *Zip Slip* -> `indexing` FTS5 -> `done`) e instale el módulo en `<data_dir>/modules/`.
> 4. Tests unitarios para parseo de ambos formatos de manifiesto y protección *Zip Slip*. Ejecuta `cargo test -p sela_core`.

## Prompt 2.3 — Exponer APIs de Estudio y Repositorios en FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Modelo Rápido)

> Lee `docs/specs/ffi_contracts.md` (secciones 3 y 4).
> Implementa `rust/crates/bridge/src/api/study.rs` y `rust/crates/bridge/src/api/registry.rs` (usando `StreamSink<DownloadProgressDto>` para descargas).
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

## Prompt 2.4 — Workspace Multi-Panel y Link Sets (UI — Escalar a Modelo Alto)
**Subagente:** `@flutter-ui-craftsman` *(Recomendado: usar modelo Alto `gemini-4-neon` para esta tarea)*

> Lee `docs/specs/architecture.md` (flujo A) y `.agent/skills/minimalist-desktop-ui/SKILL.md`.
> 1. Crea `lib/features/workspace/providers/workspace_providers.dart` con `LinkSetId` (`none`, `a`, `b`, `c`), `linkSetProvider` y `workspacePanelsProvider`.
> 2. Crea `workspace_shell.dart` usando `multi_split_view` con divisores de `1px` y cabeceras minimalistas con badge de Link Set clicable.
> 3. Conecta `BibleReaderView` al Link Set de su panel. Ejecuta `dart analyze`.

## Prompt 2.5 — Panel de Comentarios (CBA/EGW) y Subrayado Semántico (UI)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> 1. Crea `lib/features/commentary/widgets/commentary_panel_view.dart` suscrito al `linkSetProvider`, renderizando con `flutter_widget_from_html_core` e interceptando enlaces `bible://ref/...`.
> 2. Añade selector de subrayado semántico (`promesa`, `profecia`, `doctrina`, `aplicacion`, `investigar`) en `bible_chapter_view.dart`.
> 3. Ejecuta `dart analyze`.

## Prompt 2.6 — Paleta `Ctrl+K` y Gestor de Descargas de Módulos (UI)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> 1. Crea `lib/features/search/widgets/command_palette_dialog.dart` (`Ctrl+K`, debounce `120ms`, salto rápido + resultados FTS5 con chips de filtro).
> 2. Crea `lib/features/module_store/widgets/module_store_dialog.dart`: pestañas "Catálogo" (filtros por Biblia, Comentario/CBA, EGW/Libros, búsqueda y botón Descargar con barra de progreso en vivo del `StreamSink`) y "Repositorios" (botón "Agregar URL de repositorio" eligiendo formato `sela_v1` o `mybible_registry`).
> 3. Ejecuta `dart analyze && flutter test`.
