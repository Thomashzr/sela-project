# Prompts v1.1 — Fase 9: Optimización de Rendimiento (Rust + Flutter) y QA Final

---

## Prompt 9.1 — Optimización de `sela_core` (Rust)
**Subagente:** `@rust-core-architect` (Neon)

> Lee `.agent/skills/rust-performance-optimization/SKILL.md`.
> Audita y optimiza `rust/crates/core/`:
> 1. Implementa/verifica caché LRU acotado de conexiones `SQLITE_OPEN_READ_ONLY` para módulos MyBible (Biblias, comentarios, diccionarios) y `prepare_cached` en queries frecuentes.
> 2. Verifica `std::sync::LazyLock` en todas las `Regex`.
> 3. Configura `PRAGMA cache_size=-16000` y `mmap_size=67108864` en `user_data.sqlite3` y `[profile.release]` (`lto = "thin"`, `codegen-units = 1`, `strip = true`, `opt-level = 3`).
> 4. Agrega tests de latencia para `get_chapter`, `get_commentaries_for_verse`, `lookup_dictionary` y `search_global`.
> 5. Ejecuta `cd rust && cargo test --workspace && cargo clippy --workspace -- -D warnings`.

---

## Prompt 9.2 — Optimización de `lib/` (Flutter Desktop)
**Subagente:** `@flutter-ui-craftsman` (Neon)

> Lee `.agent/skills/flutter-performance-optimization/SKILL.md`.
> Audita y optimiza `lib/`:
> 1. Asegura `ListView.builder` / `SliverList.builder` en vistas largas (Biblia, Favoritos/Resaltados, Búsqueda, Diccionario) y `RepaintBoundary` en cada panel de `multi_split_view`.
> 2. Convierte `ref.watch(...)` amplios a `.select(...)` donde eviten rebuilds innecesarios.
> 3. Verifica `dispose()` en todos los `ScrollController`, `TextEditingController`, `FocusNode` y `Timer`.
> 4. Ejecuta `dart analyze && flutter test`.

---

## Prompt 9.3 — Auditoría Final de Release v1.1 (QA)
**Subagente:** `@qa-code-reviewer` (Neon)

> Audita el `git diff` completo de v1.1 verificando:
> 1. Migración DB segura de `highlight_categories` y `favorite_verses` sin pérdida de datos v1.0.
> 2. Seguridad Rust (cero `.unwrap()` en prod, SQL parametrizado, Zip Slip, RO en diccionarios).
> 3. Coincidencia exacta de versiones de `flutter_rust_bridge` v2 entre Rust y Dart, cumplimiento Material 3, i18n completo y cero archivos con copyright en `git status`.
> Entrega el reporte final de cierre v1.1.
