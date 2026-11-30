use rusqlite::{params, Connection};
use serde_json::{Map, Number, Value};
use tracing::{debug, warn};

use crate::error::{CoreError, CoreResult};
use crate::state::AppState;

/// Claves estandarizadas de configuración persistente (`app_settings`).
pub const SETTING_UI_THEME_MODE: &str = "ui.theme_mode";
pub const SETTING_UI_SEED_COLOR: &str = "ui.seed_color";
pub const SETTING_UI_LOCALE: &str = "ui.locale";
pub const SETTING_READING_FONT_FAMILY: &str = "reading.font_family";
pub const SETTING_READING_FONT_SIZE: &str = "reading.font_size";
pub const SETTING_READING_LINE_HEIGHT: &str = "reading.line_height";
pub const SETTING_READING_DEFAULT_BIBLE_ID: &str = "reading.default_bible_id";
pub const SETTING_READING_COMMENTARY_SCROLL_SYNC: &str = "reading.commentary_scroll_sync";
pub const SETTING_DICTIONARY_OPEN_MODE: &str = "dictionary.open_mode";
pub const SETTING_EDITOR_AUTOSAVE_MS: &str = "editor.autosave_ms";

/// Valores por defecto seguros para la configuración persistente.
pub const DEFAULT_UI_THEME_MODE: &str = "system";
pub const DEFAULT_UI_SEED_COLOR: &str = "#3F51B5";
pub const DEFAULT_UI_LOCALE: &str = "es";
pub const DEFAULT_READING_FONT_FAMILY: &str = "Literata";
pub const DEFAULT_READING_FONT_SIZE: f64 = 17.0;
pub const DEFAULT_READING_LINE_HEIGHT: f64 = 1.65;
pub const DEFAULT_READING_DEFAULT_BIBLE_ID: &str = "rv1909";
pub const DEFAULT_READING_COMMENTARY_SCROLL_SYNC: bool = true;
pub const DEFAULT_DICTIONARY_OPEN_MODE: &str = "popover";
pub const DEFAULT_EDITOR_AUTOSAVE_MS: u64 = 800;

/// Dominios permitidos para claves de configuración conocidas.
pub const VALID_THEME_MODES: &[&str] = &["system", "light", "dark"];
pub const VALID_LOCALES: &[&str] = &["es", "en"];
pub const VALID_FONT_FAMILIES: &[&str] = &["Literata", "Merriweather", "Inter", "System"];
pub const VALID_DICTIONARY_OPEN_MODES: &[&str] = &["popover", "panel", "both"];

pub const MIN_READING_FONT_SIZE: f64 = 14.0;
pub const MAX_READING_FONT_SIZE: f64 = 28.0;
pub const MIN_READING_LINE_HEIGHT: f64 = 1.3;
pub const MAX_READING_LINE_HEIGHT: f64 = 2.0;
pub const MIN_EDITOR_AUTOSAVE_MS: u64 = 200;
pub const MAX_EDITOR_AUTOSAVE_MS: u64 = 30_000;
pub const MAX_SETTING_KEY_LEN: usize = 128;
pub const MAX_SETTING_VALUE_BYTES: usize = 64 * 1024;
const MAX_BIBLE_ID_LEN: usize = 128;

/// Construye el mapa de configuraciones por defecto seguras.
pub fn default_settings_map() -> Map<String, Value> {
    let mut map = Map::new();
    map.insert(
        SETTING_UI_THEME_MODE.to_string(),
        Value::String(DEFAULT_UI_THEME_MODE.to_string()),
    );
    map.insert(
        SETTING_UI_SEED_COLOR.to_string(),
        Value::String(DEFAULT_UI_SEED_COLOR.to_string()),
    );
    map.insert(
        SETTING_UI_LOCALE.to_string(),
        Value::String(DEFAULT_UI_LOCALE.to_string()),
    );
    map.insert(
        SETTING_READING_FONT_FAMILY.to_string(),
        Value::String(DEFAULT_READING_FONT_FAMILY.to_string()),
    );
    if let Some(num) = Number::from_f64(DEFAULT_READING_FONT_SIZE) {
        map.insert(SETTING_READING_FONT_SIZE.to_string(), Value::Number(num));
    }
    if let Some(num) = Number::from_f64(DEFAULT_READING_LINE_HEIGHT) {
        map.insert(SETTING_READING_LINE_HEIGHT.to_string(), Value::Number(num));
    }
    map.insert(
        SETTING_READING_DEFAULT_BIBLE_ID.to_string(),
        Value::String(DEFAULT_READING_DEFAULT_BIBLE_ID.to_string()),
    );
    map.insert(
        SETTING_READING_COMMENTARY_SCROLL_SYNC.to_string(),
        Value::Bool(DEFAULT_READING_COMMENTARY_SCROLL_SYNC),
    );
    map.insert(
        SETTING_DICTIONARY_OPEN_MODE.to_string(),
        Value::String(DEFAULT_DICTIONARY_OPEN_MODE.to_string()),
    );
    map.insert(
        SETTING_EDITOR_AUTOSAVE_MS.to_string(),
        Value::Number(Number::from(DEFAULT_EDITOR_AUTOSAVE_MS)),
    );
    map
}

/// Valida y recorta una clave de configuración (`a-z`, `A-Z`, `0-9`, `.`, `_`, `-`, longitud `1..=128`).
pub fn validate_setting_key(key: &str) -> CoreResult<String> {
    let trimmed = key.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "La clave de configuración no puede estar vacía".to_string(),
        ));
    }
    if trimmed.len() > MAX_SETTING_KEY_LEN {
        return Err(CoreError::InvalidInput(format!(
            "La clave de configuración excede el máximo de {MAX_SETTING_KEY_LEN} caracteres"
        )));
    }
    let valid_chars = trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'));
    if !valid_chars {
        return Err(CoreError::InvalidInput(format!(
            "Clave de configuración inválida '{trimmed}': solo se permiten letras ASCII, números, '.', '_' y '-'"
        )));
    }
    Ok(trimmed.to_string())
}

fn validate_seed_color_hex(raw: &str) -> CoreResult<String> {
    let trimmed = raw.trim();
    let Some(hex_digits) = trimmed.strip_prefix('#') else {
        return Err(CoreError::InvalidInput(format!(
            "Valor inválido para '{SETTING_UI_SEED_COLOR}': '{raw}' (se esperaba formato #RRGGBB)"
        )));
    };
    if hex_digits.len() != 6 || !hex_digits.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(CoreError::InvalidInput(format!(
            "Valor inválido para '{SETTING_UI_SEED_COLOR}': '{raw}' (se esperaba formato #RRGGBB)"
        )));
    }
    Ok(format!("#{}", hex_digits.to_ascii_uppercase()))
}

fn validate_enum_setting(
    key: &str,
    value: Value,
    allowed: &[&str],
    case_sensitive_canonical: bool,
) -> CoreResult<Value> {
    let Value::String(raw) = value else {
        return Err(CoreError::InvalidInput(format!(
            "La configuración '{key}' requiere una cadena JSON válida"
        )));
    };
    let trimmed = raw.trim();

    if case_sensitive_canonical {
        if let Some(&canonical) = allowed
            .iter()
            .find(|&&candidate| candidate.eq_ignore_ascii_case(trimmed))
        {
            return Ok(Value::String(canonical.to_string()));
        }
    } else {
        let normalized = trimmed.to_ascii_lowercase();
        if allowed.contains(&normalized.as_str()) {
            return Ok(Value::String(normalized));
        }
    }

    Err(CoreError::InvalidInput(format!(
        "Valor inválido para '{key}': '{raw}'. Permitidos: {}",
        allowed.join(", ")
    )))
}

fn validate_f64_range_setting(key: &str, value: Value, min: f64, max: f64) -> CoreResult<Value> {
    let Some(num) = value.as_f64() else {
        return Err(CoreError::InvalidInput(format!(
            "La configuración '{key}' requiere un número finito entre {min} y {max}"
        )));
    };
    if !num.is_finite() || !(min..=max).contains(&num) {
        return Err(CoreError::InvalidInput(format!(
            "Valor fuera de rango para '{key}': {num} (permitido: {min}..={max})"
        )));
    }
    let json_num = Number::from_f64(num).ok_or_else(|| {
        CoreError::InvalidInput(format!(
            "Valor numérico no representable en JSON para '{key}': {num}"
        ))
    })?;
    Ok(Value::Number(json_num))
}

fn validate_and_normalize_setting_value(key: &str, value: Value) -> CoreResult<Value> {
    match key {
        SETTING_UI_THEME_MODE => validate_enum_setting(key, value, VALID_THEME_MODES, false),
        SETTING_UI_SEED_COLOR => {
            let Value::String(raw) = value else {
                return Err(CoreError::InvalidInput(format!(
                    "La configuración '{key}' requiere un color hexadecimal #RRGGBB"
                )));
            };
            Ok(Value::String(validate_seed_color_hex(&raw)?))
        }
        SETTING_UI_LOCALE => validate_enum_setting(key, value, VALID_LOCALES, false),
        SETTING_READING_FONT_FAMILY => validate_enum_setting(key, value, VALID_FONT_FAMILIES, true),
        SETTING_READING_FONT_SIZE => {
            validate_f64_range_setting(key, value, MIN_READING_FONT_SIZE, MAX_READING_FONT_SIZE)
        }
        SETTING_READING_LINE_HEIGHT => validate_f64_range_setting(
            key,
            value,
            MIN_READING_LINE_HEIGHT,
            MAX_READING_LINE_HEIGHT,
        ),
        SETTING_READING_DEFAULT_BIBLE_ID => {
            let Value::String(raw) = value else {
                return Err(CoreError::InvalidInput(format!(
                    "La configuración '{key}' requiere un identificador de Biblia en formato texto"
                )));
            };
            let trimmed = raw.trim();
            if trimmed.is_empty()
                || trimmed.len() > MAX_BIBLE_ID_LEN
                || trimmed.chars().any(char::is_control)
            {
                return Err(CoreError::InvalidInput(format!(
                    "Valor inválido para '{key}': debe ser un identificador de texto no vacío (máx. {MAX_BIBLE_ID_LEN} caracteres)"
                )));
            }
            Ok(Value::String(trimmed.to_string()))
        }
        SETTING_READING_COMMENTARY_SCROLL_SYNC => match value {
            Value::Bool(flag) => Ok(Value::Bool(flag)),
            _ => Err(CoreError::InvalidInput(format!(
                "La configuración '{key}' requiere un valor booleano"
            ))),
        },
        SETTING_DICTIONARY_OPEN_MODE => {
            validate_enum_setting(key, value, VALID_DICTIONARY_OPEN_MODES, false)
        }
        SETTING_EDITOR_AUTOSAVE_MS => {
            let Some(ms) = value.as_u64() else {
                return Err(CoreError::InvalidInput(format!(
                    "La configuración '{key}' requiere un entero positivo entre {MIN_EDITOR_AUTOSAVE_MS} y {MAX_EDITOR_AUTOSAVE_MS}"
                )));
            };
            if !(MIN_EDITOR_AUTOSAVE_MS..=MAX_EDITOR_AUTOSAVE_MS).contains(&ms) {
                return Err(CoreError::InvalidInput(format!(
                    "Valor fuera de rango para '{key}': {ms} (permitido: {MIN_EDITOR_AUTOSAVE_MS}..={MAX_EDITOR_AUTOSAVE_MS})"
                )));
            }
            Ok(Value::Number(Number::from(ms)))
        }
        // Claves desconocidas permitidas para extensibilidad futura si el JSON es válido.
        _ => Ok(value),
    }
}

/// Lee todas las configuraciones persistidas en `app_settings` combinadas sobre los defaults seguros
/// y devuelve el objeto JSON serializado.
pub fn get_all_settings_in_conn(conn: &Connection) -> CoreResult<String> {
    let mut settings = default_settings_map();

    let mut stmt = conn.prepare(
        r#"
        SELECT key, value_json
        FROM app_settings
        ORDER BY key ASC
        "#,
    )?;

    let rows = stmt.query_map([], |row| {
        let key: String = row.get(0)?;
        let value_json: String = row.get(1)?;
        Ok((key, value_json))
    })?;

    for row in rows {
        let (raw_key, raw_value_json) = row?;
        let key = match validate_setting_key(&raw_key) {
            Ok(valid) => valid,
            Err(err) => {
                warn!(
                    key = %raw_key,
                    error = %err,
                    "Ignorando clave de configuración inválida en app_settings"
                );
                continue;
            }
        };

        let parsed_value: Value = match serde_json::from_str(&raw_value_json) {
            Ok(val) => val,
            Err(err) => {
                warn!(
                    key = %key,
                    error = %err,
                    "Ignorando JSON corrupto en app_settings; se mantiene el valor por defecto"
                );
                continue;
            }
        };

        match validate_and_normalize_setting_value(&key, parsed_value) {
            Ok(normalized) => {
                settings.insert(key, normalized);
            }
            Err(err) => {
                warn!(
                    key = %key,
                    error = %err,
                    "Ignorando valor incompatible en app_settings; se mantiene el valor por defecto"
                );
            }
        }
    }

    serde_json::to_string(&Value::Object(settings)).map_err(|err| {
        CoreError::InvalidInput(format!(
            "No se pudo serializar el objeto de configuraciones: {err}"
        ))
    })
}

/// Persiste una configuración validada y normalizada en `app_settings` sobre una conexión abierta.
pub fn set_setting_in_conn(conn: &Connection, key: &str, value_json: &str) -> CoreResult<()> {
    let normalized_key = validate_setting_key(key)?;
    if value_json.len() > MAX_SETTING_VALUE_BYTES {
        return Err(CoreError::InvalidInput(format!(
            "El valor JSON para '{normalized_key}' excede el límite máximo de {MAX_SETTING_VALUE_BYTES} bytes"
        )));
    }
    let parsed_value: Value = serde_json::from_str(value_json).map_err(|err| {
        CoreError::InvalidInput(format!(
            "JSON inválido para la configuración '{normalized_key}': {err}"
        ))
    })?;
    let normalized_value = validate_and_normalize_setting_value(&normalized_key, parsed_value)?;
    let serialized = serde_json::to_string(&normalized_value).map_err(|err| {
        CoreError::InvalidInput(format!(
            "No se pudo serializar el valor de configuración '{normalized_key}': {err}"
        ))
    })?;

    conn.execute(
        r#"
        INSERT INTO app_settings (key, value_json, updated_at)
        VALUES (?1, ?2, datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value_json = excluded.value_json,
            updated_at = datetime('now')
        "#,
        params![normalized_key, serialized],
    )?;

    debug!(key = %normalized_key, "Configuración guardada en app_settings");
    Ok(())
}

/// Obtiene todas las configuraciones persistidas en `user_data.sqlite3` usando `AppState`.
pub fn get_all_settings(state: &AppState) -> CoreResult<String> {
    let conn = state.open_user_db()?;
    get_all_settings_in_conn(&conn)
}

/// Persiste una configuración en `user_data.sqlite3` usando `AppState`.
pub fn set_setting(state: &AppState, key: &str, value_json: &str) -> CoreResult<()> {
    let conn = state.open_user_db()?;
    set_setting_in_conn(&conn, key, value_json)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::open_in_memory_user_db;
    use tempfile::tempdir;

    fn parse_json_object(raw: &str) -> Map<String, Value> {
        let value: Value = serde_json::from_str(raw).unwrap();
        value.as_object().unwrap().clone()
    }

    #[test]
    fn get_all_settings_returns_all_safe_defaults_when_table_is_empty() {
        let conn = open_in_memory_user_db().unwrap();

        let json = get_all_settings_in_conn(&conn).unwrap();
        let map = parse_json_object(&json);

        assert_eq!(map.len(), 10);
        assert_eq!(map[SETTING_UI_THEME_MODE], Value::String("system".into()));
        assert_eq!(map[SETTING_UI_SEED_COLOR], Value::String("#3F51B5".into()));
        assert_eq!(map[SETTING_UI_LOCALE], Value::String("es".into()));
        assert_eq!(
            map[SETTING_READING_FONT_FAMILY],
            Value::String("Literata".into())
        );
        assert_eq!(map[SETTING_READING_FONT_SIZE].as_f64(), Some(17.0));
        assert_eq!(map[SETTING_READING_LINE_HEIGHT].as_f64(), Some(1.65));
        assert_eq!(
            map[SETTING_READING_DEFAULT_BIBLE_ID],
            Value::String("rv1909".into())
        );
        assert_eq!(
            map[SETTING_READING_COMMENTARY_SCROLL_SYNC],
            Value::Bool(true)
        );
        assert_eq!(
            map[SETTING_DICTIONARY_OPEN_MODE],
            Value::String("popover".into())
        );
        assert_eq!(map[SETTING_EDITOR_AUTOSAVE_MS].as_u64(), Some(800));
    }

    #[test]
    fn set_setting_upserts_normalizes_and_preserves_other_defaults() {
        let conn = open_in_memory_user_db().unwrap();

        set_setting_in_conn(&conn, " ui.theme_mode ", "\"DARK\"").unwrap();
        set_setting_in_conn(&conn, SETTING_UI_SEED_COLOR, "\"#009688\"").unwrap();
        set_setting_in_conn(&conn, SETTING_UI_LOCALE, "\"EN\"").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_FONT_FAMILY, "\"merriweather\"").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_FONT_SIZE, "21.5").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_LINE_HEIGHT, "1.8").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_DEFAULT_BIBLE_ID, "\" nvi_es \"").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_COMMENTARY_SCROLL_SYNC, "false").unwrap();
        set_setting_in_conn(&conn, SETTING_DICTIONARY_OPEN_MODE, "\"Both\"").unwrap();
        set_setting_in_conn(&conn, SETTING_EDITOR_AUTOSAVE_MS, "1500").unwrap();
        // Clave desconocida válida para extensibilidad futura.
        set_setting_in_conn(&conn, "custom.panel_ratio", "{\"left\":0.4,\"right\":0.6}").unwrap();

        // Actualizar una clave existente vía ON CONFLICT DO UPDATE.
        set_setting_in_conn(&conn, SETTING_UI_SEED_COLOR, "\"#2e7d32\"").unwrap();

        let map = parse_json_object(&get_all_settings_in_conn(&conn).unwrap());
        assert_eq!(map[SETTING_UI_THEME_MODE], Value::String("dark".into()));
        assert_eq!(map[SETTING_UI_SEED_COLOR], Value::String("#2E7D32".into()));
        assert_eq!(map[SETTING_UI_LOCALE], Value::String("en".into()));
        assert_eq!(
            map[SETTING_READING_FONT_FAMILY],
            Value::String("Merriweather".into())
        );
        assert_eq!(map[SETTING_READING_FONT_SIZE].as_f64(), Some(21.5));
        assert_eq!(map[SETTING_READING_LINE_HEIGHT].as_f64(), Some(1.8));
        assert_eq!(
            map[SETTING_READING_DEFAULT_BIBLE_ID],
            Value::String("nvi_es".into())
        );
        assert_eq!(
            map[SETTING_READING_COMMENTARY_SCROLL_SYNC],
            Value::Bool(false)
        );
        assert_eq!(
            map[SETTING_DICTIONARY_OPEN_MODE],
            Value::String("both".into())
        );
        assert_eq!(map[SETTING_EDITOR_AUTOSAVE_MS].as_u64(), Some(1500));
        assert_eq!(map["custom.panel_ratio"]["left"].as_f64(), Some(0.4));
    }

    #[test]
    fn partial_override_keeps_unspecified_defaults_intact() {
        let conn = open_in_memory_user_db().unwrap();

        set_setting_in_conn(&conn, SETTING_UI_THEME_MODE, "\"light\"").unwrap();
        set_setting_in_conn(&conn, SETTING_READING_FONT_SIZE, "20").unwrap();

        let map = parse_json_object(&get_all_settings_in_conn(&conn).unwrap());
        assert_eq!(map[SETTING_UI_THEME_MODE], Value::String("light".into()));
        assert_eq!(map[SETTING_READING_FONT_SIZE].as_f64(), Some(20.0));
        // Los demás defaults deben permanecer intactos.
        assert_eq!(map[SETTING_UI_SEED_COLOR], Value::String("#3F51B5".into()));
        assert_eq!(map[SETTING_UI_LOCALE], Value::String("es".into()));
        assert_eq!(
            map[SETTING_READING_FONT_FAMILY],
            Value::String("Literata".into())
        );
        assert_eq!(map[SETTING_READING_LINE_HEIGHT].as_f64(), Some(1.65));
        assert_eq!(
            map[SETTING_READING_DEFAULT_BIBLE_ID],
            Value::String("rv1909".into())
        );
        assert_eq!(
            map[SETTING_READING_COMMENTARY_SCROLL_SYNC],
            Value::Bool(true)
        );
        assert_eq!(
            map[SETTING_DICTIONARY_OPEN_MODE],
            Value::String("popover".into())
        );
        assert_eq!(map[SETTING_EDITOR_AUTOSAVE_MS].as_u64(), Some(800));
    }

    #[test]
    fn get_all_settings_recovers_gracefully_from_corrupt_or_incompatible_rows() {
        let conn = open_in_memory_user_db().unwrap();

        // Insertar directamente filas corruptas e incompatibles junto a una fila válida.
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params![SETTING_UI_THEME_MODE, "{corrupt json"],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params![SETTING_READING_FONT_SIZE, "\"no_es_numero\""],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params![SETTING_EDITOR_AUTOSAVE_MS, "999999"],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params![SETTING_UI_SEED_COLOR, "\"#1234\""],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params!["invalid key with spaces", "\"valor\""],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO app_settings (key, value_json) VALUES (?1, ?2)",
            params![SETTING_UI_LOCALE, "\"en\""],
        )
        .unwrap();

        let map = parse_json_object(&get_all_settings_in_conn(&conn).unwrap());

        // Las filas corruptas/incompatibles deben caer al default seguro sin fallar.
        assert_eq!(map[SETTING_UI_THEME_MODE], Value::String("system".into()));
        assert_eq!(map[SETTING_READING_FONT_SIZE].as_f64(), Some(17.0));
        assert_eq!(map[SETTING_EDITOR_AUTOSAVE_MS].as_u64(), Some(800));
        assert_eq!(map[SETTING_UI_SEED_COLOR], Value::String("#3F51B5".into()));
        assert!(!map.contains_key("invalid key with spaces"));
        // La fila válida debe aplicarse correctamente.
        assert_eq!(map[SETTING_UI_LOCALE], Value::String("en".into()));
    }

    #[test]
    fn set_setting_rejects_invalid_keys_and_values() {
        let conn = open_in_memory_user_db().unwrap();

        // Claves inválidas.
        let long_key = "a".repeat(MAX_SETTING_KEY_LEN + 1);
        for bad_key in [
            "",
            "   ",
            "ui theme",
            "ui/theme",
            "ui;DROP TABLE",
            long_key.as_str(),
        ] {
            let err = set_setting_in_conn(&conn, bad_key, "\"ok\"");
            assert!(
                matches!(err, Err(CoreError::InvalidInput(_))),
                "debió rechazar clave inválida: {bad_key:?}"
            );
        }

        // JSON inválido.
        assert!(matches!(
            set_setting_in_conn(&conn, SETTING_UI_THEME_MODE, "dark"),
            Err(CoreError::InvalidInput(_))
        ));

        // Valores de dominio/tipo inválidos para cada clave conocida.
        let invalid_cases = [
            (SETTING_UI_THEME_MODE, "\"sepia\""),
            (SETTING_UI_THEME_MODE, "123"),
            (SETTING_UI_SEED_COLOR, "\"3F51B5\""),
            (SETTING_UI_SEED_COLOR, "\"#FFF\""),
            (SETTING_UI_SEED_COLOR, "\"#GGGGGG\""),
            (SETTING_UI_SEED_COLOR, "42"),
            (SETTING_UI_LOCALE, "\"fr\""),
            (SETTING_READING_FONT_FAMILY, "\"ComicSans\""),
            (SETTING_READING_FONT_SIZE, "13.9"),
            (SETTING_READING_FONT_SIZE, "28.1"),
            (SETTING_READING_FONT_SIZE, "\"17\""),
            (SETTING_READING_LINE_HEIGHT, "1.29"),
            (SETTING_READING_LINE_HEIGHT, "2.01"),
            (SETTING_READING_DEFAULT_BIBLE_ID, "\"   \""),
            (SETTING_READING_DEFAULT_BIBLE_ID, "123"),
            (SETTING_READING_COMMENTARY_SCROLL_SYNC, "\"true\""),
            (SETTING_DICTIONARY_OPEN_MODE, "\"modal\""),
            (SETTING_EDITOR_AUTOSAVE_MS, "199"),
            (SETTING_EDITOR_AUTOSAVE_MS, "30001"),
            (SETTING_EDITOR_AUTOSAVE_MS, "800.5"),
            (SETTING_EDITOR_AUTOSAVE_MS, "-500"),
            (SETTING_EDITOR_AUTOSAVE_MS, "\"800\""),
        ];

        for (key, value_json) in invalid_cases {
            let err = set_setting_in_conn(&conn, key, value_json);
            assert!(
                matches!(err, Err(CoreError::InvalidInput(_))),
                "debió rechazar ({key}, {value_json})"
            );
        }
    }

    #[test]
    fn set_setting_rejects_oversized_value_json_payload() {
        let conn = open_in_memory_user_db().unwrap();

        // Payload exacto en el límite (2 comillas + contenido = MAX_SETTING_VALUE_BYTES) debe aceptarse.
        let boundary_payload = format!("\"{}\"", "a".repeat(MAX_SETTING_VALUE_BYTES - 2));
        assert_eq!(boundary_payload.len(), MAX_SETTING_VALUE_BYTES);
        set_setting_in_conn(&conn, "custom.boundary_payload", &boundary_payload).unwrap();

        // Payload de MAX_SETTING_VALUE_BYTES + 1 bytes debe ser rechazado.
        let oversized_payload = format!("\"{}\"", "a".repeat(MAX_SETTING_VALUE_BYTES - 1));
        assert_eq!(oversized_payload.len(), MAX_SETTING_VALUE_BYTES + 1);
        let err = set_setting_in_conn(&conn, "custom.oversized_payload", &oversized_payload);
        assert!(matches!(err, Err(CoreError::InvalidInput(_))));
    }

    #[test]
    fn settings_persist_on_disk_via_app_state() {
        let root = tempdir().unwrap();
        let data_dir = root.path().join("data");
        let notes_dir = root.path().join("notes");

        let (state, _, _) = AppState::init(data_dir.clone(), notes_dir.clone()).unwrap();

        // Lectura inicial devuelve defaults.
        let initial = parse_json_object(&get_all_settings(&state).unwrap());
        assert_eq!(initial[SETTING_UI_THEME_MODE], Value::String("system".into()));

        // Guardar cambios reales en SQLite en disco.
        set_setting(&state, SETTING_UI_THEME_MODE, "\"dark\"").unwrap();
        set_setting(&state, SETTING_UI_SEED_COLOR, "\"#1e88e5\"").unwrap();
        set_setting(&state, SETTING_READING_FONT_SIZE, "19.0").unwrap();
        set_setting(&state, SETTING_EDITOR_AUTOSAVE_MS, "1200").unwrap();

        // Reabrir AppState desde el mismo directorio para verificar persistencia real.
        let (reopened_state, _, _) = AppState::init(data_dir, notes_dir).unwrap();
        let persisted = parse_json_object(&get_all_settings(&reopened_state).unwrap());

        assert_eq!(persisted[SETTING_UI_THEME_MODE], Value::String("dark".into()));
        assert_eq!(
            persisted[SETTING_UI_SEED_COLOR],
            Value::String("#1E88E5".into())
        );
        assert_eq!(persisted[SETTING_READING_FONT_SIZE].as_f64(), Some(19.0));
        assert_eq!(persisted[SETTING_EDITOR_AUTOSAVE_MS].as_u64(), Some(1200));
        // Defaults no modificados siguen presentes.
        assert_eq!(
            persisted[SETTING_READING_FONT_FAMILY],
            Value::String("Literata".into())
        );
    }
}
