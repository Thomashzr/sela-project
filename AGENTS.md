# AGENTS.md — Sela (Flutter + Rust, Licencia MIT)

> **Propósito:** Fuente de verdad obligatoria para todos los agentes y subagentes que trabajen en **Sela**. Leelo completo antes de proponer o modificar código.

## 1. Visión, Licencia y Separación Legal

- **Proyecto:** **Sela** — Software open source de escritorio (Linux, Windows, macOS) bajo licencia **MIT**.
- **Alcance:** Estudio bíblico multi-versión (módulos MyBible `.SQLite3`), Comentario Bíblico Adventista (CBA), escritos de Elena de White (EGW con códigos de cita `{CS 423.1}`), Escuela Sabática offline (`Adventech/sabbath-school-lessons`), descarga de módulos vía repositorios (`registry.json`), biblioteca PDF/EPUB, notas Markdown con *backlinks*, *Link Sets* y Modo Púlpito.
- **Separación legal obligatoria (Motor vs. Contenido):** Este repositorio contiene **únicamente el motor open source**. NUNCA commitear archivos `.SQLite3` de Biblias con copyright, el CBA ni libros comerciales. El catálogo por defecto apunta solo a fuentes abiertas/dominio público; el usuario agrega repositorios externos (`registry.json` o MyBible `.registry.json`) desde la UI.
- **Stack cerrado:**
  - **Backend / Motor:** Rust (Edition 2021+, Cargo Workspace en `rust/`: `sela_core` y `sela_bridge`).
  - **Puente FFI:** `flutter_rust_bridge` **v2** (prohibido usar sintaxis v1).
  - **Frontend Nativo:** Flutter Desktop (Dart 3+, `flutter_riverpod`, `multi_split_view`, `appflowy_editor`, `pdfrx`, `flutter_widget_from_html_core`, `window_manager`).
  - **Almacenamiento:** Módulos MyBible en solo lectura (`SQLITE_OPEN_READ_ONLY`), base `user_data.sqlite3` (con FTS5) y notas/sermones en archivos `.md` planos con *frontmatter* YAML.

## 2. Arquitectura de 3 Capas (Reglas de Frontera)

```text
[Flutter UI (lib/)]  --->  [Bridge FFI (rust/crates/bridge)]  --->  [Core (rust/crates/core)]
                                                                           |
                                                             [SQLite3 RO / user_data / .md / HTTP]
```

1. **`rust/crates/core` (`sela_core`):** 100% agnóstico a Flutter y FFI. Prohibido importar `flutter_rust_bridge`. Contiene SQL, FTS5, parsers (MyBible, citas ES, EGW `{CS 423.1}`), cliente de repositorios (`reqwest` + `zip`), cliente de Escuela Sabática, extracción PDF/EPUB y grafo de backlinks.
2. **`rust/crates/bridge` (`sela_bridge`):** Capa delgada. Solo DTOs planos (`String`, `i32`, `i64`, `u64`, `bool`, `Vec<T>`, `Option<T>`) y `pub async fn` que delegan en `sela_core`. Prohibido SQL o lógica de negocio aquí.
3. **`lib/` (Flutter):** Capa visual y estado (`flutter_riverpod`). Prohibido tocar SQLite, HTTP de módulos o parsear `.md`/`.SQLite3` desde Dart. **NUNCA editar `lib/src/rust/` manualmente.**

## 3. Flujo Obligatorio: Ciclo C-B-U-R y Asignación de Subagentes

Avanzar estrictamente en este orden y validar cada compuerta antes de continuar:

1. **Core (C) — `@rust-core-architect` (Modelo Alto):** Lógica en `rust/crates/core` + tests con SQLite `:memory:` / `tempfile`.
   - *Compuerta:* `cd rust && cargo test --workspace && cargo clippy --workspace -- -D warnings`.
2. **Bridge (B) — `@ffi-bridge-engineer` (Modelo Rápido):** DTOs y endpoints en `rust/crates/bridge/src/api/` según `docs/specs/ffi_contracts.md`.
   - *Compuerta:* `flutter_rust_bridge_codegen generate` + `cd rust && cargo check --workspace`.
3. **UI State (U-1) — `@flutter-ui-craftsman` (Modelo Rápido):** Providers Riverpod en `lib/features/<feature>/providers/` sobre las firmas reales generadas en `lib/src/rust/api/`.
   - *Compuerta:* `dart analyze` con 0 errores.
4. **UI View (U-2) — `@flutter-ui-craftsman` (Modelo Rápido; escalar a Alto solo en editor/split-view):** Widgets minimalistas en `lib/features/<feature>/widgets/`.
   - *Compuerta:* `dart analyze && flutter test`.
5. **Auditoría (QA) — `@qa-code-reviewer` (Modelo Alto):** Revisión del `git diff` al cerrar cada fase o feature crítica.

## 4. Reglas Innegociables de Código

### Rust
- **Cero `.unwrap()` / `.expect()`** en código de producción (permitidos solo en `#[cfg(test)]`).
- Errores tipados con `thiserror` en `sela_core`; `anyhow::Result<T>` en `sela_bridge`.
- Abrir módulos externos MyBible siempre con `OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX`.
- Consultas SQL parametrizadas (`params![]`). Prohibido interpolar input de usuario en SQL.
- Operaciones bloqueantes de SQLite o disco dentro de `async fn` deben correr en `tokio::task::spawn_blocking`.
- HTTP en `reqwest` siempre con `rustls-tls` (sin dependencia de OpenSSL del sistema) y validación SHA-256 al descargar módulos cuando el manifiesto incluya hash.

### Flutter / Dart
- **Estética:** Minimalista estilo macOS / Material 3 neutro (grises en modo claro/oscuro, bordes `1px`, `elevation: 0`). Ver `.agent/skills/minimalist-desktop-ui/SKILL.md`.
- Usar `const` constructors siempre que sea posible.
- Toda sincronización entre paneles pasa por `linkSetProvider(linkSetId)` en Riverpod.

## 5. Documentos de Referencia

- Arquitectura y flujos: `docs/specs/architecture.md`
- Patrones y sistema visual: `docs/specs/patterns_and_rules.md`
- Esquema SQL y formato MyBible: `docs/specs/db_schema.sql`
- Contratos FFI (DTOs y firmas): `docs/specs/ffi_contracts.md`
- Roadmap MVP a v1.0: `docs/specs/roadmap_mvp.md`
