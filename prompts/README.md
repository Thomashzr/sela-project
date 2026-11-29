# Guía de Prompts — Sela (Ciclo C-B-U-R)

1. **Un chat limpio por micro-prompt:** Al pasar `cargo test` o `dart analyze`, hacé `git commit` y abrí un chat nuevo.
2. **Respetá el subagente indicado:** Cada prompt especifica qué subagente usar para ahorrar tokens (`@ffi-bridge-engineer` y `@flutter-ui-craftsman` usan modelo rápido; `@rust-core-architect` y `@qa-code-reviewer` usan modelo de alto razonamiento).
3. **No saltes codegen:** Tras cada prompt de Bridge, corré `flutter_rust_bridge_codegen generate` antes de pasar a Flutter.
