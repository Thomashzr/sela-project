use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::{Component, Path, PathBuf};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::Mutex;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use notify::{Config, Event, EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use tracing::{debug, info, warn};

use crate::error::{CoreError, CoreResult};
use crate::notes::repo::{is_markdown_filename, reindex_note_file, remove_note_by_path};
use crate::state::AppState;

/// Ventana de debounce por defecto para consolidar ráfagas de escritura externas (Git/Syncthing).
pub const DEFAULT_WATCHER_DEBOUNCE: Duration = Duration::from_millis(250);

enum WatcherSignal {
    Paths(Vec<PathBuf>),
    Stop,
}

/// Observador de sistema de archivos para `<notes_dir>/` basado en `notify` v9.
///
/// Reindexa automáticamente archivos `.md` creados, modificados o eliminados externamente
/// (por ejemplo vía Git o Syncthing) aplicando debounce en un hilo dedicado.
///
/// Es `Send + Sync` y detiene su hilo limpiamente al ejecutarse `Drop`.
pub struct NotesWatcher {
    watcher: Mutex<Option<RecommendedWatcher>>,
    signal_tx: Mutex<Option<mpsc::Sender<WatcherSignal>>>,
    worker_handle: Mutex<Option<JoinHandle<()>>>,
}

impl NotesWatcher {
    /// Inicia la observación recursiva de `state.notes_dir()` con debounce de 250ms.
    pub fn start(state: AppState) -> CoreResult<Self> {
        Self::start_with_debounce(state, DEFAULT_WATCHER_DEBOUNCE)
    }

    /// Inicia la observación recursiva de `state.notes_dir()` con una ventana de debounce personalizada.
    pub fn start_with_debounce(state: AppState, debounce: Duration) -> CoreResult<Self> {
        let notes_dir = state.notes_dir().to_path_buf();
        if !notes_dir.exists() {
            fs::create_dir_all(&notes_dir)?;
        }

        let (tx, rx) = mpsc::channel::<WatcherSignal>();
        let callback_tx = tx.clone();

        let mut watcher = RecommendedWatcher::new(
            move |event_res: notify::Result<Event>| match event_res {
                Ok(event) => {
                    if is_relevant_event_kind(&event.kind) && !event.paths.is_empty() {
                        let _ = callback_tx.send(WatcherSignal::Paths(event.paths));
                    }
                }
                Err(err) => {
                    warn!(error = %err, "Error recibido desde notify::RecommendedWatcher");
                }
            },
            Config::default(),
        )
        .map_err(|err| {
            CoreError::Io(io::Error::other(format!(
                "No se pudo inicializar NotesWatcher: {err}"
            )))
        })?;

        watcher
            .watch(&notes_dir, RecursiveMode::Recursive)
            .map_err(|err| {
                CoreError::Io(io::Error::other(format!(
                    "No se pudo observar el directorio de notas '{}': {err}",
                    notes_dir.display()
                )))
            })?;

        let worker_state = state;
        let worker_notes_dir = notes_dir.clone();
        let worker_handle = thread::Builder::new()
            .name("sela-notes-watcher".to_string())
            .spawn(move || {
                run_debounce_worker(worker_state, worker_notes_dir, rx, debounce);
            })?;

        info!(
            notes_dir = %notes_dir.display(),
            debounce_ms = debounce.as_millis() as u64,
            "NotesWatcher iniciado correctamente"
        );

        Ok(Self {
            watcher: Mutex::new(Some(watcher)),
            signal_tx: Mutex::new(Some(tx)),
            worker_handle: Mutex::new(Some(worker_handle)),
        })
    }

    /// Detiene explícitamente el watcher y espera la finalización del hilo de debounce.
    pub fn stop(&self) {
        if let Ok(mut guard) = self.watcher.lock() {
            let _ = guard.take();
        }
        if let Ok(mut guard) = self.signal_tx.lock() {
            if let Some(tx) = guard.take() {
                let _ = tx.send(WatcherSignal::Stop);
            }
        }
        if let Ok(mut guard) = self.worker_handle.lock() {
            if let Some(handle) = guard.take() {
                let _ = handle.join();
            }
        }
    }
}

impl Drop for NotesWatcher {
    fn drop(&mut self) {
        self.stop();
    }
}

fn is_relevant_event_kind(kind: &EventKind) -> bool {
    matches!(
        kind,
        EventKind::Create(_) | EventKind::Modify(_) | EventKind::Remove(_) | EventKind::Any
    )
}

fn run_debounce_worker(
    state: AppState,
    notes_dir: PathBuf,
    rx: mpsc::Receiver<WatcherSignal>,
    debounce: Duration,
) {
    let effective_debounce = debounce.max(Duration::from_millis(10));
    let mut pending: HashMap<PathBuf, Instant> = HashMap::new();

    loop {
        if pending.is_empty() {
            match rx.recv() {
                Ok(WatcherSignal::Paths(paths)) => {
                    record_watchable_paths(&notes_dir, paths, &mut pending);
                }
                Ok(WatcherSignal::Stop) | Err(_) => break,
            }
        } else {
            let now = Instant::now();
            let next_wait = pending
                .values()
                .map(|&ts| {
                    let elapsed = now.saturating_duration_since(ts);
                    effective_debounce.saturating_sub(elapsed)
                })
                .min()
                .unwrap_or(Duration::ZERO);

            if next_wait.is_zero() {
                flush_ready_paths(&state, &mut pending, effective_debounce);
                continue;
            }

            match rx.recv_timeout(next_wait) {
                Ok(WatcherSignal::Paths(paths)) => {
                    record_watchable_paths(&notes_dir, paths, &mut pending);
                    flush_ready_paths(&state, &mut pending, effective_debounce);
                }
                Ok(WatcherSignal::Stop) | Err(RecvTimeoutError::Disconnected) => break,
                Err(RecvTimeoutError::Timeout) => {
                    flush_ready_paths(&state, &mut pending, effective_debounce);
                }
            }
        }
    }

    debug!("Hilo sela-notes-watcher detenido limpiamente");
}

fn record_watchable_paths(
    notes_dir: &Path,
    paths: Vec<PathBuf>,
    pending: &mut HashMap<PathBuf, Instant>,
) {
    let now = Instant::now();
    for path in paths {
        if is_watchable_markdown_path(notes_dir, &path) {
            pending.insert(path, now);
        }
    }
}

fn flush_ready_paths(
    state: &AppState,
    pending: &mut HashMap<PathBuf, Instant>,
    debounce: Duration,
) {
    let now = Instant::now();
    let ready: Vec<PathBuf> = pending
        .iter()
        .filter(|(_, ts)| now.saturating_duration_since(**ts) >= debounce)
        .map(|(path, _)| path.clone())
        .collect();

    for path in ready {
        pending.remove(&path);
        process_changed_path(state, &path);
    }
}

fn process_changed_path(state: &AppState, path: &Path) {
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                warn!(
                    path = %path.display(),
                    "Symlink ignorado por NotesWatcher"
                );
                return;
            }
            if meta.file_type().is_file() {
                match reindex_note_file(state, path) {
                    Ok(Some(summary)) => {
                        debug!(
                            note_id = %summary.id,
                            file_path = %summary.file_path,
                            "Nota externa reindexada por NotesWatcher"
                        );
                    }
                    Ok(None) => {}
                    Err(err) => {
                        warn!(
                            path = %path.display(),
                            error = %err,
                            "Error al reindexar archivo modificado desde NotesWatcher"
                        );
                    }
                }
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            match remove_note_by_path(state, path) {
                Ok(true) => {
                    debug!(
                        path = %path.display(),
                        "Nota eliminada externamente removida del índice por NotesWatcher"
                    );
                }
                Ok(false) => {}
                Err(err) => {
                    warn!(
                        path = %path.display(),
                        error = %err,
                        "Error al eliminar nota borrada desde NotesWatcher"
                    );
                }
            }
        }
        Err(err) => {
            warn!(
                path = %path.display(),
                error = %err,
                "No se pudieron leer metadatos de ruta en NotesWatcher"
            );
        }
    }
}

/// Determina si una ruta reportada por `notify` corresponde a un archivo `.md` válido
/// dentro de `notes_dir` (descartando directorios, symlinks, archivos ocultos y archivos `.tmp`).
pub(crate) fn is_watchable_markdown_path(notes_dir: &Path, path: &Path) -> bool {
    if !is_markdown_filename(path) {
        return false;
    }

    let path_exists = match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() || meta.file_type().is_dir() => return false,
        Ok(_) => true,
        Err(err) if err.kind() == io::ErrorKind::NotFound => false,
        Err(_) => return false,
    };

    let Ok(canon_root) = fs::canonicalize(notes_dir) else {
        return false;
    };

    if path_exists {
        let Ok(canon_target) = fs::canonicalize(path) else {
            return false;
        };
        if !canon_target.starts_with(&canon_root) {
            return false;
        }
    }

    let (base, rel) = if let Ok(stripped) = path.strip_prefix(notes_dir) {
        (notes_dir, stripped.to_path_buf())
    } else if let Ok(stripped) = path.strip_prefix(&canon_root) {
        (canon_root.as_path(), stripped.to_path_buf())
    } else if path_exists {
        let Ok(canon_path) = fs::canonicalize(path) else {
            return false;
        };
        match canon_path.strip_prefix(&canon_root) {
            Ok(stripped) => (canon_root.as_path(), stripped.to_path_buf()),
            Err(_) => return false,
        }
    } else {
        return false;
    };

    let mut has_component = false;
    let mut current = base.to_path_buf();
    for comp in rel.components() {
        has_component = true;
        match comp {
            Component::Normal(part) => {
                if part.to_str().is_none_or(|s| s.is_empty() || s.starts_with('.')) {
                    return false;
                }
                current.push(part);
                if let Ok(meta) = fs::symlink_metadata(&current) {
                    if meta.file_type().is_symlink() {
                        return false;
                    }
                }
            }
            Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => return false,
        }
    }

    has_component
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::notes::repo::{get_backlinks_for_verse, list_notes};
    use tempfile::tempdir;

    fn assert_send_sync<T: Send + Sync + 'static>() {}

    fn wait_until<F>(timeout: Duration, mut predicate: F) -> bool
    where
        F: FnMut() -> bool,
    {
        let start = Instant::now();
        while start.elapsed() < timeout {
            if predicate() {
                return true;
            }
            thread::sleep(Duration::from_millis(40));
        }
        predicate()
    }

    #[test]
    fn notes_watcher_is_send_and_sync() {
        assert_send_sync::<NotesWatcher>();
    }

    #[test]
    fn filters_tmp_hidden_and_directories() {
        let dir = tempdir().unwrap();
        let notes_dir = dir.path();

        assert!(is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join("sermon.md")
        ));
        assert!(is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join("carpeta/estudio.MD")
        ));
        assert!(!is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join(".sela_note_123.tmp")
        ));
        assert!(!is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join("borrador.md.tmp")
        ));
        assert!(!is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join(".git/README.md")
        ));
        assert!(!is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join(".oculto.md")
        ));
        assert!(!is_watchable_markdown_path(
            notes_dir,
            &notes_dir.join("nota.txt")
        ));
    }

    #[test]
    fn watcher_reindexes_on_external_create_modify_and_delete() {
        let dir = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(dir.path().join("data"), dir.path().join("notes")).unwrap();

        let watcher =
            NotesWatcher::start_with_debounce(state.clone(), Duration::from_millis(80)).unwrap();

        // 1. Creación externa de archivo `.md` y archivo `.tmp` que debe ignorarse.
        let tmp_file = state.notes_dir().join("ignorado.md.tmp");
        fs::write(&tmp_file, "# Ignorado\nJuan 1:1").unwrap();

        let ext_file = state.notes_dir().join("externo_git.md");
        fs::write(
            &ext_file,
            "# Nota de Git\n\nEstudiando Juan 3:16 en comunidad.\n",
        )
        .unwrap();

        assert!(
            wait_until(Duration::from_secs(4), || {
                get_backlinks_for_verse(&state, 500, 3, 16)
                    .map(|v| v.len() == 1)
                    .unwrap_or(false)
            }),
            "NotesWatcher debe indexar la nota creada externamente"
        );

        let notes_after_create = list_notes(&state, None).unwrap();
        assert_eq!(notes_after_create.len(), 1);
        assert_eq!(notes_after_create[0].title, "Nota de Git");

        // 2. Modificación externa cambiando la cita a Daniel 8:14.
        fs::write(
            &ext_file,
            "# Nota de Git Actualizada\n\nProfecía en Dan 8:14.\n",
        )
        .unwrap();

        assert!(
            wait_until(Duration::from_secs(4), || {
                let dan_ok = get_backlinks_for_verse(&state, 340, 8, 14)
                    .map(|v| v.len() == 1 && v[0].note_title == "Nota de Git Actualizada")
                    .unwrap_or(false);
                let jn_cleared = get_backlinks_for_verse(&state, 500, 3, 16)
                    .map(|v| v.is_empty())
                    .unwrap_or(false);
                dan_ok && jn_cleared
            }),
            "NotesWatcher debe reindexar la nota modificada externamente"
        );

        // 3. Borrado externo del archivo `.md`.
        fs::remove_file(&ext_file).unwrap();

        assert!(
            wait_until(Duration::from_secs(4), || {
                list_notes(&state, None)
                    .map(|v| v.is_empty())
                    .unwrap_or(false)
            }),
            "NotesWatcher debe eliminar la nota borrada externamente"
        );
        assert!(get_backlinks_for_verse(&state, 340, 8, 14)
            .unwrap()
            .is_empty());

        // 4. Drop limpio sin bloqueo.
        drop(watcher);
    }

    #[cfg(unix)]
    #[test]
    fn watcher_ignores_symlink_files_and_symlinked_subdirs() {
        use crate::search::{search_global, SearchFilters};
        use std::os::unix::fs::symlink;

        let dir = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(dir.path().join("data"), dir.path().join("notes")).unwrap();

        let outside_dir = dir.path().join("outside");
        fs::create_dir_all(&outside_dir).unwrap();
        let secret_file = outside_dir.join("secret.md");
        fs::write(
            &secret_file,
            "# Secreto Watcher\nSecretoWatcherUnico en Juan 3:16.\n",
        )
        .unwrap();

        let watcher =
            NotesWatcher::start_with_debounce(state.clone(), Duration::from_millis(80)).unwrap();

        // Crear symlink directo a archivo externo y symlink a directorio externo.
        let evil_link = state.notes_dir().join("evil.md");
        symlink(&secret_file, &evil_link).unwrap();

        let sub_link = state.notes_dir().join("sub_externo");
        symlink(&outside_dir, &sub_link).unwrap();

        assert!(!is_watchable_markdown_path(state.notes_dir(), &evil_link));
        assert!(!is_watchable_markdown_path(
            state.notes_dir(),
            &sub_link.join("secret.md")
        ));

        // Invocar también process_changed_path directamente sobre ambos para validar defensa en profundidad.
        process_changed_path(&state, &evil_link);
        process_changed_path(&state, &sub_link.join("secret.md"));

        // Crear un archivo legítimo como barrera determinista para confirmar que el watcher procesó eventos.
        let legit_file = state.notes_dir().join("legitima.md");
        fs::write(&legit_file, "# Nota Legítima\nEstudio de Sal 23:1.\n").unwrap();

        assert!(
            wait_until(Duration::from_secs(4), || {
                get_backlinks_for_verse(&state, 230, 23, 1)
                    .map(|v| v.len() == 1)
                    .unwrap_or(false)
            }),
            "NotesWatcher debe indexar la nota legítima"
        );

        // Esperar una ventana adicional de debounce para asegurar que el symlink no se haya indexado.
        thread::sleep(Duration::from_millis(200));

        let notes = list_notes(&state, None).unwrap();
        assert_eq!(notes.len(), 1);
        assert_eq!(notes[0].file_path, "legitima.md");
        assert!(get_backlinks_for_verse(&state, 500, 3, 16)
            .unwrap()
            .is_empty());

        let fts_secret = search_global(
            &state,
            "SecretoWatcherUnico",
            &SearchFilters {
                source_types: vec!["note".to_string()],
                ..SearchFilters::default()
            },
        )
        .unwrap();
        assert!(fts_secret.is_empty());

        drop(watcher);
    }
}
