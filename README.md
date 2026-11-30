# Sela

**Sela** es una aplicación open source de escritorio (**Linux, Windows y macOS**) bajo licencia **MIT**, diseñada para el **estudio bíblico profundo, lectura de comentarios y libros, Escuela Sabática offline y preparación de sermones**, construida con **Flutter Desktop + Rust (`flutter_rust_bridge` v2)** y una estética minimalista enfocada en la lectura.

---

## ¿Qué hace Sela?

- **Lector bíblico multi-versión y paralelo:** abre módulos en formato **MyBible (`.SQLite3`)** en modo estrictamente de solo lectura, con cambio rápido de traducción, navegación por citas en español (`Jn 3:16`, `1 Co 13:4-7`, `Dn 8:14`) y **subrayado semántico**.
- **Espacio de trabajo multi-panel con *Link Sets* (A, B, C):** divide la pantalla en paneles sincronizados en tiempo real entre Biblias, comentarios, diccionarios, notas, biblioteca y Escuela Sabática.
- **Comentarios y diccionarios:** soporte para comentarios versículo a versículo (`.commentaries.SQLite3`, ej. CBA, comentarios EGW, Matthew Henry) y diccionarios/léxicos Strong (`.dictionary.SQLite3`).
- **Gestor de Módulos y Repositorios:**
  - Precargado con fuentes públicas de dominio público / licencia abierta (incluyendo **eBible.org**, con conversión automática a MyBible `.SQLite3` + indexación FTS5 en 1 clic, más repositorios abiertos de muestra).
  - Permite añadir repositorios externos (`sela_v1` `registry.json`, `mybible_registry` `.registry.json` / `registry.zip`, `ebible_catalog`) o importar archivos locales (`.SQLite3`, `.epub`, `.pdf`).
- **Escuela Sabática offline:** descarga trimestres en español desde *Adventech* para estudio sin conexión, con citas bíblicas clicables que sincronizan automáticamente con el *Link Set* activo.
- **Biblioteca PDF y EPUB con códigos EGW:** visor nativo de PDF y EPUB con indexación en búsqueda global, detección de códigos de paginación de Elena G. de White (`{CS 423.1}`, `{DTG 152.3}`) y citas vivas clicables (`doc://`).
- **Sermones y notas Markdown con *backlinks*:** archivos `.md` planos con *frontmatter* YAML (compatibles con Git/Syncthing), editor de bloques con comandos slash (`/jn 3:16`, `/cba`, `/egw`) y grafo automático de referencias cruzadas.
- **Búsqueda instantánea global (`Ctrl+K`):** motor SQLite **FTS5** sobre Biblias, comentarios, libros PDF/EPUB, Escuela Sabática y notas.
- **Modo Púlpito (`F11`) y diapositivas:** vista a pantalla completa de alto contraste claro/oscuro, tipografía ajustable (`20px–36px`), temporizador configurable, barra de progreso por secciones `H2`, historial de predicación y exportación a **diapositivas HTML 16:9** autocontenidas (imprimibles a PDF).

---

## Descarga e instalación

Descargá el paquete correspondiente a tu sistema operativo desde la página oficial de releases:

👉 **[Descargar última versión (GitHub Releases)](https://github.com/Thomashzr/sela-project/releases/latest)**  
*(Historial completo en [github.com/Thomashzr/sela-project/releases](https://github.com/Thomashzr/sela-project/releases))*

| Sistema operativo | Arquitectura | Paquete de descarga | Checksum |
| :--- | :--- | :--- | :--- |
| **Windows** (10 / 11) | `x64` | `sela-<version>-windows-x64.zip` | `sela-<version>-windows-x64.zip.sha256` |
| **Linux** | `x64` | `sela-<version>-linux-x64.tar.gz` | `sela-<version>-linux-x64.tar.gz.sha256` |
| **macOS** | Apple Silicon (`arm64`) | `sela-<version>-macos-arm64.zip` | `sela-<version>-macos-arm64.zip.sha256` |
| **Todos** | — | `SHA256SUMS.txt` *(hashes consolidados del release)* | — |

### Instrucciones por plataforma

#### Windows (`x64`)
1. Descargá `sela-<version>-windows-x64.zip` desde [Releases](https://github.com/Thomashzr/sela-project/releases/latest).
2. Descomprimí el archivo `.zip` en una carpeta de tu elección (por ejemplo `C:\Program Files\Sela` o en tu carpeta de usuario).
3. Ejecutá `sela.exe` (la biblioteca nativa `sela_bridge.dll` debe permanecer junto al ejecutable).

#### Linux (`x64`)
1. Descargá `sela-<version>-linux-x64.tar.gz` desde [Releases](https://github.com/Thomashzr/sela-project/releases/latest).
2. Verificá integridad (opcional) y extraé el paquete:
   ```bash
   sha256sum -c sela-<version>-linux-x64.tar.gz.sha256
   tar -xzf sela-<version>-linux-x64.tar.gz
   cd sela-<version>-linux-x64
   ./sela
   ```
3. *Requisito de sistema:* `GTK 3` (`libgtk-3-0` en Debian/Ubuntu o equivalente en tu distribución).

#### macOS (Apple Silicon `arm64`)
1. Descargá `sela-<version>-macos-arm64.zip` desde [Releases](https://github.com/Thomashzr/sela-project/releases/latest).
2. Descomprimí el `.zip` y mové `sela.app` a `/Applications`.
3. Al tratarse de un release comunitario firmado *ad-hoc* (sin notarización paga de Apple), la primera vez macOS puede bloquearlo con Gatekeeper. Podés autorizarlo desde **Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente** o ejecutando:
   ```bash
   xattr -dr com.apple.quarantine /Applications/sela.app
   ```

---

## Compilar desde el código fuente

### Requisitos
- **Rust** (stable, Edition 2021+)
- **Flutter SDK** (`stable`, Dart `^3.14.0`) con soporte Desktop habilitado
- En Linux: `build-essential clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`

### Comandos principales
```bash
# 1. Tests y linter del motor Rust (sela_core + sela_bridge)
cd rust
cargo test --workspace
cargo clippy --workspace -- -D warnings
cd ..

# 2. Dependencias, análisis estático y tests de Flutter
flutter pub get
dart analyze
flutter test

# 3. Compilar release para tu plataforma
flutter build linux --release     # Linux
flutter build windows --release   # Windows
flutter build macos --release     # macOS (compilar antes: cd rust && cargo build --release -p sela_bridge)
```

---

## Arquitectura y separación legal

Sela está organizada en 3 capas estrictas:
- **`rust/crates/core` (`sela_core`):** motor offline-first en Rust puro (SQLite RO/WAL, FTS5, parsers de citas ES/EGW, repositorios HTTP/ZIP, Escuela Sabática, ingesta PDF/EPUB, backlinks y exportador HTML).
- **`rust/crates/bridge` (`sela_bridge`):** capa FFI delgada con `flutter_rust_bridge` v2.
- **`lib/` (Flutter Desktop):** interfaz minimalista y estado reactivo con `flutter_riverpod`.

### Licencia (MIT) y contenido
Este repositorio contiene **únicamente el motor open source** bajo licencia [MIT](LICENSE). No incluye ni redistribuye Biblias, comentarios ni libros con derechos de autor. Los repositorios precargados apuntan exclusivamente a fuentes abiertas o de dominio público; cada usuario puede importar archivos locales o añadir repositorios externos bajo su propia responsabilidad.
