---
name: rust-performance-optimization
description: Técnicas concretas para optimizar rendimiento, memoria, SQLite/FTS5 y concurrencia en sela_core (Rust).
---
# Skill: Rust Performance Optimization (sela_core)

1. **Caché LRU de conexiones SQLite RO:** Mantener un caché acotado (8–12 handles) de conexiones `SQLITE_OPEN_READ_ONLY` para módulos MyBible (Biblias, comentarios, diccionarios) y usar `conn.prepare_cached(...)`.
2. **PRAGMAs de rendimiento en `user_data.sqlite3`:** `journal_mode=WAL; synchronous=NORMAL; cache_size=-16000; mmap_size=67108864; temp_store=MEMORY;`.
3. **FTS5 con BM25 en SQL:** Ordenar con `ORDER BY bm25(global_fts)` y paginar con `LIMIT`/`OFFSET` directo en SQLite; jamás filtrar miles de filas en Rust.
4. **Regex en `std::sync::LazyLock`:** Cero `Regex::new(...)` dentro de loops o funciones calientes.
5. **Concurrencia Tokio limpia:** Todo SQLite/disco/ZIP/PDF en `tokio::task::spawn_blocking`; nunca sostener un `MutexGuard` cruzando un `.await`.
6. **Allocations y perfil Release:** `String::with_capacity` / `Cow<'_, str>` en el sanitizador HTML; `[profile.release]` con `lto = "thin"`, `codegen-units = 1`, `strip = true`, `opt-level = 3`.
7. **Medición:** Tests de latencia para `get_chapter` (<5 ms), `get_commentaries_for_verse` (<10 ms), `lookup_dictionary` (<5 ms) y `search_global` (<50 ms).
