# Patrones de Diseño, Estándares y Sistema Visual — Sela

## 1. Patrones en Rust (`sela_core`)

- **Repository Pattern por fuente:**
  - `MyBibleRepo`: lectura estrictamente RO de `.SQLite3` (Biblias, comentarios CBA/EGW, diccionarios).
  - `RegistryService`: cliente HTTP (`reqwest` + `rustls-tls`) + descompresión `zip` + verificación SHA-256 para catálogos `registry.json` y MyBible `.registry.json`.
  - `SabbathSchoolRepo`: descarga y lectura offline de trimestres en español desde `Adventech/sabbath-school-lessons`.
  - `UserDataRepo`: migraciones versionadas vía `PRAGMA user_version` en `user_data.sqlite3`.
  - `NotesRepo`: lectura/escritura atómica `.md` + YAML frontmatter + extracción de backlinks.
- **Errores tipados (`thiserror`):**
  ```rust
  #[derive(Debug, thiserror::Error)]
  pub enum CoreError {
      #[error("Módulo no encontrado: {0}")]
      ModuleNotFound(String),
      #[error("Referencia bíblica inválida: {0}")]
      InvalidReference(String),
      #[error("Error de red al descargar módulo: {0}")]
      Network(String),
      #[error("Hash SHA-256 inválido para el archivo descargado")]
      ChecksumMismatch,
      #[error("Error de base de datos: {0}")]
      Database(#[from] rusqlite::Error),
      #[error("Error de E/S: {0}")]
      Io(#[from] std::io::Error),
  }
  ```
- **Prohibiciones:** Cero `.unwrap()` / `.expect()` fuera de tests, cero `println!` (usar `tracing`), cero mutación de archivos `.SQLite3` externos.

## 2. Patrones en el Puente (`sela_bridge`)

- DTOs planos en `bridge/src/api/` sin tipos internos de `rusqlite` ni `reqwest`.
- `Arc<AppState>` en `OnceLock`.
- Todo trabajo de SQLite o disco dentro de `async fn` va en `tokio::task::spawn_blocking`.

## 3. Patrones en Flutter (`lib/`)

- **Feature-First:** cada feature tiene `providers/` y `widgets/`.
- **Riverpod:** los widgets nunca importan `lib/src/rust/api/` directamente; consumen providers/controllers.
- Usar `ref.watch(provider.select(...))` para minimizar rebuilds.

## 4. Sistema de Diseño Minimalista (Apple / Material 3 Neutro)

| Token | Modo Claro | Modo Oscuro | Uso |
| :--- | :--- | :--- | :--- |
| `bgCanvas` | `#F7F7F8` | `#121214` | Fondo general y barras laterales |
| `bgSurface` | `#FFFFFF` | `#1A1A1D` | Superficie de lectura y editor |
| `bgElevated` | `#F0F0F2` | `#232327` | Paleta `Ctrl+K`, menús, hover |
| `borderSubtle` | `#E4E4E7` | `#2C2C32` | Bordes finos de `1px` |
| `textPrimary` | `#18181B` | `#ECECEF` | Texto bíblico y títulos |
| `textSecondary` | `#63636E` | `#9A9AA6` | Números de versículo y metadatos |
| `accentNeutral` | `#3F3F46` | `#D4D4D8` | Selección activa y botones primarios |

### Subrayado Semántico (~22% opacidad)
- `promesa`: `#4ADE80` | `profecia`: `#FBBF24` | `doctrina`: `#60A5FA` | `aplicacion`: `#A78BFA` | `investigar`: `#FB7185`

### Tipografía
- **UI:** `Inter` (13px base, 12px metadatos).
- **Lectura (Biblia, CBA, EGW, Escuela Sabática):** `Literata` o `Merriweather` (16px–22px ajustable, interlineado `1.65`, ancho máximo `68ch` / `720px`).
