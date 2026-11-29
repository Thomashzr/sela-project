# Prompts — Fase 0: Cimientos y "Hola Mundo" FFI (Sela)

## Prompt 0.1 — Monorepo Flutter + Cargo Workspace (`sela_core`)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Lee `AGENTS.md` y `docs/specs/architecture.md`.
> 1. Crea el Cargo Workspace en `rust/` (`sela_core` y `sela_bridge`, licencia `MIT`) usando `docs/specs/config_templates/`.
> 2. En `sela_core`, crea `src/error.rs` (`CoreError` con `thiserror`) y `src/storage/mod.rs` con `check_sqlite_health() -> Result<(String, bool), CoreError>` validando `sqlite_version()` y FTS5 en `:memory:`.
> 3. Agrega tests unitarios y ejecuta `cd rust && cargo test -p sela_core && cargo clippy -p sela_core -- -D warnings`.

## Prompt 0.2 — Configurar `flutter_rust_bridge` v2 y `init_app`
**Subagente:** `@ffi-bridge-engineer` (Modelo Rápido)

> Lee `docs/specs/ffi_contracts.md` (sección 1) y `.agent/skills/frb-v2-bridge/SKILL.md`.
> 1. Crea `flutter_rust_bridge.yaml` desde `docs/specs/config_templates/`.
> 2. Implementa `rust/crates/bridge/src/api/app.rs` (`AppInfo` y `init_app`) inicializando `Arc<AppState>` en un `OnceLock` vía `tokio::task::spawn_blocking`.
> 3. Ejecuta `flutter_rust_bridge_codegen generate`, `cargo check --workspace` y `dart analyze lib/src/rust/`.

## Prompt 0.3 — App Shell Flutter Minimalista y Diagnóstico E2E
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> Lee `docs/specs/patterns_and_rules.md` y `.agent/skills/minimalist-desktop-ui/SKILL.md`.
> 1. Implementa `lib/app/theme/app_theme.dart` con `ThemeExtension<AppColors>` (claro/oscuro neutro gris, bordes `1px`, `elevation: 0`).
> 2. Configura `lib/main.dart` con `ProviderScope`, `window_manager` (título `"Sela"`, mínimo `960x640`) y `await RustLib.init()`.
> 3. Crea una pantalla temporal de diagnóstico que invoque `initApp(...)` y muestre versión SQLite, estado FTS5, ruta de datos y botón claro/oscuro.
> 4. Ejecuta `dart analyze`.
