---
name: frb-v2-bridge
description: Convenciones de flutter_rust_bridge v2 para evitar sintaxis obsoleta de v1.
---
# Skill: flutter_rust_bridge v2

- Inicialización en `main.dart`: `await RustLib.init();`.
- Funciones puras en memoria (<1ms): `#[flutter_rust_bridge::frb(sync)]`.
- Operaciones SQLite/disco/HTTP: `pub async fn` delegando lo bloqueante a `tokio::task::spawn_blocking`.
- Progreso en streaming (descargas e indexación FTS5): `sink: crate::frb_generated::StreamSink<DownloadProgressDto>`.
- DTOs siempre owned (`String`, `Vec<T>`, `Option<T>`, `i32`, `u64`, `f32`).
