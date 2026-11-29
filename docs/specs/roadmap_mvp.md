# Roadmap de Desarrollo — Sela (MVP a v1.0)

| Fase | Nombre | Alcance Principal | Criterio de Cierre |
| :--- | :--- | :--- | :--- |
| **Fase 0** | Cimientos y FFI | Monorepo Flutter + Cargo Workspace (`sela_core`, `sela_bridge`), FRB v2, MIT, tema base. | `cargo test` verde, codegen FRB limpio, app levanta mostrando SQLite + FTS5. |
| **Fase 1** | Motor Bíblico | Lector MyBible RO, parser de citas ES, selector de versiones y lectura cómoda. | Importar 2 Biblias, cambiar traducción en el mismo capítulo y navegar con `Jn 3:16`. |
| **Fase 2** | Estudio, Búsqueda y Descargas | CBA/EGW comentarios, subrayado semántico, FTS5, `multi_split_view` + Link Sets, `Ctrl+K` y **Gestor de Repositorios (`registry.json`)** con descarga en 1 clic. | Paneles sincronizados en tiempo real, búsqueda <100ms y descarga streaming de módulos desde un repositorio JSON. |
| **Fase 3** | Sermones y Backlinks (**MVP**) | Notas `.md` + YAML, `pulldown-cmark` backlinks, `notify` watcher, `appflowy_editor` con `/jn 3:16`, `/cba` y `/egw`. | Redactar un sermón con comandos `/`, guardar y ver el backlink al abrir el versículo. |
| **Fase 4** | Biblioteca PDF/EPUB, EGW y Escuela Sabática | Ingesta FTS5 de PDF/EPUB, visor `pdfrx`, lector EPUB con **códigos EGW `{CS 423.1}`**, citas vivas `doc://` y módulo **Escuela Sabática offline** (`Adventech`). | Leer la lección del día offline con citas clicables al Link Set y saltar desde notas a citas exactas de EGW. |
| **Fase 5** | Púlpito y Release v1.0 | Modo Púlpito fullscreen + temporizador, historial de predicación, exportación diapositivas HTML/PDF, CI/CD GitHub Actions. | Binarios construidos en CI para Linux, Windows y macOS. |
