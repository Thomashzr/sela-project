# Prompts v1.1 — Fase 8: Módulo de Diccionarios (`.dictionary.SQLite3` y Strong)

---

## Prompt 8.1 — Motor de Diccionarios MyBible y Strong en Rust (Core)
**Subagente:** `@rust-core-architect` (Neon)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (sección 3) y `.agent/skills/mybible-sqlite-parser/SKILL.md`.
> 1. Implementa `rust/crates/core/src/modules/dictionary.rs`:
>    - Apertura estricta `SQLITE_OPEN_READ_ONLY` e inspección de columnas vía `PRAGMA table_info(dictionary)`.
>    - `lookup_dictionary(query, module_ids)`: limpia puntuación de palabras sueltas, normaliza códigos Strong (`G02316` <-> `G2316`, `H0430` <-> `H430`), busca coincidencia exacta `COLLATE NOCASE` y fallback por prefijo.
>    - `search_dictionary_topics(prefix, module_id, limit)`: autocompletado instantáneo.
>    - Indexación opcional en `global_fts` (`source_type = 'dictionary'`).
> 2. Tests unitarios con diccionario sintético en `tempfile` (palabras en español con signos de puntuación + códigos Strong G/H).
> 3. Ejecuta `cd rust && cargo test -p sela_core && cargo clippy -p sela_core -- -D warnings`.

---

## Prompt 8.2 — Exponer API de Diccionario en FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Hydrogen)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (`api/dictionary.rs`).
> Implementa `rust/crates/bridge/src/api/dictionary.rs` con `lookup_dictionary` y `search_dictionary_topics`.
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

---

## Prompt 8.3 — Panel de Diccionario, Popover y Comportamiento Configurable (UI)
**Subagente:** `@flutter-ui-craftsman` (Hydrogen)

> 1. Crea `lib/features/dictionary/providers/dictionary_providers.dart` y `lib/features/dictionary/widgets/dictionary_panel_view.dart`:
>    - Selector de diccionario (o "Todos"), buscador con autocompletado (`searchDictionaryTopics`) y visor HTML (`flutter_widget_from_html_core`) con enlaces `bible://ref/...` clicables (izquierdo + derecho contextual).
>    - Integrar en `multi_split_view` y en el `NavigationRail` M3.
> 2. Crea un helper unificado `openDictionaryLookup(context, ref, query, anchorPosition)` que lea `dictionary.open_mode` desde `settingsProvider`:
>    - `"popover"`: abre una tarjeta Material 3 flotante cerca de la palabra/Strong con botón "Abrir en panel".
>    - `"panel"`: actualiza (o abre si no está visible) el panel lateral de Diccionario con la búsqueda.
>    - `"both"`: muestra el popover flotante **y** actualiza el panel lateral de Diccionario al mismo tiempo.
> 3. Conecta este helper tanto al clic sobre códigos `strong://...` como a la acción "Buscar '<palabra>' en Diccionario" del click derecho en `bible_chapter_view.dart`.
> 4. Ejecuta `dart analyze && flutter test`.
