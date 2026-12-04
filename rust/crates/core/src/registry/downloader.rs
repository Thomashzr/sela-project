use std::collections::BTreeSet;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Component, Path, PathBuf};
use std::time::{Duration, Instant};

use futures_util::StreamExt;
use rusqlite::{params, Connection};
use sha2::{Digest, Sha256};
use tokio::io::AsyncWriteExt;
use tracing::{debug, info};
use uuid::Uuid;
use zip::ZipArchive;

use crate::error::{CoreError, CoreResult};
use crate::modules::{
    compute_file_sha256, detect_mybible_type, open_mybible_ro, read_mybible_info, MyBibleModuleType,
};
use crate::parser::book_by_number;
use crate::registry::sources::get_module_source_by_id_in_conn;
use crate::registry::{
    build_http_client, normalize_language, sanitize_module_id, validate_http_url,
    validate_module_format, validate_module_type, validate_sha256_hex, DownloadProgress,
    RemoteModule, STAGE_DONE, STAGE_DOWNLOADING, STAGE_ERROR, STAGE_EXTRACTING, STAGE_INDEXING,
    STAGE_VERIFYING,
};
use crate::search::index_module;
use crate::state::AppState;
use crate::storage::{insert_or_update_module, ModuleSummary, NewModuleRecord};

/// Límite máximo de bytes permitidos en una descarga HTTP (512 MiB).
pub const MAX_DOWNLOAD_BYTES: u64 = 512 * 1024 * 1024;

/// Límite máximo de bytes descomprimidos permitidos al extraer un módulo ZIP (512 MiB, anti zip-bomb).
pub const MAX_UNCOMPRESSED_MODULE_BYTES: u64 = 512 * 1024 * 1024;

/// Número máximo de entradas permitidas dentro de un archivo ZIP de módulo.
pub const MAX_ZIP_ENTRIES: usize = 1024;

const COPY_BUF_SIZE: usize = 64 * 1024;
const PROGRESS_MIN_INTERVAL: Duration = Duration::from_millis(100);
const PROGRESS_MIN_DELTA_PCT: f32 = 2.0;

/// Guardia RAII para garantizar la eliminación de archivos temporales en éxito o error.
struct TempFileGuard {
    path: Option<PathBuf>,
}

impl TempFileGuard {
    fn new(path: PathBuf) -> Self {
        Self { path: Some(path) }
    }

    fn disarm(&mut self) {
        self.path = None;
    }
}

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        if let Some(path) = self.path.take() {
            let _ = fs::remove_file(path);
        }
    }
}

/// Verifica que el SHA-256 de un archivo local coincida con `expected_hex` (case-insensitive).
///
/// Falla cerrado (`CoreError::ChecksumMismatch`) si `expected_hex` está vacío, contiene solo
/// espacios, no tiene 64 caracteres hexadecimales válidos o no coincide con el hash del archivo.
pub fn verify_sha256_file(path: &Path, expected_hex: &str) -> CoreResult<String> {
    let expected = validate_sha256_hex(expected_hex).map_err(|()| CoreError::ChecksumMismatch)?;
    let actual = compute_file_sha256(path)?;
    if constant_time_eq_bytes(actual.as_bytes(), expected.as_bytes()) {
        Ok(actual)
    } else {
        Err(CoreError::ChecksumMismatch)
    }
}

/// Extrae de forma segura el archivo `.SQLite3` esperado de un `.zip` hacia `dest_temp_path`.
///
/// Protecciones aplicadas:
/// - Audita **todas** las entradas del ZIP antes de extraer: rechaza Zip Slip (`enclosed_name()`
///   inválido, `..`, rutas absolutas, prefijos de unidad Windows, caracteres NUL, backslashes de
///   traversal) y enlaces simbólicos (`is_symlink()` y bits Unix `S_IFLNK`).
/// - Nunca escribe utilizando nombres de entrada del ZIP como ruta destino en disco.
/// - Aplica límite máximo de entradas (`MAX_ZIP_ENTRIES`) y de bytes descomprimidos
///   (`MAX_UNCOMPRESSED_MODULE_BYTES`) usando `Read::take` (anti zip-bomb).
///
/// Devuelve el nombre de archivo interno validado de la entrada `.SQLite3` extraída.
pub fn extract_sqlite_from_zip_safely(
    zip_path: &Path,
    dest_temp_path: &Path,
) -> CoreResult<String> {
    let file = File::open(zip_path)?;
    let mut archive = ZipArchive::new(file).map_err(|err| {
        CoreError::InvalidModule(format!(
            "El archivo '{}' no es un ZIP válido: {err}",
            zip_path.display()
        ))
    })?;

    if archive.len() > MAX_ZIP_ENTRIES {
        return Err(CoreError::InvalidModule(format!(
            "El archivo ZIP contiene demasiadas entradas ({} > {})",
            archive.len(),
            MAX_ZIP_ENTRIES
        )));
    }

    let mut primary_candidate: Option<(usize, String)> = None;
    let mut fallback_candidate: Option<(usize, String)> = None;

    // Pasada 1: auditar TODAS las entradas del ZIP contra Zip Slip, symlinks y tamaños excesivos.
    for idx in 0..archive.len() {
        let entry = archive.by_index(idx).map_err(|err| {
            CoreError::InvalidModule(format!("No se pudo leer la entrada ZIP #{idx}: {err}"))
        })?;

        let raw_name = entry.name().map_err(|err| {
            CoreError::InvalidModule(format!("Entrada ZIP #{idx} con nombre inválido: {err}"))
        })?;
        validate_zip_entry_safety(&entry, raw_name.as_ref())?;

        if !entry.is_file() {
            continue;
        }

        let enclosed = entry.enclosed_name().ok_or_else(|| {
            CoreError::InvalidModule(format!(
                "Entrada ZIP insegura detectada (Zip Slip): '{raw_name}'"
            ))
        })?;

        let Some(file_name) = enclosed.file_name().and_then(|n| n.to_str()) else {
            continue;
        };

        let lower_name = file_name.to_ascii_lowercase();
        if lower_name.ends_with(".sqlite3") {
            if entry.size() > MAX_UNCOMPRESSED_MODULE_BYTES {
                return Err(CoreError::InvalidModule(format!(
                    "La entrada '{file_name}' excede el tamaño máximo descomprimido permitido ({} bytes)",
                    MAX_UNCOMPRESSED_MODULE_BYTES
                )));
            }

            if !lower_name.ends_with(".subheadings.sqlite3") && primary_candidate.is_none() {
                primary_candidate = Some((idx, file_name.to_string()));
            } else if fallback_candidate.is_none() {
                fallback_candidate = Some((idx, file_name.to_string()));
            }
        }
    }

    let Some((target_idx, target_name)) = primary_candidate.or(fallback_candidate) else {
        return Err(CoreError::InvalidModule(
            "El archivo ZIP no contiene ningún archivo .SQLite3 instalable".to_string(),
        ));
    };

    // Pasada 2: extraer exclusivamente la entrada seleccionada con límite estricto de lectura.
    if let Some(parent) = dest_temp_path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let mut guard = TempFileGuard::new(dest_temp_path.to_path_buf());
    let mut entry = archive.by_index(target_idx).map_err(|err| {
        CoreError::InvalidModule(format!(
            "No se pudo abrir la entrada '{target_name}' del ZIP: {err}"
        ))
    })?;

    let mut out_file = File::create(dest_temp_path)?;
    let mut limited = (&mut entry).take(MAX_UNCOMPRESSED_MODULE_BYTES.saturating_add(1));
    let mut buf = [0u8; COPY_BUF_SIZE];
    let mut written_bytes: u64 = 0;

    loop {
        let n = limited.read(&mut buf)?;
        if n == 0 {
            break;
        }
        written_bytes = written_bytes.saturating_add(n as u64);
        if written_bytes > MAX_UNCOMPRESSED_MODULE_BYTES {
            return Err(CoreError::InvalidModule(format!(
                "El archivo descomprimido '{target_name}' excede el límite máximo permitido ({} bytes)",
                MAX_UNCOMPRESSED_MODULE_BYTES
            )));
        }
        out_file.write_all(&buf[..n])?;
    }

    if written_bytes == 0 {
        return Err(CoreError::InvalidModule(format!(
            "El archivo '{target_name}' extraído del ZIP está vacío"
        )));
    }

    out_file.flush()?;
    guard.disarm();

    debug!(
        entry = %target_name,
        bytes = written_bytes,
        "Módulo SQLite extraído de forma segura desde ZIP"
    );
    Ok(target_name)
}

/// Ejecuta el pipeline completo de verificación, extracción, instalación atómica, registro en
/// `user_data.sqlite3` e indexación FTS5 sobre un archivo ya descargado en disco.
///
/// Útil tanto para pruebas deterministas 100% offline como para instalación desde archivos locales.
pub fn install_downloaded_file(
    state: &AppState,
    remote: &RemoteModule,
    downloaded_path: &Path,
) -> CoreResult<ModuleSummary> {
    if !downloaded_path.is_file() {
        return Err(CoreError::ModuleNotFound(
            downloaded_path.display().to_string(),
        ));
    }

    if let Some(expected_sha) = remote.sha256.as_deref() {
        verify_sha256_file(downloaded_path, expected_sha)?;
    }

    let mut installed = extract_and_register_module(state, remote, downloaded_path)?;

    if should_index_module_type(&installed.module_type) {
        index_module(state, &installed.id)?;
        installed.is_indexed = true;
    }

    Ok(installed)
}

/// Descarga en streaming un módulo remoto, verifica SHA-256, extrae de forma segura (anti Zip Slip),
/// instala atómicamente en `<data_dir>/modules/`, registra en `user_data.sqlite3` e indexa en FTS5.
pub async fn download_and_install_module<F>(
    state: &AppState,
    remote: &RemoteModule,
    mut on_progress: F,
) -> CoreResult<ModuleSummary>
where
    F: FnMut(DownloadProgress) + Send,
{
    let module_label_id = remote.id.trim().to_string();
    let result = download_and_install_inner(state, remote, &mut on_progress).await;

    if let Err(ref err) = result {
        on_progress(DownloadProgress::new(
            module_label_id,
            STAGE_ERROR,
            0.0,
            err.to_string(),
        ));
    }

    result
}

async fn download_and_install_inner<F>(
    state: &AppState,
    remote: &RemoteModule,
    on_progress: &mut F,
) -> CoreResult<ModuleSummary>
where
    F: FnMut(DownloadProgress) + Send,
{
    // 1. Validar URL, ID y formato antes de tocar red o disco.
    let download_url = validate_http_url(&remote.download_url)?;
    let safe_id = sanitize_module_id(&remote.id)?;
    let _ = validate_module_type(&remote.module_type)?;
    let _ = validate_module_format(&remote.format)?;

    let tmp_dir = state.data_dir().join("tmp");
    tokio::fs::create_dir_all(&tmp_dir).await?;
    let tmp_download_path = tmp_dir.join(format!("dl_{}_{}.tmp", safe_id, Uuid::new_v4().simple()));
    let mut download_guard = TempFileGuard::new(tmp_download_path.clone());

    let pipeline_result = async {
        // 2. Descarga streaming con cálculo incremental de SHA-256 (0.0 ..= 60.0).
        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_DOWNLOADING,
            0.0,
            format!("Descargando {}...", remote.short_name),
        ));

        let client =
            build_http_client(Duration::from_secs(30), None, Some(Duration::from_secs(60)))?;
        let response = client.get(&download_url).send().await.map_err(|err| {
            CoreError::Network(format!("Error al conectar con '{download_url}': {err}"))
        })?;

        let status = response.status();
        if !status.is_success() {
            return Err(CoreError::Network(format!(
                "Descarga rechazada por '{download_url}' con estado HTTP {status}"
            )));
        }

        let total_bytes = response.content_length().or(remote.size_bytes);
        let mut out_file = tokio::fs::File::create(&tmp_download_path).await?;
        let mut stream = response.bytes_stream();
        let mut hasher = Sha256::new();
        let mut downloaded_bytes: u64 = 0;
        let mut last_emit = Instant::now();
        let mut last_pct: f32 = 0.0;

        while let Some(chunk_res) = stream.next().await {
            let chunk = chunk_res.map_err(|err| {
                CoreError::Network(format!(
                    "Error de red durante la descarga de '{}': {err}",
                    remote.short_name
                ))
            })?;

            downloaded_bytes = downloaded_bytes.saturating_add(chunk.len() as u64);
            if downloaded_bytes > MAX_DOWNLOAD_BYTES {
                return Err(CoreError::Network(format!(
                    "La descarga excede el límite máximo permitido ({} bytes)",
                    MAX_DOWNLOAD_BYTES
                )));
            }

            hasher.update(&chunk);
            out_file.write_all(&chunk).await?;

            let pct = compute_download_pct(downloaded_bytes, total_bytes);
            let should_emit = last_emit.elapsed() >= PROGRESS_MIN_INTERVAL
                || (pct - last_pct) >= PROGRESS_MIN_DELTA_PCT;
            if should_emit {
                on_progress(DownloadProgress::new(
                    &safe_id,
                    STAGE_DOWNLOADING,
                    pct,
                    format_download_progress_message(downloaded_bytes, total_bytes),
                ));
                last_emit = Instant::now();
                last_pct = pct;
            }
        }

        out_file.flush().await?;
        drop(out_file);

        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_DOWNLOADING,
            60.0,
            "Descarga finalizada",
        ));

        // 3. Verificación SHA-256 fail-closed (65.0).
        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_VERIFYING,
            65.0,
            "Verificando integridad SHA-256...",
        ));

        let computed_hash = hex::encode(hasher.finalize());
        if let Some(expected_sha) = remote.sha256.as_deref() {
            let expected_valid =
                validate_sha256_hex(expected_sha).map_err(|()| CoreError::ChecksumMismatch)?;
            if !constant_time_eq_bytes(computed_hash.as_bytes(), expected_valid.as_bytes()) {
                return Err(CoreError::ChecksumMismatch);
            }
        }

        // 4. Extracción segura + validación RO + instalación atómica + registro en SQLite (70..80).
        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_EXTRACTING,
            70.0,
            "Extrayendo e instalando módulo...",
        ));

        let state_for_extract = state.clone();
        let remote_for_extract = remote.clone();
        let downloaded_for_extract = tmp_download_path.clone();
        let mut installed = tokio::task::spawn_blocking(move || {
            extract_and_register_module(
                &state_for_extract,
                &remote_for_extract,
                &downloaded_for_extract,
            )
        })
        .await
        .map_err(|err| {
            CoreError::InvalidModule(format!("Error interno al instalar módulo: {err}"))
        })??;

        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_EXTRACTING,
            80.0,
            "Módulo instalado y registrado",
        ));

        // 5. Indexación FTS5 para Biblias y Comentarios (85..95).
        if should_index_module_type(&installed.module_type) {
            on_progress(DownloadProgress::new(
                &safe_id,
                STAGE_INDEXING,
                90.0,
                "Indexando contenido para búsqueda rápida (FTS5)...",
            ));

            let state_for_index = state.clone();
            let module_id_for_index = installed.id.clone();
            tokio::task::spawn_blocking(move || {
                index_module(&state_for_index, &module_id_for_index)
            })
            .await
            .map_err(|err| {
                CoreError::InvalidModule(format!("Error interno al indexar módulo: {err}"))
            })??;
            installed.is_indexed = true;
        }

        // 6. Finalización (100.0).
        on_progress(DownloadProgress::new(
            &safe_id,
            STAGE_DONE,
            100.0,
            format!("Módulo '{}' instalado correctamente", installed.short_name),
        ));

        Ok(installed)
    }
    .await;

    // Limpieza asíncrona del archivo temporal; `TempFileGuard` queda como red ante cancelación/panic.
    let _ = tokio::fs::remove_file(&tmp_download_path).await;
    download_guard.disarm();

    pipeline_result
}

fn extract_and_register_module(
    state: &AppState,
    remote: &RemoteModule,
    downloaded_path: &Path,
) -> CoreResult<ModuleSummary> {
    let safe_id = sanitize_module_id(&remote.id)?;
    let requested_type = validate_module_type(&remote.module_type)?;
    let format = validate_module_format(&remote.format)?;

    let (installed_type, rel_path, installed_hash, meta_title, meta_short, meta_lang, meta_author) =
        match format.as_str() {
            "mybible_zip" => {
                ensure_mybible_compatible_type(&requested_type, &format)?;
                let tmp_dir = state.data_dir().join("tmp");
                fs::create_dir_all(&tmp_dir)?;
                let extracted_tmp = tmp_dir.join(format!(
                    "extract_{}_{}.sqlite3",
                    safe_id,
                    Uuid::new_v4().simple()
                ));
                let _extract_guard = TempFileGuard::new(extracted_tmp.clone());

                extract_sqlite_from_zip_safely(downloaded_path, &extracted_tmp)?;
                install_validated_mybible_sqlite(state, &safe_id, remote, &extracted_tmp)?
            }
            "sqlite3" => {
                ensure_mybible_compatible_type(&requested_type, &format)?;
                install_validated_mybible_sqlite(state, &safe_id, remote, downloaded_path)?
            }
            "ebible_vpl_zip" => {
                if requested_type != "bible" {
                    return Err(CoreError::InvalidModule(format!(
                        "El formato 'ebible_vpl_zip' solo es válido para módulos 'bible', no para '{requested_type}'"
                    )));
                }
                let tmp_dir = state.data_dir().join("tmp");
                fs::create_dir_all(&tmp_dir)?;
                let converted_tmp = tmp_dir.join(format!(
                    "ebible_{}_{}.sqlite3",
                    safe_id,
                    Uuid::new_v4().simple()
                ));
                let _convert_guard = TempFileGuard::new(converted_tmp.clone());

                convert_ebible_vpl_zip_to_mybible_sqlite(downloaded_path, &converted_tmp, remote)?;
                install_validated_mybible_sqlite(state, &safe_id, remote, &converted_tmp)?
            }
            "pdf" | "epub" => {
                if requested_type != format {
                    return Err(CoreError::InvalidModule(format!(
                        "Incompatibilidad entre module_type '{requested_type}' y format '{format}'"
                    )));
                }
                install_book_file(state, &safe_id, remote, &format, downloaded_path)?
            }
            other => {
                return Err(CoreError::InvalidInput(format!(
                    "Formato de módulo no soportado: '{other}'"
                )));
            }
        };

    let user_db = state.open_user_db()?;
    let valid_source_id = if !remote.source_id.trim().is_empty()
        && get_module_source_by_id_in_conn(&user_db, &remote.source_id)?.is_some()
    {
        Some(remote.source_id.trim())
    } else {
        None
    };

    let record = NewModuleRecord {
        id: &safe_id,
        module_type: &installed_type,
        title: &meta_title,
        short_name: &meta_short,
        language: &meta_lang,
        author: meta_author.as_deref(),
        source_id: valid_source_id,
        file_path: &rel_path,
        file_hash: &installed_hash,
        is_indexed: false,
    };
    insert_or_update_module(&user_db, &record)?;

    info!(
        module_id = %safe_id,
        module_type = %installed_type,
        file_path = %rel_path,
        "Módulo remoto instalado y registrado en user_data.sqlite3"
    );

    Ok(ModuleSummary {
        id: safe_id,
        module_type: installed_type,
        title: meta_title,
        short_name: meta_short,
        language: meta_lang,
        is_indexed: false,
    })
}

type InstalledFileMetadata = (
    String,
    String,
    String,
    String,
    String,
    String,
    Option<String>,
);

fn install_validated_mybible_sqlite(
    state: &AppState,
    safe_id: &str,
    remote: &RemoteModule,
    sqlite_source_path: &Path,
) -> CoreResult<InstalledFileMetadata> {
    let (detected_type, info) = {
        let conn = open_mybible_ro(sqlite_source_path)?;
        let detected = detect_mybible_type(&conn)?;
        let meta = read_mybible_info(&conn)?;
        (detected, meta)
    };

    let installed_hash = compute_file_sha256(sqlite_source_path)?;

    let rel_file_name = format!("{safe_id}{}", detected_type.file_suffix());
    let rel_path = format!("{}/{rel_file_name}", detected_type.subdir());
    let dest_dir = state.modules_dir().join(detected_type.subdir());
    fs::create_dir_all(&dest_dir)?;
    let dest_path = dest_dir.join(&rel_file_name);

    copy_file_atomically(sqlite_source_path, &dest_path)?;
    crate::modules::mybible::clear_mybible_conn_cache();

    let title = pick_non_empty(&remote.title)
        .or_else(|| info.description.as_deref().and_then(pick_non_empty))
        .unwrap_or_else(|| safe_id.to_string());
    let short_name = pick_non_empty(&remote.short_name)
        .or_else(|| info.short_name.as_deref().and_then(pick_non_empty))
        .unwrap_or_else(|| safe_id.to_uppercase());
    let language = if !remote.language.trim().is_empty() {
        normalize_language(Some(&remote.language))
    } else {
        normalize_language(info.language.as_deref())
    };
    let author = remote
        .author
        .as_deref()
        .and_then(pick_non_empty)
        .or_else(|| info.author.as_deref().and_then(pick_non_empty));

    Ok((
        detected_type.as_str().to_string(),
        rel_path,
        installed_hash,
        title,
        short_name,
        language,
        author,
    ))
}

fn install_book_file(
    state: &AppState,
    safe_id: &str,
    remote: &RemoteModule,
    ext: &str,
    source_path: &Path,
) -> CoreResult<InstalledFileMetadata> {
    let meta = fs::metadata(source_path)?;
    if meta.len() == 0 {
        return Err(CoreError::InvalidModule(format!(
            "El archivo '{ext}' descargado está vacío"
        )));
    }

    let installed_hash = compute_file_sha256(source_path)?;

    let rel_file_name = format!("{safe_id}.{ext}");
    let rel_path = format!("books/{rel_file_name}");
    let dest_dir = state.modules_dir().join("books");
    fs::create_dir_all(&dest_dir)?;
    let dest_path = dest_dir.join(&rel_file_name);

    copy_file_atomically(source_path, &dest_path)?;

    let title = pick_non_empty(&remote.title).unwrap_or_else(|| safe_id.to_string());
    let short_name = pick_non_empty(&remote.short_name).unwrap_or_else(|| safe_id.to_uppercase());
    let language = normalize_language(Some(&remote.language));
    let author = remote.author.as_deref().and_then(pick_non_empty);

    Ok((
        ext.to_string(),
        rel_path,
        installed_hash,
        title,
        short_name,
        language,
        author,
    ))
}

fn ensure_mybible_compatible_type(requested_type: &str, format: &str) -> CoreResult<()> {
    match requested_type {
        "bible" | "commentary" | "dictionary" => Ok(()),
        other => Err(CoreError::InvalidModule(format!(
            "El formato '{format}' solo es válido para módulos .SQLite3 (bible, commentary, dictionary), no para '{other}'"
        ))),
    }
}

fn should_index_module_type(module_type: &str) -> bool {
    module_type == MyBibleModuleType::Bible.as_str()
        || module_type == MyBibleModuleType::Commentary.as_str()
        || module_type == MyBibleModuleType::Dictionary.as_str()
        || module_type == "pdf"
        || module_type == "epub"
}

fn convert_ebible_vpl_zip_to_mybible_sqlite(
    zip_path: &Path,
    output_sqlite_path: &Path,
    remote: &RemoteModule,
) -> CoreResult<usize> {
    let vpl_text = extract_ebible_vpl_text_safely(zip_path)?;

    if let Some(parent) = output_sqlite_path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let mut guard = TempFileGuard::new(output_sqlite_path.to_path_buf());
    let inserted_verses = {
        let mut conn = Connection::open(output_sqlite_path)?;
        conn.execute_batch(
            r#"
            PRAGMA journal_mode = OFF;
            PRAGMA synchronous = OFF;
            CREATE TABLE info (name TEXT, value TEXT);
            CREATE TABLE books (
                book_number INTEGER PRIMARY KEY,
                short_name TEXT NOT NULL,
                long_name TEXT NOT NULL
            );
            CREATE TABLE verses (
                book_number INTEGER NOT NULL,
                chapter INTEGER NOT NULL,
                verse INTEGER NOT NULL,
                text TEXT NOT NULL
            );
            CREATE UNIQUE INDEX verses_index ON verses (book_number, chapter, verse);
            "#,
        )?;

        let tx = conn.transaction()?;

        let description = pick_non_empty(&remote.title)
            .or_else(|| pick_non_empty(&remote.short_name))
            .unwrap_or_else(|| remote.id.clone());
        let short_name =
            pick_non_empty(&remote.short_name).unwrap_or_else(|| remote.id.to_uppercase());
        let language = normalize_language(Some(&remote.language));

        {
            let mut info_stmt = tx.prepare("INSERT INTO info (name, value) VALUES (?1, ?2)")?;
            info_stmt.execute(params!["description", &description])?;
            info_stmt.execute(params!["short_name", &short_name])?;
            info_stmt.execute(params!["language", &language])?;
            if let Some(author) = remote.author.as_deref().and_then(pick_non_empty) {
                info_stmt.execute(params!["author", &author])?;
            }
        }

        let mut present_books: BTreeSet<i32> = BTreeSet::new();
        let mut verse_count: usize = 0;

        {
            let mut verse_stmt = tx.prepare(
                r#"
                INSERT INTO verses (book_number, chapter, verse, text)
                VALUES (?1, ?2, ?3, ?4)
                ON CONFLICT(book_number, chapter, verse) DO UPDATE
                SET text = text || ' ' || excluded.text
                "#,
            )?;

            let clean_text = vpl_text.strip_prefix('\u{feff}').unwrap_or(&vpl_text);
            for raw_line in clean_text.lines() {
                if let Some((book_number, chapter, verse, text)) = parse_ebible_vpl_line(raw_line) {
                    verse_stmt.execute(params![book_number, chapter, verse, text])?;
                    present_books.insert(book_number);
                    verse_count = verse_count.saturating_add(1);
                }
            }
        }

        if verse_count == 0 {
            return Err(CoreError::InvalidModule(
                "El archivo eBible VPL no contiene versículos canónicos válidos".to_string(),
            ));
        }

        {
            let mut book_stmt = tx.prepare(
                "INSERT INTO books (book_number, short_name, long_name) VALUES (?1, ?2, ?3)",
            )?;
            for book_number in present_books {
                let (b_short, b_long) = match book_by_number(book_number) {
                    Some(canonical) => (canonical.short_name, canonical.canonical_name),
                    None => continue,
                };
                book_stmt.execute(params![book_number, b_short, b_long])?;
            }
        }

        tx.commit()?;
        verse_count
    };

    guard.disarm();
    debug!(
        verses = inserted_verses,
        output = %output_sqlite_path.display(),
        "Archivo eBible VPL convertido a MyBible SQLite3"
    );
    Ok(inserted_verses)
}

fn extract_ebible_vpl_text_safely(zip_path: &Path) -> CoreResult<String> {
    let file = File::open(zip_path)?;
    let mut archive = ZipArchive::new(file).map_err(|err| {
        CoreError::InvalidModule(format!(
            "El archivo '{}' no es un ZIP válido: {err}",
            zip_path.display()
        ))
    })?;

    if archive.len() > MAX_ZIP_ENTRIES {
        return Err(CoreError::InvalidModule(format!(
            "El archivo ZIP contiene demasiadas entradas ({} > {})",
            archive.len(),
            MAX_ZIP_ENTRIES
        )));
    }

    let mut vpl_candidate: Option<(usize, String)> = None;
    let mut generic_txt_candidate: Option<(usize, String)> = None;
    let mut fallback_txt_candidate: Option<(usize, String)> = None;

    // Pasada 1: auditar TODAS las entradas contra Zip Slip, symlinks y tamaños excesivos.
    for idx in 0..archive.len() {
        let entry = archive.by_index(idx).map_err(|err| {
            CoreError::InvalidModule(format!("No se pudo leer la entrada ZIP #{idx}: {err}"))
        })?;

        let raw_name = entry.name().map_err(|err| {
            CoreError::InvalidModule(format!("Entrada ZIP #{idx} con nombre inválido: {err}"))
        })?;
        validate_zip_entry_safety(&entry, raw_name.as_ref())?;

        if !entry.is_file() {
            continue;
        }

        let enclosed = entry.enclosed_name().ok_or_else(|| {
            CoreError::InvalidModule(format!(
                "Entrada ZIP insegura detectada (Zip Slip): '{raw_name}'"
            ))
        })?;

        let Some(file_name) = enclosed.file_name().and_then(|n| n.to_str()) else {
            continue;
        };

        let lower = file_name.to_ascii_lowercase();
        if lower.ends_with(".asc") || lower == "signature.txt.asc" {
            continue;
        }
        if !lower.ends_with(".txt") {
            continue;
        }

        if entry.size() > MAX_UNCOMPRESSED_MODULE_BYTES {
            return Err(CoreError::InvalidModule(format!(
                "La entrada '{file_name}' excede el tamaño máximo descomprimido permitido ({} bytes)",
                MAX_UNCOMPRESSED_MODULE_BYTES
            )));
        }

        if lower.ends_with("_vpl.txt") && vpl_candidate.is_none() {
            vpl_candidate = Some((idx, file_name.to_string()));
        } else if !matches!(
            lower.as_str(),
            "copr.txt" | "readme.txt" | "license.txt" | "licence.txt"
        ) && generic_txt_candidate.is_none()
        {
            generic_txt_candidate = Some((idx, file_name.to_string()));
        } else if fallback_txt_candidate.is_none() {
            fallback_txt_candidate = Some((idx, file_name.to_string()));
        }
    }

    let Some((target_idx, target_name)) = vpl_candidate
        .or(generic_txt_candidate)
        .or(fallback_txt_candidate)
    else {
        return Err(CoreError::InvalidModule(
            "El archivo ZIP eBible VPL no contiene ningún archivo .txt válido".to_string(),
        ));
    };

    // Pasada 2: leer entrada seleccionada acotada con Read::take (anti zip-bomb).
    let mut entry = archive.by_index(target_idx).map_err(|err| {
        CoreError::InvalidModule(format!(
            "No se pudo abrir la entrada '{target_name}' del ZIP: {err}"
        ))
    })?;

    let mut raw_bytes = Vec::new();
    let mut limited = (&mut entry).take(MAX_UNCOMPRESSED_MODULE_BYTES.saturating_add(1));
    limited.read_to_end(&mut raw_bytes)?;

    if (raw_bytes.len() as u64) > MAX_UNCOMPRESSED_MODULE_BYTES {
        return Err(CoreError::InvalidModule(format!(
            "El archivo descomprimido '{target_name}' excede el límite máximo permitido ({} bytes)",
            MAX_UNCOMPRESSED_MODULE_BYTES
        )));
    }
    if raw_bytes.is_empty() {
        return Err(CoreError::InvalidModule(format!(
            "El archivo '{target_name}' extraído del ZIP está vacío"
        )));
    }

    String::from_utf8(raw_bytes).map_err(|err| {
        CoreError::InvalidModule(format!(
            "El archivo VPL '{target_name}' no es UTF-8 válido: {err}"
        ))
    })
}

fn parse_ebible_vpl_line(raw_line: &str) -> Option<(i32, i32, i32, &str)> {
    let trimmed = raw_line.trim();
    if trimmed.is_empty() {
        return None;
    }

    let first_ws = trimmed.find(char::is_whitespace)?;
    let usfm_code = &trimmed[..first_ws];
    let rest_after_book = trimmed[first_ws..].trim_start();

    let second_ws = rest_after_book.find(char::is_whitespace)?;
    let chap_verse = &rest_after_book[..second_ws];
    let text = rest_after_book[second_ws..].trim();
    if text.is_empty() {
        return None;
    }

    let (chap_str, verse_str) = chap_verse.split_once(':')?;
    let chapter: i32 = chap_str.parse().ok()?;
    let verse: i32 = verse_str.parse().ok()?;
    if chapter <= 0 || verse <= 0 {
        return None;
    }

    let book_number = usfm_code_to_book_number(usfm_code)?;
    Some((book_number, chapter, verse, text))
}

pub(crate) fn usfm_code_to_book_number(code: &str) -> Option<i32> {
    match code.trim().to_ascii_uppercase().as_str() {
        // Antiguo Testamento (39 libros)
        "GEN" => Some(10),
        "EXO" => Some(20),
        "LEV" => Some(30),
        "NUM" => Some(40),
        "DEU" => Some(50),
        "JOS" => Some(60),
        "JDG" => Some(70),
        "RUT" => Some(80),
        "1SA" => Some(90),
        "2SA" => Some(100),
        "1KI" => Some(110),
        "2KI" => Some(120),
        "1CH" => Some(130),
        "2CH" => Some(140),
        "EZR" => Some(150),
        "NEH" => Some(160),
        "EST" => Some(190),
        "JOB" => Some(220),
        "PSA" => Some(230),
        "PRO" => Some(240),
        "ECC" => Some(250),
        "SNG" => Some(260),
        "ISA" => Some(290),
        "JER" => Some(300),
        "LAM" => Some(310),
        "EZK" => Some(330),
        "DAN" => Some(340),
        "HOS" => Some(350),
        "JOL" => Some(360),
        "AMO" => Some(370),
        "OBA" => Some(380),
        "JON" => Some(390),
        "MIC" => Some(400),
        "NAM" => Some(410),
        "HAB" => Some(420),
        "ZEP" => Some(430),
        "HAG" => Some(440),
        "ZEC" => Some(450),
        "MAL" => Some(460),
        // Nuevo Testamento (27 libros)
        "MAT" => Some(470),
        "MRK" => Some(480),
        "LUK" => Some(490),
        "JHN" => Some(500),
        "ACT" => Some(510),
        "ROM" => Some(520),
        "1CO" => Some(530),
        "2CO" => Some(540),
        "GAL" => Some(550),
        "EPH" => Some(560),
        "PHP" => Some(570),
        "COL" => Some(580),
        "1TH" => Some(590),
        "2TH" => Some(600),
        "1TI" => Some(610),
        "2TI" => Some(620),
        "TIT" => Some(630),
        "PHM" => Some(640),
        "HEB" => Some(650),
        "JAS" => Some(660),
        "1PE" => Some(670),
        "2PE" => Some(680),
        "1JN" => Some(690),
        "2JN" => Some(700),
        "3JN" => Some(710),
        "JUD" => Some(720),
        "REV" => Some(730),
        _ => None,
    }
}

pub(crate) fn validate_zip_entry_safety<R: Read>(
    entry: &zip::read::ZipFile<'_, R>,
    raw_name: &str,
) -> CoreResult<()> {
    if raw_name.is_empty() || raw_name.contains('\0') {
        return Err(CoreError::InvalidModule(
            "Entrada ZIP con nombre vacío o caracteres nulos".to_string(),
        ));
    }

    if raw_name.starts_with('/') || raw_name.starts_with('\\') {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP con ruta absoluta rechazada (Zip Slip): '{raw_name}'"
        )));
    }

    if raw_name.contains('\\') {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP con separador '\\' no permitido rechazada (Zip Slip): '{raw_name}'"
        )));
    }

    // Rechazar prefijos de unidad Windows (ej. "C:\..." o "C:/...").
    let bytes = raw_name.as_bytes();
    if bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP con prefijo de unidad rechazada (Zip Slip): '{raw_name}'"
        )));
    }

    // Rechazar segmentos `..` tanto con separador POSIX '/' como Windows '\'.
    for segment in raw_name.split(['/', '\\']) {
        if segment == ".." {
            return Err(CoreError::InvalidModule(format!(
                "Entrada ZIP con path traversal rechazada (Zip Slip): '{raw_name}'"
            )));
        }
    }

    // Validación canónica de la librería `zip`.
    let Some(enclosed) = entry.enclosed_name() else {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP rechazada por enclosed_name() (Zip Slip): '{raw_name}'"
        )));
    };

    if enclosed.components().any(|c| {
        matches!(
            c,
            Component::ParentDir | Component::RootDir | Component::Prefix(_)
        )
    }) {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP con componentes peligrosos rechazada (Zip Slip): '{raw_name}'"
        )));
    }

    // Rechazar symlinks (tanto vía API de `zip` como vía bits POSIX S_IFLNK).
    if entry.is_symlink() {
        return Err(CoreError::InvalidModule(format!(
            "Entrada ZIP es un enlace simbólico no permitido: '{raw_name}'"
        )));
    }
    if let Some(mode) = entry.unix_mode() {
        if (mode & 0o170000) == 0o120000 {
            return Err(CoreError::InvalidModule(format!(
                "Entrada ZIP contiene enlace simbólico Unix no permitido: '{raw_name}'"
            )));
        }
    }

    Ok(())
}

fn copy_file_atomically(source: &Path, dest: &Path) -> CoreResult<()> {
    if source == dest {
        return Ok(());
    }

    let base_name = dest
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("module");
    let tmp_name = format!(".{base_name}.{}.tmp", Uuid::new_v4().simple());
    let tmp_path = dest.with_file_name(tmp_name);
    let mut guard = TempFileGuard::new(tmp_path.clone());

    fs::copy(source, &tmp_path)?;
    fs::rename(&tmp_path, dest)?;
    guard.disarm();
    Ok(())
}

fn compute_download_pct(downloaded: u64, total: Option<u64>) -> f32 {
    match total {
        Some(t) if t > 0 => {
            let ratio = (downloaded as f64 / t as f64).clamp(0.0, 1.0);
            (ratio * 60.0) as f32
        }
        _ => {
            // Progreso asintótico suave dentro de 5..55% cuando el servidor no envía Content-Length.
            let mib = downloaded as f64 / (1024.0 * 1024.0);
            let approx = 5.0 + 50.0 * (1.0 - (-mib / 4.0).exp());
            approx.clamp(5.0, 55.0) as f32
        }
    }
}

fn format_download_progress_message(downloaded: u64, total: Option<u64>) -> String {
    let dl_mib = downloaded as f64 / (1024.0 * 1024.0);
    match total {
        Some(t) if t > 0 => {
            let total_mib = t as f64 / (1024.0 * 1024.0);
            format!("Descargando ({dl_mib:.1} / {total_mib:.1} MiB)...")
        }
        _ => format!("Descargando ({dl_mib:.1} MiB)..."),
    }
}

fn pick_non_empty(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

fn constant_time_eq_bytes(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff: u8 = 0;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::search::{search_global, SearchFilters};
    use crate::storage::get_module_by_id;
    use rusqlite::Connection;
    use tempfile::tempdir;
    use zip::write::SimpleFileOptions;
    use zip::ZipWriter;

    fn assert_send<T: Send>(_val: T) {}

    fn create_minimal_mybible_sqlite(path: &Path) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info (name, value) VALUES ('description', 'Reina-Valera 1909 de Prueba');
            INSERT INTO info (name, value) VALUES ('short_name', 'RV1909');
            INSERT INTO info (name, value) VALUES ('language', 'es');
            CREATE TABLE books (book_number INTEGER, short_name TEXT, long_name TEXT);
            INSERT INTO books (book_number, short_name, long_name) VALUES (500, 'Jn', 'Juan');
            CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);
            INSERT INTO verses (book_number, chapter, verse, text)
            VALUES (500, 3, 16, 'Porque de tal manera amó Dios al mundo, que ha dado á su Hijo unigénito.');
            "#,
        )
        .unwrap();
    }

    fn build_zip_with_entries(zip_path: &Path, entries: &[(&str, &[u8], Option<u32>)]) {
        let file = File::create(zip_path).unwrap();
        let mut writer = ZipWriter::new(file);
        for &(name, data, unix_mode) in entries {
            let mut opts = SimpleFileOptions::default();
            if let Some(mode) = unix_mode {
                opts = opts.unix_permissions(mode);
            }
            writer.start_file(name, opts).unwrap();
            writer.write_all(data).unwrap();
        }
        writer.finish().unwrap();
    }

    #[test]
    fn download_and_install_module_future_is_send() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();
        let remote = RemoteModule {
            id: "rv1909".to_string(),
            source_id: "official_public".to_string(),
            module_type: "bible".to_string(),
            short_name: "RV1909".to_string(),
            title: "RV1909".to_string(),
            author: None,
            language: "es".to_string(),
            format: "mybible_zip".to_string(),
            download_url: "https://example.org/rv1909.zip".to_string(),
            sha256: None,
            size_bytes: None,
            is_installed: false,
        };
        let fut = download_and_install_module(&state, &remote, |_p| {});
        assert_send(fut);
    }

    #[test]
    fn verify_sha256_file_accepts_valid_and_rejects_mismatch() {
        let dir = tempdir().unwrap();
        let file_path = dir.path().join("sample.bin");
        fs::write(&file_path, b"sela-bible-study").unwrap();

        let expected = compute_file_sha256(&file_path).unwrap();
        let verified = verify_sha256_file(&file_path, &expected.to_ascii_uppercase()).unwrap();
        assert_eq!(verified, expected);

        let mismatch = verify_sha256_file(
            &file_path,
            "0000000000000000000000000000000000000000000000000000000000000000",
        );
        assert!(matches!(mismatch, Err(CoreError::ChecksumMismatch)));
        assert!(matches!(
            verify_sha256_file(&file_path, "   "),
            Err(CoreError::ChecksumMismatch)
        ));
        assert!(matches!(
            verify_sha256_file(&file_path, "not-a-valid-sha"),
            Err(CoreError::ChecksumMismatch)
        ));
    }

    #[test]
    fn zip_slip_and_malicious_archives_are_strictly_rejected() {
        let dir = tempdir().unwrap();
        let out_dir = dir.path().join("out");
        fs::create_dir_all(&out_dir).unwrap();
        let dest = out_dir.join("extracted.sqlite3");

        // 1. Traversal relativo clásico: ../../evil.SQLite3
        let z1 = dir.path().join("slip1.zip");
        build_zip_with_entries(&z1, &[("../../evil.SQLite3", b"evil", None)]);
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z1, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());
        assert!(!dir.path().join("evil.SQLite3").exists());

        // 2. Ruta absoluta: /etc/passwd junto con SQLite legítimo
        let z2 = dir.path().join("slip2.zip");
        build_zip_with_entries(
            &z2,
            &[
                ("/etc/passwd", b"root:x:0:0", None),
                ("valid.SQLite3", b"data", None),
            ],
        );
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z2, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());

        // 3. Traversal anidado: a/../../escape.SQLite3
        let z3 = dir.path().join("slip3.zip");
        build_zip_with_entries(&z3, &[("a/../../escape.SQLite3", b"evil", None)]);
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z3, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());

        // 4. Traversal estilo Windows con backslashes: ..\\..\\escape.SQLite3
        let z4 = dir.path().join("slip4.zip");
        build_zip_with_entries(&z4, &[("..\\..\\escape.SQLite3", b"evil", None)]);
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z4, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());

        // 5. ZIP sin ningún archivo .SQLite3
        let z5 = dir.path().join("no_sqlite.zip");
        build_zip_with_entries(&z5, &[("README.txt", b"hola", None)]);
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z5, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());

        // 6. ZIP con enlace simbólico Unix real (`add_symlink` establece S_IFLNK)
        let z6 = dir.path().join("symlink.zip");
        {
            let file = File::create(&z6).unwrap();
            let mut writer = ZipWriter::new(file);
            writer
                .add_symlink("link.SQLite3", "/etc/passwd", SimpleFileOptions::default())
                .unwrap();
            writer.finish().unwrap();
        }
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z6, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());

        // 7. ZIP con barra invertida `\` incluso en ruta relativa (`subdir\Bible.SQLite3`)
        let z7 = dir.path().join("backslash_rel.zip");
        build_zip_with_entries(&z7, &[("subdir\\Bible.SQLite3", b"data", None)]);
        assert!(matches!(
            extract_sqlite_from_zip_safely(&z7, &dest),
            Err(CoreError::InvalidModule(_))
        ));
        assert!(!dest.exists());
    }

    #[test]
    fn full_offline_install_from_valid_zip_registers_and_indexes_in_fts5() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        // Crear Biblia MyBible mínima y empaquetarla en un .zip válido.
        let raw_sqlite = root.path().join("RV1909.SQLite3");
        create_minimal_mybible_sqlite(&raw_sqlite);
        let sqlite_bytes = fs::read(&raw_sqlite).unwrap();

        let zip_path = root.path().join("RV1909.SQLite3.zip");
        build_zip_with_entries(
            &zip_path,
            &[
                ("README.txt", b"Dominio Publico", None),
                ("RV1909.SQLite3", &sqlite_bytes, None),
            ],
        );
        let zip_sha256 = compute_file_sha256(&zip_path).unwrap();

        let remote = RemoteModule {
            id: "rv1909".to_string(),
            source_id: "official_public".to_string(),
            module_type: "bible".to_string(),
            short_name: "RV1909".to_string(),
            title: "Reina-Valera 1909 (Dominio Público)".to_string(),
            author: Some("Casiodoro de Reina".to_string()),
            language: "es".to_string(),
            format: "mybible_zip".to_string(),
            download_url: "https://sela-project.github.io/sela-catalog/RV1909.SQLite3.zip"
                .to_string(),
            sha256: Some(zip_sha256),
            size_bytes: Some(fs::metadata(&zip_path).unwrap().len()),
            is_installed: false,
        };

        let summary = install_downloaded_file(&state, &remote, &zip_path).unwrap();
        assert_eq!(summary.id, "rv1909");
        assert_eq!(summary.module_type, "bible");
        assert_eq!(summary.short_name, "RV1909");
        assert!(summary.is_indexed);

        // Verificar archivo instalado en <data_dir>/modules/bibles/rv1909.SQLite3.
        let installed_path = state.modules_dir().join("bibles").join("rv1909.SQLite3");
        assert!(installed_path.is_file());

        // Verificar registro persistido en tabla `modules`.
        let conn = state.open_user_db().unwrap();
        let stored = get_module_by_id(&conn, "rv1909").unwrap().unwrap();
        assert_eq!(stored.file_path, "bibles/rv1909.SQLite3");
        assert_eq!(stored.source_id.as_deref(), Some("official_public"));
        assert_eq!(stored.author.as_deref(), Some("Casiodoro de Reina"));
        assert!(stored.is_indexed);

        // Verificar que `search_global` encuentra el versículo indexado en FTS5 (sin tilde).
        let hits = search_global(&state, "unigenito", &SearchFilters::default()).unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_type, "bible");
        assert_eq!(hits[0].source_id, "rv1909");
        assert_eq!(hits[0].location_key, "500:3:16");
        assert!(hits[0].snippet_html.contains("<mark>unigénito</mark>"));

        // Verificar que un checksum erróneo falla con ChecksumMismatch.
        let mut bad_remote = remote.clone();
        bad_remote.sha256 =
            Some("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff".to_string());
        let err = install_downloaded_file(&state, &bad_remote, &zip_path);
        assert!(matches!(err, Err(CoreError::ChecksumMismatch)));

        // Verificar fail-closed cuando `sha256` viene como `Some("   ")` o hex inválido.
        let mut blank_sha_remote = remote.clone();
        blank_sha_remote.sha256 = Some("   ".to_string());
        assert!(matches!(
            install_downloaded_file(&state, &blank_sha_remote, &zip_path),
            Err(CoreError::ChecksumMismatch)
        ));

        let mut short_sha_remote = remote;
        short_sha_remote.sha256 = Some("deadbeef".to_string());
        assert!(matches!(
            install_downloaded_file(&state, &short_sha_remote, &zip_path),
            Err(CoreError::ChecksumMismatch)
        ));
    }

    #[tokio::test]
    async fn download_and_install_module_rejects_bad_url_and_emits_error_stage() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let remote = RemoteModule {
            id: "bad_mod".to_string(),
            source_id: "official_public".to_string(),
            module_type: "bible".to_string(),
            short_name: "BAD".to_string(),
            title: "Bad".to_string(),
            author: None,
            language: "es".to_string(),
            format: "mybible_zip".to_string(),
            download_url: "file:///etc/passwd".to_string(),
            sha256: None,
            size_bytes: None,
            is_installed: false,
        };

        let mut events: Vec<DownloadProgress> = Vec::new();
        let res = download_and_install_module(&state, &remote, |p| events.push(p)).await;
        assert!(matches!(res, Err(CoreError::InvalidInput(_))));
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].stage, STAGE_ERROR);
    }

    #[test]
    fn ebible_vpl_zip_converts_installs_reads_chapter_and_indexes_fts5() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let vpl_content = concat!(
            "\u{feff}",
            "GEN 1:1 En el principio crió Dios los cielos y la tierra.\n",
            "GEN 1:2 Y la tierra estaba desordenada y vacía.\n",
            "TOB 1:1 Libro deuterocanónico fuera del canon de 66 libros.\n",
            "\n",
            "JHN 3:16 Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.\n",
            "REV 22:21 La gracia de nuestro Señor Jesucristo sea con todos vosotros. Amén.\n"
        );

        let zip_path = root.path().join("spaRV1909_vpl.zip");
        build_zip_with_entries(
            &zip_path,
            &[
                ("copr.txt", b"Dominio Publico", None),
                (
                    "spaRV1909_vpl.txt.asc",
                    b"-----BEGIN PGP SIGNATURE-----",
                    None,
                ),
                ("spaRV1909_vpl.txt", vpl_content.as_bytes(), None),
            ],
        );

        let remote = RemoteModule {
            id: "ebible_sparv1909".to_string(),
            source_id: "official_public".to_string(),
            module_type: "bible".to_string(),
            short_name: "spaRV1909".to_string(),
            title: "Reina-Valera 1909".to_string(),
            author: Some("Dominio público".to_string()),
            language: "es".to_string(),
            format: "ebible_vpl_zip".to_string(),
            download_url: "https://ebible.org/Scriptures/spaRV1909_vpl.zip".to_string(),
            sha256: None,
            size_bytes: None,
            is_installed: false,
        };

        let summary = install_downloaded_file(&state, &remote, &zip_path).unwrap();
        assert_eq!(summary.id, "ebible_sparv1909");
        assert_eq!(summary.module_type, "bible");
        assert_eq!(summary.short_name, "spaRV1909");
        assert_eq!(summary.language, "es");
        assert!(summary.is_indexed);

        // Verificar libros y lectura de capítulo vía módulos MyBible estándar.
        let books = crate::modules::get_books(&state, "ebible_sparv1909").unwrap();
        let book_nums: Vec<i32> = books.iter().map(|b| b.book_number).collect();
        assert_eq!(book_nums, vec![10, 500, 730]);
        assert_eq!(books[0].long_name, "Génesis");
        assert_eq!(books[1].long_name, "Juan");
        assert_eq!(books[2].long_name, "Apocalipsis");

        let jn3 = crate::modules::get_chapter(&state, "ebible_sparv1909", 500, 3).unwrap();
        assert_eq!(jn3.len(), 1);
        assert_eq!(jn3[0].verse, 16);
        assert!(jn3[0].plain_text.contains("unigénito"));

        // Verificar búsqueda global FTS5 (sin tilde).
        let hits = search_global(&state, "unigenito", &SearchFilters::default()).unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].source_id, "ebible_sparv1909");
        assert_eq!(hits[0].location_key, "500:3:16");

        // Rechazar tipo != bible para ebible_vpl_zip.
        let mut wrong_type = remote.clone();
        wrong_type.module_type = "commentary".to_string();
        assert!(matches!(
            install_downloaded_file(&state, &wrong_type, &zip_path),
            Err(CoreError::InvalidModule(_))
        ));

        // Rechazar VPL sin versículos canónicos válidos.
        let empty_vpl_zip = root.path().join("only_deutero_vpl.zip");
        build_zip_with_entries(
            &empty_vpl_zip,
            &[(
                "only_vpl.txt",
                b"TOB 1:1 Fuera de canon\nINVALID LINE\n",
                None,
            )],
        );
        assert!(matches!(
            install_downloaded_file(&state, &remote, &empty_vpl_zip),
            Err(CoreError::InvalidModule(_))
        ));

        // Rechazar Zip Slip en ebible_vpl_zip.
        let slip_zip = root.path().join("slip_vpl.zip");
        build_zip_with_entries(
            &slip_zip,
            &[("../../evil_vpl.txt", b"GEN 1:1 Malicioso\n", None)],
        );
        assert!(matches!(
            install_downloaded_file(&state, &remote, &slip_zip),
            Err(CoreError::InvalidModule(_))
        ));
    }

    #[test]
    fn usfm_mapping_covers_all_66_canonical_books() {
        let codes = [
            "GEN", "EXO", "LEV", "NUM", "DEU", "JOS", "JDG", "RUT", "1SA", "2SA", "1KI", "2KI",
            "1CH", "2CH", "EZR", "NEH", "EST", "JOB", "PSA", "PRO", "ECC", "SNG", "ISA", "JER",
            "LAM", "EZK", "DAN", "HOS", "JOL", "AMO", "OBA", "JON", "MIC", "NAM", "HAB", "ZEP",
            "HAG", "ZEC", "MAL", "MAT", "MRK", "LUK", "JHN", "ACT", "ROM", "1CO", "2CO", "GAL",
            "EPH", "PHP", "COL", "1TH", "2TH", "1TI", "2TI", "TIT", "PHM", "HEB", "JAS", "1PE",
            "2PE", "1JN", "2JN", "3JN", "JUD", "REV",
        ];
        assert_eq!(codes.len(), 66);
        let mapped: Vec<i32> = codes
            .iter()
            .map(|c| usfm_code_to_book_number(c).expect("código USFM canónico válido"))
            .collect();
        let canonical_nums: Vec<i32> = crate::parser::CANONICAL_BOOKS
            .iter()
            .map(|b| b.book_number)
            .collect();
        assert_eq!(mapped, canonical_nums);
    }
}
