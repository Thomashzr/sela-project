# Prompts v1.1 — Fase 6: Actualización de Stack, Material 3, Configuración e i18n

---

## Prompt 6.0 — Auditoría y Actualización de Tecnologías y Dependencias
**Subagentes:** `@rust-core-architect` (Neon) -> `@ffi-bridge-engineer` (Hydrogen) -> `@flutter-ui-craftsman` (Hydrogen)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (sección 4) y usa el MCP `context7` para verificar cambios de API antes de actualizar versiones mayores.
> 1. **Rust:** Revisa `rustc --version` y `rust/Cargo.toml`. Actualiza las dependencias de `sela_core` y `sela_bridge` (`rusqlite`, `tokio`, `reqwest`, `pulldown-cmark`, `zip`, `notify`, `regex`, `thiserror`, `anyhow`, `epub`, `pdf-extract`, `flutter_rust_bridge` v2) a la versión estable más reciente y compatible. Evalúa si corresponde mantener Edition 2021 o migrar a Edition 2024 sin romper crates.
> 2. **Flutter / Dart:** Ejecuta `flutter --version` y `flutter pub outdated`. Actualiza `pubspec.yaml` (`flutter_riverpod`, `flutter_rust_bridge`, `multi_split_view`, `appflowy_editor`, `pdfrx`, `flutter_widget_from_html_core`, `window_manager`, `file_picker`, `path_provider`) manteniendo **exacta coincidencia** de versión entre el crate `flutter_rust_bridge`, el paquete Dart y `flutter_rust_bridge_codegen`.
> 3. Regenera bindings con `flutter_rust_bridge_codegen generate`, adapta cualquier API deprecada y verifica que `cd rust && cargo test --workspace && cargo clippy --workspace -- -D warnings` y `dart analyze && flutter test` pasen 100% en verde.
> 4. Entrega un resumen breve de qué versiones se actualizaron y cuáles se fijaron por compatibilidad.

---

## Prompt 6.1 — Persistencia de Configuración en Rust + Bridge (`api/settings.rs`)
**Subagentes:** `@rust-core-architect` (Neon) -> `@ffi-bridge-engineer` (Hydrogen)

> Lee `docs/specs/v1_1_migrations_and_contracts.md` (sección 1C y `api/settings.rs`).
> 1. En `sela_core`, implementa `get_all_settings()` y `set_setting(key, value_json)` sobre `app_settings` con valores por defecto seguros (incluyendo `dictionary.open_mode = "popover"` y `reading.commentary_scroll_sync = true`).
> 2. En `sela_bridge`, expón `api/settings.rs` y ejecuta `flutter_rust_bridge_codegen generate`.
> 3. Verifica `cargo test --workspace`, `clippy` y `dart analyze lib/src/rust/`.

---

## Prompt 6.2 — Evolución a Material Design 3 e Internacionalización (Español / Inglés)
**Subagente:** `@flutter-ui-craftsman` (Hydrogen)

> Lee `.agent/skills/material3-desktop-ui/SKILL.md`.
> 1. Actualiza `lib/app/theme/app_theme.dart` a `ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(...))` con los 7 presets de color (Índigo, Salvia, Terracota, Pizarra, Azul Profundo, Ámbar, Grafito) y superficies tonales M3.
> 2. Refina la shell principal con `NavigationRail` M3 colapsable (incluyendo accesos a Estudio, **Favoritos y Resaltados**, Sermones, Diccionario, Escuela Sabática, Módulos y Configuración), `SegmentedButton` y `FilledButton.tonal`.
> 3. Configura `flutter_localizations` + `gen-l10n` (`l10n.yaml`, `lib/l10n/app_es.arb`, `lib/l10n/app_en.arb`) migrando los textos visibles de la UI principal a `AppLocalizations.of(context)`.
> 4. Ejecuta `dart analyze`.

---

## Prompt 6.3 — Pantalla de Configuración Completa (UI)
**Subagente:** `@flutter-ui-craftsman` (Hydrogen)

> Crea `lib/features/settings/providers/settings_provider.dart` (conectado a `api/settings.dart`) y `lib/features/settings/widgets/settings_view.dart` en tarjetas tonales Material 3:
> 1. **Apariencia y Colores:** modo de tema (Sistema / Claro / Oscuro) + selector visual de color semilla (presets + hex).
> 2. **Lectura y Tipografía:** fuente (`Literata`, `Merriweather`, `Inter`, `Sistema`), tamaño (`14–28px`), interlineado (`1.3–2.0`), versión bíblica por defecto y toggle de "Sincronizar comentarios al hacer scroll".
> 3. **Diccionario:** `SegmentedButton` para elegir el comportamiento al hacer clic en un código Strong o buscar una palabra desde el lector: **Popover flotante** (`popover`) / **Panel lateral** (`panel`) / **Ambos** (`both`).
> 4. **Idioma de la Interfaz:** Español (`es`) / English (`en`) con cambio instantáneo en vivo.
> 5. **Comandos y Atajos (solo lectura):** tabla limpia con los atajos de teclado actuales (`Ctrl+K`, `Ctrl+\`, `F11`, `Esc`, `Ctrl++`/`Ctrl+-`) y guía visual de comandos slash del editor (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`).
> 6. **Datos y Almacenamiento:** ruta de datos, carpeta de notas `.md` y tiempo de auto-guardado.
> Ejecuta `dart analyze`.

---

## Prompt 6.4 — Fix Deselección de Versículo y Scroll-Sync de Comentarios
**Subagente:** `@flutter-ui-craftsman` *(Recomendado: `gemini-4-neon`)*

> Lee `.agent/skills/flutter-performance-optimization/SKILL.md`.
> 1. **Deselección de versículo:** En `activeBiblePositionProvider` / `linkSetProvider`, permite `selectedVerse` nullable (`int?`). Al hacer clic de nuevo sobre el versículo ya seleccionado, o al presionar `Escape`, establece `selectedVerse = null` y oculta la barra contextual.
> 2. **Comentario acomodado al versículo en vista (Scroll-Sync):**
>    - En `bible_chapter_view.dart`, detecta el versículo principal visible en la parte superior del viewport al scrollear (con debounce de `180ms`, respetando `reading.commentary_scroll_sync`).
>    - Actualiza `viewportVerse` en `linkSetProvider(linkSetId)` sin resaltar visualmente como si estuviera seleccionado.
>    - En `commentary_panel_view.dart`, muestra y acomoda el comentario para `selectedVerse ?? viewportVerse`.
> 3. Ejecuta `dart analyze && flutter test`.
