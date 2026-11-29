# Arquitectura del Sistema — Sela

## 1. Visión General

**Sela** es una aplicación de escritorio **offline-first** (con descarga opcional bajo demanda de módulos y lecciones de Escuela Sabática) organizada como monorepo Flutter + Cargo Workspace.

```text
sela/
├── AGENTS.md
├── LICENSE                        # MIT
├── pubspec.yaml
├── flutter_rust_bridge.yaml
├── lib/
│   ├── main.dart
│   ├── app/
│   │   ├── theme/                 # Tokens claro/oscuro en grises neutros
│   │   └── shortcuts/             # Atajos globales (Ctrl+K, F11 Modo Púlpito)
│   ├── src/rust/                  # AUTOGENERADO por FRB v2 (NO EDITAR)
│   ├── features/
│   │   ├── workspace/             # Split-view multi-panel + Link Sets (A, B, C)
│   │   ├── bible_reader/          # Lector bíblico, paralelo y subrayado semántico
│   │   ├── commentary/            # Visor CBA, EGW y diccionarios Strong
│   │   ├── module_store/          # Gestor de repositorios y descargas en 1 clic
│   │   ├── sabbath_school/        # Lector offline de Escuela Sabática con citas clicables
│   │   ├── library/               # Visor PDF (pdfrx) y EPUB (con códigos EGW)
│   │   ├── notes_sermons/         # Editor de bloques, /comandos y backlinks
│   │   ├── search/                # Paleta global Ctrl+K
│   │   └── pulpit_mode/           # Vista predicación, temporizador y exportación
│   └── shared/
└── rust/
    ├── Cargo.toml                 # Workspace: ["crates/core", "crates/bridge"]
    └── crates/
        ├── core/                  # sela_core: dominio, SQLite, FTS5, HTTP/ZIP, Markdown, PDF/EPUB
        └── bridge/                # sela_bridge: capa fina FRB v2
```

## 2. Separación de Datos en Disco

Rutas nativas vía `directories::ProjectDirs::from("org", "sela", "Sela")`:
- **Linux:** `~/.local/share/sela/`
- **Windows:** `%APPDATA%\sela\`
- **macOS:** `~/Library/Application Support/org.sela.Sela/`

```text
<data_dir>/
├── modules/                       # Archivos externos INMUTABLES (solo lectura)
│   ├── bibles/                    # *.SQLite3
│   ├── commentaries/              # *.commentaries.SQLite3 (CBA, EGW por versículo)
│   ├── dictionaries/              # *.dictionary.SQLite3 (Strong)
│   ├── books/                     # *.pdf y *.epub (incluye libros EGW)
│   └── sabbath_school/            # Caché JSON/Markdown por trimestre (ej. es/2026-04/)
├── notes/                         # Archivos .md planos con frontmatter YAML (sincronizable Git/Syncthing)
└── user_data.sqlite3              # DB propia: fuentes, subrayados, backlinks, FTS5, historial
```

## 3. Modelo de Concurrencia

1. **Hilo UI (Dart):** Solo estado Riverpod y renderizado.
2. **Puente FFI (FRB v2):** Despacha `async fn` y `StreamSink` de progreso sin bloquear frames.
3. **Motor Rust (`sela_core`):**
   - `Arc<AppState>` inicializado una sola vez en `init_app(data_dir, notes_dir)`.
   - `user_data.sqlite3` en modo `WAL` + `synchronous = NORMAL`.
   - Descargas HTTP (`reqwest` + `rustls-tls`) en streaming asíncrono; descompresión `zip` e indexado FTS5 en `tokio::task::spawn_blocking`.

## 4. Flujos Críticos de Datos

### A. Paneles Sincronizados (*Link Sets*)
- Cada panel tiene un `LinkSetId` (`none`, `a`, `b`, `c`). Al seleccionar un versículo en Biblia, o hacer clic en una cita dentro de la **Escuela Sabática** o el **CBA**, se actualiza `linkSetProvider(id)` y todos los paneles vinculados reaccionan en paralelo.

### B. Descarga de Módulos vía Repositorios (`registry.json`)
1. El usuario abre el **Gestor de Módulos** y puede navegar el catálogo por defecto (dominio público) o pegar la URL de un repositorio externo (formato propio `registry.json` o `*.registry.json` de MyBible).
2. Al pulsar **Descargar**, `sela_core` emite progreso por `StreamSink<DownloadProgressDto>`: `downloading` → `verifying` (SHA-256 si está presente) → `extracting` (descomprime `.zip` y autodetecta tipo por tablas SQLite) → `indexing_fts5` → `done`.

### C. Escuela Sabática Offline
1. `sela_core` consulta el índice en español de `Adventech/sabbath-school-lessons` (GitHub / API pública estática) y lista los trimestres disponibles.
2. Al descargar un trimestre, guarda los archivos localmente en `<data_dir>/modules/sabbath_school/` para lectura 100% offline.
3. El parser detecta automáticamente las citas bíblicas del día y las convierte en enlaces `bible://ref/<book>/<ch>/<v>` que abren el pasaje en el Link Set activo.

### D. Libros EGW (EPUB/PDF) y Citas Vivas (`doc://`)
- Al importar un EPUB de Elena de White, `sela_core` detecta los códigos de paginación estándar incrustados (ej. `{CS 423.1}`, `{DTG 152.3}`, `{CC 45.2}`).
- Al pulsar "Copiar cita viva" en el lector, Sela genera automáticamente una referencia académica exacta con enlace clicable de retorno al libro y capítulo/página.

### E. Notas Markdown, Comandos `/` y Backlinks
- Escribir `/jn 3:16`, `/cba dn 8:14` o `/egw dn 8:14` en `appflowy_editor` invoca `resolve_citation_command` e inserta un bloque formateado.
- Al guardar `.md` (escritura atómica `.tmp` + `rename`), `pulldown-cmark` + parser de citas actualiza `note_backlinks` y `global_fts`. Un watcher (`notify`) reindexa cambios externos de Git/Syncthing.
