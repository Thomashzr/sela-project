use std::collections::HashSet;

use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};
use crate::modules::mybible::{
    append_plain_chunk, close_matching_tag, consume_until_closing_tag, decode_html_entities,
    escape_html, extract_href, list_sqlite_tables, normalize_href, with_cached_mybible_conn,
    parse_mybible_b_href, parse_tag_header, push_plain_space, resolve_module_path,
    MyBibleModuleType,
};
use crate::parser::{book_by_number, canonical_book_name};
use crate::state::AppState;
use crate::storage::get_module_by_id;

/// Entrada de comentario bíblico (CBA, EGW, etc.) alineada con `CommentaryEntryDto`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommentaryEntry {
    pub module_id: String,
    pub module_short_name: String,
    pub range_label: String,
    pub html_content: String,
}

/// Resultado de limpiar y sanitizar el contenido de un comentario MyBible.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CleanedCommentaryText {
    pub plain_text: String,
    pub html_content: String,
}

/// Normaliza un enlace de referencia bíblica MyBible (ej. `"B:490 3:16"`, `"B:490 3:16-18"`,
/// `"B:490:3:16"`, `"B:490 3"`) hacia el esquema interno `bible://ref/...`.
pub fn normalize_mybible_ref_href(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    let rest = trimmed
        .strip_prefix("B:")
        .or_else(|| trimmed.strip_prefix("b:"))?;
    parse_mybible_b_href(rest)
}

/// Formatea un rango de comentario en español (ej. `"Juan 3:16"`, `"Juan 3:16-18"`,
/// `"Juan 3"` o `"Juan 3:35-4:3"`).
pub fn format_commentary_range_label(
    book_number: i32,
    chapter_from: i32,
    verse_from: i32,
    chapter_to: i32,
    verse_to: i32,
) -> String {
    let book_name = canonical_book_name(book_number)
        .map(str::to_string)
        .unwrap_or_else(|| format!("Libro {book_number}"));

    let effective_ch_to = if chapter_to <= 0 {
        chapter_from
    } else {
        chapter_to
    };

    let effective_v_from = verse_from.max(0);
    let effective_v_to = if effective_ch_to == chapter_from {
        if verse_to <= 0 {
            effective_v_from
        } else {
            verse_to
        }
    } else {
        verse_to.max(0)
    };

    if effective_ch_to == chapter_from {
        if effective_v_from == 0 {
            format!("{book_name} {chapter_from}")
        } else if effective_v_to <= effective_v_from {
            format!("{book_name} {chapter_from}:{effective_v_from}")
        } else {
            format!("{book_name} {chapter_from}:{effective_v_from}-{effective_v_to}")
        }
    } else {
        match (effective_v_from, effective_v_to) {
            (0, 0) => format!("{book_name} {chapter_from}-{effective_ch_to}"),
            (vf, 0) => format!("{book_name} {chapter_from}:{vf}-{effective_ch_to}"),
            (0, vt) => format!("{book_name} {chapter_from}-{effective_ch_to}:{vt}"),
            (vf, vt) => format!("{book_name} {chapter_from}:{vf}-{effective_ch_to}:{vt}"),
        }
    }
}

/// Consulta comentarios aplicables a `(book_number, chapter, verse)` en una conexión RO
/// de un archivo `.commentaries.SQLite3`.
///
/// Soporta versículo exacto, rangos multi-versículo en el mismo capítulo (con `NULL` o `0`
/// en `chapter_number_to`/`verse_number_to`), rangos entre capítulos y comentarios de
/// capítulo completo, ordenados de mayor a menor especificidad.
pub fn read_commentaries_from_conn(
    conn: &Connection,
    module_id: &str,
    module_short_name: &str,
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> CoreResult<Vec<CommentaryEntry>> {
    if book_number <= 0 || chapter <= 0 || verse <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia de comentario inválida: book_number={book_number}, chapter={chapter}, verse={verse}"
        )));
    }

    let tables = list_sqlite_tables(conn)?;
    if !tables.contains("commentaries") {
        return Err(CoreError::InvalidModule(format!(
            "El módulo '{module_id}' no contiene la tabla 'commentaries'"
        )));
    }

    let mut stmt = conn.prepare_cached(
        r#"
        SELECT
            chapter_number_from,
            COALESCE(verse_number_from, 0) AS v_from,
            COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) AS ch_to,
            CASE
                WHEN COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) = chapter_number_from
                THEN COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0))
                ELSE COALESCE(verse_number_to, 0)
            END AS v_to,
            text
        FROM commentaries
        WHERE book_number = ?1
          AND chapter_number_from > 0
          AND (
              ?2 > chapter_number_from
              OR (
                  ?2 = chapter_number_from
                  AND (COALESCE(verse_number_from, 0) = 0 OR ?3 >= COALESCE(verse_number_from, 0))
              )
          )
          AND (
              ?2 < COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from)
              OR (
                  ?2 = COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from)
                  AND (
                      (CASE
                          WHEN COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) = chapter_number_from
                          THEN COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0))
                          ELSE COALESCE(verse_number_to, 0)
                      END) = 0
                      OR ?3 <= (CASE
                          WHEN COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) = chapter_number_from
                          THEN COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0))
                          ELSE COALESCE(verse_number_to, 0)
                      END)
                  )
              )
          )
        ORDER BY
            CASE
                WHEN chapter_number_from = ?2
                     AND COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) = ?2
                     AND COALESCE(verse_number_from, 0) = ?3
                     AND COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0)) = ?3
                THEN 0
                WHEN COALESCE(verse_number_from, 0) > 0 THEN 1
                ELSE 2
            END ASC,
            (COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) - chapter_number_from) ASC,
            (CASE
                WHEN COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from) = chapter_number_from
                THEN COALESCE(NULLIF(verse_number_to, 0), COALESCE(verse_number_from, 0)) - COALESCE(verse_number_from, 0)
                ELSE 100000
            END) ASC,
            chapter_number_from ASC,
            COALESCE(verse_number_from, 0) ASC,
            rowid ASC
        "#,
    )?;

    let rows = stmt.query_map(params![book_number, chapter, verse], |row| {
        let ch_from: i32 = row.get(0)?;
        let v_from: i32 = row.get(1)?;
        let ch_to: i32 = row.get(2)?;
        let v_to: i32 = row.get(3)?;
        let raw_text: Option<String> = row.get(4)?;
        Ok((ch_from, v_from, ch_to, v_to, raw_text.unwrap_or_default()))
    })?;

    let mut entries = Vec::new();
    for row in rows {
        let (ch_from, v_from, ch_to, v_to, raw_text) = row?;
        let cleaned = clean_commentary_text(&raw_text);
        if cleaned.html_content.is_empty() {
            continue;
        }
        let range_label = format_commentary_range_label(book_number, ch_from, v_from, ch_to, v_to);
        entries.push(CommentaryEntry {
            module_id: module_id.to_string(),
            module_short_name: module_short_name.to_string(),
            range_label,
            html_content: cleaned.html_content,
        });
    }

    Ok(entries)
}

/// Consulta múltiples módulos de comentario instalados (CBA, EGW, etc.) para un versículo dado.
///
/// Resuelve las rutas relativas en `user_data.sqlite3` y abre cada `.commentaries.SQLite3`
/// exclusivamente en modo solo lectura (`SQLITE_OPEN_READ_ONLY | SQLITE_OPEN_NO_MUTEX`).
pub fn get_commentaries_for_verse(
    state: &AppState,
    module_ids: &[String],
    book_number: i32,
    chapter: i32,
    verse: i32,
) -> CoreResult<Vec<CommentaryEntry>> {
    if book_number <= 0 || chapter <= 0 || verse <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "Referencia de comentario inválida: book_number={book_number}, chapter={chapter}, verse={verse}"
        )));
    }

    if module_ids.is_empty() {
        return Ok(Vec::new());
    }

    let user_db = state.open_user_db()?;
    let mut seen = HashSet::with_capacity(module_ids.len());
    let mut results = Vec::new();

    for raw_id in module_ids {
        let module_id = raw_id.trim();
        if module_id.is_empty() || !seen.insert(module_id.to_string()) {
            continue;
        }

        let module = get_module_by_id(&user_db, module_id)?
            .ok_or_else(|| CoreError::ModuleNotFound(module_id.to_string()))?;

        if module.module_type != MyBibleModuleType::Commentary.as_str() {
            return Err(CoreError::InvalidModule(format!(
                "El módulo '{}' es de tipo '{}', no es un comentario",
                module.id, module.module_type
            )));
        }

        let full_path = resolve_module_path(state, &module)?;
        let entries = with_cached_mybible_conn(&full_path, |comm_conn| {
            read_commentaries_from_conn(
                comm_conn,
                &module.id,
                &module.short_name,
                book_number,
                chapter,
                verse,
            )
        })?;

        debug!(
            module_id = %module.id,
            book_number,
            chapter,
            verse,
            entry_count = entries.len(),
            "Comentarios recuperados para versículo"
        );
        results.extend(entries);
    }

    Ok(results)
}

/// Sanitiza y normaliza el HTML de un comentario MyBible para renderizado seguro en Flutter.
pub fn clean_commentary_html(raw: &str) -> String {
    clean_commentary_text(raw).html_content
}

/// Limpia un comentario MyBible generando `html_content` seguro (con enlaces `bible://ref/...`
/// y estructura HTML sanitizada) y `plain_text` limpio apto para indexado FTS5.
pub fn clean_commentary_text(raw: &str) -> CleanedCommentaryText {
    let mut plain = String::with_capacity(raw.len());
    let mut html = String::with_capacity(raw.len() + 64);
    let mut open_tags: Vec<&'static str> = Vec::new();
    let mut just_skipped_hidden = false;

    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'<' {
            let next_byte = bytes.get(i + 1).copied();
            let looks_like_tag =
                next_byte.is_some_and(|b| b.is_ascii_alphabetic() || b == b'/' || b == b'!');

            if looks_like_tag {
                if let Some(close_rel) = raw[i + 1..].find('>') {
                    let close_idx = i + 1 + close_rel;
                    let tag_inner = raw[i + 1..close_idx].trim();
                    let next_pos = close_idx + 1;

                    // Comentarios HTML <!-- ... -->
                    if tag_inner.starts_with("!--") {
                        if let Some(end_comment) = raw[i + 4..].find("-->") {
                            i = i + 4 + end_comment + 3;
                        } else {
                            i = len;
                        }
                        continue;
                    }

                    let (tag_name, is_closing, is_self_closing, attrs) =
                        parse_tag_header(tag_inner);

                    if !is_closing {
                        match tag_name.as_str() {
                            "s" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "s");
                                let code = decode_html_entities(content.trim());
                                if !code.is_empty() {
                                    let esc = escape_html(&code);
                                    html.push_str(&format!(
                                        "<a class=\"strong\" href=\"strong://{esc}\">{esc}</a>"
                                    ));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "f" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "f");
                                let note = decode_html_entities(content.trim());
                                if !note.is_empty() {
                                    let esc = escape_html(&note);
                                    html.push_str(&format!(
                                        "<sup class=\"footnote\">{esc}</sup>"
                                    ));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "m" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "m");
                                let morph = decode_html_entities(content.trim());
                                if !morph.is_empty() {
                                    let esc = escape_html(&morph);
                                    html.push_str(&format!("<span class=\"morph\">{esc}</span>"));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "n" => {
                                let (content, after_end) =
                                    consume_until_closing_tag(raw, next_pos, "n");
                                let note = decode_html_entities(content.trim());
                                if !note.is_empty() {
                                    let esc = escape_html(&note);
                                    html.push_str(&format!("<span class=\"note\">{esc}</span>"));
                                }
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "script" | "style" | "iframe" | "object" | "embed" => {
                                let (_, after_end) =
                                    consume_until_closing_tag(raw, next_pos, &tag_name);
                                just_skipped_hidden = true;
                                i = after_end;
                                continue;
                            }
                            "pb" | "br" => {
                                html.push_str("<br/>");
                                push_plain_space(&mut plain);
                                just_skipped_hidden = false;
                                i = next_pos;
                                continue;
                            }
                            "hr" => {
                                html.push_str("<hr/>");
                                push_plain_space(&mut plain);
                                just_skipped_hidden = false;
                                i = next_pos;
                                continue;
                            }
                            "j" => {
                                if !is_self_closing {
                                    html.push_str("<span class=\"jesus\">");
                                    open_tags.push("span");
                                }
                                i = next_pos;
                                continue;
                            }
                            "h" => {
                                if !is_self_closing {
                                    html.push_str("<span class=\"heading\">");
                                    open_tags.push("span");
                                }
                                i = next_pos;
                                continue;
                            }
                            "t" | "i" | "em" | "e" => {
                                if !is_self_closing {
                                    html.push_str("<em>");
                                    open_tags.push("em");
                                }
                                i = next_pos;
                                continue;
                            }
                            "b" | "strong" => {
                                if !is_self_closing {
                                    html.push_str("<strong>");
                                    open_tags.push("strong");
                                }
                                i = next_pos;
                                continue;
                            }
                            "a" => {
                                if !is_self_closing {
                                    if let Some(safe_href) =
                                        extract_href(attrs).and_then(|h| normalize_href(&h))
                                    {
                                        let esc_href = escape_html(&safe_href);
                                        html.push_str(&format!("<a href=\"{esc_href}\">"));
                                        open_tags.push("a");
                                    }
                                }
                                i = next_pos;
                                continue;
                            }
                            other => {
                                if let Some((canonical_tag, is_block)) =
                                    map_allowed_commentary_tag(other)
                                {
                                    if is_block {
                                        push_plain_space(&mut plain);
                                    }
                                    if !is_self_closing {
                                        html.push('<');
                                        html.push_str(canonical_tag);
                                        html.push('>');
                                        open_tags.push(canonical_tag);
                                    }
                                }
                                i = next_pos;
                                continue;
                            }
                        }
                    } else {
                        let target = match tag_name.as_str() {
                            "j" | "h" => Some(("span", false)),
                            "t" | "i" | "em" | "e" => Some(("em", false)),
                            "b" | "strong" => Some(("strong", false)),
                            "a" => Some(("a", false)),
                            other => map_allowed_commentary_tag(other),
                        };
                        if let Some((canonical_tag, is_block)) = target {
                            if is_block {
                                push_plain_space(&mut plain);
                            }
                            close_matching_tag(&mut open_tags, canonical_tag, &mut html);
                        }
                        i = next_pos;
                        continue;
                    }
                }
            }
        }

        // Segmento de texto literal hasta el próximo '<' (o fin de cadena).
        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        let chunk = &raw[start..i];
        let decoded = decode_html_entities(chunk);
        let inside_anchor = open_tags.contains(&"a");
        render_text_chunk(
            &decoded,
            inside_anchor,
            &mut plain,
            &mut html,
            &mut just_skipped_hidden,
        );
    }

    while let Some(tag) = open_tags.pop() {
        html.push_str("</");
        html.push_str(tag);
        html.push('>');
    }

    CleanedCommentaryText {
        plain_text: plain.trim().to_string(),
        html_content: html.trim().to_string(),
    }
}

/// Mapea etiquetas HTML permitidas en comentarios a `(nombre_canonico, es_bloque)`.
fn map_allowed_commentary_tag(tag: &str) -> Option<(&'static str, bool)> {
    match tag {
        "p" => Some(("p", true)),
        "div" => Some(("div", true)),
        "blockquote" => Some(("blockquote", true)),
        "ul" => Some(("ul", true)),
        "ol" => Some(("ol", true)),
        "li" => Some(("li", true)),
        "h1" => Some(("h1", true)),
        "h2" => Some(("h2", true)),
        "h3" => Some(("h3", true)),
        "h4" => Some(("h4", true)),
        "h5" => Some(("h5", true)),
        "h6" => Some(("h6", true)),
        "table" => Some(("table", true)),
        "thead" => Some(("thead", true)),
        "tbody" => Some(("tbody", true)),
        "tr" => Some(("tr", true)),
        "th" => Some(("th", true)),
        "td" => Some(("td", true)),
        "u" => Some(("u", false)),
        "sup" => Some(("sup", false)),
        "sub" => Some(("sub", false)),
        "span" => Some(("span", false)),
        _ => None,
    }
}

/// Renderiza un fragmento de texto decodificado a `plain` y `html`, convirtiendo referencias
/// MyBible sueltas (ej. `B:490 3:16`, `B:490 3:16-18`) en enlaces `<a href="bible://ref/...">`
/// cuando no se está ya dentro de una etiqueta `<a>`.
fn render_text_chunk(
    decoded: &str,
    inside_anchor: bool,
    plain: &mut String,
    html: &mut String,
    just_skipped_hidden: &mut bool,
) {
    if inside_anchor || (!decoded.contains("B:") && !decoded.contains("b:")) {
        append_plain_chunk(plain, decoded, just_skipped_hidden);
        html.push_str(&escape_html(decoded));
        return;
    }

    let mut literal_start = 0;
    let mut pos = 0;
    let len = decoded.len();

    while pos < len {
        let rest = &decoded[pos..];
        let starts_b_ref = rest.starts_with("B:") || rest.starts_with("b:");
        let prev_boundary = pos == 0
            || decoded[..pos]
                .chars()
                .next_back()
                .is_none_or(|c| !c.is_alphanumeric());

        if starts_b_ref && prev_boundary {
            if let Some((consumed, href, label)) = try_parse_inline_mybible_ref(rest) {
                if pos > literal_start {
                    let prefix = &decoded[literal_start..pos];
                    append_plain_chunk(plain, prefix, just_skipped_hidden);
                    html.push_str(&escape_html(prefix));
                }

                let esc_href = escape_html(&href);
                let esc_label = escape_html(&label);
                html.push_str(&format!("<a href=\"{esc_href}\">{esc_label}</a>"));
                append_plain_chunk(plain, &label, just_skipped_hidden);

                pos += consumed;
                literal_start = pos;
                continue;
            }
        }

        if let Some(ch) = rest.chars().next() {
            pos += ch.len_utf8();
        } else {
            break;
        }
    }

    if literal_start < len {
        let tail = &decoded[literal_start..];
        append_plain_chunk(plain, tail, just_skipped_hidden);
        html.push_str(&escape_html(tail));
    }
}

/// Intenta parsear al inicio de `input` una referencia suelta MyBible (`B:490 3:16`,
/// `B:490 3:16-18`, `B:490 3`). Retorna `(bytes_consumidos, href_normalizado, etiqueta_es)`.
fn try_parse_inline_mybible_ref(input: &str) -> Option<(usize, String, String)> {
    let after_prefix = input
        .strip_prefix("B:")
        .or_else(|| input.strip_prefix("b:"))?;
    let mut idx = 2usize;

    let (book_num, book_digits) = read_ascii_u32(after_prefix)?;
    idx += book_digits;
    let book_i32 = i32::try_from(book_num).ok()?;
    let canonical = book_by_number(book_i32)?;

    let rest = &input[idx..];
    let sep_len = if let Some(after_colon) = rest.strip_prefix(':') {
        if after_colon.as_bytes().first().is_some_and(u8::is_ascii_digit) {
            1
        } else {
            return None;
        }
    } else {
        let spaces = rest.bytes().take_while(|&b| b == b' ').count();
        if spaces == 0 {
            return None;
        }
        spaces
    };
    idx += sep_len;

    let (chapter_u32, ch_digits) = read_ascii_u32(&input[idx..])?;
    if chapter_u32 == 0 {
        return None;
    }
    let chapter = i32::try_from(chapter_u32).ok()?;
    idx += ch_digits;

    let mut verse_start: Option<i32> = None;
    let mut verse_end: Option<i32> = None;

    if let Some(after_colon) = input[idx..].strip_prefix(':') {
        if let Some((vs_u32, vs_digits)) = read_ascii_u32(after_colon) {
            if vs_u32 > 0 {
                let vs = i32::try_from(vs_u32).ok()?;
                verse_start = Some(vs);
                idx += 1 + vs_digits;

                // Rango opcional "-18" o "–18".
                let after_vs = &input[idx..];
                let dash_len = if after_vs.starts_with('-') {
                    Some(1)
                } else if after_vs.starts_with('\u{2013}') {
                    Some('\u{2013}'.len_utf8())
                } else {
                    None
                };

                if let Some(dlen) = dash_len {
                    if let Some((ve_u32, ve_digits)) = read_ascii_u32(&after_vs[dlen..]) {
                        if ve_u32 > 0 {
                            let ve = i32::try_from(ve_u32).ok()?;
                            verse_end = Some(ve);
                            idx += dlen + ve_digits;
                        }
                    }
                }
            }
        }
    }

    // No cortar en medio de una palabra o número (ej. "B:490 3:16abc").
    if input[idx..]
        .chars()
        .next()
        .is_some_and(char::is_alphanumeric)
    {
        return None;
    }

    let (href, label) = match (verse_start, verse_end) {
        (Some(vs), Some(ve)) if ve > vs => (
            format!("bible://ref/{book_i32}/{chapter}/{vs}"),
            format!("{} {chapter}:{vs}-{ve}", canonical.canonical_name),
        ),
        (Some(vs), _) => (
            format!("bible://ref/{book_i32}/{chapter}/{vs}"),
            format!("{} {chapter}:{vs}", canonical.canonical_name),
        ),
        (None, _) => (
            format!("bible://ref/{book_i32}/{chapter}"),
            format!("{} {chapter}", canonical.canonical_name),
        ),
    };

    Some((idx, href, label))
}

fn read_ascii_u32(s: &str) -> Option<(u32, usize)> {
    let digits_len = s.bytes().take_while(u8::is_ascii_digit).count();
    if digits_len == 0 || digits_len > 6 {
        return None;
    }
    let val = s[..digits_len].parse::<u32>().ok()?;
    Some((val, digits_len))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::import_module;
    use std::path::Path;
    use tempfile::tempdir;

    fn create_in_memory_commentary_db() -> Connection {
        let conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(
            r#"
            CREATE TABLE commentaries (
                book_number INTEGER,
                chapter_number_from INTEGER,
                verse_number_from INTEGER,
                chapter_number_to INTEGER,
                verse_number_to INTEGER,
                marker TEXT,
                text TEXT
            );
            "#,
        )
        .unwrap();
        conn
    }

    fn create_commentary_file(path: &Path, short_name: &str, description: &str, rows_sql: &str) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(&format!(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info (name, value) VALUES
                ('description', '{description}'),
                ('short_name', '{short_name}'),
                ('language', 'es');
            CREATE TABLE commentaries (
                book_number INTEGER,
                chapter_number_from INTEGER,
                verse_number_from INTEGER,
                chapter_number_to INTEGER,
                verse_number_to INTEGER,
                marker TEXT,
                text TEXT
            );
            {rows_sql}
            "#
        ))
        .unwrap();
    }

    #[test]
    fn matches_exact_verse_ranges_with_null_and_zero_and_chapter_level() {
        let conn = create_in_memory_commentary_db();
        conn.execute_batch(
            r#"
            INSERT INTO commentaries VALUES
                -- Introducción de libro (no debe aparecer en versículos)
                (500, 0, 0, 0, 0, '', '<p>Introducción a Juan</p>'),
                -- Comentario de capítulo completo (verse_from = 0, *_to = NULL)
                (500, 3, 0, NULL, NULL, '', '<p>Panorama general de Juan 3</p>'),
                -- Rango amplio con chapter_to = 0 y verse_to = 21
                (500, 3, 14, 0, 21, '', '<p>Perícopa 3:14-21</p>'),
                -- Rango estrecho con chapter_to = NULL y verse_to = 18
                (500, 3, 16, NULL, 18, '', '<p>Rango 3:16-18</p>'),
                -- Versículo exacto con *_to = 0
                (500, 3, 16, 0, 0, '', '<p>Nota exacta 3:16 (zeros)</p>'),
                -- Versículo exacto con *_to = NULL
                (500, 3, 16, NULL, NULL, '', '<p>Nota exacta 3:16 (nulls)</p>'),
                -- Rango entre capítulos: Juan 3:35-4:3
                (500, 3, 35, 4, 3, '', '<p>Transición 3:35-4:3</p>'),
                -- Comentario no coincidente
                (500, 3, 19, 3, 20, '', '<p>Solo 3:19-20</p>');
            "#,
        )
        .unwrap();

        let entries = read_commentaries_from_conn(&conn, "cba_es", "CBA", 500, 3, 16).unwrap();
        assert_eq!(entries.len(), 5);
        // Orden esperado: exactos -> rango más estrecho -> rango más amplio -> capítulo completo.
        assert_eq!(entries[0].range_label, "Juan 3:16");
        assert!(entries[0].html_content.contains("Nota exacta 3:16 (zeros)"));
        assert_eq!(entries[1].range_label, "Juan 3:16");
        assert!(entries[1].html_content.contains("Nota exacta 3:16 (nulls)"));
        assert_eq!(entries[2].range_label, "Juan 3:16-18");
        assert_eq!(entries[3].range_label, "Juan 3:14-21");
        assert_eq!(entries[4].range_label, "Juan 3");

        // Verificar versículo intermedio dentro del rango 3:16-18 (sin nota exacta).
        let entries_v17 = read_commentaries_from_conn(&conn, "cba_es", "CBA", 500, 3, 17).unwrap();
        let labels_v17: Vec<&str> = entries_v17.iter().map(|e| e.range_label.as_str()).collect();
        assert_eq!(labels_v17, vec!["Juan 3:16-18", "Juan 3:14-21", "Juan 3"]);

        // Verificar rango entre capítulos (Juan 3:36 y Juan 4:2).
        let entries_3_36 = read_commentaries_from_conn(&conn, "cba_es", "CBA", 500, 3, 36).unwrap();
        assert!(entries_3_36.iter().any(|e| e.range_label == "Juan 3:35-4:3"));

        let entries_4_2 = read_commentaries_from_conn(&conn, "cba_es", "CBA", 500, 4, 2).unwrap();
        assert_eq!(entries_4_2.len(), 1);
        assert_eq!(entries_4_2[0].range_label, "Juan 3:35-4:3");

        // Fuera del rango entre capítulos (Juan 4:4).
        let entries_4_4 = read_commentaries_from_conn(&conn, "cba_es", "CBA", 500, 4, 4).unwrap();
        assert!(entries_4_4.is_empty());
    }

    #[test]
    fn normalizes_mybible_links_and_sanitizes_commentary_html() {
        assert_eq!(
            normalize_mybible_ref_href("B:490 3:16").as_deref(),
            Some("bible://ref/490/3/16")
        );
        assert_eq!(
            normalize_mybible_ref_href("B:490 3:16-18").as_deref(),
            Some("bible://ref/490/3/16")
        );
        assert_eq!(
            normalize_mybible_ref_href("b:500:3:16").as_deref(),
            Some("bible://ref/500/3/16")
        );
        assert_eq!(
            normalize_mybible_ref_href("B:490 3").as_deref(),
            Some("bible://ref/490/3")
        );

        let raw = r#"
            <p onclick="evil()">Ver <a href="B:490 3:16" onclick="x()">Luc 3:16</a> y
            <a href='B:490 3:16-18'>Luc 3:16-18</a>. También B:500 3:16 y B:500 3:16-18.<pb/>
            <J>Palabras de Jesús</J> <t>énfasis</t> <S>G25</S><f>[1]</f>
            <script>alert('xss')</script>
            <a href="javascript:alert(1)">malicioso</a></p>
        "#;

        let cleaned = clean_commentary_text(raw);
        assert!(cleaned
            .html_content
            .contains("<a href=\"bible://ref/490/3/16\">Luc 3:16</a>"));
        assert!(cleaned
            .html_content
            .contains("<a href=\"bible://ref/490/3/16\">Luc 3:16-18</a>"));
        assert!(cleaned
            .html_content
            .contains("<a href=\"bible://ref/500/3/16\">Juan 3:16</a>"));
        assert!(cleaned
            .html_content
            .contains("<a href=\"bible://ref/500/3/16\">Juan 3:16-18</a>"));
        assert!(cleaned
            .html_content
            .contains("<span class=\"jesus\">Palabras de Jesús</span>"));
        assert!(cleaned.html_content.contains("<em>énfasis</em>"));
        assert!(cleaned
            .html_content
            .contains("<a class=\"strong\" href=\"strong://G25\">G25</a>"));
        assert!(cleaned
            .html_content
            .contains("<sup class=\"footnote\">[1]</sup>"));
        assert!(!cleaned.html_content.contains("onclick"));
        assert!(!cleaned.html_content.contains("<script"));
        assert!(!cleaned.html_content.contains("javascript:"));
        assert!(cleaned.html_content.contains("malicioso"));

        // Plain text limpio sin códigos Strong ni notas al pie ni scripts.
        assert!(cleaned.plain_text.contains("Palabras de Jesús"));
        assert!(cleaned.plain_text.contains("Juan 3:16-18"));
        assert!(!cleaned.plain_text.contains("G25"));
        assert!(!cleaned.plain_text.contains("alert"));
    }

    #[test]
    fn get_commentaries_for_verse_queries_multiple_modules_in_order() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let cba_src = root.path().join("CBA.commentaries.SQLite3");
        create_commentary_file(
            &cba_src,
            "CBA",
            "Comentario Bíblico Adventista",
            r#"
            INSERT INTO commentaries VALUES
                (500, 3, 16, 0, 0, '', '<p>CBA: Amor redentor en <a href="B:490 3:16">Luc 3:16</a>.</p>'),
                (500, 3, 14, 0, 18, '', '<p>CBA: Contexto 3:14-18.</p>');
            "#,
        );

        let egw_src = root.path().join("EGW.commentaries.SQLite3");
        create_commentary_file(
            &egw_src,
            "EGW",
            "Comentarios de Elena G. de White",
            r#"
            INSERT INTO commentaries VALUES
                (500, 3, 16, NULL, NULL, '', '<p>EGW: El don del cielo {DTG 143.1}.</p>');
            "#,
        );

        let cba = import_module(&state, &cba_src, "commentary").unwrap();
        let egw = import_module(&state, &egw_src, "commentary").unwrap();

        let entries = get_commentaries_for_verse(
            &state,
            &[cba.id.clone(), egw.id.clone(), cba.id.clone()],
            500,
            3,
            16,
        )
        .unwrap();

        assert_eq!(entries.len(), 3);
        assert_eq!(entries[0].module_id, cba.id);
        assert_eq!(entries[0].module_short_name, "CBA");
        assert_eq!(entries[0].range_label, "Juan 3:16");
        assert!(entries[0]
            .html_content
            .contains("<a href=\"bible://ref/490/3/16\">Luc 3:16</a>"));

        assert_eq!(entries[1].module_id, cba.id);
        assert_eq!(entries[1].range_label, "Juan 3:14-18");

        assert_eq!(entries[2].module_id, egw.id);
        assert_eq!(entries[2].module_short_name, "EGW");
        assert_eq!(entries[2].range_label, "Juan 3:16");
        assert!(entries[2].html_content.contains("{DTG 143.1}"));

        // Lista vacía devuelve vacío sin error.
        let empty = get_commentaries_for_verse(&state, &[], 500, 3, 16).unwrap();
        assert!(empty.is_empty());

        // Módulo inexistente devuelve ModuleNotFound.
        assert!(matches!(
            get_commentaries_for_verse(&state, &["no_existe".to_string()], 500, 3, 16),
            Err(CoreError::ModuleNotFound(_))
        ));

        // Referencia inválida devuelve InvalidReference.
        assert!(matches!(
            get_commentaries_for_verse(&state, &[cba.id], 500, 3, 0),
            Err(CoreError::InvalidReference(_))
        ));
    }
}
