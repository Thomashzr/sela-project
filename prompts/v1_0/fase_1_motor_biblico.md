# Prompts — Fase 1: Motor Bíblico y Lector Multi-Versión

## Prompt 1.1 — Parser de Referencias Bíblicas en Español (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` y `.agent/skills/spanish-bible-citations/SKILL.md`.
> Implementa `rust/crates/core/src/parser/reference.rs` con el mapa de los 66 libros en español a numeración MyBible (`10`..`730`), soportando tildes, abreviaturas, rangos (`1 Co 13:4-7`) y libros de 1 capítulo (`Jud 24`).
> Escribe al menos 15 tests unitarios y ejecuta `cd rust && cargo test -p sela_core && cargo clippy -p sela_core -- -D warnings`.

## Prompt 1.2 — Lector MyBible RO y Migraciones de `user_data.sqlite3` (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` y `.agent/skills/mybible-sqlite-parser/SKILL.md`.
> 1. Implementa `rust/crates/core/src/storage/user_db.rs` con migraciones versionadas (`PRAGMA user_version`), WAL y tablas `module_sources`, `modules`, `highlights`.
> 2. Implementa `rust/crates/core/src/modules/mybible.rs`: apertura estricta `SQLITE_OPEN_READ_ONLY`, autodetección de tipo por `sqlite_master`, lectura de `info`/`books`/`verses`, limpieza de etiquetas MyBible (`plain_text` + `rich_html`) e `import_module` con SHA-256.
> 3. Tests unitarios con módulo sintético en `tempfile`. Ejecuta `cargo test -p sela_core`.

## Prompt 1.3 — API Bíblica en el Puente FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Modelo Rápido)

> Lee `docs/specs/ffi_contracts.md` (sección 2).
> Implementa `rust/crates/bridge/src/api/bible.rs` (`list_modules`, `import_module`, `get_books`, `get_chapter`, `parse_reference` con `#[frb(sync)]`).
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

## Prompt 1.4 — Estado Riverpod del Lector Bíblico (UI State)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> Lee `lib/src/rust/api/bible.dart`.
> Crea `lib/features/bible_reader/providers/bible_providers.dart` con `bibleModulesProvider`, `activeBiblePositionProvider` (con `jumpToQuery` usando `parseReference`), `currentChapterProvider` y `readingFontSizeProvider`.
> Ejecuta `dart analyze`.

## Prompt 1.5 — Interfaz del Lector Bíblico (UI View)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> Lee `.agent/skills/minimalist-desktop-ui/SKILL.md`.
> Crea `bible_toolbar.dart` (selector de versión, salto rápido `Jn 3:16`, selector libro/capítulo, `A-`/`A+`, importar `.SQLite3` con `file_picker`) y `bible_chapter_view.dart` (columna centrada `maxWidth: 720`, fuente serif `1.65`, números en superíndice).
> Reemplaza la pantalla de diagnóstico en `main.dart` y ejecuta `dart analyze && flutter test`.
