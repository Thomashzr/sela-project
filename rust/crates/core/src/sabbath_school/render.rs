use std::sync::OnceLock;

use pulldown_cmark::{html, Event, HeadingLevel, Options, Parser, Tag, TagEnd};
use regex::Regex;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Deserializer};
use tracing::warn;

use crate::docs::sanitize_epub_html;
use crate::modules::mybible::{consume_until_closing_tag, decode_html_entities, parse_tag_header};
use crate::parser::{book_by_number, parse_reference};

const CITATION_CANDIDATE_PATTERN: &str = r"(?i)(?:(?:[123](?:[ªº°]|ra|da|er|ro|do|a|o)?\s*(?:de\s+)?|(?:I{1,3}|Primera|Segunda|Tercera|Primer|Segundo|Tercer)\s+(?:de\s+)?)?(?:Cantar\s+de\s+los\s+Cantares|Hechos\s+de\s+los\s+Ap[oó]stoles|[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]{2,16}\.?))\s+\d{1,3}(?:(?:\s*:\s*|[.,])\d{1,3}(?:\s*[-–—]\s*\d{1,3})?|\s*[-–—]\s*\d{1,3})?";

/// Abreviaturas de 2 letras coincidentes con palabras frecuentes del español
/// (ej. `"de 10:30"`, `"la 3"`, `"mi 2"`). En prosa libre solo se aceptan si llevan
/// mayúscula inicial o punto de abreviatura (ej. `"De. 10:12"`).
const AMBIGUOUS_LOWERCASE_STOPWORDS: &[&str] = &[
    "de", "la", "mi", "he", "ha", "os", "so", "le", "ex", "es", "ca", "ti", "na", "ne", "am", "is",
];

/// Palabras comunes de 3 letras en español que solo se aceptan como cita de capítulo completo
/// (sin `:versículo`) si llevan mayúscula inicial o punto (ej. `"Mar 5"`, `"Mal 3"`).
const AMBIGUOUS_CHAPTER_ONLY_WORDS: &[&str] = &["amo", "mar", "mal", "pro", "can", "est", "act"];

static CITATION_CANDIDATE_RE: OnceLock<Option<Regex>> = OnceLock::new();

/// Frontmatter YAML de un archivo diario `.md` de Escuela Sabática (`Adventech`).
#[derive(Debug, Clone, Default, Deserialize)]
pub(crate) struct LessonFrontmatter {
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    pub title: Option<String>,
    #[serde(default, deserialize_with = "deserialize_optional_scalar_string")]
    pub date: Option<String>,
}

/// Deserializa un escalar YAML opcional (string, entero, flotante o booleano) como `Option<String>`.
pub(crate) fn deserialize_optional_scalar_string<'de, D>(
    deserializer: D,
) -> Result<Option<String>, D::Error>
where
    D: Deserializer<'de>,
{
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum ScalarRepr {
        Str(String),
        Int(i64),
        Uint(u64),
        Float(f64),
        Bool(bool),
        Null,
    }

    match Option::<ScalarRepr>::deserialize(deserializer)? {
        Some(ScalarRepr::Str(s)) => Ok(Some(s)),
        Some(ScalarRepr::Int(n)) => Ok(Some(n.to_string())),
        Some(ScalarRepr::Uint(n)) => Ok(Some(n.to_string())),
        Some(ScalarRepr::Float(n)) => Ok(Some(n.to_string())),
        Some(ScalarRepr::Bool(b)) => Ok(Some(b.to_string())),
        Some(ScalarRepr::Null) | None => Ok(None),
    }
}

/// Parsea un archivo YAML tolerando BOM UTF-8, `---` de apertura y `---` / `...` de cierre opcionales
/// (muy común en `info.yml` de `Adventech/sabbath-school-lessons`).
pub(crate) fn parse_yaml_document<T: DeserializeOwned>(raw: &str) -> Result<T, serde_yaml::Error> {
    let trimmed = raw
        .strip_prefix('\u{FEFF}')
        .unwrap_or(raw)
        .trim_start_matches(['\r', '\n']);

    let yaml_slice = if let Some(after_open) = strip_yaml_fence_line(trimmed) {
        let mut offset = 0usize;
        let mut closing_end: Option<usize> = None;
        for line in after_open.split_inclusive('\n') {
            let line_no_nl = line.trim_end_matches(&['\r', '\n'][..]).trim();
            if line_no_nl == "---" || line_no_nl == "..." {
                closing_end = Some(offset);
                break;
            }
            offset += line.len();
        }
        match closing_end {
            Some(end) => &after_open[..end],
            None => after_open,
        }
    } else {
        trimmed
    };

    serde_yaml::from_str(yaml_slice)
}

/// Separa el frontmatter YAML (`--- ... ---`) y el cuerpo Markdown de una lección diaria.
///
/// Tolera BOM UTF-8, finales de línea CRLF/LF, frontmatter ausente y campos opcionales.
pub(crate) fn split_lesson_frontmatter(raw: &str) -> (LessonFrontmatter, &str) {
    let content = raw.strip_prefix('\u{FEFF}').unwrap_or(raw);

    let Some(after_open) = strip_yaml_fence_line(content) else {
        return (LessonFrontmatter::default(), content);
    };

    let mut offset = 0usize;
    for line in after_open.split_inclusive('\n') {
        let line_no_nl = line.trim_end_matches(&['\r', '\n'][..]).trim();
        if line_no_nl == "---" || line_no_nl == "..." {
            let yaml_block = &after_open[..offset];
            let body = &after_open[offset + line.len()..];
            let parsed = match serde_yaml::from_str::<LessonFrontmatter>(yaml_block) {
                Ok(fm) => fm,
                Err(err) => {
                    warn!(
                        error = %err,
                        "Frontmatter YAML malformado en lección de Escuela Sabática; usando valores por defecto"
                    );
                    LessonFrontmatter::default()
                }
            };
            return (parsed, body);
        }
        offset += line.len();
    }

    if after_open.trim() == "---" || after_open.trim() == "..." {
        return (LessonFrontmatter::default(), "");
    }

    (LessonFrontmatter::default(), content)
}

fn strip_yaml_fence_line(content: &str) -> Option<&str> {
    if let Some(rest) = content.strip_prefix("---\r\n") {
        Some(rest)
    } else if let Some(rest) = content.strip_prefix("---\n") {
        Some(rest)
    } else {
        let first_nl = content.find('\n')?;
        let first_line = content[..first_nl].trim_end_matches('\r').trim();
        if first_line == "---" {
            Some(&content[first_nl + 1..])
        } else {
            None
        }
    }
}

/// Extrae el primer encabezado H1 del cuerpo Markdown (fallback si el frontmatter no tiene `title`).
pub(crate) fn extract_first_h1(markdown_body: &str) -> Option<String> {
    let parser = Parser::new_ext(markdown_body, markdown_options());
    let mut in_h1 = false;
    let mut heading = String::new();

    for event in parser {
        match event {
            Event::Start(Tag::Heading {
                level: HeadingLevel::H1,
                ..
            }) => {
                in_h1 = true;
                heading.clear();
            }
            Event::End(TagEnd::Heading(HeadingLevel::H1)) if in_h1 => {
                let collapsed = collapse_whitespace(&heading);
                if !collapsed.is_empty() {
                    return Some(collapsed);
                }
                in_h1 = false;
            }
            Event::Text(text) | Event::Code(text) if in_h1 => {
                heading.push_str(text.as_ref());
            }
            Event::SoftBreak | Event::HardBreak if in_h1 => {
                heading.push(' ');
            }
            _ => {}
        }
    }

    None
}

/// Renderiza el cuerpo Markdown de una lección a HTML sanitizado con citas bíblicas en español
/// convertidas automáticamente a enlaces `<a href="bible://ref/<book>/<chapter>[/<verse>]">...</a>`.
pub fn render_lesson_markdown_to_html(markdown_body: &str) -> String {
    let parser = Parser::new_ext(markdown_body, markdown_options());
    let mut raw_html = String::with_capacity(markdown_body.len() + 128);
    html::push_html(&mut raw_html, parser);

    let sanitized = sanitize_epub_html(&raw_html);
    autolink_bible_citations_in_html(&sanitized)
}

/// Extrae texto plano limpio (sin frontmatter YAML, sin sintaxis Markdown ni HTML) apto para FTS5.
pub fn markdown_to_plain_text(raw_markdown: &str) -> String {
    let (_, body) = split_lesson_frontmatter(raw_markdown);
    let parser = Parser::new_ext(body, markdown_options());
    let mut raw_html = String::with_capacity(body.len() + 64);
    html::push_html(&mut raw_html, parser);
    let sanitized = sanitize_epub_html(&raw_html);
    strip_html_to_plain(&sanitized)
}

/// Detecta citas bíblicas en español dentro de nodos de texto HTML y las envuelve en
/// `<a href="bible://ref/<book_number>/<chapter>[/<verse>]">...</a>` sin romper etiquetas HTML,
/// enlaces `<a>` ya existentes ni bloques `<code>`/`<pre>`.
pub fn autolink_bible_citations_in_html(html_input: &str) -> String {
    let mut out = String::with_capacity(html_input.len() + 64);
    let bytes = html_input.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;
    let mut anchor_depth: usize = 0;
    let mut code_depth: usize = 0;

    while i < len {
        if bytes[i] == b'<' {
            if let Some(close_idx) = find_tag_end(html_input, i) {
                let tag_raw = &html_input[i..=close_idx];
                let tag_inner = html_input[i + 1..close_idx].trim();

                if !tag_inner.starts_with('!') && !tag_inner.starts_with('?') {
                    let (tag_name, is_closing, is_self_closing, _attrs) =
                        parse_tag_header(tag_inner);
                    match tag_name.as_str() {
                        "a" => {
                            if is_closing {
                                anchor_depth = anchor_depth.saturating_sub(1);
                            } else if !is_self_closing {
                                anchor_depth = anchor_depth.saturating_add(1);
                            }
                        }
                        "code" | "pre" => {
                            if is_closing {
                                code_depth = code_depth.saturating_sub(1);
                            } else if !is_self_closing {
                                code_depth = code_depth.saturating_add(1);
                            }
                        }
                        _ => {}
                    }
                }

                out.push_str(tag_raw);
                i = close_idx + 1;
                continue;
            }

            // `<` suelto sin cierre válido: copiar tal cual.
            out.push('<');
            i += 1;
            continue;
        }

        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        let text_segment = &html_input[start..i];
        if anchor_depth > 0 || code_depth > 0 {
            out.push_str(text_segment);
        } else {
            autolink_citations_in_text_segment(text_segment, &mut out);
        }
    }

    out
}

fn autolink_citations_in_text_segment(segment: &str, out: &mut String) {
    let Some(re) = citation_candidate_regex() else {
        out.push_str(segment);
        return;
    };

    let mut cursor = 0usize;
    let mut last_emitted = 0usize;

    while cursor < segment.len() {
        let Some(slice) = segment.get(cursor..) else {
            break;
        };
        let Some(m) = re.find(slice) else {
            break;
        };

        let abs_start = cursor + m.start();
        let abs_end = cursor + m.end();
        let candidate = m.as_str();

        let prev_ok = segment[..abs_start]
            .chars()
            .next_back()
            .is_none_or(|c| !c.is_alphanumeric());
        let next_char = segment[abs_end..].chars().next();
        let next_ok = next_char.is_none_or(|c| !c.is_alphanumeric() && c != ':');

        if prev_ok && next_ok && !is_ambiguous_prose_false_positive(candidate) {
            if let Ok(parsed) = parse_reference(candidate) {
                let valid_chapter = book_by_number(parsed.book_number)
                    .is_some_and(|b| parsed.chapter <= b.chapter_count);
                if valid_chapter {
                    out.push_str(&segment[last_emitted..abs_start]);
                    out.push_str("<a href=\"bible://ref/");
                    out.push_str(&parsed.book_number.to_string());
                    out.push('/');
                    out.push_str(&parsed.chapter.to_string());
                    if let Some(verse) = parsed.verse_start {
                        out.push('/');
                        out.push_str(&verse.to_string());
                    }
                    out.push_str("\">");
                    out.push_str(candidate);
                    out.push_str("</a>");

                    last_emitted = abs_end;
                    cursor = abs_end;
                    continue;
                }
            }
        }

        cursor = advance_past_first_token(segment, abs_start, abs_end);
    }

    if last_emitted < segment.len() {
        out.push_str(&segment[last_emitted..]);
    }
}

fn citation_candidate_regex() -> Option<&'static Regex> {
    CITATION_CANDIDATE_RE
        .get_or_init(|| Regex::new(CITATION_CANDIDATE_PATTERN).ok())
        .as_ref()
}

fn is_ambiguous_prose_false_positive(candidate: &str) -> bool {
    let trimmed = candidate.trim();
    let Some((book_raw, num_raw)) = split_candidate_book_and_num(trimmed) else {
        return true;
    };

    let has_verse_sep = num_raw.contains(':') || num_raw.contains(',') || num_raw.contains('.');
    let has_book_dot = book_raw.ends_with('.');
    let starts_upper = book_raw
        .chars()
        .next()
        .is_some_and(char::is_uppercase);
    let lower_book = book_raw.trim_end_matches('.').to_ascii_lowercase();

    if AMBIGUOUS_LOWERCASE_STOPWORDS.contains(&lower_book.as_str())
        && !starts_upper
        && !has_book_dot
    {
        return true;
    }

    if !has_verse_sep {
        let is_numbered_book = book_raw
            .chars()
            .next()
            .is_some_and(|c| matches!(c, '1' | '2' | '3'));
        if !is_numbered_book {
            if lower_book.chars().count() <= 2 && !has_book_dot {
                return true;
            }
            if AMBIGUOUS_CHAPTER_ONLY_WORDS.contains(&lower_book.as_str())
                && !starts_upper
                && !has_book_dot
            {
                return true;
            }
        }
    }

    false
}

fn split_candidate_book_and_num(candidate: &str) -> Option<(&str, &str)> {
    let mut seen_alpha = false;
    for (idx, ch) in candidate.char_indices() {
        if ch.is_ascii_digit() {
            if seen_alpha {
                let (book, num) = candidate.split_at(idx);
                return Some((book.trim(), num.trim()));
            }
        } else if ch.is_alphabetic() {
            seen_alpha = true;
        }
    }
    None
}

fn advance_past_first_token(text: &str, abs_start: usize, abs_end: usize) -> usize {
    let Some(slice) = text.get(abs_start..abs_end) else {
        return text.len();
    };
    if let Some(ws_rel) = slice.find(char::is_whitespace) {
        let after_token = abs_start + ws_rel;
        if after_token > abs_start {
            return after_token;
        }
    }
    if let Some(ch) = slice.chars().next() {
        abs_start + ch.len_utf8()
    } else {
        abs_end.max(abs_start + 1)
    }
}

fn find_tag_end(source: &str, open_lt_pos: usize) -> Option<usize> {
    let bytes = source.as_bytes();
    let mut i = open_lt_pos + 1;
    let mut quote: Option<u8> = None;

    while i < bytes.len() {
        let b = bytes[i];
        match quote {
            Some(q) => {
                if b == q {
                    quote = None;
                }
            }
            None => {
                if b == b'"' || b == b'\'' {
                    quote = Some(b);
                } else if b == b'>' {
                    return Some(i);
                }
            }
        }
        i += 1;
    }

    None
}

fn strip_html_to_plain(raw_html: &str) -> String {
    let mut out = String::with_capacity(raw_html.len());
    let bytes = raw_html.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;

    while i < len {
        if bytes[i] == b'<' {
            if raw_html[i..].starts_with("<!--") {
                if let Some(end_rel) = raw_html[i + 4..].find("-->") {
                    i = i + 4 + end_rel + 3;
                } else {
                    break;
                }
                continue;
            }

            if let Some(close_idx) = find_tag_end(raw_html, i) {
                let tag_inner = raw_html[i + 1..close_idx].trim();
                let next_pos = close_idx + 1;
                let (tag_name, is_closing, is_self_closing, _attrs) = parse_tag_header(tag_inner);

                if !is_closing
                    && matches!(
                        tag_name.as_str(),
                        "script" | "style" | "iframe" | "object" | "applet" | "embed" | "noscript"
                    )
                {
                    if is_self_closing {
                        i = next_pos;
                    } else {
                        let (_, after_end) =
                            consume_until_closing_tag(raw_html, next_pos, &tag_name);
                        i = after_end;
                    }
                    continue;
                }

                if is_block_tag(&tag_name) {
                    push_space_if_needed(&mut out);
                }
                i = next_pos;
                continue;
            }

            i += 1;
            continue;
        }

        let start = i;
        i += 1;
        while i < len && bytes[i] != b'<' {
            i += 1;
        }
        out.push_str(&decode_html_entities(&raw_html[start..i]));
    }

    collapse_whitespace(&out)
}

fn is_block_tag(tag_name: &str) -> bool {
    matches!(
        tag_name,
        "p" | "div"
            | "br"
            | "hr"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "li"
            | "ul"
            | "ol"
            | "blockquote"
            | "section"
            | "article"
            | "header"
            | "footer"
            | "tr"
            | "td"
            | "th"
            | "dt"
            | "dd"
            | "pre"
            | "table"
    )
}

fn markdown_options() -> Options {
    Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS
}

fn push_space_if_needed(buf: &mut String) {
    if !buf.is_empty() && !buf.ends_with(' ') {
        buf.push(' ');
    }
}

pub(crate) fn collapse_whitespace(input: &str) -> String {
    input.split_whitespace().collect::<Vec<_>>().join(" ")
}
