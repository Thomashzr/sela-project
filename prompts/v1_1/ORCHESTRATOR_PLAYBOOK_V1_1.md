# Playbook del Orquestador — Sela v1.1 (Chats 11 a 17)

Continuación directa del Playbook de v1.0. Cada chat ejecuta una rebanada vertical completa, pasa todas las compuertas (`cargo test`, `clippy`, `dart analyze`, `flutter test`) y cierra con `git commit` + `/clear`.

## Rutina fija en cada chat (Antigravity CLI)
1. Parado en la raíz de `sela/`, corré `/clear` y elegí **Orchestrator (Neon)** o **Gemini 4 Neon** con `/model`.
2. Pegá el comando del chat correspondiente.
3. Cuando quede en verde, hacé `git add . && git commit -m "..."` y `/clear`.

---

## Chat 11 — Auditoría y Actualización de Dependencias (Rust + Flutter + FRB v2)
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá el Prompt 6.0 de `prompts/v1_1/fase_6_ux_material3_config.md` usando el MCP `context7` para llevar todas las dependencias de Rust, `flutter_rust_bridge` v2 y Flutter a la versión estable más actualizada y compatible, verificando que todo compile y pasen todos los tests.

*Commit sugerido:* `chore(deps): actualizar toolchain y dependencias rust, frb v2 y flutter`

---

## Chat 12 — Material Design 3 + Pantalla de Configuración + Idioma ES/EN
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 6.1, 6.2 y 6.3 de `prompts/v1_1/fase_6_ux_material3_config.md` usando `.agent/skills/material3-desktop-ui/SKILL.md`. Validá todas las compuertas antes de cerrar.

*Commit sugerido:* `feat(ui): diseño material 3, configuración persistente e idioma es/en`

---

## Chat 13 — Fix Deselección de Versículo + Scroll-Sync de Comentarios
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá el Prompt 6.4 de `prompts/v1_1/fase_6_ux_material3_config.md` (escalando `@flutter-ui-craftsman` a `gemini-4-neon` para el scroll-sync). Validá `dart analyze && flutter test`.

*Commit sugerido:* `feat(reader): toggle de deselección de versículos y scroll-sync de comentarios`

---

## Chat 14 — Favoritos, Categorías Personalizadas y Búsqueda BM25 Avanzada
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 7.1, 7.2 y 7.3 de `prompts/v1_1/fase_7_navegacion_busqueda_resaltados.md` siguiendo `docs/specs/v1_1_migrations_and_contracts.md`.

*Commit sugerido:* `feat(study): sección favoritos y resaltados, categorías personalizadas y búsqueda bm25`

---

## Chat 15 — Links desde Notas + Click Derecho en Palabras, Versículos y Enlaces
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 7.4 y 7.5 de `prompts/v1_1/fase_7_navegacion_busqueda_resaltados.md` (escalando `@flutter-ui-craftsman` a `gemini-4-neon` para `appflowy_editor` y detección de palabra bajo cursor).

*Commit sugerido:* `feat(navigation): enlaces desde notas y menú contextual click derecho en palabras, versículos y links`

---

## Chat 16 — Módulo de Diccionarios (`.dictionary.SQLite3`, Strong y Modos Popover/Panel/Ambos)
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la Fase 8 completa (`prompts/v1_1/fase_8_modulo_diccionario.md`: Prompts 8.1, 8.2 y 8.3). Validá tests de Rust y Flutter.

*Commit sugerido:* `feat(dictionary): módulo de diccionarios mybible, strong y modo configurable popover/panel/ambos`

---

## Chat 17 — Auditoría y Optimización Profunda (Rust + Flutter) — Cierre v1.1
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá `prompts/v1_1/fase_9_auditoria_optimizacion.md` usando `.agent/skills/rust-performance-optimization/SKILL.md` y `.agent/skills/flutter-performance-optimization/SKILL.md`, y cerrá con auditoría final de `@qa-code-reviewer`.

*Commit sugerido:* `perf: optimización sqlite/flutter y cierre de release v1.1`
