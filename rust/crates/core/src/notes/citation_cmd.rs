use rusqlite::params;
use serde::{Deserialize, Serialize};
use tracing::debug;

use crate::error::{CoreError, CoreResult};
use crate::modules::mybible::{decode_html_entities, extract_href, parse_tag_header};
use crate::modules::{get_chapter, get_commentaries_for_verse, list_modules};
use crate::parser::{parse_reference, ParsedReference};
use crate::state::AppState;
use crate::storage::ModuleSummary;

/// Resultado estructurado de resolver un comando slash en el editor Markdown (`/jn 3:16`, `/cba dn 8:14`, `/egw dn 8:14`).
///
/// Alineado con `CitationResolutionDto` en `docs/specs/ffi_contracts.md`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CitationResolution {
    pub header_label: String,
    pub content_markdown: String,
    pub source_uri: String,
}

#[derive(Debug, Clone)]
struct CommentaryModuleCandidate {
    id: String,
    short_name: String,
    title: String,
    author: Option<String>,
}

/// Resuelve un comando slash bíblico o de comentario para insertarlo como cita Markdown.
///
/// Formatos soportados:
/// - `/jn 3:16`, `/jn 3:16-18`, `/1 cor 13:4-7` (usa `default_bible_id`, o la primera Biblia instalada si está vacío)
/// - `/<id_o_short_name_biblia> jn 3:16` (ej. `/rv1909 jn 3:16`)
/// - `/cba dn 8:14` (resuelve comentario CBA instalado en blockquote Markdown)
/// - `/egw dn 8:14` (resuelve comentario EGW instalado en blockquote Markdown)
pub fn resolve_citation_command(
    state: &AppState,
    command: &str,
    default_bible_id: &str,
) -> CoreResult<CitationResolution> {
    let trimmed = command.trim();
    let body = trimmed.strip_prefix('/').unwrap_or(trimmed).trim();
    if body.is_empty() {
        return Err(CoreError::InvalidInput(
            "El comando de cita no puede estar vacío (ej. '/jn 3:16', '/cba dn 8:14')".to_string(),
        ));
    }

    let (first_token, rest) = split_first_token(body);
    let first_lower = first_token.to_ascii_lowercase();

    // 1. Comandos de comentario dedicados: /cba <ref> y /egw <ref>.
    if first_lower == "cba" {
        return resolve_commentary_command(state, CommentaryKind::Cba, rest);
    }
    if first_lower == "egw" {
        return resolve_commentary_command(state, CommentaryKind::Egw, rest);
    }

    // 2. Comando bíblico con versión explícita: /<id_o_short_name_biblia> <ref> (ej. /rv1909 jn 3:16).
    let installed_bibles = list_modules(state, Some("bible"))?;
    if !rest.is_empty() {
        if let Some(explicit_bible) = find_bible_module(&installed_bibles, first_token) {
            let parsed = parse_reference(rest)?;
            return build_bible_resolution(state, explicit_bible, &parsed);
        }
    }

    // 3. Comando bíblico directo: /jn 3:16, /jn 3:16-18, /1 cor 13:4-7.
    let parsed = match parse_reference(body) {
        Ok(parsed_ref) => parsed_ref,
        Err(full_err) => {
            // Si el resto sí es una referencia válida, el primer token pretendía ser un módulo inexistente.
            if !rest.is_empty() && parse_reference(rest).is_ok() {
                return Err(CoreError::ModuleNotFound(first_token.to_string()));
            }
            return Err(full_err);
        }
    };

    let bible = select_default_bible(&installed_bibles, default_bible_id)?;
    build_bible_resolution(state, bible, &parsed)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum CommentaryKind {
    Cba,
    Egw,
}

impl CommentaryKind {
    const fn label(&self) -> &'static str {
        match self {
            Self::Cba => "CBA",
            Self::Egw => "EGW",
        }
    }

    const fn key(&self) -> &'static str {
        match self {
            Self::Cba => "cba",
            Self::Egw => "egw",
        }
    }
}

fn resolve_commentary_command(
    state: &AppState,
    kind: CommentaryKind,
    ref_input: &str,
) -> CoreResult<CitationResolution> {
    if ref_input.trim().is_empty() {
        return Err(CoreError::InvalidReference(format!(
            "Falta la referencia bíblica después de '/{}' (ej. '/{} dn 8:14')",
            kind.key(),
            kind.key()
        )));
    }

    let parsed = parse_reference(ref_input)?;
    let target_verse = parsed.verse_start.unwrap_or(1);
    let source_uri = format!(
        "bible://ref/{}/{}/{}",
        parsed.book_number, parsed.chapter, target_verse
    );

    let matched_modules = find_commentary_modules_by_kind(state, kind)?;
    if matched_modules.is_empty() {
        return Err(CoreError::ModuleNotFound(kind.key().to_string()));
    }

    let module_ids: Vec<String> = matched_modules.iter().map(|m| m.id.clone()).collect();
    let entries = get_commentaries_for_verse(
        state,
        &module_ids,
        parsed.book_number,
        parsed.chapter,
        target_verse,
    )?;

    if entries.is_empty() {
        return Err(CoreError::InvalidReference(format!(
            "No se encontró comentario {} para {}",
            kind.label(),
            parsed.normalized_label
        )));
    }

    let primary_short = entries
        .first()
        .map(|e| e.module_short_name.as_str())
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| kind.label());

    let header_label = format!("{} ({})", parsed.normalized_label, primary_short);

    let mut sections: Vec<String> = Vec::with_capacity(entries.len());
    for entry in &entries {
        let md_body = commentary_html_to_markdown(&entry.html_content);
        if !md_body.is_empty() {
            sections.push(md_body);
        }
    }

    if sections.is_empty() {
        return Err(CoreError::InvalidReference(format!(
            "El comentario {} para {} no contiene texto legible",
            kind.label(),
            parsed.normalized_label
        )));
    }

    let joined_body = sections.join("\n\n");
    let content_markdown = format_markdown_blockquote(&header_label, &source_uri, &joined_body);

    debug!(
        command_kind = kind.key(),
        header_label = %header_label,
        source_uri = %source_uri,
        entries = entries.len(),
        "Comando de comentario resuelto"
    );

    Ok(CitationResolution {
        header_label,
        content_markdown,
        source_uri,
    })
}

fn build_bible_resolution(
    state: &AppState,
    bible: &ModuleSummary,
    parsed: &ParsedReference,
) -> CoreResult<CitationResolution> {
    let chapter_verses = get_chapter(state, &bible.id, parsed.book_number, parsed.chapter)?;

    let selected: Vec<_> = match (parsed.verse_start, parsed.verse_end) {
        (Some(vs), Some(ve)) => chapter_verses
            .into_iter()
            .filter(|v| v.verse >= vs && v.verse <= ve)
            .collect(),
        (Some(vs), None) => chapter_verses
            .into_iter()
            .filter(|v| v.verse == vs)
            .collect(),
        (None, _) => chapter_verses,
    };

    if selected.is_empty() {
        return Err(CoreError::InvalidReference(format!(
            "No se encontraron versículos para {} en {}",
            parsed.normalized_label, bible.short_name
        )));
    }

    let anchor_verse = parsed
        .verse_start
        .unwrap_or_else(|| selected.first().map(|v| v.verse).unwrap_or(1));
    let source_uri = format!(
        "bible://ref/{}/{}/{}",
        parsed.book_number, parsed.chapter, anchor_verse
    );
    let header_label = format!("{} ({})", parsed.normalized_label, bible.short_name);

    let body = if selected.len() == 1 {
        selected[0].plain_text.trim().to_string()
    } else {
        selected
            .iter()
            .map(|v| format!("**{}** {}", v.verse, v.plain_text.trim()))
            .collect::<Vec<_>>()
            .join("\n")
    };

    let content_markdown = format_markdown_blockquote(&header_label, &source_uri, &body);

    debug!(
        bible_id = %bible.id,
        header_label = %header_label,
        source_uri = %source_uri,
        verse_count = selected.len(),
        "Comando bíblico resuelto"
    );

    Ok(CitationResolution {
        header_label,
        content_markdown,
        source_uri,
    })
}

fn select_default_bible<'a>(
    bibles: &'a [ModuleSummary],
    default_bible_id: &str,
) -> CoreResult<&'a ModuleSummary> {
    let requested = default_bible_id.trim();
    if !requested.is_empty() {
        return find_bible_module(bibles, requested)
            .ok_or_else(|| CoreError::ModuleNotFound(requested.to_string()));
    }

    bibles
        .first()
        .ok_or_else(|| CoreError::ModuleNotFound("ninguna Biblia instalada".to_string()))
}

fn find_bible_module<'a>(bibles: &'a [ModuleSummary], token: &str) -> Option<&'a ModuleSummary> {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return None;
    }

    if let Some(exact) = bibles
        .iter()
        .find(|m| m.id.eq_ignore_ascii_case(trimmed) || m.short_name.eq_ignore_ascii_case(trimmed))
    {
        return Some(exact);
    }

    let compact_needle = compact_alnum_ascii(trimmed);
    if compact_needle.is_empty() {
        return None;
    }

    bibles.iter().find(|m| {
        compact_alnum_ascii(&m.id) == compact_needle
            || compact_alnum_ascii(&m.short_name) == compact_needle
    })
}

fn find_commentary_modules_by_kind(
    state: &AppState,
    kind: CommentaryKind,
) -> CoreResult<Vec<CommentaryModuleCandidate>> {
    let conn = state.open_user_db()?;
    let mut stmt = conn.prepare(
        r#"
        SELECT id, short_name, title, author
        FROM modules
        WHERE module_type = 'commentary'
        ORDER BY short_name COLLATE NOCASE ASC, id ASC
        "#,
    )?;

    let rows = stmt.query_map(params![], |row| {
        Ok(CommentaryModuleCandidate {
            id: row.get(0)?,
            short_name: row.get(1)?,
            title: row.get(2)?,
            author: row.get(3)?,
        })
    })?;

    let mut scored: Vec<(u8, CommentaryModuleCandidate)> = Vec::new();
    for row in rows {
        let candidate = row?;
        let score = score_commentary_candidate(&candidate, kind);
        if score > 0 {
            scored.push((score, candidate));
        }
    }

    scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.id.cmp(&b.1.id)));
    Ok(scored.into_iter().map(|(_, c)| c).collect())
}

fn score_commentary_candidate(candidate: &CommentaryModuleCandidate, kind: CommentaryKind) -> u8 {
    let id = fold_ascii(&candidate.id);
    let short = fold_ascii(&candidate.short_name);
    let title = fold_ascii(&candidate.title);
    let author = candidate.author.as_deref().map(fold_ascii).unwrap_or_default();

    let is_egw_named = id == "egw"
        || short == "egw"
        || id.starts_with("egw_")
        || id.starts_with("egw-")
        || short.starts_with("egw");

    match kind {
        CommentaryKind::Cba => {
            if is_egw_named {
                return 0;
            }
            if id == "cba" || short == "cba" {
                3
            } else if id.starts_with("cba") || short.starts_with("cba") {
                2
            } else if title.contains("comentario biblico adventista")
                || title.contains("cba")
                || title.contains("sdabc")
            {
                1
            } else {
                0
            }
        }
        CommentaryKind::Egw => {
            if id == "egw" || short == "egw" {
                3
            } else if id.starts_with("egw") || short.starts_with("egw") {
                2
            } else if title.contains("egw")
                || title.contains("white")
                || title.contains("elena")
                || title.contains("ellen")
                || author.contains("white")
                || author.contains("elena")
                || author.contains("ellen")
            {
                1
            } else {
                0
            }
        }
    }
}

fn split_first_token(input: &str) -> (&str, &str) {
    let trimmed = input.trim();
    match trimmed.find(char::is_whitespace) {
        Some(idx) => (&trimmed[..idx], trimmed[idx..].trim()),
        None => (trimmed, ""),
    }
}

fn compact_alnum_ascii(s: &str) -> String {
    s.chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect()
}

fn fold_ascii(s: &str) -> String {
    s.chars()
        .map(|ch| match ch {
            'á' | 'à' | 'ä' | 'â' | 'Á' | 'À' | 'Ä' | 'Â' => 'a',
            'é' | 'è' | 'ë' | 'ê' | 'É' | 'È' | 'Ë' | 'Ê' => 'e',
            'í' | 'ì' | 'ï' | 'î' | 'Í' | 'Ì' | 'Ï' | 'Î' => 'i',
            'ó' | 'ò' | 'ö' | 'ô' | 'Ó' | 'Ò' | 'Ö' | 'Ô' => 'o',
            'ú' | 'ù' | 'ü' | 'û' | 'Ú' | 'Ù' | 'Ü' | 'Û' => 'u',
            'ñ' | 'Ñ' => 'n',
            other => other.to_ascii_lowercase(),
        })
        .collect()
}

fn format_markdown_blockquote(header_label: &str, source_uri: &str, body: &str) -> String {
    let mut lines = Vec::new();
    let header_markdown = if source_uri.trim().is_empty() {
        format!("> **{header_label}**")
    } else {
        format!("> **[{header_label}]({source_uri})**")
    };
    lines.push(header_markdown);

    for line in body.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            if lines.last().map(String::as_str) != Some(">") {
                lines.push(">".to_string());
            }
        } else {
            lines.push(format!("> {trimmed}"));
        }
    }

    while lines.last().map(String::as_str) == Some(">") {
        lines.pop();
    }

    lines.join("\n")
}

/// Convierte HTML sanitizado de comentario MyBible en Markdown limpio apto para blockquote.
fn commentary_html_to_markdown(html: &str) -> String {
    let mut out = String::with_capacity(html.len());
    let mut open_href: Option<String> = None;

    let bytes = html.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'<' {
            if let Some(close_rel) = html[i + 1..].find('>') {
                let close_idx = i + 1 + close_rel;
                let tag_inner = html[i + 1..close_idx].trim();
                let (tag_name, is_closing, is_self_closing, attrs) = parse_tag_header(tag_inner);

                match tag_name.as_str() {
                    "br" => out.push('\n'),
                    "p" | "div" | "blockquote" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
                        if !out.is_empty() && !out.ends_with("\n\n") {
                            if out.ends_with('\n') {
                                out.push('\n');
                            } else {
                                out.push_str("\n\n");
                            }
                        }
                    }
                    "li" => {
                        if !is_closing {
                            if !out.is_empty() && !out.ends_with('\n') {
                                out.push('\n');
                            }
                            out.push_str("- ");
                        } else if !out.ends_with('\n') {
                            out.push('\n');
                        }
                    }
                    "strong" | "b" => {
                        if !is_self_closing {
                            out.push_str("**");
                        }
                    }
                    "em" | "i" => {
                        if !is_self_closing {
                            out.push('*');
                        }
                    }
                    "a" => {
                        if !is_closing && !is_self_closing {
                            if let Some(href) = extract_href(attrs) {
                                open_href = Some(href);
                                out.push('[');
                            }
                        } else if is_closing {
                            if let Some(href) = open_href.take() {
                                out.push_str("](");
                                out.push_str(&href);
                                out.push(')');
                            }
                        }
                    }
                    "hr" => {
                        out.push_str("\n\n---\n\n");
                    }
                    _ => {}
                }

                i = close_idx + 1;
                continue;
            }
        }

        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        let decoded = decode_html_entities(&html[start..i]);
        out.push_str(&decoded);
    }

    if let Some(href) = open_href.take() {
        out.push_str("](");
        out.push_str(&href);
        out.push(')');
    }

    normalize_markdown_paragraphs(&out)
}

fn normalize_markdown_paragraphs(raw: &str) -> String {
    let mut normalized_lines: Vec<String> = Vec::new();
    let mut prev_blank = true;

    for line in raw.lines() {
        let collapsed = collapse_inline_spaces(line);
        if collapsed.is_empty() {
            if !prev_blank {
                normalized_lines.push(String::new());
                prev_blank = true;
            }
        } else {
            normalized_lines.push(collapsed);
            prev_blank = false;
        }
    }

    while normalized_lines.last().is_some_and(String::is_empty) {
        normalized_lines.pop();
    }

    normalized_lines.join("\n")
}

fn collapse_inline_spaces(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let mut pending_space = false;
    for ch in line.chars() {
        if ch.is_whitespace() {
            if !out.is_empty() {
                pending_space = true;
            }
        } else {
            if pending_space {
                out.push(' ');
                pending_space = false;
            }
            out.push(ch);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::modules::import_module;
    use rusqlite::Connection;
    use std::path::Path;
    use tempfile::tempdir;

    fn create_bible_fixture(path: &Path, short_name: &str, description: &str) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(&format!(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info VALUES
                ('description', '{description}'),
                ('short_name', '{short_name}'),
                ('language', 'es');
            CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);
            INSERT INTO verses VALUES
                (500, 3, 16, 'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.'),
                (500, 3, 17, 'Porque no envió Dios a su Hijo al mundo para condenar al mundo.'),
                (500, 3, 18, 'El que en él cree, no es condenado.'),
                (530, 13, 4, 'La caridad es sufrida, es benigna.'),
                (530, 13, 5, 'No es injuriosa, no busca lo suyo.'),
                (530, 13, 6, 'No se huelga de la injusticia, mas se huelga de la verdad.'),
                (530, 13, 7, 'Todo lo sufre, todo lo cree, todo lo espera, todo lo soporta.');
            "#
        ))
        .unwrap();
    }

    fn create_commentary_fixture(
        path: &Path,
        short_name: &str,
        description: &str,
        author: &str,
        rows_sql: &str,
    ) {
        let conn = Connection::open(path).unwrap();
        conn.execute_batch(&format!(
            r#"
            CREATE TABLE info (name TEXT, value TEXT);
            INSERT INTO info VALUES
                ('description', '{description}'),
                ('short_name', '{short_name}'),
                ('author', '{author}'),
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
    fn resolves_bible_single_range_numbered_explicit_version_cba_and_egw_commands() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        let rv_src = root.path().join("RV1909.SQLite3");
        create_bible_fixture(&rv_src, "RV1909", "Reina-Valera 1909");
        let rv = import_module(&state, &rv_src, "bible").unwrap();

        let nvi_src = root.path().join("NVI.SQLite3");
        create_bible_fixture(&nvi_src, "NVI", "Nueva Versión Internacional");
        let _nvi = import_module(&state, &nvi_src, "bible").unwrap();

        let cba_src = root.path().join("CBA.commentaries.SQLite3");
        create_commentary_fixture(
            &cba_src,
            "CBA",
            "Comentario Bíblico Adventista",
            "Asociación General",
            r#"
            INSERT INTO commentaries VALUES
                (340, 8, 14, 8, 14, '', '<p><strong>Hasta dos mil trescientas tardes y mañanas.</strong> Profecía del santuario (véase <a href="B:340 9:24">Dan 9:24</a>).</p>');
            "#,
        );
        let _cba = import_module(&state, &cba_src, "commentary").unwrap();

        let egw_src = root.path().join("EGW.commentaries.SQLite3");
        create_commentary_fixture(
            &egw_src,
            "EGW",
            "Comentarios de Elena G. de White",
            "Elena G. de White",
            r#"
            INSERT INTO commentaries VALUES
                (340, 8, 14, 8, 14, '', '<p>La purificación del santuario celestial es <em>solemne</em> {CS 423.1}.</p>');
            "#,
        );
        let _egw = import_module(&state, &egw_src, "commentary").unwrap();

        // 1. /jn 3:16 con default_bible_id = rv1909
        let jn_single = resolve_citation_command(&state, "/jn 3:16", &rv.id).unwrap();
        assert_eq!(jn_single.header_label, "Juan 3:16 (RV1909)");
        assert_eq!(jn_single.source_uri, "bible://ref/500/3/16");
        assert!(jn_single
            .content_markdown
            .starts_with("> **[Juan 3:16 (RV1909)](bible://ref/500/3/16)**"));
        assert!(jn_single.content_markdown.contains("amó Dios al mundo"));

        // 2. /jn 3:16-18 con default_bible_id vacío (usa primera Biblia instalada)
        let jn_range = resolve_citation_command(&state, "/jn 3:16-18", "").unwrap();
        assert_eq!(jn_range.source_uri, "bible://ref/500/3/16");
        assert!(jn_range.header_label.starts_with("Juan 3:16-18 ("));
        assert!(jn_range
            .content_markdown
            .starts_with(&format!("> **[{}](bible://ref/500/3/16)**", jn_range.header_label)));
        assert!(jn_range.content_markdown.contains("> **16**"));
        assert!(jn_range.content_markdown.contains("> **17**"));
        assert!(jn_range.content_markdown.contains("> **18**"));

        // 3. /1 cor 13:4-7
        let cor = resolve_citation_command(&state, "/1 cor 13:4-7", &rv.id).unwrap();
        assert_eq!(cor.header_label, "1 Corintios 13:4-7 (RV1909)");
        assert_eq!(cor.source_uri, "bible://ref/530/13/4");
        assert!(cor
            .content_markdown
            .starts_with("> **[1 Corintios 13:4-7 (RV1909)](bible://ref/530/13/4)**"));
        assert!(cor.content_markdown.contains("> **4** La caridad es sufrida"));
        assert!(cor.content_markdown.contains("> **7** Todo lo sufre"));

        // 4. /rv1909 jn 3:16 (versión explícita ignorando default_bible_id = nvi)
        let explicit = resolve_citation_command(&state, "/rv1909 jn 3:16", "nvi").unwrap();
        assert_eq!(explicit.header_label, "Juan 3:16 (RV1909)");
        assert_eq!(explicit.source_uri, "bible://ref/500/3/16");
        assert!(explicit
            .content_markdown
            .starts_with("> **[Juan 3:16 (RV1909)](bible://ref/500/3/16)**"));

        // 5. /cba dn 8:14
        let cba_res = resolve_citation_command(&state, "/cba dn 8:14", &rv.id).unwrap();
        assert_eq!(cba_res.header_label, "Daniel 8:14 (CBA)");
        assert_eq!(cba_res.source_uri, "bible://ref/340/8/14");
        assert!(cba_res
            .content_markdown
            .starts_with("> **[Daniel 8:14 (CBA)](bible://ref/340/8/14)**"));
        assert!(cba_res
            .content_markdown
            .contains("**Hasta dos mil trescientas tardes y mañanas.**"));
        assert!(cba_res
            .content_markdown
            .contains("[Dan 9:24](bible://ref/340/9/24)"));

        // 6. /egw dn 8:14
        let egw_res = resolve_citation_command(&state, "/egw dn 8:14", &rv.id).unwrap();
        assert_eq!(egw_res.header_label, "Daniel 8:14 (EGW)");
        assert_eq!(egw_res.source_uri, "bible://ref/340/8/14");
        assert!(egw_res
            .content_markdown
            .starts_with("> **[Daniel 8:14 (EGW)](bible://ref/340/8/14)**"));
        assert!(egw_res.content_markdown.contains("*solemne* {CS 423.1}"));
    }

    #[test]
    fn returns_typed_errors_for_invalid_or_missing_targets() {
        let root = tempdir().unwrap();
        let (state, _, _) =
            AppState::init(root.path().join("data"), root.path().join("notes")).unwrap();

        // Comando vacío.
        assert!(matches!(
            resolve_citation_command(&state, "/", ""),
            Err(CoreError::InvalidInput(_))
        ));

        // Sin biblias instaladas.
        assert!(matches!(
            resolve_citation_command(&state, "/jn 3:16", ""),
            Err(CoreError::ModuleNotFound(_))
        ));

        // Sin CBA ni EGW instalados.
        assert!(matches!(
            resolve_citation_command(&state, "/cba dn 8:14", ""),
            Err(CoreError::ModuleNotFound(_))
        ));
        assert!(matches!(
            resolve_citation_command(&state, "/egw dn 8:14", ""),
            Err(CoreError::ModuleNotFound(_))
        ));

        // Referencia faltante tras /cba.
        assert!(matches!(
            resolve_citation_command(&state, "/cba", ""),
            Err(CoreError::InvalidReference(_))
        ));

        // Prefijo de Biblia inexistente con referencia válida.
        assert!(matches!(
            resolve_citation_command(&state, "/desconocida jn 3:16", ""),
            Err(CoreError::ModuleNotFound(_))
        ));

        // Referencia totalmente inválida.
        assert!(matches!(
            resolve_citation_command(&state, "/libroinexistente 99:99", ""),
            Err(CoreError::InvalidReference(_))
        ));
    }
}
