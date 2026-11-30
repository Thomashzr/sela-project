use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};
use crate::state::AppState;

const MIN_PREACHING_YEAR: u32 = 1900;
const MAX_PREACHING_YEAR: u32 = 2100;
const MIN_DURATION_MINS: i32 = 1;
const MAX_DURATION_MINS: i32 = 600;

/// Registro histórico de predicación asociado a un sermón o nota en `notes_index`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PreachingRecord {
    pub id: i64,
    pub note_id: String,
    pub preached_date: String, // YYYY-MM-DD
    pub location: String,
    pub audience_notes: Option<String>,
    pub duration_mins: Option<i32>,
}

/// Lista el historial de predicación ordenado por `preached_date DESC, id DESC`.
///
/// Si `note_id` es `Some` (y no vacío tras trim), filtra los registros de esa nota específica.
pub fn list_preaching_history(
    state: &AppState,
    note_id: Option<&str>,
) -> CoreResult<Vec<PreachingRecord>> {
    let conn = state.open_user_db()?;
    let filter = note_id.map(str::trim).filter(|s| !s.is_empty());

    let mut records = Vec::new();
    if let Some(nid) = filter {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, note_id, preached_date, location, audience_notes, duration_mins
            FROM preaching_history
            WHERE note_id = ?1
            ORDER BY preached_date DESC, id DESC
            "#,
        )?;
        let rows = stmt.query_map(params![nid], map_preaching_record_row)?;
        for row in rows {
            records.push(row?);
        }
    } else {
        let mut stmt = conn.prepare(
            r#"
            SELECT id, note_id, preached_date, location, audience_notes, duration_mins
            FROM preaching_history
            ORDER BY preached_date DESC, id DESC
            "#,
        )?;
        let rows = stmt.query_map([], map_preaching_record_row)?;
        for row in rows {
            records.push(row?);
        }
    }

    Ok(records)
}

/// Crea un nuevo registro en `preaching_history` validando existencia de la nota y campos de entrada.
pub fn create_preaching_record(
    state: &AppState,
    note_id: &str,
    preached_date: &str,
    location: &str,
    audience_notes: Option<&str>,
    duration_mins: Option<i32>,
) -> CoreResult<PreachingRecord> {
    let clean_note_id = note_id.trim();
    if clean_note_id.is_empty() {
        return Err(CoreError::InvalidInput(
            "El identificador de nota (note_id) no puede estar vacío".to_string(),
        ));
    }

    let clean_date = validate_preached_date(preached_date)?;
    let clean_location = validate_location(location)?;
    let clean_notes = normalize_audience_notes(audience_notes);
    validate_duration_mins(duration_mins)?;

    let conn = state.open_user_db()?;
    let note_exists: Option<i64> = conn
        .query_row(
            "SELECT 1 FROM notes_index WHERE id = ?1",
            params![clean_note_id],
            |row| row.get(0),
        )
        .optional()?;

    if note_exists.is_none() {
        return Err(CoreError::NoteNotFound(clean_note_id.to_string()));
    }

    conn.execute(
        r#"
        INSERT INTO preaching_history (
            note_id, preached_date, location, audience_notes, duration_mins
        ) VALUES (?1, ?2, ?3, ?4, ?5)
        "#,
        params![
            clean_note_id,
            &clean_date,
            &clean_location,
            clean_notes.as_deref(),
            duration_mins,
        ],
    )?;

    let id = conn.last_insert_rowid();
    debug!(
        record_id = id,
        note_id = %clean_note_id,
        preached_date = %clean_date,
        "Registro de predicación creado"
    );

    Ok(PreachingRecord {
        id,
        note_id: clean_note_id.to_string(),
        preached_date: clean_date,
        location: clean_location,
        audience_notes: clean_notes,
        duration_mins,
    })
}

/// Actualiza un registro existente de `preaching_history` por su `id`.
pub fn update_preaching_record(
    state: &AppState,
    id: i64,
    preached_date: &str,
    location: &str,
    audience_notes: Option<&str>,
    duration_mins: Option<i32>,
) -> CoreResult<PreachingRecord> {
    if id <= 0 {
        return Err(CoreError::InvalidInput(format!(
            "El id del registro de predicación debe ser positivo: {id}"
        )));
    }

    let clean_date = validate_preached_date(preached_date)?;
    let clean_location = validate_location(location)?;
    let clean_notes = normalize_audience_notes(audience_notes);
    validate_duration_mins(duration_mins)?;

    let conn = state.open_user_db()?;
    let existing_note_id: Option<String> = conn
        .query_row(
            "SELECT note_id FROM preaching_history WHERE id = ?1",
            params![id],
            |row| row.get(0),
        )
        .optional()?;

    let Some(note_id) = existing_note_id else {
        return Err(CoreError::InvalidInput(format!(
            "No existe el registro de predicación con id {id}"
        )));
    };

    let updated_rows = conn.execute(
        r#"
        UPDATE preaching_history
        SET preached_date  = ?1,
            location       = ?2,
            audience_notes = ?3,
            duration_mins  = ?4
        WHERE id = ?5
        "#,
        params![
            &clean_date,
            &clean_location,
            clean_notes.as_deref(),
            duration_mins,
            id,
        ],
    )?;

    if updated_rows == 0 {
        return Err(CoreError::InvalidInput(format!(
            "No existe el registro de predicación con id {id}"
        )));
    }

    debug!(
        record_id = id,
        note_id = %note_id,
        preached_date = %clean_date,
        "Registro de predicación actualizado"
    );

    Ok(PreachingRecord {
        id,
        note_id,
        preached_date: clean_date,
        location: clean_location,
        audience_notes: clean_notes,
        duration_mins,
    })
}

/// Elimina un registro de `preaching_history` por su `id`.
pub fn delete_preaching_record(state: &AppState, id: i64) -> CoreResult<()> {
    if id <= 0 {
        return Err(CoreError::InvalidInput(format!(
            "El id del registro de predicación debe ser positivo: {id}"
        )));
    }

    let conn = state.open_user_db()?;
    let deleted_rows = conn.execute("DELETE FROM preaching_history WHERE id = ?1", params![id])?;
    if deleted_rows == 0 {
        return Err(CoreError::InvalidInput(format!(
            "No existe el registro de predicación con id {id}"
        )));
    }

    debug!(record_id = id, "Registro de predicación eliminado");
    Ok(())
}

fn map_preaching_record_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<PreachingRecord> {
    Ok(PreachingRecord {
        id: row.get(0)?,
        note_id: row.get(1)?,
        preached_date: row.get(2)?,
        location: row.get(3)?,
        audience_notes: row.get(4)?,
        duration_mins: row.get(5)?,
    })
}

fn validate_preached_date(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    let bytes = trimmed.as_bytes();
    if bytes.len() != 10 || bytes[4] != b'-' || bytes[7] != b'-' {
        return Err(CoreError::InvalidInput(format!(
            "Fecha de predicación inválida: '{raw}'. Se esperaba el formato YYYY-MM-DD"
        )));
    }

    let year_str = &trimmed[0..4];
    let month_str = &trimmed[5..7];
    let day_str = &trimmed[8..10];

    if !year_str.bytes().all(|b| b.is_ascii_digit())
        || !month_str.bytes().all(|b| b.is_ascii_digit())
        || !day_str.bytes().all(|b| b.is_ascii_digit())
    {
        return Err(CoreError::InvalidInput(format!(
            "Fecha de predicación inválida: '{raw}'. Se esperaba el formato YYYY-MM-DD"
        )));
    }

    let year: u32 = year_str.parse().map_err(|_| {
        CoreError::InvalidInput(format!("Año inválido en fecha de predicación: '{raw}'"))
    })?;
    let month: u32 = month_str.parse().map_err(|_| {
        CoreError::InvalidInput(format!("Mes inválido en fecha de predicación: '{raw}'"))
    })?;
    let day: u32 = day_str.parse().map_err(|_| {
        CoreError::InvalidInput(format!("Día inválido en fecha de predicación: '{raw}'"))
    })?;

    if !(MIN_PREACHING_YEAR..=MAX_PREACHING_YEAR).contains(&year) {
        return Err(CoreError::InvalidInput(format!(
            "Año fuera de rango ({MIN_PREACHING_YEAR}..={MAX_PREACHING_YEAR}): '{raw}'"
        )));
    }

    if !(1..=12).contains(&month) {
        return Err(CoreError::InvalidInput(format!(
            "Mes fuera de rango (01..=12): '{raw}'"
        )));
    }

    let max_day = days_in_month(year, month);
    if day == 0 || day > max_day {
        return Err(CoreError::InvalidInput(format!(
            "Día inválido para {year:04}-{month:02} (máximo {max_day}): '{raw}'"
        )));
    }

    Ok(trimmed.to_string())
}

const fn is_leap_year(year: u32) -> bool {
    (year.is_multiple_of(4) && !year.is_multiple_of(100)) || year.is_multiple_of(400)
}

const fn days_in_month(year: u32, month: u32) -> u32 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if is_leap_year(year) {
                29
            } else {
                28
            }
        }
        _ => 0,
    }
}

fn validate_location(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "La ubicación (location) no puede estar vacía".to_string(),
        ));
    }
    Ok(trimmed.to_string())
}

fn normalize_audience_notes(raw: Option<&str>) -> Option<String> {
    raw.map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
}

fn validate_duration_mins(duration_mins: Option<i32>) -> CoreResult<()> {
    if let Some(mins) = duration_mins {
        if !(MIN_DURATION_MINS..=MAX_DURATION_MINS).contains(&mins) {
            return Err(CoreError::InvalidInput(format!(
                "La duración en minutos debe estar entre {MIN_DURATION_MINS} y {MAX_DURATION_MINS}: recibido {mins}"
            )));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::notes::{remove_note_by_path, save_note};
    use tempfile::tempdir;

    fn setup_state_with_sermons() -> (tempfile::TempDir, AppState, String, String) {
        let dir = tempdir().unwrap();
        let (state, _, _) = AppState::init(
            dir.path().join("data"),
            dir.path().join("notes"),
        )
        .unwrap();

        let s1 = save_note(
            &state,
            None,
            "El Santuario Celestial",
            "sermon",
            &["profecia".to_string()],
            "Contenido del sermón 1",
        )
        .unwrap();

        let s2 = save_note(
            &state,
            None,
            "Gracia Suficiente",
            "sermon",
            &["gracia".to_string()],
            "Contenido del sermón 2",
        )
        .unwrap();

        (dir, state, s1.id, s2.id)
    }

    #[test]
    fn crud_and_ordering_work_globally_and_filtered_by_note() {
        let (_dir, state, s1, s2) = setup_state_with_sermons();

        let r1 = create_preaching_record(
            &state,
            &s1,
            "2026-03-14",
            "  Iglesia Central  ",
            Some("  Buena participación juvenil  "),
            Some(38),
        )
        .unwrap();
        assert!(r1.id > 0);
        assert_eq!(r1.note_id, s1);
        assert_eq!(r1.preached_date, "2026-03-14");
        assert_eq!(r1.location, "Iglesia Central");
        assert_eq!(
            r1.audience_notes.as_deref(),
            Some("Buena participación juvenil")
        );
        assert_eq!(r1.duration_mins, Some(38));

        let r2 = create_preaching_record(
            &state,
            &s1,
            "2026-11-28",
            "Iglesia Norte",
            Some("   "),
            None,
        )
        .unwrap();
        assert_eq!(r2.audience_notes, None);
        assert_eq!(r2.duration_mins, None);

        // Misma fecha que r2 pero id mayor -> debe aparecer primero en DESC.
        let r3 = create_preaching_record(
            &state,
            &s2,
            "2026-11-28",
            "Campamento de Jóvenes",
            Some("Noche de viernes"),
            Some(45),
        )
        .unwrap();

        let all = list_preaching_history(&state, None).unwrap();
        assert_eq!(all.len(), 3);
        assert_eq!(all[0].id, r3.id);
        assert_eq!(all[1].id, r2.id);
        assert_eq!(all[2].id, r1.id);

        let only_s1 = list_preaching_history(&state, Some(&s1)).unwrap();
        assert_eq!(only_s1.len(), 2);
        assert_eq!(only_s1[0].id, r2.id);
        assert_eq!(only_s1[1].id, r1.id);

        // Update
        let updated = update_preaching_record(
            &state,
            r1.id,
            "2026-12-05",
            "Iglesia Sur",
            Some("Culto especial"),
            Some(42),
        )
        .unwrap();
        assert_eq!(updated.id, r1.id);
        assert_eq!(updated.note_id, s1);
        assert_eq!(updated.preached_date, "2026-12-05");
        assert_eq!(updated.location, "Iglesia Sur");
        assert_eq!(updated.audience_notes.as_deref(), Some("Culto especial"));
        assert_eq!(updated.duration_mins, Some(42));

        let after_update = list_preaching_history(&state, None).unwrap();
        assert_eq!(after_update[0].id, r1.id);

        // Delete
        delete_preaching_record(&state, r2.id).unwrap();
        let after_delete = list_preaching_history(&state, Some(&s1)).unwrap();
        assert_eq!(after_delete.len(), 1);
        assert_eq!(after_delete[0].id, r1.id);
    }

    #[test]
    fn validates_dates_location_duration_and_note_existence() {
        let (_dir, state, s1, _) = setup_state_with_sermons();

        // Fecha bisiesta válida
        let leap_ok = create_preaching_record(&state, &s1, "2024-02-29", "Iglesia Central", None, Some(30));
        assert!(leap_ok.is_ok());

        // Fechas inválidas
        for bad_date in [
            "2026-02-30",
            "2026-02-29", // 2026 no es bisiesto
            "2026-04-31",
            "2026-13-01",
            "2026-00-10",
            "2026-01-00",
            "1899-12-31",
            "2101-01-01",
            "2026-2-5",
            "abcd",
            "",
        ] {
            let err = create_preaching_record(&state, &s1, bad_date, "Iglesia Central", None, None);
            assert!(
                matches!(err, Err(CoreError::InvalidInput(_))),
                "debió rechazar fecha inválida: {bad_date}"
            );
        }

        // Ubicación vacía
        let empty_loc = create_preaching_record(&state, &s1, "2026-11-28", "   ", None, None);
        assert!(matches!(empty_loc, Err(CoreError::InvalidInput(_))));

        // Duración inválida
        for bad_dur in [0, -10, 601, 5000] {
            let err = create_preaching_record(
                &state,
                &s1,
                "2026-11-28",
                "Iglesia Central",
                None,
                Some(bad_dur),
            );
            assert!(
                matches!(err, Err(CoreError::InvalidInput(_))),
                "debió rechazar duración inválida: {bad_dur}"
            );
        }

        // note_id vacío o inexistente
        let empty_note = create_preaching_record(&state, "  ", "2026-11-28", "Iglesia", None, None);
        assert!(matches!(empty_note, Err(CoreError::InvalidInput(_))));

        let missing_note = create_preaching_record(
            &state,
            "nonexistent-sermon-id",
            "2026-11-28",
            "Iglesia",
            None,
            None,
        );
        assert!(matches!(missing_note, Err(CoreError::NoteNotFound(_))));

        // update / delete con id inválido o inexistente
        assert!(matches!(
            update_preaching_record(&state, 0, "2026-11-28", "Iglesia", None, None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            update_preaching_record(&state, 99999, "2026-11-28", "Iglesia", None, None),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            delete_preaching_record(&state, -1),
            Err(CoreError::InvalidInput(_))
        ));
        assert!(matches!(
            delete_preaching_record(&state, 99999),
            Err(CoreError::InvalidInput(_))
        ));
    }

    #[test]
    fn deleting_note_cascades_preaching_history_records() {
        let (_dir, state, s1, s2) = setup_state_with_sermons();

        let _ = create_preaching_record(&state, &s1, "2026-10-01", "Iglesia A", None, Some(30)).unwrap();
        let _ = create_preaching_record(&state, &s1, "2026-10-15", "Iglesia B", None, Some(35)).unwrap();
        let kept = create_preaching_record(&state, &s2, "2026-10-20", "Iglesia C", None, Some(40)).unwrap();

        let s1_detail = crate::notes::read_note(&state, &s1).unwrap();
        let removed = remove_note_by_path(&state, std::path::Path::new(&s1_detail.summary.file_path)).unwrap();
        assert!(removed);

        let remaining_s1 = list_preaching_history(&state, Some(&s1)).unwrap();
        assert!(remaining_s1.is_empty());

        let remaining_all = list_preaching_history(&state, None).unwrap();
        assert_eq!(remaining_all.len(), 1);
        assert_eq!(remaining_all[0].id, kept.id);
    }
}
