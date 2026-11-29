---
description: Regenera bindings de flutter_rust_bridge v2 y valida compilación de Rust y Dart (usar con modelo rápido).
---
# Workflow: Regenerar FFI

1. `flutter_rust_bridge_codegen generate`
2. `cd rust && cargo clippy --workspace -- -D warnings && cargo test --workspace`
3. `dart analyze`
