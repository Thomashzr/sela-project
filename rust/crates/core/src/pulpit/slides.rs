use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Component, Path, PathBuf};

use pulldown_cmark::{Event, Options, Parser};
use serde::{Deserialize, Serialize};
use tracing::debug;
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::notes::extract_citations_from_markdown;
use crate::parser::{book_by_number, parse_reference};

const SLIDE_KIND_TITLE: &str = "title";
const SLIDE_KIND_CONTENT: &str = "content";
const SLIDE_KIND_SCRIPTURE: &str = "scripture";
const DEFAULT_UNTITLED_SERMON: &str = "Sermón sin título";
const SLIDE_MARKER_LOWER: &str = "[slide]";
const BULLET_PREFIX: &str = "• ";

/// Diapositiva individual extraída del cuerpo Markdown de un sermón.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SlideItem {
    pub kind: String, // "title" | "content" | "scripture"
    pub heading: Option<String>,
    pub body_paragraphs: Vec<String>,
    pub attribution: Option<String>,
}

/// Resultado de generar o exportar a disco una presentación HTML 16:9 autocontenida.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SlideDeckExport {
    pub title: String,
    pub slide_count: u32,
    pub html_document: String,
    pub output_path: Option<String>,
}

/// Extrae una secuencia de diapositivas desde el título y el cuerpo Markdown de un sermón.
///
/// Reglas de extracción:
/// - **Slide 1 (Portada):** siempre generada con `kind = "title"`.
/// - **Bloques `[slide]` (case-insensitive):** encabezados (`## [slide] ...`), párrafos,
///   listas o bloques iniciados por una línea `[slide]` sola.
/// - **Blockquotes bíblicos (`> ...`):** cualquier blockquote con cita bíblica detectada
///   (`bible://ref/...`, `extract_citations_from_markdown`, o `parse_reference`) o marcado
///   con `[slide]`. Los blockquotes no bíblicos sin `[slide]` y párrafos normales sin `[slide]`
///   se ignoran.
pub fn extract_slides_from_markdown(title: &str, markdown_body: &str) -> Vec<SlideItem> {
    let normalized_title = normalize_sermon_title(title);
    let mut slides = vec![SlideItem {
        kind: SLIDE_KIND_TITLE.to_string(),
        heading: Some(normalized_title),
        body_paragraphs: Vec::new(),
        attribution: None,
    }];

    let lines: Vec<&str> = markdown_body.lines().collect();
    let len = lines.len();
    let mut i = 0;

    while i < len {
        let line = lines[i];
        let trimmed = line.trim();

        if trimmed.is_empty() {
            i += 1;
            continue;
        }

        // Ignorar bloques de código cercados (``` o ~~~).
        if let Some(fence_char) = detect_code_fence_char(trimmed) {
            i += 1;
            while i < len {
                let inner_trimmed = lines[i].trim();
                if is_closing_code_fence(inner_trimmed, fence_char) {
                    i += 1;
                    break;
                }
                i += 1;
            }
            continue;
        }

        // Regla horizontal (---, ***, ___): separador de bloque.
        if is_horizontal_rule(trimmed) {
            i += 1;
            continue;
        }

        // Blockquote (> ...).
        if is_blockquote_line(trimmed) {
            let mut quote_lines = Vec::new();
            while i < len && is_blockquote_line(lines[i].trim()) {
                quote_lines.push(strip_blockquote_prefix(lines[i]));
                i += 1;
            }
            if let Some(slide) = extract_blockquote_slide(&quote_lines) {
                slides.push(slide);
            }
            continue;
        }

        // Encabezado ATX (# .. ######).
        if let Some(heading_raw) = parse_atx_heading(trimmed) {
            i += 1;
            let (has_marker, without_marker) = strip_slide_marker(heading_raw);
            if has_marker {
                let clean_heading = clean_markdown_inline(&without_marker);
                let body_paragraphs = absorb_body_after_heading(&lines, &mut i);
                if !clean_heading.is_empty() || !body_paragraphs.is_empty() {
                    slides.push(SlideItem {
                        kind: SLIDE_KIND_CONTENT.to_string(),
                        heading: non_empty_string(clean_heading),
                        body_paragraphs,
                        attribution: None,
                    });
                }
            }
            continue;
        }

        // Línea de lista que comienza con [slide] (ej. "- [slide] Punto clave").
        if let Some((prefix_kind, item_body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(item_body) {
                let (_, without_marker) = strip_slide_marker(item_body);
                i += 1;
                let mut body_paragraphs = Vec::new();
                let formatted_first = format_list_item(prefix_kind, &without_marker);
                if !formatted_first.is_empty() {
                    body_paragraphs.push(formatted_first);
                }
                absorb_contiguous_list_items(&lines, &mut i, &mut body_paragraphs);
                if !body_paragraphs.is_empty() {
                    slides.push(SlideItem {
                        kind: SLIDE_KIND_CONTENT.to_string(),
                        heading: None,
                        body_paragraphs,
                        attribution: None,
                    });
                }
                continue;
            }
        }

        // Línea que comienza con [slide] (sola o con texto inline).
        if starts_with_slide_marker(trimmed) {
            let (_, after_marker) = strip_slide_marker(trimmed);
            i += 1;

            if after_marker.is_empty() {
                if let Some(slide) = absorb_standalone_slide_block(&lines, &mut i) {
                    slides.push(slide);
                }
            } else if let Some(heading_raw) = parse_atx_heading(&after_marker) {
                let clean_heading = clean_markdown_inline(heading_raw);
                let body_paragraphs = absorb_body_after_heading(&lines, &mut i);
                if !clean_heading.is_empty() || !body_paragraphs.is_empty() {
                    slides.push(SlideItem {
                        kind: SLIDE_KIND_CONTENT.to_string(),
                        heading: non_empty_string(clean_heading),
                        body_paragraphs,
                        attribution: None,
                    });
                }
            } else if let Some(slide) = absorb_inline_slide_block(&after_marker, &lines, &mut i) {
                slides.push(slide);
            }
            continue;
        }

        // Párrafos o listas normales sin [slide]: ignorar.
        i += 1;
    }

    slides
}

/// Genera un documento HTML5 16:9 100% autocontenido y offline a partir del sermón.
pub fn generate_sermon_slides_html(
    title: &str,
    markdown_body: &str,
) -> CoreResult<SlideDeckExport> {
    let normalized_title = normalize_sermon_title(title);
    let slides = extract_slides_from_markdown(&normalized_title, markdown_body);
    let slide_count = u32::try_from(slides.len()).map_err(|_| {
        CoreError::InvalidInput("Demasiadas diapositivas generadas para el sermón".to_string())
    })?;
    let html_document = render_slides_html_document(&normalized_title, &slides);

    Ok(SlideDeckExport {
        title: normalized_title,
        slide_count,
        html_document,
        output_path: None,
    })
}

/// Genera y escribe de forma atómica (`.tmp` + `sync_all` + `rename`) la presentación HTML 16:9 en `output_path`.
pub fn export_sermon_slides_html(
    title: &str,
    markdown_body: &str,
    output_path: &str,
) -> CoreResult<SlideDeckExport> {
    let dest_path = validate_and_prepare_export_path(output_path)?;
    let mut deck = generate_sermon_slides_html(title, markdown_body)?;

    write_export_file_atomically(&dest_path, deck.html_document.as_bytes())?;

    let written_path = dest_path.to_string_lossy().into_owned();
    deck.output_path = Some(written_path.clone());

    debug!(
        output_path = %written_path,
        slide_count = deck.slide_count,
        "Presentación HTML 16:9 exportada atómicamente"
    );

    Ok(deck)
}

fn normalize_sermon_title(title: &str) -> String {
    let cleaned = collapse_whitespace(title);
    if cleaned.is_empty() {
        DEFAULT_UNTITLED_SERMON.to_string()
    } else {
        cleaned
    }
}

fn non_empty_string(s: String) -> Option<String> {
    if s.is_empty() {
        None
    } else {
        Some(s)
    }
}

fn detect_code_fence_char(trimmed: &str) -> Option<char> {
    if trimmed.starts_with("```") {
        Some('`')
    } else if trimmed.starts_with("~~~") {
        Some('~')
    } else {
        None
    }
}

fn is_closing_code_fence(trimmed: &str, fence_char: char) -> bool {
    let count = trimmed.chars().take_while(|&c| c == fence_char).count();
    count >= 3 && trimmed[count..].trim().is_empty()
}

fn is_horizontal_rule(trimmed: &str) -> bool {
    let non_ws: Vec<char> = trimmed.chars().filter(|c| !c.is_whitespace()).collect();
    if non_ws.len() < 3 {
        return false;
    }
    let first = non_ws[0];
    matches!(first, '-' | '*' | '_') && non_ws.iter().all(|&c| c == first)
}

fn is_blockquote_line(trimmed: &str) -> bool {
    trimmed.starts_with('>')
}

fn strip_blockquote_prefix(line: &str) -> &str {
    let trimmed_start = line.trim_start();
    let after_gt = trimmed_start.strip_prefix('>').unwrap_or(trimmed_start);
    after_gt.strip_prefix(' ').unwrap_or(after_gt)
}

fn parse_atx_heading(trimmed: &str) -> Option<&str> {
    let hashes = trimmed.bytes().take_while(|&b| b == b'#').count();
    if hashes == 0 || hashes > 6 {
        return None;
    }
    let rest = &trimmed[hashes..];
    if rest.is_empty() {
        return Some("");
    }
    if !rest.starts_with(' ') && !rest.starts_with('\t') {
        return None;
    }
    let content = rest.trim();
    // Remover hashes de cierre opcionales (ej. "## Título ##").
    let without_trailing_hashes = content.trim_end_matches('#').trim_end();
    if content.ends_with('#')
        && (without_trailing_hashes.is_empty()
            || content
                .strip_prefix(without_trailing_hashes)
                .is_some_and(|s| s.starts_with(char::is_whitespace)))
    {
        Some(without_trailing_hashes)
    } else {
        Some(content)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ListPrefixKind<'a> {
    Unordered,
    Ordered(&'a str),
}

fn parse_list_item(trimmed: &str) -> Option<(ListPrefixKind<'_>, &str)> {
    for bullet in ["- ", "* ", "+ "] {
        if let Some(rest) = trimmed.strip_prefix(bullet) {
            return Some((ListPrefixKind::Unordered, rest.trim()));
        }
    }

    let digit_count = trimmed.bytes().take_while(|b| b.is_ascii_digit()).count();
    if digit_count > 0 && digit_count <= 4 {
        let after_digits = &trimmed[digit_count..];
        if let Some(rest) = after_digits.strip_prefix(". ").or_else(|| after_digits.strip_prefix(") ")) {
            let number_str = &trimmed[..digit_count];
            return Some((ListPrefixKind::Ordered(number_str), rest.trim()));
        }
    }

    None
}

fn format_list_item(kind: ListPrefixKind<'_>, raw_body: &str) -> String {
    let cleaned = clean_markdown_inline(raw_body);
    if cleaned.is_empty() {
        return String::new();
    }
    match kind {
        ListPrefixKind::Unordered => format!("{BULLET_PREFIX}{cleaned}"),
        ListPrefixKind::Ordered(num) => format!("{num}. {cleaned}"),
    }
}

fn starts_with_slide_marker(trimmed: &str) -> bool {
    trimmed
        .get(..SLIDE_MARKER_LOWER.len())
        .is_some_and(|prefix| prefix.eq_ignore_ascii_case(SLIDE_MARKER_LOWER))
}

fn strip_slide_marker(input: &str) -> (bool, String) {
    let lower = input.to_ascii_lowercase();
    if !lower.contains(SLIDE_MARKER_LOWER) {
        return (false, input.trim().to_string());
    }

    let mut out = String::with_capacity(input.len());
    let mut found = false;
    let mut pos = 0;

    while pos < input.len() {
        if let Some(slice) = input.get(pos..pos + SLIDE_MARKER_LOWER.len()) {
            if slice.eq_ignore_ascii_case(SLIDE_MARKER_LOWER) {
                found = true;
                pos += SLIDE_MARKER_LOWER.len();
                continue;
            }
        }
        if let Some(ch) = input[pos..].chars().next() {
            out.push(ch);
            pos += ch.len_utf8();
        } else {
            break;
        }
    }

    (found, collapse_whitespace(&out))
}

fn is_block_boundary(trimmed: &str) -> bool {
    trimmed.is_empty()
        || detect_code_fence_char(trimmed).is_some()
        || is_horizontal_rule(trimmed)
        || is_blockquote_line(trimmed)
        || parse_atx_heading(trimmed).is_some()
        || starts_with_slide_marker(trimmed)
}

fn absorb_contiguous_list_items(lines: &[&str], idx: &mut usize, out: &mut Vec<String>) {
    while *idx < lines.len() {
        let trimmed = lines[*idx].trim();
        if trimmed.is_empty() {
            break;
        }
        if let Some((kind, body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(body) {
                break;
            }
            let formatted = format_list_item(kind, body);
            if !formatted.is_empty() {
                out.push(formatted);
            }
            *idx += 1;
        } else {
            break;
        }
    }
}

fn absorb_body_after_heading(lines: &[&str], idx: &mut usize) -> Vec<String> {
    let mut paragraphs = Vec::new();
    let len = lines.len();

    // 1. Bloque inmediatamente contiguo (sin línea en blanco tras el encabezado).
    if *idx < len && !is_block_boundary(lines[*idx].trim()) {
        absorb_contiguous_lines_into_paragraphs(lines, idx, &mut paragraphs);
        return paragraphs;
    }

    // 2. Si hay líneas en blanco, revisar si inmediatamente sigue una lista o un bloque
    //    explícitamente cerrado por regla horizontal (`---`).
    let mut peek = *idx;
    while peek < len && lines[peek].trim().is_empty() {
        peek += 1;
    }

    if peek >= len || is_block_boundary(lines[peek].trim()) {
        return paragraphs;
    }

    // Caso 2a: lista inmediatamente tras el encabezado `[slide]`.
    if let Some((_, body)) = parse_list_item(lines[peek].trim()) {
        if !starts_with_slide_marker(body) {
            *idx = peek;
            absorb_contiguous_list_items(lines, idx, &mut paragraphs);
            return paragraphs;
        }
    }

    // Caso 2b: bloque explícitamente delimitado hasta `---` (sin encabezados, citas ni otro `[slide]`).
    if let Some(hr_idx) = find_closing_horizontal_rule_for_block(lines, peek) {
        let mut cursor = peek;
        while cursor < hr_idx {
            let t = lines[cursor].trim();
            if t.is_empty() {
                cursor += 1;
                continue;
            }
            absorb_contiguous_lines_into_paragraphs(lines, &mut cursor, &mut paragraphs);
        }
        *idx = hr_idx + 1;
    }

    paragraphs
}

fn find_closing_horizontal_rule_for_block(lines: &[&str], start: usize) -> Option<usize> {
    let mut cursor = start;
    while cursor < lines.len() {
        let trimmed = lines[cursor].trim();
        if is_horizontal_rule(trimmed) {
            return Some(cursor);
        }
        if detect_code_fence_char(trimmed).is_some()
            || is_blockquote_line(trimmed)
            || parse_atx_heading(trimmed).is_some()
            || starts_with_slide_marker(trimmed)
        {
            return None;
        }
        if let Some((_, body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(body) {
                return None;
            }
        }
        cursor += 1;
    }
    None
}

fn absorb_contiguous_lines_into_paragraphs(
    lines: &[&str],
    idx: &mut usize,
    out: &mut Vec<String>,
) {
    let mut current_para: Vec<String> = Vec::new();

    while *idx < lines.len() {
        let trimmed = lines[*idx].trim();
        if is_block_boundary(trimmed) {
            break;
        }

        if let Some((kind, body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(body) {
                break;
            }
            flush_joined_paragraph(&mut current_para, out);
            let formatted = format_list_item(kind, body);
            if !formatted.is_empty() {
                out.push(formatted);
            }
        } else {
            let cleaned = clean_markdown_inline(trimmed);
            if !cleaned.is_empty() {
                current_para.push(cleaned);
            }
        }
        *idx += 1;
    }

    flush_joined_paragraph(&mut current_para, out);
}

fn flush_joined_paragraph(current_para: &mut Vec<String>, out: &mut Vec<String>) {
    if !current_para.is_empty() {
        let joined = collapse_whitespace(&current_para.join(" "));
        if !joined.is_empty() {
            out.push(joined);
        }
        current_para.clear();
    }
}

fn absorb_standalone_slide_block(lines: &[&str], idx: &mut usize) -> Option<SlideItem> {
    if *idx >= lines.len() {
        return None;
    }

    let first_trimmed = lines[*idx].trim();
    if first_trimmed.is_empty()
        || detect_code_fence_char(first_trimmed).is_some()
        || is_horizontal_rule(first_trimmed)
        || is_blockquote_line(first_trimmed)
        || starts_with_slide_marker(first_trimmed)
    {
        return None;
    }

    // Si el bloque inicia con un encabezado, usarlo como heading del slide.
    if let Some(heading_raw) = parse_atx_heading(first_trimmed) {
        *idx += 1;
        let clean_heading = clean_markdown_inline(heading_raw);
        let body_paragraphs = absorb_body_after_heading(lines, idx);
        if clean_heading.is_empty() && body_paragraphs.is_empty() {
            return None;
        }
        return Some(SlideItem {
            kind: SLIDE_KIND_CONTENT.to_string(),
            heading: non_empty_string(clean_heading),
            body_paragraphs,
            attribution: None,
        });
    }

    // Recolectar líneas contiguas hasta línea en blanco / límite de bloque.
    let mut raw_entries: Vec<(bool, String)> = Vec::new();
    while *idx < lines.len() {
        let trimmed = lines[*idx].trim();
        if is_block_boundary(trimmed) {
            break;
        }
        if let Some((kind, body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(body) {
                break;
            }
            let formatted = format_list_item(kind, body);
            if !formatted.is_empty() {
                raw_entries.push((true, formatted));
            }
        } else {
            let cleaned = clean_markdown_inline(trimmed);
            if !cleaned.is_empty() {
                raw_entries.push((false, cleaned));
            }
        }
        *idx += 1;
    }

    build_content_slide_from_entries(raw_entries)
}

fn absorb_inline_slide_block(
    first_rest: &str,
    lines: &[&str],
    idx: &mut usize,
) -> Option<SlideItem> {
    let mut raw_entries: Vec<(bool, String)> = Vec::new();

    if let Some((kind, body)) = parse_list_item(first_rest.trim()) {
        let formatted = format_list_item(kind, body);
        if !formatted.is_empty() {
            raw_entries.push((true, formatted));
        }
    } else {
        let cleaned = clean_markdown_inline(first_rest);
        if !cleaned.is_empty() {
            raw_entries.push((false, cleaned));
        }
    }

    while *idx < lines.len() {
        let trimmed = lines[*idx].trim();
        if is_block_boundary(trimmed) {
            break;
        }
        if let Some((kind, body)) = parse_list_item(trimmed) {
            if starts_with_slide_marker(body) {
                break;
            }
            let formatted = format_list_item(kind, body);
            if !formatted.is_empty() {
                raw_entries.push((true, formatted));
            }
        } else {
            let cleaned = clean_markdown_inline(trimmed);
            if !cleaned.is_empty() {
                raw_entries.push((false, cleaned));
            }
        }
        *idx += 1;
    }

    build_content_slide_from_entries(raw_entries)
}

fn build_content_slide_from_entries(raw_entries: Vec<(bool, String)>) -> Option<SlideItem> {
    if raw_entries.is_empty() {
        return None;
    }

    // Si la primera entrada es texto normal y las siguientes son viñetas, promoverla a heading.
    if raw_entries.len() >= 2
        && !raw_entries[0].0
        && raw_entries[1..].iter().all(|(is_list, _)| *is_list)
    {
        let mut iter = raw_entries.into_iter();
        let heading = iter.next().map(|(_, text)| text);
        let body_paragraphs = iter.map(|(_, text)| text).collect();
        return Some(SlideItem {
            kind: SLIDE_KIND_CONTENT.to_string(),
            heading,
            body_paragraphs,
            attribution: None,
        });
    }

    let mut body_paragraphs = Vec::new();
    let mut current_para = Vec::new();

    for (is_list, text) in raw_entries {
        if is_list {
            flush_joined_paragraph(&mut current_para, &mut body_paragraphs);
            body_paragraphs.push(text);
        } else {
            current_para.push(text);
        }
    }
    flush_joined_paragraph(&mut current_para, &mut body_paragraphs);

    if body_paragraphs.is_empty() {
        return None;
    }

    Some(SlideItem {
        kind: SLIDE_KIND_CONTENT.to_string(),
        heading: None,
        body_paragraphs,
        attribution: None,
    })
}

fn extract_blockquote_slide(quote_lines: &[&str]) -> Option<SlideItem> {
    let mut has_slide_marker = false;
    let mut stripped_lines: Vec<String> = Vec::with_capacity(quote_lines.len());

    for &line in quote_lines {
        let (found, cleaned) = strip_slide_marker(line);
        if found {
            has_slide_marker = true;
        }
        stripped_lines.push(cleaned);
    }

    // Recortar líneas vacías en los extremos.
    while stripped_lines.first().is_some_and(|l| l.trim().is_empty()) {
        stripped_lines.remove(0);
    }
    while stripped_lines.last().is_some_and(|l| l.trim().is_empty()) {
        stripped_lines.pop();
    }

    if stripped_lines.is_empty() {
        return None;
    }

    let raw_inner = stripped_lines.join("\n");
    let extracted_citations = extract_citations_from_markdown(&raw_inner);
    let has_bible_uri = contains_bible_ref_uri(&raw_inner);
    let has_ref_line = stripped_lines
        .iter()
        .any(|line| looks_like_bible_attribution_line(line));
    let is_biblical = has_bible_uri || !extracted_citations.is_empty() || has_ref_line;

    if !is_biblical && !has_slide_marker {
        return None;
    }

    let mut attribution: Option<String> = None;
    let mut work_lines = stripped_lines;

    // 1. Revisar atribución en la última línea (ej. "— Juan 3:16 (RV1909)" o "[Juan 3:16](bible://ref/500/3/16)").
    if non_empty_count(&work_lines) >= 2 {
        if let Some(last_raw) = work_lines.last() {
            if let Some(after_dash) = strip_attribution_dash_prefix(last_raw) {
                let clean_attr = clean_markdown_inline(after_dash);
                if !clean_attr.is_empty() {
                    attribution = Some(clean_attr);
                    work_lines.pop();
                }
            } else if is_biblical && looks_like_bible_attribution_line(last_raw) {
                let clean_attr = clean_markdown_inline(last_raw);
                if !clean_attr.is_empty() {
                    attribution = Some(clean_attr);
                    work_lines.pop();
                }
            }
        }
    }

    while work_lines.last().is_some_and(|l| l.trim().is_empty()) {
        work_lines.pop();
    }

    // 2. Revisar atribución en la primera línea (formato de comando slash `/jn`: `> **Juan 3:16 (RV1909)**`).
    if attribution.is_none() && non_empty_count(&work_lines) >= 2 {
        if let Some(first_raw) = work_lines.first() {
            if is_biblical && looks_like_bible_attribution_line(first_raw) {
                let clean_attr = clean_markdown_inline(first_raw);
                if !clean_attr.is_empty() {
                    attribution = Some(clean_attr);
                    work_lines.remove(0);
                }
            }
        }
    }

    while work_lines.first().is_some_and(|l| l.trim().is_empty()) {
        work_lines.remove(0);
    }

    // 3. Agrupar líneas restantes en párrafos limpios (removiendo sintaxis Markdown de enlaces).
    let mut body_paragraphs: Vec<String> = Vec::new();
    let mut current_para: Vec<String> = Vec::new();
    for line in &work_lines {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            flush_joined_paragraph(&mut current_para, &mut body_paragraphs);
        } else {
            let cleaned = clean_markdown_inline(trimmed);
            if !cleaned.is_empty() {
                current_para.push(cleaned);
            }
        }
    }
    flush_joined_paragraph(&mut current_para, &mut body_paragraphs);

    // 4. Si aún no hay atribución y hay un único párrafo con atribución final inline
    //    (ej. "... — Juan 3:16" o "... (Juan 3:16)"), separarla limpiamente.
    if attribution.is_none() && body_paragraphs.len() == 1 {
        if let Some((body_part, attr_part)) = split_inline_bible_attribution(&body_paragraphs[0]) {
            body_paragraphs[0] = body_part;
            attribution = Some(attr_part);
        }
    }

    // 5. Fallback: si el blockquote es bíblico pero la cita estaba embebida en prosa,
    //    derivar una etiqueta normalizada a partir de la primera cita detectada.
    if is_biblical && attribution.is_none() {
        if let Some(first_cit) = extracted_citations.first() {
            if let Some(book) = book_by_number(first_cit.book_number) {
                let label = if first_cit.verse_start > 0 {
                    if first_cit.verse_end > first_cit.verse_start {
                        format!(
                            "{} {}:{}-{}",
                            book.canonical_name,
                            first_cit.chapter,
                            first_cit.verse_start,
                            first_cit.verse_end
                        )
                    } else {
                        format!(
                            "{} {}:{}",
                            book.canonical_name, first_cit.chapter, first_cit.verse_start
                        )
                    }
                } else {
                    format!("{} {}", book.canonical_name, first_cit.chapter)
                };
                attribution = Some(label);
            }
        }
    }

    if body_paragraphs.is_empty() && attribution.is_none() {
        return None;
    }

    let kind = if is_biblical {
        SLIDE_KIND_SCRIPTURE
    } else {
        SLIDE_KIND_CONTENT
    };

    Some(SlideItem {
        kind: kind.to_string(),
        heading: None,
        body_paragraphs,
        attribution,
    })
}

fn non_empty_count(lines: &[String]) -> usize {
    lines.iter().filter(|l| !l.trim().is_empty()).count()
}

fn contains_bible_ref_uri(raw: &str) -> bool {
    raw.to_ascii_lowercase().contains("bible://ref/")
}

fn strip_attribution_dash_prefix(line: &str) -> Option<&str> {
    let trimmed = line.trim();
    for prefix in ["—", "–", "--", "- "] {
        if let Some(rest) = trimmed.strip_prefix(prefix) {
            return Some(rest.trim());
        }
    }
    None
}

fn looks_like_bible_attribution_line(raw_line: &str) -> bool {
    let candidate_raw = strip_attribution_dash_prefix(raw_line).unwrap_or(raw_line);
    let cleaned = clean_markdown_inline(candidate_raw);
    parse_reference_with_optional_version(&cleaned)
}

fn strip_enclosing_parens(s: &str) -> &str {
    let trimmed = s.trim();
    if !(trimmed.starts_with('(') && trimmed.ends_with(')') && trimmed.len() >= 2) {
        return trimmed;
    }

    let mut depth: i32 = 0;
    for (idx, ch) in trimmed.char_indices() {
        match ch {
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if depth == 0 && idx < trimmed.len() - 1 {
                    return trimmed;
                }
            }
            _ => {}
        }
    }

    if depth == 0 {
        trimmed[1..trimmed.len() - 1].trim()
    } else {
        trimmed
    }
}

fn parse_reference_with_optional_version(text: &str) -> bool {
    let trimmed = strip_enclosing_parens(
        text.trim()
            .trim_matches(|c| matches!(c, '[' | ']' | '.' | ';' | ',')),
    );
    if trimmed.is_empty() {
        return false;
    }
    if parse_reference(trimmed).is_ok() {
        return true;
    }

    // Permitir versión bíblica o nota corta entre paréntesis al final: "Juan 3:16 (RV1909)".
    if let Some(open_idx) = trimmed.rfind('(') {
        if trimmed.ends_with(')') {
            let before_paren = trimmed[..open_idx].trim();
            if !before_paren.is_empty() && parse_reference(before_paren).is_ok() {
                return true;
            }
        }
    }

    false
}

fn split_inline_bible_attribution(paragraph: &str) -> Option<(String, String)> {
    let trimmed = paragraph.trim();

    // Caso 1: "... — Juan 3:16 (RV1909)" o "... – Salmos 23:1"
    for sep in [" — ", " – ", " -- "] {
        if let Some(idx) = trimmed.rfind(sep) {
            let body = trimmed[..idx].trim();
            let attr = trimmed[idx + sep.len()..].trim();
            if !body.is_empty() && parse_reference_with_optional_version(attr) {
                return Some((body.to_string(), attr.to_string()));
            }
        }
    }

    // Caso 2: "... (Juan 3:16)" o "... (Juan 3:16, RV1909)"
    if trimmed.ends_with(')') {
        if let Some(open_idx) = trimmed.rfind('(') {
            let body = trimmed[..open_idx].trim();
            let inside = trimmed[open_idx + 1..trimmed.len() - 1].trim();
            if !body.is_empty() && parse_reference_with_optional_version(inside) {
                return Some((body.to_string(), inside.to_string()));
            }
        }
    }

    None
}

/// Convierte Markdown inline en texto plano limpio para proyección.
///
/// Remueve sintaxis de negritas, cursivas y enlaces (`[Juan 3:16](bible://ref/...)` -> `Juan 3:16`,
/// `[CS 423.1](doc://...)` -> `CS 423.1`) preservando el texto visible y cualquier HTML literal
/// para su posterior escapado estricto en el renderizado HTML.
fn clean_markdown_inline(input: &str) -> String {
    let mut opts = Options::empty();
    opts.insert(Options::ENABLE_STRIKETHROUGH);
    let parser = Parser::new_ext(input, opts);

    let mut out = String::with_capacity(input.len());
    for event in parser {
        match event {
            Event::Text(text)
            | Event::Code(text)
            | Event::Html(text)
            | Event::InlineHtml(text) => {
                out.push_str(text.as_ref());
            }
            Event::SoftBreak | Event::HardBreak => {
                out.push(' ');
            }
            _ => {}
        }
    }

    collapse_whitespace(&out)
}

fn collapse_whitespace(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut prev_ws = true;

    for ch in input.chars() {
        if ch.is_whitespace() {
            if !prev_ws {
                out.push(' ');
                prev_ws = true;
            }
        } else {
            out.push(ch);
            prev_ws = false;
        }
    }

    if out.ends_with(' ') {
        out.pop();
    }
    out
}

/// Escapa caracteres especiales HTML de forma estricta (`&`, `<`, `>`, `"`, `'`) para prevenir XSS.
fn escape_html(input: &str) -> String {
    let mut escaped = String::with_capacity(input.len() + 16);
    for ch in input.chars() {
        match ch {
            '&' => escaped.push_str("&amp;"),
            '<' => escaped.push_str("&lt;"),
            '>' => escaped.push_str("&gt;"),
            '"' => escaped.push_str("&quot;"),
            '\'' => escaped.push_str("&#39;"),
            other => escaped.push(other),
        }
    }
    escaped
}

fn render_slides_html_document(title: &str, slides: &[SlideItem]) -> String {
    let escaped_title = escape_html(title);
    let total = slides.len();

    let mut sections = String::with_capacity(total * 256);
    for (idx, slide) in slides.iter().enumerate() {
        let active_class = if idx == 0 { " slide--active" } else { "" };
        let kind_attr = escape_html(&slide.kind);
        let slide_num = idx + 1;

        sections.push_str(&format!(
            "    <section class=\"slide slide--{kind_attr}{active_class}\" data-slide-index=\"{idx}\" data-kind=\"{kind_attr}\" aria-label=\"Diapositiva {slide_num} de {total}\">\n"
        ));
        sections.push_str("      <div class=\"slide__inner\">\n");

        match slide.kind.as_str() {
            SLIDE_KIND_TITLE => {
                let heading_text = slide
                    .heading
                    .as_deref()
                    .filter(|s| !s.is_empty())
                    .unwrap_or(title);
                sections.push_str(&format!(
                    "        <h1 class=\"slide__title\">{}</h1>\n",
                    escape_html(heading_text)
                ));
                sections.push_str("        <div class=\"slide__rule\" aria-hidden=\"true\"></div>\n");
            }
            SLIDE_KIND_SCRIPTURE => {
                sections.push_str("        <blockquote class=\"slide__scripture\">\n");
                for para in &slide.body_paragraphs {
                    sections.push_str(&format!(
                        "          <p class=\"slide__quote-text\">{}</p>\n",
                        escape_html(para)
                    ));
                }
                if let Some(attr) = slide.attribution.as_deref().filter(|s| !s.is_empty()) {
                    sections.push_str(&format!(
                        "          <footer class=\"slide__attribution\">— {}</footer>\n",
                        escape_html(attr)
                    ));
                }
                sections.push_str("        </blockquote>\n");
            }
            _ => {
                if let Some(heading) = slide.heading.as_deref().filter(|s| !s.is_empty()) {
                    sections.push_str(&format!(
                        "        <h2 class=\"slide__heading\">{}</h2>\n",
                        escape_html(heading)
                    ));
                }
                render_content_body(&mut sections, &slide.body_paragraphs);
                if let Some(attr) = slide.attribution.as_deref().filter(|s| !s.is_empty()) {
                    sections.push_str(&format!(
                        "        <p class=\"slide__attribution\">— {}</p>\n",
                        escape_html(attr)
                    ));
                }
            }
        }

        sections.push_str("      </div>\n");
        sections.push_str("    </section>\n");
    }

    format!(
        r#"<!DOCTYPE html>
<html lang="es" data-theme="dark">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{escaped_title} — Sela</title>
  <style>
    :root {{
      --bg: #121214;
      --surface: #1C1C20;
      --border: #2C2C32;
      --text: #ECECEF;
      --muted: #A1A1AA;
      --accent: #D4D4D8;
      --font-sans: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
      --font-serif: Georgia, "Iowan Old Style", "Palatino Linotype", "Book Antiqua", Palatino, serif;
    }}
    [data-theme="light"] {{
      --bg: #FAFAFA;
      --surface: #F0F0F2;
      --border: #D4D4D8;
      --text: #141416;
      --muted: #52525B;
      --accent: #27272A;
    }}
    *, *::before, *::after {{
      box-sizing: border-box;
    }}
    html, body {{
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      background: var(--bg);
      color: var(--text);
      font-family: var(--font-sans);
      -webkit-font-smoothing: antialiased;
      overflow: hidden;
    }}
    body {{
      display: flex;
      align-items: center;
      justify-content: center;
    }}
    .deck {{
      position: relative;
      width: min(100vw, 177.7778vh);
      height: min(100vh, 56.25vw);
      aspect-ratio: 16 / 9;
      background: var(--bg);
    }}
    .slide {{
      display: none;
      width: 100%;
      height: 100%;
      padding: 8% 10%;
      align-items: center;
      justify-content: center;
    }}
    .slide--active {{
      display: flex;
    }}
    .slide__inner {{
      width: 100%;
      max-width: 100%;
    }}
    .slide--title .slide__inner {{
      text-align: center;
    }}
    .slide__title {{
      margin: 0;
      font-size: clamp(2.2rem, 5.2vw, 4.8rem);
      font-weight: 600;
      letter-spacing: -0.025em;
      line-height: 1.15;
      color: var(--text);
    }}
    .slide__rule {{
      width: 5.5rem;
      height: 2px;
      margin: 2.2rem auto 0;
      background: var(--accent);
      opacity: 0.45;
    }}
    .slide__heading {{
      margin: 0 0 1.6rem 0;
      font-size: clamp(1.9rem, 3.8vw, 3.4rem);
      font-weight: 600;
      letter-spacing: -0.02em;
      line-height: 1.2;
      color: var(--text);
    }}
    .slide__paragraph {{
      margin: 0 0 1.2rem 0;
      font-size: clamp(1.35rem, 2.5vw, 2.35rem);
      line-height: 1.48;
      color: var(--text);
    }}
    .slide__paragraph:last-child {{
      margin-bottom: 0;
    }}
    .slide__list {{
      margin: 0 0 1.2rem 0;
      padding-left: 1.6em;
      font-size: clamp(1.3rem, 2.35vw, 2.2rem);
      line-height: 1.5;
      color: var(--text);
    }}
    .slide__list li {{
      margin-bottom: 0.65rem;
    }}
    .slide__list li:last-child {{
      margin-bottom: 0;
    }}
    .slide__scripture {{
      margin: 0;
      padding: 0.4rem 0 0.4rem 2.2rem;
      border-left: 3px solid var(--accent);
      font-family: var(--font-serif);
    }}
    .slide__quote-text {{
      margin: 0 0 1.2rem 0;
      font-size: clamp(1.45rem, 2.8vw, 2.65rem);
      line-height: 1.5;
      color: var(--text);
    }}
    .slide__quote-text:last-of-type {{
      margin-bottom: 0;
    }}
    .slide__attribution {{
      margin: 1.6rem 0 0 0;
      font-family: var(--font-sans);
      font-size: clamp(1rem, 1.6vw, 1.45rem);
      font-weight: 500;
      letter-spacing: 0.02em;
      color: var(--muted);
    }}
    .controls {{
      position: fixed;
      right: 1.5rem;
      bottom: 1.25rem;
      display: flex;
      align-items: center;
      gap: 0.45rem;
      padding: 0.35rem 0.55rem;
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 8px;
      opacity: 0.38;
      transition: opacity 0.2s ease;
      z-index: 20;
    }}
    .controls:hover, .controls:focus-within {{
      opacity: 0.96;
    }}
    .controls__btn {{
      appearance: none;
      border: 1px solid var(--border);
      background: transparent;
      color: var(--text);
      font-family: var(--font-sans);
      font-size: 0.85rem;
      line-height: 1;
      padding: 0.42rem 0.65rem;
      border-radius: 6px;
      cursor: pointer;
    }}
    .controls__btn:hover {{
      border-color: var(--accent);
    }}
    .controls__counter {{
      min-width: 3.4rem;
      text-align: center;
      font-size: 0.82rem;
      font-variant-numeric: tabular-nums;
      color: var(--muted);
      user-select: none;
    }}
    @page {{
      size: 16in 9in landscape;
      margin: 0;
    }}
    @media print {{
      html, body {{
        width: 16in;
        height: auto;
        overflow: visible;
        display: block;
        background: var(--bg) !important;
        -webkit-print-color-adjust: exact;
        print-color-adjust: exact;
      }}
      .controls {{
        display: none !important;
      }}
      .deck {{
        width: 16in;
        height: auto;
        aspect-ratio: auto;
      }}
      .slide {{
        display: flex !important;
        width: 16in;
        height: 9in;
        padding: 1.1in 1.4in;
        background: var(--bg) !important;
        break-after: page;
        page-break-after: always;
      }}
      .slide:last-child {{
        break-after: auto;
        page-break-after: auto;
      }}
    }}
  </style>
</head>
<body>
  <main class="deck" id="deck">
{sections}  </main>
  <nav class="controls" aria-label="Controles de presentación">
    <button type="button" class="controls__btn" id="btn-prev" title="Anterior (←)">‹</button>
    <span class="controls__counter" id="slide-counter">1 / {total}</span>
    <button type="button" class="controls__btn" id="btn-next" title="Siguiente (→)">›</button>
    <button type="button" class="controls__btn" id="btn-theme" title="Alternar tema (T)">Tema</button>
    <button type="button" class="controls__btn" id="btn-print" title="Imprimir / Guardar PDF (P)">PDF</button>
  </nav>
  <script>
    (function () {{
      var slides = Array.prototype.slice.call(document.querySelectorAll('.slide'));
      var counter = document.getElementById('slide-counter');
      var btnPrev = document.getElementById('btn-prev');
      var btnNext = document.getElementById('btn-next');
      var btnTheme = document.getElementById('btn-theme');
      var btnPrint = document.getElementById('btn-print');
      var current = 0;

      function show(index) {{
        if (!slides.length) return;
        current = Math.max(0, Math.min(slides.length - 1, index));
        for (var i = 0; i < slides.length; i++) {{
          if (i === current) {{
            slides[i].classList.add('slide--active');
          }} else {{
            slides[i].classList.remove('slide--active');
          }}
        }}
        if (counter) {{
          counter.textContent = (current + 1) + ' / ' + slides.length;
        }}
      }}

      function toggleTheme() {{
        var root = document.documentElement;
        var next = root.getAttribute('data-theme') === 'light' ? 'dark' : 'light';
        root.setAttribute('data-theme', next);
      }}

      function toggleFullscreen() {{
        if (!document.fullscreenElement) {{
          if (document.documentElement.requestFullscreen) {{
            document.documentElement.requestFullscreen();
          }}
        }} else if (document.exitFullscreen) {{
          document.exitFullscreen();
        }}
      }}

      if (btnPrev) btnPrev.addEventListener('click', function () {{ show(current - 1); }});
      if (btnNext) btnNext.addEventListener('click', function () {{ show(current + 1); }});
      if (btnTheme) btnTheme.addEventListener('click', toggleTheme);
      if (btnPrint) btnPrint.addEventListener('click', function () {{ window.print(); }});

      document.addEventListener('keydown', function (e) {{
        switch (e.key) {{
          case 'ArrowRight':
          case 'ArrowDown':
          case 'PageDown':
          case ' ':
            e.preventDefault();
            show(current + 1);
            break;
          case 'ArrowLeft':
          case 'ArrowUp':
          case 'PageUp':
            e.preventDefault();
            show(current - 1);
            break;
          case 'Home':
            e.preventDefault();
            show(0);
            break;
          case 'End':
            e.preventDefault();
            show(slides.length - 1);
            break;
          case 't':
          case 'T':
            e.preventDefault();
            toggleTheme();
            break;
          case 'f':
          case 'F':
            e.preventDefault();
            toggleFullscreen();
            break;
          case 'p':
          case 'P':
            e.preventDefault();
            window.print();
            break;
          default:
            break;
        }}
      }});

      show(0);
    }})();
  </script>
</body>
</html>
"#
    )
}

fn render_content_body(out: &mut String, paragraphs: &[String]) {
    let mut in_list = false;

    for para in paragraphs {
        if let Some(bullet_body) = para.strip_prefix(BULLET_PREFIX) {
            if !in_list {
                out.push_str("        <ul class=\"slide__list\">\n");
                in_list = true;
            }
            out.push_str(&format!("          <li>{}</li>\n", escape_html(bullet_body)));
        } else {
            if in_list {
                out.push_str("        </ul>\n");
                in_list = false;
            }
            out.push_str(&format!(
                "        <p class=\"slide__paragraph\">{}</p>\n",
                escape_html(para)
            ));
        }
    }

    if in_list {
        out.push_str("        </ul>\n");
    }
}

fn validate_and_prepare_export_path(output_path: &str) -> CoreResult<PathBuf> {
    let trimmed = output_path.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput(
            "La ruta de exportación (output_path) no puede estar vacía".to_string(),
        ));
    }
    if trimmed.chars().any(char::is_control) {
        return Err(CoreError::InvalidInput(
            "La ruta de exportación contiene caracteres de control inválidos".to_string(),
        ));
    }

    let path = Path::new(trimmed);
    if path.components().any(|c| matches!(c, Component::ParentDir)) {
        return Err(CoreError::InvalidInput(format!(
            "La ruta de exportación no puede contener '..': '{trimmed}'"
        )));
    }

    let Some(file_name) = path.file_name() else {
        return Err(CoreError::InvalidInput(format!(
            "La ruta de exportación debe incluir un nombre de archivo válido: '{trimmed}'"
        )));
    };
    if file_name.is_empty() {
        return Err(CoreError::InvalidInput(format!(
            "Nombre de archivo de exportación inválido: '{trimmed}'"
        )));
    }

    // Verificar si el destino ya existe como directorio o enlace simbólico.
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                return Err(CoreError::InvalidInput(format!(
                    "No se permite exportar diapositivas sobre un enlace simbólico: '{trimmed}'"
                )));
            }
            if meta.file_type().is_dir() {
                return Err(CoreError::InvalidInput(format!(
                    "La ruta de exportación apunta a un directorio existente: '{trimmed}'"
                )));
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(CoreError::Io(err)),
    }

    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));

    match fs::symlink_metadata(parent) {
        Ok(meta) => {
            if !meta.file_type().is_dir() && !parent.is_dir() {
                return Err(CoreError::InvalidInput(format!(
                    "El directorio padre de exportación no es un directorio válido: '{}'",
                    parent.display()
                )));
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            fs::create_dir_all(parent)?;
        }
        Err(err) => return Err(CoreError::Io(err)),
    }

    let canon_parent = fs::canonicalize(parent)?;
    let safe_dest = canon_parent.join(file_name);

    // Revalidar destino canonizado.
    match fs::symlink_metadata(&safe_dest) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                return Err(CoreError::InvalidInput(format!(
                    "No se permite exportar diapositivas sobre un enlace simbólico: '{}'",
                    safe_dest.display()
                )));
            }
            if meta.file_type().is_dir() {
                return Err(CoreError::InvalidInput(format!(
                    "La ruta de exportación apunta a un directorio existente: '{}'",
                    safe_dest.display()
                )));
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(CoreError::Io(err)),
    }

    Ok(safe_dest)
}

fn write_export_file_atomically(dest: &Path, content: &[u8]) -> CoreResult<()> {
    let tmp_name = format!(".sela_slides_{}.tmp", Uuid::new_v4().simple());
    let tmp_path = dest.with_file_name(tmp_name);

    let write_res: CoreResult<()> = (|| {
        let mut file = File::create(&tmp_path)?;
        file.write_all(content)?;
        file.sync_all()?;
        Ok(())
    })();

    if let Err(err) = write_res {
        let _ = fs::remove_file(&tmp_path);
        return Err(err);
    }

    // Revalidar destino justo antes de renombrar para evitar sobrescribir un symlink.
    match fs::symlink_metadata(dest) {
        Ok(meta) if meta.file_type().is_symlink() || meta.file_type().is_dir() => {
            let _ = fs::remove_file(&tmp_path);
            return Err(CoreError::InvalidInput(format!(
                "Destino de exportación inválido (symlink o directorio): '{}'",
                dest.display()
            )));
        }
        Ok(_) => {}
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => {
            let _ = fs::remove_file(&tmp_path);
            return Err(CoreError::Io(err));
        }
    }

    if let Err(err) = fs::rename(&tmp_path, dest) {
        let _ = fs::remove_file(&tmp_path);
        return Err(CoreError::Io(err));
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn extracts_title_slide_marker_blocks_and_biblical_blockquotes_only() {
        let md = r#"
Párrafo introductorio normal del predicador que NO debe exportarse.

## [slide] El plan de salvación
- Gracia inmerecida
- Justicia perfecta

Otro párrafo privado que tampoco tiene marcador y debe ignorarse.

[SLIDE] Dios nos llama a la fidelidad en cada decisión diaria.

[slide]
Tres pasos prácticos
- Orar cada mañana
- Estudiar las Escrituras
- Servir al prójimo

> Una reflexión personal o cita histórica sin versículo ni marcador (debe ignorarse).

> Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.
> — [Juan 3:16](bible://ref/500/3/16) (RV1909)

> **Salmos 23:1 (RV1909)**
> Jehová es mi pastor; nada me faltará.

> Todo lo puedo en Cristo que me fortalece.
> — Filipenses 4:13

> [slide] La oración es el abrir del corazón a Dios como a un amigo.
> — [Elena G. de White, CC 93](doc://egw_cc/page=93)

```markdown
## [slide] Esto está dentro de un bloque de código y debe ignorarse
> Juan 3:16
```
"#;

        let slides = extract_slides_from_markdown("La Esperanza Bienaventurada", md);
        assert_eq!(slides.len(), 8);

        // Slide 1: Portada
        assert_eq!(slides[0].kind, "title");
        assert_eq!(
            slides[0].heading.as_deref(),
            Some("La Esperanza Bienaventurada")
        );
        assert!(slides[0].body_paragraphs.is_empty());

        // Slide 2: Encabezado [slide] + viñetas
        assert_eq!(slides[1].kind, "content");
        assert_eq!(slides[1].heading.as_deref(), Some("El plan de salvación"));
        assert_eq!(
            slides[1].body_paragraphs,
            vec!["• Gracia inmerecida", "• Justicia perfecta"]
        );

        // Slide 3: Párrafo [SLIDE] case-insensitive
        assert_eq!(slides[2].kind, "content");
        assert_eq!(slides[2].heading, None);
        assert_eq!(
            slides[2].body_paragraphs,
            vec!["Dios nos llama a la fidelidad en cada decisión diaria."]
        );

        // Slide 4: Bloque [slide] solo con título + viñetas
        assert_eq!(slides[3].kind, "content");
        assert_eq!(slides[3].heading.as_deref(), Some("Tres pasos prácticos"));
        assert_eq!(
            slides[3].body_paragraphs,
            vec![
                "• Orar cada mañana",
                "• Estudiar las Escrituras",
                "• Servir al prójimo"
            ]
        );

        // Slide 5: Blockquote bíblico con enlace bible://ref/... y atribución limpia
        assert_eq!(slides[4].kind, "scripture");
        assert_eq!(
            slides[4].body_paragraphs,
            vec!["Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito."]
        );
        assert_eq!(slides[4].attribution.as_deref(), Some("Juan 3:16 (RV1909)"));

        // Slide 6: Blockquote formato comando slash `/jn` (encabezado en negrita)
        assert_eq!(slides[5].kind, "scripture");
        assert_eq!(
            slides[5].body_paragraphs,
            vec!["Jehová es mi pastor; nada me faltará."]
        );
        assert_eq!(
            slides[5].attribution.as_deref(),
            Some("Salmos 23:1 (RV1909)")
        );

        // Slide 7: Blockquote bíblico con cita en español plana
        assert_eq!(slides[6].kind, "scripture");
        assert_eq!(
            slides[6].body_paragraphs,
            vec!["Todo lo puedo en Cristo que me fortalece."]
        );
        assert_eq!(slides[6].attribution.as_deref(), Some("Filipenses 4:13"));

        // Slide 8: Blockquote no bíblico marcado explícitamente con [slide] y enlace doc:// limpiado
        assert_eq!(slides[7].kind, "content");
        assert_eq!(
            slides[7].body_paragraphs,
            vec!["La oración es el abrir del corazón a Dios como a un amigo."]
        );
        assert_eq!(
            slides[7].attribution.as_deref(),
            Some("Elena G. de White, CC 93")
        );

        // Verificar que ninguna diapositiva contiene texto de bloques ignorados ni sintaxis bible:// / doc://
        for slide in &slides {
            let combined = format!(
                "{} {} {}",
                slide.heading.as_deref().unwrap_or(""),
                slide.body_paragraphs.join(" "),
                slide.attribution.as_deref().unwrap_or("")
            );
            assert!(!combined.contains("Párrafo introductorio normal"));
            assert!(!combined.contains("Otro párrafo privado"));
            assert!(!combined.contains("reflexión personal"));
            assert!(!combined.contains("bloque de código"));
            assert!(!combined.contains("bible://"));
            assert!(!combined.contains("doc://"));
            assert!(!combined.to_ascii_lowercase().contains("[slide]"));
        }
    }

    #[test]
    fn empty_title_falls_back_to_default_portada_title() {
        let slides = extract_slides_from_markdown("   ", "");
        assert_eq!(slides.len(), 1);
        assert_eq!(slides[0].kind, "title");
        assert_eq!(slides[0].heading.as_deref(), Some("Sermón sin título"));
    }

    #[test]
    fn generates_self_contained_16_9_html_with_strict_xss_escaping_and_print_css() {
        let md = r#"
## [slide] Título con <script>alert(1)</script> & "comillas"

[slide] Texto malicioso <img src=x onerror="alert(1)"> y 'comillas simples'

> Porque de tal manera amó Dios al mundo.
> — [Juan 3:16](bible://ref/500/3/16) (RV1909)
"#;

        let deck = generate_sermon_slides_html("Sermón <script>alert(1)</script>", md).unwrap();
        assert_eq!(deck.slide_count, 4);
        assert!(deck.output_path.is_none());

        let html = &deck.html_document;
        assert!(html.starts_with("<!DOCTYPE html>"));
        assert!(html.contains("@media print"));
        assert!(html.contains("size: 16in 9in landscape;"));
        assert!(html.contains("break-after: page;"));
        assert!(html.contains("page-break-after: always;"));
        assert!(html.contains("ArrowRight"));
        assert!(html.contains("ArrowLeft"));
        assert!(html.contains("1 / 4"));

        // 100% offline: cero URLs externas.
        assert!(!html.contains("http://"));
        assert!(!html.contains("https://"));

        // Escapado HTML estricto contra XSS.
        assert!(!html.contains("<script>alert(1)</script>"));
        assert!(!html.contains("<img src=x"));
        assert!(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"));
        assert!(html.contains("&amp; &quot;comillas&quot;"));
        assert!(html.contains("&#39;comillas simples&#39;"));
    }

    #[test]
    fn exports_slides_atomically_to_disk_and_rejects_invalid_paths() {
        let dir = tempdir().unwrap();
        let output_file = dir.path().join("export").join("sermon_slides.html");
        let output_str = output_file.to_string_lossy().into_owned();

        let md = "## [slide] Punto Principal\n- Fe\n- Esperanza\n";
        let deck = export_sermon_slides_html("Fe y Esperanza", md, &output_str).unwrap();

        assert_eq!(deck.slide_count, 2);
        let written_path = deck.output_path.as_deref().unwrap();
        assert!(Path::new(written_path).is_file());

        let content_on_disk = fs::read_to_string(written_path).unwrap();
        assert_eq!(content_on_disk, deck.html_document);
        assert!(content_on_disk.contains("Fe y Esperanza"));
        assert!(content_on_disk.contains("Punto Principal"));

        // No debe quedar ningún archivo temporal .tmp en el directorio.
        let tmp_leftovers: Vec<_> = fs::read_dir(output_file.parent().unwrap())
            .unwrap()
            .filter_map(Result::ok)
            .filter(|e| e.file_name().to_string_lossy().ends_with(".tmp"))
            .collect();
        assert!(tmp_leftovers.is_empty());

        // Rechazar ruta vacía
        assert!(matches!(
            export_sermon_slides_html("T", md, "   "),
            Err(CoreError::InvalidInput(_))
        ));

        // Rechazar directorio existente
        let dir_str = dir.path().to_string_lossy().into_owned();
        assert!(matches!(
            export_sermon_slides_html("T", md, &dir_str),
            Err(CoreError::InvalidInput(_))
        ));

        // Rechazar path traversal con '..'
        assert!(matches!(
            export_sermon_slides_html("T", md, "../escape.html"),
            Err(CoreError::InvalidInput(_))
        ));
    }
}
