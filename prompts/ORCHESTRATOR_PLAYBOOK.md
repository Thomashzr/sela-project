# Playbook del Orquestador — Sela (Chat por Chat)

Esta guía agrupa los micro-prompts en **10 chats limpios** (rebanadas verticales completas) para que `@sela-orchestrator` coordine a los subagentes sin saturar el contexto ni quemar cuota.

## Rutina fija en cada chat (Antigravity CLI)
1. Parate en la raíz del repo (`cd ~/proyectos/sela`).
2. Asegurate de estar en un chat limpio (`/clear` o nueva sesión) y seleccioná **Orchestrator (Neon)** o **Gemini 4 Neon** con `/model`.
3. Pegá el comando del chat correspondiente de abajo.
4. Al terminar en verde, corré `git add . && git commit -m "..."`.
5. Corré `/clear` antes de pasar al siguiente chat.

---

## Chat 1 — Fase 0: Cimientos y "Hola Mundo" FFI
> Actuá como `.agent/subagents/sela-orchestrator.md` siguiendo `.agent/workflows/cb-ur-feature.md`.
> Ejecutá la Fase 0 completa (`prompts/fase_0_cimientos.md`: Prompts 0.1, 0.2 y 0.3) delegando cada paso a su subagente y validando todas las compuertas.

*Commit sugerido:* `chore: fase 0 monorepo flutter+rust y puente frb v2`

---

## Chat 2 — Fase 1 (Parte A): Parser ES y Lector MyBible en Rust
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 1.1 y 1.2 de `prompts/fase_1_motor_biblico.md` delegando a `@rust-core-architect` hasta pasar `cargo test` y `clippy` en verde.

*Commit sugerido:* `feat(core): parser de citas en español y lector mybible solo lectura`

---

## Chat 3 — Fase 1 (Parte B): Bridge y Lector Bíblico Multi-Versión UI
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 1.3, 1.4 y 1.5 de `prompts/fase_1_motor_biblico.md` delegando a `@ffi-bridge-engineer` y `@flutter-ui-craftsman`, y cerrá con una auditoría rápida de `@qa-code-reviewer`.

*Commit sugerido:* `feat(bible): puente ffi y lector bíblico multi-versión`

---

## Chat 4 — Fase 2 (Parte A): CBA/EGW, Subrayados, FTS5 y Link Sets
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la rebanada de estudio de `prompts/fase_2_estudio_y_busqueda.md`: Prompts 2.1, 2.3 (solo `api/study.rs`), 2.4 (escalando `@flutter-ui-craftsman` a `gemini-4-neon`) y 2.5.

*Commit sugerido:* `feat(study): paneles sincronizados link sets, comentarios cba/egw y subrayado semántico`

---

## Chat 5 — Fase 2 (Parte B): Repositorios de Módulos, Descargas y Paleta `Ctrl+K`
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la rebanada de descargas y búsqueda de `prompts/fase_2_estudio_y_busqueda.md`: Prompts 2.2, 2.3 (solo `api/registry.rs`) y 2.6, y cerrá con auditoría de seguridad (SQL y Zip Slip) de `@qa-code-reviewer`.

*Commit sugerido:* `feat(registry): gestor de repositorios con descargas streaming y paleta ctrl+k`

---

## Chat 6 — Fase 3: Sermones, Comandos `/` y Backlinks (Cierre del MVP)
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la Fase 3 completa (`prompts/fase_3_sermones_y_backlinks.md`: Prompts 3.1, 3.2, 3.3 escalando `@flutter-ui-craftsman` a `gemini-4-neon`, y 3.4 con auditoría completa de cierre MVP por `@qa-code-reviewer`).

*Commit sugerido:* `feat(notes): editor de sermones markdown, comandos slash y grafo de backlinks (mvp)`

---

## Chat 7 — Fase 4 (Parte A): Biblioteca PDF/EPUB con Códigos EGW `{CS 423.1}`
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la rebanada de biblioteca de `prompts/fase_4_biblioteca_pdf_epub.md`: Prompts 4.1, 4.3 (solo `api/library.rs`) y 4.4 (solo visores PDF/EPUB y citas vivas `doc://`).

*Commit sugerido:* `feat(library): ingesta fts5 y visores pdf/epub con códigos de cita egw`

---

## Chat 8 — Fase 4 (Parte B): Escuela Sabática Offline (`Adventech`)
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá la rebanada de Escuela Sabática de `prompts/fase_4_biblioteca_pdf_epub.md`: Prompts 4.2, 4.3 (solo `api/sabbath_school.rs`) y 4.4 (solo panel de Escuela Sabática con citas clicables al Link Set).

*Commit sugerido:* `feat(sabbath-school): lector offline de escuela sabática sincronizado con link sets`

---

## Chat 9 — Fase 5 (Parte A): Modo Púlpito, Historial y Exportación
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá los Prompts 5.1, 5.2 y 5.3 de `prompts/fase_5_pulpito_y_release.md`.

*Commit sugerido:* `feat(pulpit): modo púlpito fullscreen, temporizador, historial y exportación de diapositivas`

---

## Chat 10 — Fase 5 (Parte B): CI/CD Multiplataforma y Auditoría Final v1.0
> Actuá como `.agent/subagents/sela-orchestrator.md`.
> Ejecutá el Prompt 5.4 de `prompts/fase_5_pulpito_y_release.md` y cerrá con una auditoría final de release v1.0 por `@qa-code-reviewer`.

*Commit sugerido:* `ci: workflows github actions para linux, windows y macos (v1.0)`
