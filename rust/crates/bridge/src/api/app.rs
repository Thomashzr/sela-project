use std::path::PathBuf;
use std::sync::{Arc, OnceLock};

use anyhow::{anyhow, Context};
use sela_core::{check_sqlite_health, AppState, APP_VERSION};

static APP_STATE: OnceLock<Arc<AppState>> = OnceLock::new();
static NOTES_WATCHER: OnceLock<sela_core::NotesWatcher> = OnceLock::new();

/// Información de diagnóstico y rutas iniciales del motor Sela.
pub struct AppInfo {
    pub app_version: String,
    pub sqlite_version: String,
    pub fts5_enabled: bool,
    pub data_dir: String,
    pub notes_dir: String,
}

/// Obtiene el estado compartido ya inicializado del motor `sela_core`.
pub(crate) fn app_state() -> anyhow::Result<Arc<AppState>> {
    APP_STATE
        .get()
        .cloned()
        .ok_or_else(|| anyhow!("AppState no inicializado. Llamá a init_app primero."))
}

/// Inicializa `AppState` (directorios base y chequeo de salud SQLite/FTS5) de forma idempotente.
pub async fn init_app(data_dir: String, notes_dir: String) -> anyhow::Result<AppInfo> {
    tokio::task::spawn_blocking(move || {
        if let Some(existing) = APP_STATE.get() {
            let (sqlite_version, fts5_enabled) =
                check_sqlite_health().context("Error al verificar la salud de SQLite")?;
            return Ok(AppInfo {
                app_version: APP_VERSION.to_owned(),
                sqlite_version,
                fts5_enabled,
                data_dir: existing.data_dir().to_string_lossy().into_owned(),
                notes_dir: existing.notes_dir().to_string_lossy().into_owned(),
            });
        }

        let (state, sqlite_version, fts5_enabled) =
            AppState::init(PathBuf::from(data_dir), PathBuf::from(notes_dir))
                .context("Error al inicializar AppState")?;

        let state = Arc::new(state);
        let (active_state, is_first_init) = match APP_STATE.set(state) {
            Ok(()) => (
                APP_STATE
                    .get()
                    .ok_or_else(|| anyhow!("No se pudo recuperar AppState luego de inicializarlo"))?,
                true,
            ),
            Err(_) => (
                APP_STATE
                    .get()
                    .ok_or_else(|| anyhow!("No se pudo recuperar AppState ya inicializado"))?,
                false,
            ),
        };

        if is_first_init {
            sela_core::sync_notes_dir(active_state.as_ref())
                .context("Error al sincronizar el directorio de notas")?;

            if NOTES_WATCHER.get().is_none() {
                match sela_core::NotesWatcher::start(active_state.as_ref().clone()) {
                    Ok(watcher) => {
                        let _ = NOTES_WATCHER.set(watcher);
                    }
                    Err(err) => {
                        return Err(err).context("Error al iniciar NotesWatcher");
                    }
                }
            }
        }

        Ok(AppInfo {
            app_version: APP_VERSION.to_owned(),
            sqlite_version,
            fts5_enabled,
            data_dir: active_state.data_dir().to_string_lossy().into_owned(),
            notes_dir: active_state.notes_dir().to_string_lossy().into_owned(),
        })
    })
    .await
    .context("Fallo en la tarea bloqueante de init_app")?
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[tokio::test]
    async fn init_app_initializes_once_lock_and_is_idempotent() {
        assert!(
            app_state().is_err(),
            "app_state debe fallar antes de llamar a init_app"
        );

        let root = tempdir().expect("crear directorio temporal");
        let data_dir = root.path().join("data");
        let notes_dir = root.path().join("notes");
        let data_dir_str = data_dir.to_string_lossy().into_owned();
        let notes_dir_str = notes_dir.to_string_lossy().into_owned();

        let first = init_app(data_dir_str.clone(), notes_dir_str.clone())
            .await
            .expect("la primera inicialización debe tener éxito");

        assert_eq!(first.app_version, APP_VERSION);
        assert!(!first.sqlite_version.trim().is_empty());
        assert!(first.fts5_enabled);
        assert_eq!(first.data_dir, data_dir_str);
        assert_eq!(first.notes_dir, notes_dir_str);
        assert!(data_dir.join("modules").is_dir());

        let state = app_state().expect("app_state debe estar disponible tras init_app");
        assert_eq!(state.data_dir(), data_dir.as_path());
        assert_eq!(state.notes_dir(), notes_dir.as_path());

        let second_root = tempdir().expect("crear segundo directorio temporal");
        let second = init_app(
            second_root.path().join("other_data").to_string_lossy().into_owned(),
            second_root.path().join("other_notes").to_string_lossy().into_owned(),
        )
        .await
        .expect("la segunda llamada a init_app debe ser idempotente");

        assert_eq!(second.app_version, APP_VERSION);
        assert!(second.fts5_enabled);
        assert_eq!(second.data_dir, data_dir_str);
        assert_eq!(second.notes_dir, notes_dir_str);
    }
}
