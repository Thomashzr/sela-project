# Prompts — Fase 3: Sermones, Comandos `/` y Backlinks (Cierre MVP)

## Prompt 3.1 — Repositorio Markdown, Backlinks y Watcher (Core)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `docs/specs/db_schema.sql` (`notes_index`, `note_backlinks`, `global_fts`).
> 1. Implementa `rust/crates/core/src/notes/repo.rs`: lectura/escritura atómica `.md` con YAML frontmatter, extracción de citas con `pulldown-cmark` + parser ES, actualización de `note_backlinks` y `global_fts`.
> 2. Implementa `notes/watcher.rs` con `notify` para reindexar cambios externos (Git/Syncthing).
> 3. Implementa `notes/citation_cmd.rs` para `/jn 3:16`, `/cba dn 8:14` y `/egw dn 8:14`.
> 4. Tests unitarios con `tempfile`. Ejecuta `cargo test -p sela_core`.

## Prompt 3.2 — API de Notas y Backlinks en FFI (Bridge)
**Subagente:** `@ffi-bridge-engineer` (Modelo Rápido)

> Lee `docs/specs/ffi_contracts.md` (sección 5).
> Implementa `rust/crates/bridge/src/api/notes.rs` e inicia el file watcher en `init_app`.
> Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

## Prompt 3.3 — Editor de Sermones con `appflowy_editor` y Comandos `/` (UI — Escalar a Modelo Alto)
**Subagente:** `@flutter-ui-craftsman` *(Recomendado: usar modelo Alto `gemini-4-neon` para esta tarea)*

> Agrega `appflowy_editor` a `pubspec.yaml` y crea `lib/features/notes_sermons/`:
> 1. `notes_providers.dart` con auto-guardado (debounce `800ms`).
> 2. `sermon_editor_panel.dart` con cabecera minimalista (título, tipo, etiquetas), `appflowy_editor` estilizado en grises neutros y soporte de comandos slash (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`) llamando a `resolveCitationCommand`.
> 3. Ejecuta `dart analyze`.

## Prompt 3.4 — Panel de Backlinks y Auditoría MVP (UI + QA)
**Subagente:** `@flutter-ui-craftsman` (Rápido) y luego `@qa-code-reviewer` (Alto)

> 1. (`@flutter-ui-craftsman`): Agrega la sección "Mis Notas y Sermones (Backlinks)" sincronizada al Link Set, mostrando extractos clicables para abrir la nota en el editor.
> 2. (`@qa-code-reviewer`): Audita el repositorio completo (Rust safety, SQL, Zip Slip, FRB v2, `.gitignore` legal) y entrega el reporte de cierre MVP.
