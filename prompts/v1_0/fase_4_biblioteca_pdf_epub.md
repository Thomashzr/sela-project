# Prompts — Fase 4: Biblioteca PDF/EPUB, Códigos EGW y Escuela Sabática Offline

## Prompt 4.1 — Ingesta PDF/EPUB con Códigos EGW `{CS 423.1}` (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` (`document_chunks`) y `.agent/skills/module-registries-and-egw/SKILL.md` (sección 4).
> 1. Habilita `epub` y `pdf-extract` en `rust/crates/core/Cargo.toml`.
> 2. Implementa `rust/crates/core/src/docs/ingestor.rs`: extracción por página (PDF) y por capítulo XHTML (EPUB), detección de códigos EGW (`{CS 423.1}`) guardándolos en `document_chunks.egw_ref_code`, indexación en `global_fts` y `resolve_doc_uri`.
> 3. Tests unitarios para extracción de códigos EGW y `resolve_doc_uri`. Ejecuta `cargo test -p sela_core`.

## Prompt 4.2 — Módulo Escuela Sabática Offline (`Adventech`) (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` (`sabbath_school_quarterlies`) y `.agent/skills/module-registries-and-egw/SKILL.md` (sección 3).
> Implementa `rust/crates/core/src/sabbath_school/mod.rs`:
> 1. `list_quarterlies(language, refresh_remote)`: consulta el índice en español de `Adventech/sabbath-school-lessons` y lo cruza con los trimestres ya descargados.
> 2. `download_quarterly(quarterly_id)`: descarga las lecciones del trimestre a `<data_dir>/modules/sabbath_school/<id>/` y las indexa en `global_fts`.
> 3. `get_day_lesson(quarterly_id, lesson_index, day_index)`: renderiza el Markdown a HTML y convierte automáticamente citas bíblicas detectadas en enlaces `<a href="bible://ref/...">`.
> 4. Tests unitarios sobre fixtures Markdown de una lección real. Ejecuta `cargo test -p sela_core`.

## Prompt 4.3 — Exponer Biblioteca y Escuela Sabática en FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Modelo Rápido)

> Lee `docs/specs/ffi_contracts.md` (sección 6).
> Implementa `rust/crates/bridge/src/api/library.rs` y `rust/crates/bridge/src/api/sabbath_school.rs`.
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

## Prompt 4.4 — Visor PDF/EPUB (Citas Vivas EGW) y Panel Escuela Sabática (UI)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> 1. Agrega `pdfrx` a `pubspec.yaml` y crea `pdf_reader_panel.dart` y `epub_reader_panel.dart` con botón "Copiar cita viva" (incluyendo código EGW `{CS 423.1}` cuando exista) e interceptación de links `doc://` en el editor de sermones.
> 2. Crea `lib/features/sabbath_school/widgets/sabbath_school_panel.dart` con selector de trimestre (botón descargar offline), barra de días (Sábado a Viernes) y renderizado HTML donde hacer clic en cualquier cita bíblica actualiza el Link Set activo.
> 3. Ejecuta `dart analyze && flutter test`.
