use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use rusqlite::Connection;
use tracing::info;

use crate::error::{CoreError, CoreResult};
use crate::storage::{check_sqlite_health, open_user_db};

const MODULE_SUBDIRS: &[&str] = &[
    "bibles",
    "commentaries",
    "dictionaries",
    "books",
    "sabbath_school",
];

/// Estado compartido e inmutable del motor `sela_core`.
///
/// Diseñado para mantenerse en `Arc<AppState>` dentro de un `OnceLock` en `sela_bridge`.
#[derive(Debug, Clone)]
pub struct AppState {
    pub data_dir: PathBuf,
    pub notes_dir: PathBuf,
}

impl AppState {
    /// Crea los directorios base necesarios sin ejecutar diagnósticos adicionales.
    pub fn new(data_dir: PathBuf, notes_dir: PathBuf) -> Result<Self, CoreError> {
        validate_non_empty_path(&data_dir, "data_dir")?;
        validate_non_empty_path(&notes_dir, "notes_dir")?;

        fs::create_dir_all(&data_dir)?;
        fs::create_dir_all(&notes_dir)?;

        let modules_root = data_dir.join("modules");
        for subdir in MODULE_SUBDIRS {
            fs::create_dir_all(modules_root.join(subdir))?;
        }

        Ok(Self {
            data_dir,
            notes_dir,
        })
    }

    /// Inicializa directorios de datos/notas, valida SQLite + FTS5 y ejecuta migraciones
    /// de `user_data.sqlite3`.
    ///
    /// Retorna `(AppState, sqlite_version, fts5_enabled)`.
    pub fn init(data_dir: PathBuf, notes_dir: PathBuf) -> Result<(Self, String, bool), CoreError> {
        let state = Self::new(data_dir, notes_dir)?;
        let (sqlite_version, fts5_enabled) = check_sqlite_health()?;
        let _user_db = open_user_db(&state.user_db_path())?;

        info!(
            data_dir = %state.data_dir.display(),
            notes_dir = %state.notes_dir.display(),
            sqlite_version = %sqlite_version,
            fts5_enabled = fts5_enabled,
            "AppState inicializado correctamente"
        );

        Ok((state, sqlite_version, fts5_enabled))
    }

    /// Abre una conexión lista y migrada a `<data_dir>/user_data.sqlite3`.
    pub fn open_user_db(&self) -> CoreResult<Connection> {
        open_user_db(&self.user_db_path())
    }

    /// Ruta raíz de datos de la aplicación.
    pub fn data_dir(&self) -> &Path {
        &self.data_dir
    }

    /// Ruta raíz de notas Markdown del usuario.
    pub fn notes_dir(&self) -> &Path {
        &self.notes_dir
    }

    /// Ruta raíz de módulos externos de solo lectura (`<data_dir>/modules`).
    pub fn modules_dir(&self) -> PathBuf {
        self.data_dir.join("modules")
    }

    /// Ruta del archivo SQLite propio del usuario (`<data_dir>/user_data.sqlite3`).
    pub fn user_db_path(&self) -> PathBuf {
        self.data_dir.join("user_data.sqlite3")
    }
}

fn validate_non_empty_path(path: &Path, field_name: &str) -> Result<(), CoreError> {
    if path.as_os_str().is_empty() {
        return Err(CoreError::Io(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("La ruta '{field_name}' no puede estar vacía"),
        )));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn assert_send_sync<T: Send + Sync + 'static>() {}

    #[test]
    fn app_state_is_send_and_sync() {
        assert_send_sync::<AppState>();
    }

    #[test]
    fn app_state_init_creates_directories_and_checks_sqlite_health() {
        let root = tempdir().expect("crear directorio temporal");
        let data_dir = root.path().join("sela_data");
        let notes_dir = root.path().join("sela_notes");

        assert!(!data_dir.exists());
        assert!(!notes_dir.exists());

        let (state, sqlite_version, fts5_enabled) =
            AppState::init(data_dir.clone(), notes_dir.clone())
                .expect("AppState::init debe crear directorios y validar SQLite");

        assert_eq!(state.data_dir(), data_dir.as_path());
        assert_eq!(state.notes_dir(), notes_dir.as_path());
        assert_eq!(state.modules_dir(), data_dir.join("modules"));
        assert_eq!(state.user_db_path(), data_dir.join("user_data.sqlite3"));

        assert!(data_dir.is_dir());
        assert!(notes_dir.is_dir());
        for subdir in MODULE_SUBDIRS {
            assert!(
                data_dir.join("modules").join(subdir).is_dir(),
                "falta subdirectorio de módulos: {subdir}"
            );
        }

        assert!(!sqlite_version.trim().is_empty());
        assert!(fts5_enabled);
        assert!(
            state.user_db_path().is_file(),
            "AppState::init debe crear y migrar user_data.sqlite3"
        );

        let conn = state.open_user_db().expect("abrir user_data.sqlite3");
        let version: i32 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .expect("leer user_version");
        assert_eq!(version, crate::storage::CURRENT_SCHEMA_VERSION);
    }

    #[test]
    fn app_state_init_is_idempotent_when_directories_already_exist() {
        let root = tempdir().expect("crear directorio temporal");
        let data_dir = root.path().join("existing_data");
        let notes_dir = root.path().join("existing_notes");

        let _ = AppState::init(data_dir.clone(), notes_dir.clone())
            .expect("primera inicialización");
        let (state, sqlite_version, fts5_enabled) =
            AppState::init(data_dir.clone(), notes_dir.clone())
                .expect("segunda inicialización idempotente");

        assert_eq!(state.data_dir(), data_dir.as_path());
        assert_eq!(state.notes_dir(), notes_dir.as_path());
        assert!(!sqlite_version.is_empty());
        assert!(fts5_enabled);
    }

    #[test]
    fn app_state_rejects_empty_paths() {
        let root = tempdir().expect("crear directorio temporal");
        let valid_dir = root.path().join("valid");

        let err_data = AppState::init(PathBuf::new(), valid_dir.clone());
        assert!(matches!(err_data, Err(CoreError::Io(_))));

        let err_notes = AppState::init(valid_dir, PathBuf::new());
        assert!(matches!(err_notes, Err(CoreError::Io(_))));
    }
}
