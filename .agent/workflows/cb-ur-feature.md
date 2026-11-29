---
description: Implementa una rebanada vertical en Sela usando @sela-orchestrator y el ciclo C-B-U-R.
---
# Workflow: Feature C-B-U-R con Orquestador (Sela)

1. **Planificación (`@sela-orchestrator` — Gemini 4 Neon):** Leer `AGENTS.md`, `docs/specs/db_schema.sql` y `docs/specs/ffi_contracts.md`. No escribir código directo.
2. **Paso C (`@rust-core-architect` — Gemini 4 Neon · High):** Implementar en `rust/crates/core/` + tests unitarios.
   - Compuerta: `cd rust && cargo test -p sela_core && cargo clippy -p sela_core -- -D warnings`.
3. **Paso B (`@ffi-bridge-engineer` — Gemini 4 Hydrogen · Medium):** Exponer DTOs en `rust/crates/bridge/src/api/`.
   - Compuerta: `flutter_rust_bridge_codegen generate && cd rust && cargo check --workspace && dart analyze lib/src/rust/`.
4. **Paso U (`@flutter-ui-craftsman` — Gemini 4 Hydrogen · Medium; Neon en 2.4 y 3.3):** Crear providers Riverpod y widgets minimalistas leyendo las firmas reales generadas en `lib/src/rust/api/`.
   - Compuerta: `dart analyze && flutter test`.
5. **Paso QA (`@qa-code-reviewer` — Gemini 4 Neon · High):** Auditar `git diff` y devolver cualquier `[BLOQUEANTE]` al subagente correspondiente antes de sugerir el commit.
