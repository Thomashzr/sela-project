---
trigger: always_on
---
# Reglas Globales del Workspace — Sela (MIT)

1. **Leer `AGENTS.md` primero:** Respetar estrictamente las 3 capas (`sela_core` -> `sela_bridge` -> `lib/`).
2. **Ciclo C-B-U-R:** Nunca mezclar lógica Rust y widgets Flutter en un mismo paso sin pasar `cargo test` y regenerar FRB v2.
3. **FRB v2 únicamente:** Prohibido usar APIs de v1. Consultar `.agent/skills/frb-v2-bridge/SKILL.md` o MCP `context7`.
4. **Cero edición manual en `lib/src/rust/`:** Siempre modificar `rust/crates/bridge/src/api/` y correr `flutter_rust_bridge_codegen generate`.
5. **Módulos externos inmutables:** Abrir `.SQLite3` de MyBible exclusivamente con `SQLITE_OPEN_READ_ONLY`.
6. **Seguridad Rust y Red:** Cero `.unwrap()`/`.expect()` fuera de tests; SQL parametrizado (`params![]`); `reqwest` con `rustls-tls` y verificación SHA-256 al descargar módulos.
7. **Economía de tokens:** Delegar tareas mecánicas (Bridge FFI, widgets simples, formateo) a los subagentes con modelo rápido (`gemini-4-hydrogen`) y reservar los modelos de alto razonamiento (`gemini-4-neon`, escalando a `gemini-4-carbon` solo en bloqueos duros, o `claude-sonnet-5-5` como respaldo) para `sela_core`, concurrencia y auditorías QA.
8. **Verificación obligatoria:** Rust (`cargo test --workspace && cargo clippy --workspace -- -D warnings`), Bridge (`flutter_rust_bridge_codegen generate`), Flutter (`dart analyze && flutter test`).
