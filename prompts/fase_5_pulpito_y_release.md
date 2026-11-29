# Prompts — Fase 5: Modo Púlpito, Exportación y Release v1.0

## Prompt 5.1 — Historial de Predicación (Core + Bridge)
**Subagente:** `@rust-core-architect` (Alto) y `@ffi-bridge-engineer` (Rápido)

> 1. En `sela_core`, implementa CRUD para `preaching_history`.
> 2. Expón en `sela_bridge` y regenera bindings FRB v2.

## Prompt 5.2 — Modo Púlpito Fullscreen y Temporizador (UI)
**Subagente:** `@flutter-ui-craftsman` (Modelo Rápido)

> Crea `lib/features/pulpit_mode/widgets/pulpit_mode_view.dart` (`F11`, `window_manager` fullscreen, fuente `20px–36px`, alto contraste claro/oscuro, temporizador configurable y barra de progreso por secciones `H2`). Ejecuta `dart analyze`.

## Prompt 5.3 — Exportador a Diapositivas HTML/PDF (Core + UI)
**Subagente:** `@rust-core-architect` (Alto) y `@flutter-ui-craftsman` (Rápido)

> 1. En `sela_core`, genera un HTML 16:9 autocontenido (navegable con flechas e imprimible a PDF) a partir de los bloques marcados `[slide]` o blockquotes bíblicos de un sermón.
> 2. En Flutter, añade el botón "Exportar diapositivas" con `file_picker`.

## Prompt 5.4 — CI/CD GitHub Actions Multiplataforma (Linux, Windows, macOS)
**Subagente:** `@rust-core-architect` (Modelo Alto)

> Crea `.github/workflows/ci.yml` (checks Rust + Flutter en PRs) y `.github/workflows/release.yml` (matriz `ubuntu-latest`, `windows-latest`, `macos-latest` al crear tag `v*.*.*`).
