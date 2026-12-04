use std::collections::HashSet;

use rusqlite::{params_from_iter, types::Value, Connection};
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};
use crate::modules::commentary::clean_commentary_html;
use crate::modules::mybible::{
    list_sqlite_tables, resolve_module_path, with_cached_mybible_conn, MyBibleModuleType,
};
use crate::state::AppState;
use crate::storage::{get_module_by_id, list_stored_modules};

const DEFAULT_LOOKUP_LIMIT_PER_MODULE: usize = 20;
const DEFAULT_TOPICS_LIMIT: u32 = 20;
const MAX_TOPICS_LIMIT: u32 = 100;

/// Entrada léxica o enciclopédica recuperada desde un módulo de diccionario MyBible (`.dictionary.SQLite3`).
///
/// Alineada con `DictionaryEntryDto` en `docs/specs/v1_1_migrations_and_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DictionaryEntry {
    pub module_id: String,
    pub module_short_name: String,
    pub topic: String,
    pub definition_html: String,
}

/// Columnas reales detectadas mediante `PRAGMA table_info(dictionary)`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DictionaryColumns {
    pub topic_col: &'static str,
    pub definition_col: &'static str,
}

/// Inspecciona la tabla `dictionary` vía `PRAGMA table_info(dictionary)` y devuelve
/// los nombres canónicos seguros (desde una lista blanca estática) de sus columnas clave.
pub fn inspect_dictionary_schema(conn: &Connection) -> CoreResult<DictionaryColumns> {
    let tables = list_sqlite_tables(conn)?;
    if !tables.contains("dictionary") {
        return Err(CoreError::InvalidModule(
            "El archivo SQLite no contiene la tabla 'dictionary' requerida".to_string(),
        ));
    }

    let mut stmt = conn
        .prepare("PRAGMA table_info(dictionary)")
        .map_err(|err| {
            CoreError::InvalidModule(format!(
                "No se pudo inspeccionar columnas de 'dictionary': {err}"
            ))
        })?;

    let rows = stmt
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(|err| {
            CoreError::InvalidModule(format!(
                "Error al leer PRAGMA table_info(dictionary): {err}"
            ))
        })?;

    let mut present_cols = HashSet::new();
    for row in rows {
        present_cols.insert(row?.trim().to_ascii_lowercase());
    }

    const TOPIC_CANDIDATES: &[&str] = &["topic", "word", "key", "strong"];
    const DEF_CANDIDATES: &[&str] = &["definition", "text", "data", "content", "meaning"];

    let topic_col = TOPIC_CANDIDATES
        .iter()
        .copied()
        .find(|col| present_cols.contains(*col))
        .ok_or_else(|| {
            CoreError::InvalidModule(
                "La tabla 'dictionary' no contiene columna de término ('topic')".to_string(),
            )
        })?;

    let definition_col = DEF_CANDIDATES
        .iter()
        .copied()
        .find(|col| present_cols.contains(*col))
        .ok_or_else(|| {
            CoreError::InvalidModule(
                "La tabla 'dictionary' no contiene columna de definición ('definition')"
                    .to_string(),
            )
        })?;

    Ok(DictionaryColumns {
        topic_col,
        definition_col,
    })
}

/// Limpia signos de puntuación periféricos y prefijos URI (`strong://`, `dict://`, `S:`, `D:`).
pub fn clean_dictionary_query(raw: &str) -> String {
    let mut s = raw.trim();

    for prefix in ["strong://", "dict://"] {
        if s.get(..prefix.len())
            .is_some_and(|head| head.eq_ignore_ascii_case(prefix))
        {
            s = s[prefix.len()..].trim();
            break;
        }
    }

    if let Some(rest) = s
        .strip_prefix("S:")
        .or_else(|| s.strip_prefix("s:"))
        .or_else(|| s.strip_prefix("D:"))
        .or_else(|| s.strip_prefix("d:"))
    {
        let candidate = rest.trim();
        if parse_strong_code_raw(candidate).is_some() {
            s = candidate;
        }
    }

    s.trim_matches(is_peripheral_punctuation).trim().to_string()
}

/// Normaliza un código Strong (`G02316` -> `Some("G2316")`, `h0430` -> `Some("H430")`).
pub fn normalize_strong_code(raw: &str) -> Option<String> {
    let cleaned = clean_dictionary_query(raw);
    parse_strong_code_raw(&cleaned).map(|(_, _, canonical)| canonical)
}

fn parse_strong_code_raw(cleaned: &str) -> Option<(char, u32, String)> {
    let mut chars = cleaned.chars();
    let first = chars.next()?;
    let prefix = match first {
        'G' | 'g' => 'G',
        'H' | 'h' => 'H',
        _ => return None,
    };

    let digits = chars.as_str();
    if digits.is_empty() || digits.len() > 6 || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }

    let number = digits.parse::<u32>().ok()?;
    if number == 0 {
        return None;
    }

    Some((prefix, number, format!("{prefix}{number}")))
}

fn strong_lookup_candidates(prefix: char, number: u32, original: &str) -> Vec<String> {
    let mut candidates = Vec::with_capacity(4);
    let mut seen = HashSet::with_capacity(4);

    let canonical = format!("{prefix}{number}");
    for candidate in [
        canonical,
        original.to_ascii_uppercase(),
        format!("{prefix}{number:04}"),
        format!("{prefix}{number:05}"),
    ] {
        let key = candidate.to_ascii_lowercase();
        if seen.insert(key) {
            candidates.push(candidate);
        }
    }

    candidates
}

fn is_peripheral_punctuation(ch: char) -> bool {
    ch.is_whitespace()
        || matches!(
            ch,
            ',' | '.'
                | ';'
                | ':'
                | '¿'
                | '?'
                | '¡'
                | '!'
                | '«'
                | '»'
                | '"'
                | '\''
                | '“'
                | '”'
                | '‘'
                | '’'
                | '('
                | ')'
                | '['
                | ']'
                | '{'
                | '}'
                | '—'
                | '–'
                | '-'
                | '•'
                | '·'
        )
}

/// Consulta entradas en una conexión RO de diccionario aplicando:
/// 1. Limpieza de puntuación y normalización Strong (`G02316` <-> `G2316`, `H0430` <-> `H430`).
/// 2. Coincidencia exacta `COLLATE NOCASE` (incluyendo variantes Unicode para tildes en español).
/// 3. Fallback por normalización sin ceros en Strong y luego búsqueda por prefijo `LIKE`.
pub fn lookup_dictionary_in_conn(
    conn: &Connection,
    module_id: &str,
    module_short_name: &str,
    query: &str,
    limit: usize,
) -> CoreResult<Vec<DictionaryEntry>> {
    let cleaned = clean_dictionary_query(query);
    if cleaned.is_empty() {
        return Ok(Vec::new());
    }

    let cols = inspect_dictionary_schema(conn)?;
    let effective_limit = limit.max(1);

    let raw_rows = if let Some((prefix, number, canonical)) = parse_strong_code_raw(&cleaned) {
        let candidates = strong_lookup_candidates(prefix, number, &cleaned);
        let exact_hits = query_exact_topics(conn, cols, &candidates, effective_limit)?;
        if !exact_hits.is_empty() {
            exact_hits
        } else {
            let zero_norm_hits =
                query_strong_zero_insensitive(conn, cols, prefix, number, effective_limit)?;
            if !zero_norm_hits.is_empty() {
                zero_norm_hits
            } else {
                let prefix_candidates = strong_prefix_candidates(prefix, &cleaned, &canonical);
                query_prefix_topics(conn, cols, &prefix_candidates, effective_limit)?
            }
        }
    } else {
        let exact_variants = word_case_variants(&cleaned);
        let exact_hits = query_exact_topics(conn, cols, &exact_variants, effective_limit)?;
        if !exact_hits.is_empty() {
            exact_hits
        } else {
            query_prefix_topics(conn, cols, &exact_variants, effective_limit)?
        }
    };

    let mut entries = Vec::with_capacity(raw_rows.len());
    for (topic, raw_def) in raw_rows {
        let clean_html = clean_commentary_html(&raw_def);
        if clean_html.is_empty() {
            continue;
        }
        entries.push(DictionaryEntry {
            module_id: module_id.to_string(),
            module_short_name: module_short_name.to_string(),
            topic,
            definition_html: clean_html,
        });
    }

    Ok(entries)
}

/// Busca entradas de diccionario en uno o todos los módulos `.dictionary.SQLite3` instalados.
///
/// Si `module_ids` está vacío, consulta todos los módulos registrados con `module_type = 'dictionary'`.
pub fn lookup_dictionary(
    state: &AppState,
    query: &str,
    module_ids: &[String],
) -> CoreResult<Vec<DictionaryEntry>> {
    let cleaned = clean_dictionary_query(query);
    if cleaned.is_empty() {
        return Ok(Vec::new());
    }

    let user_db = state.open_user_db()?;
    let target_modules = resolve_target_dictionary_modules(&user_db, module_ids)?;
    if target_modules.is_empty() {
        return Ok(Vec::new());
    }

    let mut results = Vec::new();
    for module in target_modules {
        let full_path = resolve_module_path(state, &module)?;
        let entries = with_cached_mybible_conn(&full_path, |dict_conn| {
            lookup_dictionary_in_conn(
                dict_conn,
                &module.id,
                &module.short_name,
                &cleaned,
                DEFAULT_LOOKUP_LIMIT_PER_MODULE,
            )
        })?;
        debug!(
            module_id = %module.id,
            query = %cleaned,
            entry_count = entries.len(),
            "Consulta de diccionario completada"
        );
        results.extend(entries);
    }

    Ok(results)
}

/// Lista términos por prefijo para autocompletado instantáneo en el panel de diccionario.
pub fn search_dictionary_topics(
    state: &AppState,
    prefix: &str,
    module_id: Option<&str>,
    limit: u32,
) -> CoreResult<Vec<String>> {
    let cleaned = clean_dictionary_query(prefix);
    if cleaned.is_empty() {
        return Ok(Vec::new());
    }

    let effective_limit = if limit == 0 {
        DEFAULT_TOPICS_LIMIT
    } else {
        limit.min(MAX_TOPICS_LIMIT)
    } as usize;

    let user_db = state.open_user_db()?;
    let module_ids_filter: Vec<String> = match module_id.map(str::trim).filter(|s| !s.is_empty()) {
        Some(id) => vec![id.to_string()],
        None => Vec::new(),
    };
    let target_modules = resolve_target_dictionary_modules(&user_db, &module_ids_filter)?;
    if target_modules.is_empty() {
        return Ok(Vec::new());
    }

    let prefixes = build_topic_autocomplete_prefixes(&cleaned);
    let mut seen_lower = HashSet::new();
    let mut collected = Vec::new();

    for module in target_modules {
        let full_path = resolve_module_path(state, &module)?;
        let rows = with_cached_mybible_conn(&full_path, |dict_conn| {
            let cols = inspect_dictionary_schema(dict_conn)?;
            query_prefix_topics(dict_conn, cols, &prefixes, effective_limit)
        })?;
        for (topic, _) in rows {
            let trimmed = topic.trim();
            if trimmed.is_empty() {
                continue;
            }
            let lower = trimmed.to_lowercase();
            if seen_lower.insert(lower) {
                collected.push(trimmed.to_string());
                if collected.len() >= effective_limit {
                    return Ok(collected);
                }
            }
        }
    }

    Ok(collected)
}

fn resolve_target_dictionary_modules(
    user_db: &Connection,
    module_ids: &[String],
) -> CoreResult<Vec<crate::storage::StoredModule>> {
    if module_ids.is_empty() {
        let summaries = list_stored_modules(user_db, Some(MyBibleModuleType::Dictionary.as_str()))?;
        let mut stored = Vec::with_capacity(summaries.len());
        for summary in summaries {
            if let Some(m) = get_module_by_id(user_db, &summary.id)? {
                stored.push(m);
            }
        }
        return Ok(stored);
    }

    let mut seen = HashSet::with_capacity(module_ids.len());
    let mut modules = Vec::with_capacity(module_ids.len());
    for raw_id in module_ids {
        let id = raw_id.trim();
        if id.is_empty() || !seen.insert(id.to_string()) {
            continue;
        }

        let module = get_module_by_id(user_db, id)?
            .ok_or_else(|| CoreError::ModuleNotFound(id.to_string()))?;

        if module.module_type != MyBibleModuleType::Dictionary.as_str() {
            return Err(CoreError::InvalidModule(format!(
                "El módulo '{}' es de tipo '{}', no es un diccionario",
                module.id, module.module_type
            )));
        }
        modules.push(module);
    }
    Ok(modules)
}

fn query_exact_topics(
    conn: &Connection,
    cols: DictionaryColumns,
    candidates: &[String],
    limit: usize,
) -> CoreResult<Vec<(String, String)>> {
    if candidates.is_empty() {
        return Ok(Vec::new());
    }

    let mut predicates = Vec::with_capacity(candidates.len());
    let mut params_vec: Vec<Value> = Vec::with_capacity(candidates.len() + 1);
    for (idx, candidate) in candidates.iter().enumerate() {
        predicates.push(format!("{} = ?{} COLLATE NOCASE", cols.topic_col, idx + 1));
        params_vec.push(Value::Text(candidate.clone()));
    }
    let limit_idx = params_vec.len() + 1;
    params_vec.push(Value::Integer(i64::try_from(limit).unwrap_or(20)));

    let sql = format!(
        "SELECT {topic}, {def} FROM dictionary WHERE ({where_clause}) ORDER BY length({topic}) ASC, rowid ASC LIMIT ?{limit_idx}",
        topic = cols.topic_col,
        def = cols.definition_col,
        where_clause = predicates.join(" OR "),
    );

    execute_topic_def_query(conn, &sql, params_vec)
}

fn query_strong_zero_insensitive(
    conn: &Connection,
    cols: DictionaryColumns,
    prefix: char,
    number: u32,
    limit: usize,
) -> CoreResult<Vec<(String, String)>> {
    let sql = format!(
        "SELECT {topic}, {def} FROM dictionary \
         WHERE length({topic}) >= 2 \
           AND upper(substr({topic}, 1, 1)) = ?1 \
           AND ltrim(substr({topic}, 2), '0') = ?2 \
           AND substr({topic}, 2) NOT GLOB '*[^0-9]*' \
         ORDER BY rowid ASC LIMIT ?3",
        topic = cols.topic_col,
        def = cols.definition_col,
    );

    let params_vec = vec![
        Value::Text(prefix.to_string()),
        Value::Text(number.to_string()),
        Value::Integer(i64::try_from(limit).unwrap_or(20)),
    ];

    execute_topic_def_query(conn, &sql, params_vec)
}

fn query_prefix_topics(
    conn: &Connection,
    cols: DictionaryColumns,
    prefixes: &[String],
    limit: usize,
) -> CoreResult<Vec<(String, String)>> {
    if prefixes.is_empty() {
        return Ok(Vec::new());
    }

    let mut predicates = Vec::with_capacity(prefixes.len());
    let mut params_vec: Vec<Value> = Vec::with_capacity(prefixes.len() + 1);
    for (idx, prefix) in prefixes.iter().enumerate() {
        let escaped = escape_like_pattern(prefix);
        predicates.push(format!(
            "{} LIKE ?{} ESCAPE '\\' COLLATE NOCASE",
            cols.topic_col,
            idx + 1
        ));
        params_vec.push(Value::Text(format!("{escaped}%")));
    }
    let limit_idx = params_vec.len() + 1;
    params_vec.push(Value::Integer(i64::try_from(limit).unwrap_or(20)));

    let sql = format!(
        "SELECT {topic}, {def} FROM dictionary WHERE ({where_clause}) ORDER BY length({topic}) ASC, {topic} COLLATE NOCASE ASC, rowid ASC LIMIT ?{limit_idx}",
        topic = cols.topic_col,
        def = cols.definition_col,
        where_clause = predicates.join(" OR "),
    );

    execute_topic_def_query(conn, &sql, params_vec)
}

fn execute_topic_def_query(
    conn: &Connection,
    sql: &str,
    params_vec: Vec<Value>,
) -> CoreResult<Vec<(String, String)>> {
    let mut stmt = conn.prepare_cached(sql)?;
    let rows = stmt.query_map(params_from_iter(params_vec.iter()), |row| {
        let topic: Option<String> = row.get(0)?;
        let def: Option<String> = row.get(1)?;
        Ok((topic.unwrap_or_default(), def.unwrap_or_default()))
    })?;

    let mut out = Vec::new();
    for row in rows {
        let (topic, def) = row?;
        if !topic.trim().is_empty() {
            out.push((topic, def));
        }
    }
    Ok(out)
}

fn word_case_variants(cleaned: &str) -> Vec<String> {
    let mut variants = Vec::with_capacity(4);
    let mut seen = HashSet::with_capacity(4);

    let lower = cleaned.to_lowercase();
    let capitalized = capitalize_first(&lower);
    let upper = cleaned.to_uppercase();

    for v in [cleaned.to_string(), lower, capitalized, upper] {
        if !v.is_empty() && seen.insert(v.clone()) {
            variants.push(v);
        }
    }
    variants
}

fn strong_prefix_candidates(prefix: char, cleaned: &str, canonical: &str) -> Vec<String> {
    let mut list = Vec::with_capacity(3);
    let mut seen = HashSet::with_capacity(3);
    let padded_part = &canonical[1..];
    for candidate in [
        canonical.to_string(),
        cleaned.to_ascii_uppercase(),
        format!("{prefix}0{padded_part}"),
    ] {
        if seen.insert(candidate.to_ascii_lowercase()) {
            list.push(candidate);
        }
    }
    list
}

fn build_topic_autocomplete_prefixes(cleaned: &str) -> Vec<String> {
    // Si el prefijo parece Strong con ceros a la izquierda (ej. "G02" o "H04"),
    // incluir también la forma sin ceros ("G2", "H4") para autocompletar diccionarios sin relleno.
    let mut out = word_case_variants(cleaned);
    let mut chars = cleaned.chars();
    if let Some(first) = chars.next() {
        if matches!(first, 'G' | 'g' | 'H' | 'h') {
            let rest = chars.as_str();
            if !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit()) {
                let trimmed_zeros = rest.trim_start_matches('0');
                if !trimmed_zeros.is_empty() && trimmed_zeros != rest {
                    let normalized_prefix =
                        format!("{}{}", first.to_ascii_uppercase(), trimmed_zeros);
                    if !out
                        .iter()
                        .any(|x| x.eq_ignore_ascii_case(&normalized_prefix))
                    {
                        out.push(normalized_prefix);
                    }
                }
            }
        }
    }
    out
}

fn capitalize_first(input: &str) -> String {
    let mut chars = input.chars();
    let Some(first) = chars.next() else {
        return String::new();
    };
    let mut out = String::with_capacity(input.len());
    for upper_ch in first.to_uppercase() {
        out.push(upper_ch);
    }
    out.push_str(chars.as_str());
    out
}

fn escape_like_pattern(input: &str) -> String {
    let mut escaped = String::with_capacity(input.len() + 4);
    for ch in input.chars() {
        if matches!(ch, '%' | '_' | '\\') {
            escaped.push('\\');
        }
        escaped.push(ch);
    }
    escaped
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::{import_module, open_mybible_ro};
    use std::path::Path;
    use tempfile::tempdir;

    fn create_synthetic_dictionary(path: &Path, short_name: &str, rows_sql: &str) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(&format!(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info VALUES
                ('description', 'Diccionario Teológico ({short_name})'),
                ('short_name', '{short_name}'),
                ('language', 'es');
            CREATE TABLE dictionary (topic TEXT, definition TEXT);
            {rows_sql}
            "#
        ))
        .unwrap();
    }

    #[test]
    fn cleans_punctuation_and_normalizes_strong_codes() {
        assert_eq!(clean_dictionary_query("  «amó», "), "amó");
        assert_eq!(clean_dictionary_query("¿Santuario?"), "Santuario");
        assert_eq!(clean_dictionary_query("¡Ágape!"), "Ágape");
        assert_eq!(clean_dictionary_query("strong://g02316"), "g02316");

        assert_eq!(normalize_strong_code("G02316").as_deref(), Some("G2316"));
        assert_eq!(normalize_strong_code("h0430").as_deref(), Some("H430"));
        assert_eq!(
            normalize_strong_code("strong://G0025").as_deref(),
            Some("G25")
        );
        assert_eq!(normalize_strong_code("Dios"), None);
        assert_eq!(normalize_strong_code("G0"), None);
    }

    #[test]
    fn lookup_supports_strong_normalization_punctuation_nocase_and_prefix_fallback() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let dict1_path = root.path().join("StrongES.dictionary.SQLite3");
        create_synthetic_dictionary(
            &dict1_path,
            "StrongES",
            r#"
            INSERT INTO dictionary VALUES
                ('G2316', '<p><b>Theós</b>: Dios supremo. Véase <a href="B:500 3:16">Juan 3:16</a> y <a href="S:G25">G25</a>.<script>alert(1)</script></p>'),
                ('H0430', '<p><b>Elohim</b>: Dios creador (Gén 1:1).</p>'),
                ('G00025', '<p><b>Agapáo</b>: amar incondicionalmente.</p>'),
                ('Árbol', '<p>Planta de tronco leñoso; símbolo en Sal 1:3.</p>'),
                ('Santuario', '<p>Lugar consagrado al culto divino.</p>'),
                ('Santidad', '<p>Pureza y consagración moral.</p>'),
                ('amó', '<p>Forma pretérita de amar.</p>');
            "#,
        );
        let dict1 = import_module(&state, &dict1_path, "dictionary").unwrap();
        assert_eq!(dict1.module_type, "dictionary");

        let dict2_path = root.path().join("BibDic.dictionary.SQLite3");
        create_synthetic_dictionary(
            &dict2_path,
            "BibDic",
            r#"
            INSERT INTO dictionary VALUES
                ('Santuario', '<p>Tabernáculo y templo celestial (<a href="B:650 8:1-2">Heb 8:1-2</a>).</p>');
            "#,
        );
        let dict2 = import_module(&state, &dict2_path, "dictionary").unwrap();

        // 1. Strong bidireccional: G02316 -> G2316 y H430 -> H0430 y strong://g25 -> G00025.
        let g2316 = lookup_dictionary(&state, "G02316", &[]).unwrap();
        assert_eq!(g2316.len(), 1);
        assert_eq!(g2316[0].topic, "G2316");
        assert!(g2316[0].definition_html.contains("bible://ref/500/3/16"));
        assert!(g2316[0].definition_html.contains("strong://G25"));
        assert!(!g2316[0].definition_html.contains("<script"));

        let h430 = lookup_dictionary(&state, "h430", &[]).unwrap();
        assert_eq!(h430.len(), 1);
        assert_eq!(h430[0].topic, "H0430");

        let g25 = lookup_dictionary(&state, "strong://g25", &[]).unwrap();
        assert_eq!(g25.len(), 1);
        assert_eq!(g25[0].topic, "G00025");

        // 2. Palabras en español con signos de puntuación y casing con tildes.
        let amo = lookup_dictionary(&state, "«amó»,", &[]).unwrap();
        assert_eq!(amo.len(), 1);
        assert_eq!(amo[0].topic, "amó");

        let arbol = lookup_dictionary(&state, "¿árbol?", &[]).unwrap();
        assert_eq!(arbol.len(), 1);
        assert_eq!(arbol[0].topic, "Árbol");

        // 3. Múltiples diccionarios vs filtrado por module_ids.
        let all_santuario = lookup_dictionary(&state, "santuario", &[]).unwrap();
        assert_eq!(all_santuario.len(), 2);

        let only_dict2 =
            lookup_dictionary(&state, "Santuario", std::slice::from_ref(&dict2.id)).unwrap();
        assert_eq!(only_dict2.len(), 1);
        assert_eq!(only_dict2[0].module_id, dict2.id);

        // 4. Fallback por prefijo cuando no hay coincidencia exacta.
        let prefix_hits =
            lookup_dictionary(&state, "sant", std::slice::from_ref(&dict1.id)).unwrap();
        assert_eq!(prefix_hits.len(), 2);
        assert!(prefix_hits.iter().any(|e| e.topic == "Santidad"));
        assert!(prefix_hits.iter().any(|e| e.topic == "Santuario"));
    }

    #[test]
    fn search_dictionary_topics_autocompletes_and_validates_schema() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let dict_path = root.path().join("Lexico.dictionary.SQLite3");
        create_synthetic_dictionary(
            &dict_path,
            "Lex",
            r#"
            INSERT INTO dictionary VALUES
                ('Santidad', '<p>Def 1</p>'),
                ('Santuario', '<p>Def 2</p>'),
                ('Santo', '<p>Def 3</p>'),
                ('G2316', '<p>Def G2316</p>'),
                ('G231', '<p>Def G231</p>');
            "#,
        );
        let dict = import_module(&state, &dict_path, "dictionary").unwrap();

        let topics = search_dictionary_topics(&state, "san", Some(&dict.id), 2).unwrap();
        assert_eq!(topics.len(), 2);
        assert_eq!(topics, vec!["Santo", "Santidad"]);

        let strong_topics = search_dictionary_topics(&state, "G023", None, 10).unwrap();
        assert!(strong_topics.contains(&"G231".to_string()));
        assert!(strong_topics.contains(&"G2316".to_string()));

        // Rechazar módulo de diccionario con esquema corrupto sin columna definition.
        let bad_path = root.path().join("bad.dictionary.SQLite3");
        {
            let conn = Connection::open(&bad_path).unwrap();
            conn.execute_batch("CREATE TABLE dictionary (only_col TEXT);")
                .unwrap();
        }
        let bad_conn = open_mybible_ro(&bad_path).unwrap();
        assert!(matches!(
            inspect_dictionary_schema(&bad_conn),
            Err(CoreError::InvalidModule(_))
        ));
    }
}
