use rusqlite::{params, Connection, OptionalExtension};
use tracing::{debug, info};
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::registry::{
    validate_http_url, validate_source_format, ModuleSource, DEFAULT_PUBLIC_SOURCES,
};
use crate::state::AppState;

/// Normaliza nombres legados de fuentes públicas precargadas sin alterar fuentes personalizadas ni re-insertar fuentes eliminadas.
pub fn normalize_legacy_default_source_names(conn: &Connection) -> CoreResult<()> {
    let table_exists: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'module_sources')",
        [],
        |row| row.get(0),
    )?;
    if !table_exists {
        return Ok(());
    }

    let mut rename_legacy_stmt = conn.prepare(
        r#"
        UPDATE module_sources
        SET name = ?1
        WHERE id = ?2
          AND name = ?3
        "#,
    )?;
    for source in DEFAULT_PUBLIC_SOURCES {
        let legacy_name = format!("{} (MyBible)", source.name);
        rename_legacy_stmt.execute(params![source.name, source.id, legacy_name])?;
    }
    Ok(())
}

/// Inserta de forma idempotente todos los repositorios públicos precargados (dominio público / libres).
pub fn ensure_default_module_source(conn: &Connection) -> CoreResult<()> {
    let mut insert_stmt = conn.prepare(
        r#"
        INSERT OR IGNORE INTO module_sources (id, name, url, source_format, enabled)
        VALUES (?1, ?2, ?3, ?4, 1)
        "#,
    )?;
    for source in DEFAULT_PUBLIC_SOURCES {
        insert_stmt.execute(params![
            source.id,
            source.name,
            source.url,
            source.source_format,
        ])?;
    }
    normalize_legacy_default_source_names(conn)?;
    Ok(())
}

/// Lista todos los repositorios registrados usando una conexión abierta a `user_data.sqlite3`.
///
/// Ordena primero las fuentes públicas precargadas según el orden de `DEFAULT_PUBLIC_SOURCES`
/// y a continuación las fuentes personalizadas del usuario.
pub fn list_module_sources_in_conn(conn: &Connection) -> CoreResult<Vec<ModuleSource>> {
    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, url, source_format, enabled, last_synced_at
        FROM module_sources
        ORDER BY
            created_at ASC,
            name COLLATE NOCASE ASC
        "#,
    )?;

    let rows = stmt.query_map([], map_module_source_row)?;
    let mut sources = Vec::new();
    for row in rows {
        sources.push(row?);
    }

    sources.sort_by_key(|src| {
        DEFAULT_PUBLIC_SOURCES
            .iter()
            .position(|default_src| default_src.id == src.id)
            .unwrap_or(DEFAULT_PUBLIC_SOURCES.len())
    });

    Ok(sources)
}

/// Lista todos los repositorios registrados en `user_data.sqlite3`.
pub fn list_module_sources(state: &AppState) -> CoreResult<Vec<ModuleSource>> {
    let conn = state.open_user_db()?;
    list_module_sources_in_conn(&conn)
}

/// Obtiene un repositorio por su `id`.
pub fn get_module_source_by_id_in_conn(
    conn: &Connection,
    source_id: &str,
) -> CoreResult<Option<ModuleSource>> {
    let clean_id = source_id.trim();
    if clean_id.is_empty() {
        return Ok(None);
    }

    let mut stmt = conn.prepare(
        r#"
        SELECT id, name, url, source_format, enabled, last_synced_at
        FROM module_sources
        WHERE id = ?1
        "#,
    )?;

    let source = stmt
        .query_row(params![clean_id], map_module_source_row)
        .optional()?;
    Ok(source)
}

/// Registra un nuevo repositorio remoto validando nombre, URL (`http`/`https`) y formato.
pub fn add_module_source_in_conn(
    conn: &Connection,
    name: &str,
    url: &str,
    source_format: &str,
) -> CoreResult<ModuleSource> {
    let clean_name = name.trim();
    if clean_name.is_empty() {
        return Err(CoreError::InvalidInput(
            "El nombre del repositorio no puede estar vacío".to_string(),
        ));
    }

    let valid_url = validate_http_url(url)?;
    let valid_format = validate_source_format(source_format)?;

    let already_exists: Option<String> = conn
        .query_row(
            "SELECT id FROM module_sources WHERE url = ?1 LIMIT 1",
            params![&valid_url],
            |row| row.get(0),
        )
        .optional()?;

    if already_exists.is_some() {
        return Err(CoreError::InvalidInput(format!(
            "Ya existe un repositorio registrado con la URL '{valid_url}'"
        )));
    }

    let id = format!("custom_{}", Uuid::new_v4().simple());
    conn.execute(
        r#"
        INSERT INTO module_sources (id, name, url, source_format, enabled)
        VALUES (?1, ?2, ?3, ?4, 1)
        "#,
        params![&id, clean_name, &valid_url, &valid_format],
    )?;

    info!(
        source_id = %id,
        source_format = %valid_format,
        url = %valid_url,
        "Repositorio de módulos agregado"
    );

    Ok(ModuleSource {
        id,
        name: clean_name.to_string(),
        url: valid_url,
        source_format: valid_format,
        enabled: true,
        last_synced_at: None,
    })
}

/// Registra un nuevo repositorio remoto en `user_data.sqlite3` vía `AppState`.
pub fn add_module_source(
    state: &AppState,
    name: &str,
    url: &str,
    source_format: &str,
) -> CoreResult<ModuleSource> {
    let conn = state.open_user_db()?;
    add_module_source_in_conn(&conn, name, url, source_format)
}

/// Elimina un repositorio por `id` en una conexión abierta.
pub fn remove_module_source_in_conn(conn: &Connection, source_id: &str) -> CoreResult<()> {
    let clean_id = source_id.trim();
    if clean_id.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador del repositorio no puede estar vacío".to_string(),
        ));
    }

    let deleted = conn.execute(
        "DELETE FROM module_sources WHERE id = ?1",
        params![clean_id],
    )?;

    if deleted == 0 {
        return Err(CoreError::ModuleNotFound(format!(
            "Repositorio no encontrado: '{clean_id}'"
        )));
    }

    info!(source_id = %clean_id, "Repositorio de módulos eliminado");
    Ok(())
}

/// Elimina un repositorio por `id` en `user_data.sqlite3` vía `AppState`.
pub fn remove_module_source(state: &AppState, source_id: &str) -> CoreResult<()> {
    let conn = state.open_user_db()?;
    remove_module_source_in_conn(&conn, source_id)
}

/// Actualiza `last_synced_at` al timestamp UTC actual de SQLite para un repositorio.
pub fn touch_module_source_synced(conn: &Connection, source_id: &str) -> CoreResult<()> {
    let clean_id = source_id.trim();
    if clean_id.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador del repositorio no puede estar vacío".to_string(),
        ));
    }

    conn.execute(
        "UPDATE module_sources SET last_synced_at = datetime('now') WHERE id = ?1",
        params![clean_id],
    )?;
    debug!(source_id = %clean_id, "Timestamp last_synced_at actualizado");
    Ok(())
}

fn map_module_source_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<ModuleSource> {
    let enabled_int: i64 = row.get(4)?;
    Ok(ModuleSource {
        id: row.get(0)?,
        name: row.get(1)?,
        url: row.get(2)?,
        source_format: row.get(3)?,
        enabled: enabled_int != 0,
        last_synced_at: row.get(5)?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::registry::{DEFAULT_PUBLIC_SOURCE_FORMAT, DEFAULT_PUBLIC_SOURCE_ID};
    use crate::storage::open_in_memory_user_db;
    use tempfile::tempdir;

    #[test]
    fn default_public_source_is_seeded_idempotently() {
        let conn = open_in_memory_user_db().unwrap();

        let initial = list_module_sources_in_conn(&conn).unwrap();
        assert_eq!(initial.len(), DEFAULT_PUBLIC_SOURCES.len());
        assert_eq!(initial.len(), 3);

        for (actual, expected) in initial.iter().zip(DEFAULT_PUBLIC_SOURCES.iter()) {
            assert_eq!(actual.id, expected.id);
            assert_eq!(actual.name, expected.name);
            assert_eq!(actual.url, expected.url);
            assert_eq!(actual.source_format, expected.source_format);
            assert!(actual.url.starts_with("https://"));
            assert!(actual.enabled);
        }
        assert_eq!(initial[0].id, DEFAULT_PUBLIC_SOURCE_ID);
        assert_eq!(initial[0].source_format, DEFAULT_PUBLIC_SOURCE_FORMAT);

        // Llamadas adicionales a ensure_default_module_source no deben duplicar ni fallar.
        ensure_default_module_source(&conn).unwrap();
        let after = list_module_sources_in_conn(&conn).unwrap();
        assert_eq!(after.len(), DEFAULT_PUBLIC_SOURCES.len());
    }

    #[test]
    fn crud_validates_inputs_rejects_bad_urls_formats_and_duplicates() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        // Nombre vacío -> InvalidInput.
        assert!(matches!(
            add_module_source(&state, "   ", "https://example.org/reg.json", "sela_v1"),
            Err(CoreError::InvalidInput(_))
        ));

        // URLs con esquemas prohibidos -> InvalidInput.
        for bad_url in [
            "",
            "ftp://example.org/reg.json",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "not-a-url",
            "https://",
        ] {
            assert!(
                matches!(
                    add_module_source(&state, "Malo", bad_url, "sela_v1"),
                    Err(CoreError::InvalidInput(_))
                ),
                "La URL '{bad_url}' debería rechazarse"
            );
        }

        // Formato inválido -> InvalidInput.
        assert!(matches!(
            add_module_source(&state, "Malo", "https://example.org/reg.json", "unknown"),
            Err(CoreError::InvalidInput(_))
        ));

        // Alta válida de sela_v1, mybible_registry (incluyendo http://) y ebible_catalog.
        let s1 = add_module_source(
            &state,
            "Catálogo Comunitario",
            "https://example.org/catalog/registry.json",
            "sela_v1",
        )
        .unwrap();
        assert!(s1.id.starts_with("custom_"));
        assert_eq!(s1.source_format, "sela_v1");
        assert!(s1.enabled);

        let s2 = add_module_source(
            &state,
            "Mirror MyBible",
            "http://mirror.example.org/extra.registry.json",
            "MYBIBLE_REGISTRY",
        )
        .unwrap();
        assert_eq!(s2.source_format, "mybible_registry");

        let s3 = add_module_source(
            &state,
            "Mirror eBible",
            "https://mirror.example.org/translations.csv",
            "EBIBLE_CATALOG",
        )
        .unwrap();
        assert_eq!(s3.source_format, "ebible_catalog");

        // URL duplicada -> InvalidInput.
        assert!(matches!(
            add_module_source(
                &state,
                "Duplicado",
                "https://example.org/catalog/registry.json",
                "sela_v1"
            ),
            Err(CoreError::InvalidInput(_))
        ));

        // Listado ordenado con las 3 fuentes precargadas primero en su orden exacto.
        let list = list_module_sources(&state).unwrap();
        assert_eq!(list.len(), DEFAULT_PUBLIC_SOURCES.len() + 3);
        for (idx, expected) in DEFAULT_PUBLIC_SOURCES.iter().enumerate() {
            assert_eq!(list[idx].id, expected.id);
        }

        // Actualizar last_synced_at.
        {
            let conn = state.open_user_db().unwrap();
            touch_module_source_synced(&conn, &s1.id).unwrap();
            let updated = get_module_source_by_id_in_conn(&conn, &s1.id)
                .unwrap()
                .unwrap();
            assert!(updated.last_synced_at.is_some());
        }

        // Eliminación: vacío -> InvalidInput, inexistente -> ModuleNotFound, existente -> Ok.
        assert!(matches!(
            remove_module_source(&state, "  "),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            remove_module_source(&state, "no_existe"),
            Err(CoreError::ModuleNotFound(_))
        ));

        remove_module_source(&state, &s1.id).unwrap();
        remove_module_source(&state, &s2.id).unwrap();
        remove_module_source(&state, &s3.id).unwrap();

        let remaining = list_module_sources(&state).unwrap();
        assert_eq!(remaining.len(), DEFAULT_PUBLIC_SOURCES.len());
        assert_eq!(remaining[0].id, DEFAULT_PUBLIC_SOURCE_ID);
    }

    #[test]
    fn removing_default_source_does_not_resurrect_on_reopen() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        for src in DEFAULT_PUBLIC_SOURCES {
            remove_module_source(&state, src.id).unwrap();
        }
        let list = list_module_sources(&state).unwrap();
        assert!(list.is_empty());

        // Reabrir AppState no debe resucitar las fuentes borradas por el usuario.
        let (reopened, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();
        let after_reopen = list_module_sources(&reopened).unwrap();
        assert!(after_reopen.is_empty());
    }
}
