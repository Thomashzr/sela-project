use std::collections::HashMap;
use std::sync::OnceLock;

use serde::{Deserialize, Serialize};

use crate::{CoreError, CoreResult};

/// Metadatos de un libro canónico de la Biblia en español con numeración MyBible (10..730).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CanonicalBook {
    /// Número estándar MyBible (`10` = Génesis .. `730` = Apocalipsis).
    pub book_number: i32,
    /// Nombre canónico en español con tildes (ej. `"1 Corintios"`, `"Génesis"`).
    pub canonical_name: &'static str,
    /// Abreviatura estándar corta en español (ej. `"1 Cor"`, `"Gén"`).
    pub short_name: &'static str,
    /// Cantidad estándar de capítulos del libro (canon protestante de 66 libros).
    pub chapter_count: i32,
    /// Alias normalizados (minúsculas, sin tildes, espacios colapsados).
    pub aliases: &'static [&'static str],
}

impl CanonicalBook {
    /// Indica si el libro consta de un único capítulo (Abdías, Filemón, 2 Juan, 3 Juan, Judas).
    pub const fn is_single_chapter(&self) -> bool {
        self.chapter_count == 1
    }
}

/// Referencia bíblica parseada y normalizada, alineada con `ParsedReferenceDto`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedReference {
    pub book_number: i32,
    pub chapter: i32,
    pub verse_start: Option<i32>,
    pub verse_end: Option<i32>,
    pub normalized_label: String,
}

/// Tabla completa de los 66 libros canónicos mapeados a numeración MyBible (`10`..`730`).
pub const CANONICAL_BOOKS: &[CanonicalBook] = &[
    // --- Antiguo Testamento (39 libros) ---
    CanonicalBook {
        book_number: 10,
        canonical_name: "Génesis",
        short_name: "Gén",
        chapter_count: 50,
        aliases: &["genesis", "gen", "gn", "ge"],
    },
    CanonicalBook {
        book_number: 20,
        canonical_name: "Éxodo",
        short_name: "Éxo",
        chapter_count: 40,
        aliases: &["exodo", "exo", "ex"],
    },
    CanonicalBook {
        book_number: 30,
        canonical_name: "Levítico",
        short_name: "Lev",
        chapter_count: 27,
        aliases: &["levitico", "lev", "lv", "le"],
    },
    CanonicalBook {
        book_number: 40,
        canonical_name: "Números",
        short_name: "Núm",
        chapter_count: 36,
        aliases: &["numeros", "num", "nm", "nu"],
    },
    CanonicalBook {
        book_number: 50,
        canonical_name: "Deuteronomio",
        short_name: "Deut",
        chapter_count: 34,
        aliases: &["deuteronomio", "deut", "deu", "dt", "de"],
    },
    CanonicalBook {
        book_number: 60,
        canonical_name: "Josué",
        short_name: "Jos",
        chapter_count: 24,
        aliases: &["josue", "jos", "js"],
    },
    CanonicalBook {
        book_number: 70,
        canonical_name: "Jueces",
        short_name: "Jue",
        chapter_count: 21,
        aliases: &["jueces", "juec", "jue", "jc", "jg"],
    },
    CanonicalBook {
        book_number: 80,
        canonical_name: "Rut",
        short_name: "Rut",
        chapter_count: 4,
        aliases: &["rut", "ruth", "rt", "ru"],
    },
    CanonicalBook {
        book_number: 90,
        canonical_name: "1 Samuel",
        short_name: "1 Sam",
        chapter_count: 31,
        aliases: &["1 samuel", "1 sam", "1 sa", "1 sm", "1 s"],
    },
    CanonicalBook {
        book_number: 100,
        canonical_name: "2 Samuel",
        short_name: "2 Sam",
        chapter_count: 24,
        aliases: &["2 samuel", "2 sam", "2 sa", "2 sm", "2 s"],
    },
    CanonicalBook {
        book_number: 110,
        canonical_name: "1 Reyes",
        short_name: "1 Rey",
        chapter_count: 22,
        aliases: &["1 reyes", "1 rey", "1 re", "1 r", "1 ry"],
    },
    CanonicalBook {
        book_number: 120,
        canonical_name: "2 Reyes",
        short_name: "2 Rey",
        chapter_count: 25,
        aliases: &["2 reyes", "2 rey", "2 re", "2 r", "2 ry"],
    },
    CanonicalBook {
        book_number: 130,
        canonical_name: "1 Crónicas",
        short_name: "1 Cró",
        chapter_count: 29,
        aliases: &["1 cronicas", "1 cron", "1 cro", "1 cr"],
    },
    CanonicalBook {
        book_number: 140,
        canonical_name: "2 Crónicas",
        short_name: "2 Cró",
        chapter_count: 36,
        aliases: &["2 cronicas", "2 cron", "2 cro", "2 cr"],
    },
    CanonicalBook {
        book_number: 150,
        canonical_name: "Esdras",
        short_name: "Esd",
        chapter_count: 10,
        aliases: &["esdras", "esdr", "esd", "ezr"],
    },
    CanonicalBook {
        book_number: 160,
        canonical_name: "Nehemías",
        short_name: "Neh",
        chapter_count: 13,
        aliases: &["nehemias", "neh", "ne"],
    },
    CanonicalBook {
        book_number: 190,
        canonical_name: "Ester",
        short_name: "Est",
        chapter_count: 10,
        aliases: &["ester", "esther", "est", "et"],
    },
    CanonicalBook {
        book_number: 220,
        canonical_name: "Job",
        short_name: "Job",
        chapter_count: 42,
        aliases: &["job", "jb"],
    },
    CanonicalBook {
        book_number: 230,
        canonical_name: "Salmos",
        short_name: "Sal",
        chapter_count: 150,
        aliases: &["salmos", "salmo", "salm", "sal", "sl", "ps"],
    },
    CanonicalBook {
        book_number: 240,
        canonical_name: "Proverbios",
        short_name: "Prov",
        chapter_count: 31,
        aliases: &["proverbios", "proverbio", "prov", "pro", "prv", "pr"],
    },
    CanonicalBook {
        book_number: 250,
        canonical_name: "Eclesiastés",
        short_name: "Ecl",
        chapter_count: 12,
        aliases: &["eclesiastes", "ecles", "ecl", "ec", "cohelet", "qoh"],
    },
    CanonicalBook {
        book_number: 260,
        canonical_name: "Cantares",
        short_name: "Cant",
        chapter_count: 8,
        aliases: &[
            "cantares",
            "cantar de los cantares",
            "cantar",
            "cant",
            "cnt",
            "can",
            "ct",
            "ca",
        ],
    },
    CanonicalBook {
        book_number: 290,
        canonical_name: "Isaías",
        short_name: "Isa",
        chapter_count: 66,
        aliases: &["isaias", "isa", "is"],
    },
    CanonicalBook {
        book_number: 300,
        canonical_name: "Jeremías",
        short_name: "Jer",
        chapter_count: 52,
        aliases: &["jeremias", "jer", "jr", "je"],
    },
    CanonicalBook {
        book_number: 310,
        canonical_name: "Lamentaciones",
        short_name: "Lam",
        chapter_count: 5,
        aliases: &["lamentaciones", "lam", "lm", "la"],
    },
    CanonicalBook {
        book_number: 330,
        canonical_name: "Ezequiel",
        short_name: "Eze",
        chapter_count: 48,
        aliases: &["ezequiel", "ezeq", "eze", "ezq", "ez"],
    },
    CanonicalBook {
        book_number: 340,
        canonical_name: "Daniel",
        short_name: "Dan",
        chapter_count: 12,
        aliases: &["daniel", "dan", "dn", "da"],
    },
    CanonicalBook {
        book_number: 350,
        canonical_name: "Oseas",
        short_name: "Ose",
        chapter_count: 14,
        aliases: &["oseas", "ose", "os"],
    },
    CanonicalBook {
        book_number: 360,
        canonical_name: "Joel",
        short_name: "Joel",
        chapter_count: 3,
        aliases: &["joel", "joe", "jl"],
    },
    CanonicalBook {
        book_number: 370,
        canonical_name: "Amós",
        short_name: "Amós",
        chapter_count: 9,
        aliases: &["amos", "amo", "am"],
    },
    CanonicalBook {
        book_number: 380,
        canonical_name: "Abdías",
        short_name: "Abd",
        chapter_count: 1,
        aliases: &["abdias", "abd", "ab", "ob"],
    },
    CanonicalBook {
        book_number: 390,
        canonical_name: "Jonás",
        short_name: "Jon",
        chapter_count: 4,
        aliases: &["jonas", "jon", "jnh"],
    },
    CanonicalBook {
        book_number: 400,
        canonical_name: "Miqueas",
        short_name: "Miq",
        chapter_count: 7,
        aliases: &["miqueas", "miq", "mq", "mi"],
    },
    CanonicalBook {
        book_number: 410,
        canonical_name: "Nahúm",
        short_name: "Nah",
        chapter_count: 3,
        aliases: &["nahum", "nah", "nh", "na"],
    },
    CanonicalBook {
        book_number: 420,
        canonical_name: "Habacuc",
        short_name: "Hab",
        chapter_count: 3,
        aliases: &["habacuc", "hab", "ha"],
    },
    CanonicalBook {
        book_number: 430,
        canonical_name: "Sofonías",
        short_name: "Sof",
        chapter_count: 3,
        aliases: &["sofonias", "sof", "sf", "so"],
    },
    CanonicalBook {
        book_number: 440,
        canonical_name: "Hageo",
        short_name: "Hag",
        chapter_count: 2,
        aliases: &["hageo", "hag", "hg", "ageo", "ag"],
    },
    CanonicalBook {
        book_number: 450,
        canonical_name: "Zacarías",
        short_name: "Zac",
        chapter_count: 14,
        aliases: &["zacarias", "zac", "zc", "za"],
    },
    CanonicalBook {
        book_number: 460,
        canonical_name: "Malaquías",
        short_name: "Mal",
        chapter_count: 4,
        aliases: &["malaquias", "mal", "ml"],
    },
    // --- Nuevo Testamento (27 libros) ---
    CanonicalBook {
        book_number: 470,
        canonical_name: "Mateo",
        short_name: "Mat",
        chapter_count: 28,
        aliases: &["mateo", "mat", "mt"],
    },
    CanonicalBook {
        book_number: 480,
        canonical_name: "Marcos",
        short_name: "Mar",
        chapter_count: 16,
        aliases: &["marcos", "marc", "mar", "mr", "mc", "mk"],
    },
    CanonicalBook {
        book_number: 490,
        canonical_name: "Lucas",
        short_name: "Luc",
        chapter_count: 24,
        aliases: &["lucas", "luc", "lc", "lu", "lk"],
    },
    CanonicalBook {
        book_number: 500,
        canonical_name: "Juan",
        short_name: "Jn",
        chapter_count: 21,
        aliases: &["juan", "jua", "jn"],
    },
    CanonicalBook {
        book_number: 510,
        canonical_name: "Hechos",
        short_name: "Hch",
        chapter_count: 28,
        aliases: &[
            "hechos",
            "hechos de los apostoles",
            "hchs",
            "hch",
            "hech",
            "hec",
            "hc",
            "act",
        ],
    },
    CanonicalBook {
        book_number: 520,
        canonical_name: "Romanos",
        short_name: "Rom",
        chapter_count: 16,
        aliases: &["romanos", "rom", "rm", "ro"],
    },
    CanonicalBook {
        book_number: 530,
        canonical_name: "1 Corintios",
        short_name: "1 Cor",
        chapter_count: 16,
        aliases: &["1 corintios", "1 cor", "1 co"],
    },
    CanonicalBook {
        book_number: 540,
        canonical_name: "2 Corintios",
        short_name: "2 Cor",
        chapter_count: 13,
        aliases: &["2 corintios", "2 cor", "2 co"],
    },
    CanonicalBook {
        book_number: 550,
        canonical_name: "Gálatas",
        short_name: "Gál",
        chapter_count: 6,
        aliases: &["galatas", "gal", "gl", "ga"],
    },
    CanonicalBook {
        book_number: 560,
        canonical_name: "Efesios",
        short_name: "Efe",
        chapter_count: 6,
        aliases: &["efesios", "efe", "ef"],
    },
    CanonicalBook {
        book_number: 570,
        canonical_name: "Filipenses",
        short_name: "Fil",
        chapter_count: 4,
        aliases: &["filipenses", "filip", "fil", "flp", "fp", "fi"],
    },
    CanonicalBook {
        book_number: 580,
        canonical_name: "Colosenses",
        short_name: "Col",
        chapter_count: 4,
        aliases: &["colosenses", "col", "cl"],
    },
    CanonicalBook {
        book_number: 590,
        canonical_name: "1 Tesalonicenses",
        short_name: "1 Tes",
        chapter_count: 5,
        aliases: &["1 tesalonicenses", "1 tes", "1 ts", "1 te"],
    },
    CanonicalBook {
        book_number: 600,
        canonical_name: "2 Tesalonicenses",
        short_name: "2 Tes",
        chapter_count: 3,
        aliases: &["2 tesalonicenses", "2 tes", "2 ts", "2 te"],
    },
    CanonicalBook {
        book_number: 610,
        canonical_name: "1 Timoteo",
        short_name: "1 Tim",
        chapter_count: 6,
        aliases: &["1 timoteo", "1 tim", "1 tm", "1 ti"],
    },
    CanonicalBook {
        book_number: 620,
        canonical_name: "2 Timoteo",
        short_name: "2 Tim",
        chapter_count: 4,
        aliases: &["2 timoteo", "2 tim", "2 tm", "2 ti"],
    },
    CanonicalBook {
        book_number: 630,
        canonical_name: "Tito",
        short_name: "Tit",
        chapter_count: 3,
        aliases: &["tito", "tit", "tt", "ti"],
    },
    CanonicalBook {
        book_number: 640,
        canonical_name: "Filemón",
        short_name: "Flm",
        chapter_count: 1,
        aliases: &["filemon", "film", "flm", "fln", "fm", "phm"],
    },
    CanonicalBook {
        book_number: 650,
        canonical_name: "Hebreos",
        short_name: "Heb",
        chapter_count: 13,
        aliases: &["hebreos", "hebr", "heb", "hb", "he"],
    },
    CanonicalBook {
        book_number: 660,
        canonical_name: "Santiago",
        short_name: "Sant",
        chapter_count: 5,
        aliases: &["santiago", "sant", "stgo", "stg", "snt", "sgo", "st", "jas"],
    },
    CanonicalBook {
        book_number: 670,
        canonical_name: "1 Pedro",
        short_name: "1 Ped",
        chapter_count: 5,
        aliases: &["1 pedro", "1 ped", "1 pd", "1 pe", "1 p"],
    },
    CanonicalBook {
        book_number: 680,
        canonical_name: "2 Pedro",
        short_name: "2 Ped",
        chapter_count: 3,
        aliases: &["2 pedro", "2 ped", "2 pd", "2 pe", "2 p"],
    },
    CanonicalBook {
        book_number: 690,
        canonical_name: "1 Juan",
        short_name: "1 Jn",
        chapter_count: 5,
        aliases: &["1 juan", "1 jua", "1 jn"],
    },
    CanonicalBook {
        book_number: 700,
        canonical_name: "2 Juan",
        short_name: "2 Jn",
        chapter_count: 1,
        aliases: &["2 juan", "2 jua", "2 jn"],
    },
    CanonicalBook {
        book_number: 710,
        canonical_name: "3 Juan",
        short_name: "3 Jn",
        chapter_count: 1,
        aliases: &["3 juan", "3 jua", "3 jn"],
    },
    CanonicalBook {
        book_number: 720,
        canonical_name: "Judas",
        short_name: "Jud",
        chapter_count: 1,
        aliases: &["judas", "jud", "jd"],
    },
    CanonicalBook {
        book_number: 730,
        canonical_name: "Apocalipsis",
        short_name: "Apoc",
        chapter_count: 22,
        aliases: &["apocalipsis", "apoc", "apo", "ap", "revelacion", "rev"],
    },
];

static ALIAS_INDEX: OnceLock<HashMap<&'static str, &'static CanonicalBook>> = OnceLock::new();

fn alias_index() -> &'static HashMap<&'static str, &'static CanonicalBook> {
    ALIAS_INDEX.get_or_init(|| {
        let mut map = HashMap::with_capacity(280);
        for book in CANONICAL_BOOKS {
            for &alias in book.aliases {
                map.insert(alias, book);
            }
        }
        map
    })
}

/// Devuelve la lista completa de los 66 libros canónicos en orden bíblico.
pub fn all_canonical_books() -> &'static [CanonicalBook] {
    CANONICAL_BOOKS
}

/// Busca un libro canónico por su número MyBible (`10`..`730`).
pub fn book_by_number(book_number: i32) -> Option<&'static CanonicalBook> {
    CANONICAL_BOOKS
        .binary_search_by_key(&book_number, |b| b.book_number)
        .ok()
        .and_then(|idx| CANONICAL_BOOKS.get(idx))
}

/// Devuelve el nombre canónico en español para un número de libro MyBible.
pub fn canonical_book_name(book_number: i32) -> Option<&'static str> {
    book_by_number(book_number).map(|b| b.canonical_name)
}

/// Resuelve un nombre o abreviatura de libro bíblico en español al `CanonicalBook` correspondiente.
pub fn lookup_book(input: &str) -> Option<&'static CanonicalBook> {
    let normalized = normalize_book_key(input)?;
    alias_index().get(normalized.as_str()).copied()
}

/// Parsea una referencia bíblica en español (ej. `"Jn 3:16"`, `"1ª Corintios 13:4–7"`, `"Jud 24"`).
///
/// Soporta:
/// - Los 66 libros canónicos con nombres completos, abreviaturas (con/sin punto), con/sin tildes.
/// - Prefijos numéricos, ordinales y romanos (`1`, `1ª`, `1ra`, `I`, `II`, `III`, `Primera de`, etc.).
/// - Capítulo completo (`Sal 23`), versículo único (`Jn 3:16`, `Juan 3,16`, `Jn 3.16`),
///   rangos (`1 Co 13:4-7`, `1Co 13:4–7`) y libros de un capítulo (`Abd 12`, `Jud 24-25`, `Jud 1:24`).
pub fn parse_reference(input: &str) -> CoreResult<ParsedReference> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidReference(
            "la referencia no puede estar vacía".to_string(),
        ));
    }

    let (book_raw, ref_raw) = split_book_and_numbers(trimmed)?;
    let book = lookup_book(book_raw).ok_or_else(|| {
        CoreError::InvalidReference(format!("libro bíblico desconocido: '{book_raw}'"))
    })?;

    let (chapter, verse_start, verse_end) = parse_numeric_portion(ref_raw, book)?;
    let normalized_label = format_normalized_label(book.canonical_name, chapter, verse_start, verse_end);

    Ok(ParsedReference {
        book_number: book.book_number,
        chapter,
        verse_start,
        verse_end,
        normalized_label,
    })
}

/// Separa una referencia recortada en `(porción_libro, porción_numérica)`.
///
/// La separación ocurre en el primer dígito ASCII que aparece después de al menos un carácter
/// alfabético (para no cortar prefijos numéricos como `1` en `"1 Co 13:4"`).
fn split_book_and_numbers(trimmed: &str) -> CoreResult<(&str, &str)> {
    let mut seen_alpha = false;
    let mut split_idx: Option<usize> = None;

    for (idx, ch) in trimmed.char_indices() {
        if ch.is_ascii_digit() {
            if seen_alpha {
                split_idx = Some(idx);
                break;
            }
        } else if ch.is_alphabetic() {
            seen_alpha = true;
        }
    }

    let idx = split_idx.ok_or_else(|| {
        CoreError::InvalidReference(format!(
            "falta capítulo o versículo en la referencia: '{trimmed}'"
        ))
    })?;

    // Si hay un signo '-' inmediatamente antes del primer dígito (ej. "Sal -5"),
    // incluirlo en la porción numérica para reportar capítulo negativo.
    let adjusted_idx = if let Some(prefix) = trimmed.get(..idx) {
        if let Some(before_minus) = prefix.strip_suffix('-') {
            if before_minus.is_empty() || before_minus.ends_with(char::is_whitespace) {
                idx.saturating_sub(1)
            } else {
                idx
            }
        } else {
            idx
        }
    } else {
        idx
    };

    let (book_part, num_part) = trimmed.split_at(adjusted_idx);
    let book_trimmed = book_part.trim();
    let num_trimmed = num_part.trim();

    if book_trimmed.is_empty() || num_trimmed.is_empty() {
        return Err(CoreError::InvalidReference(format!(
            "formato de referencia incompleto: '{trimmed}'"
        )));
    }

    Ok((book_trimmed, num_trimmed))
}

/// Normaliza un nombre o abreviatura de libro a la clave usada en `ALIAS_INDEX`.
fn normalize_book_key(raw: &str) -> Option<String> {
    let mut folded = String::with_capacity(raw.len());
    let mut prev_was_ordinal_digit = false;

    for ch in raw.chars() {
        // Ignorar marcas combinantes NFD (ej. acento agudo U+0301 en macOS).
        if ('\u{0300}'..='\u{036F}').contains(&ch) {
            continue;
        }

        if ch == '.' || ch.is_whitespace() {
            folded.push(' ');
            prev_was_ordinal_digit = false;
            continue;
        }

        if matches!(ch, 'ª' | 'º' | '°') {
            if prev_was_ordinal_digit {
                folded.push(' ');
                prev_was_ordinal_digit = false;
                continue;
            }
            return None;
        }

        let mapped = fold_spanish_char(ch);
        if !mapped.is_ascii_alphanumeric() {
            return None;
        }

        prev_was_ordinal_digit = folded.trim().is_empty() && matches!(mapped, '1' | '2' | '3');
        folded.push(mapped);
    }

    let raw_tokens: Vec<&str> = folded.split_whitespace().collect();
    if raw_tokens.is_empty() {
        return None;
    }

    let mut normalized_tokens: Vec<&str> = Vec::with_capacity(raw_tokens.len() + 1);
    let mut has_numeric_prefix = false;
    let first = raw_tokens[0];
    let rest = &raw_tokens[1..];

    match first {
        "1" | "1a" | "1ra" | "1o" | "1ro" | "1er" => {
            normalized_tokens.push("1");
            has_numeric_prefix = true;
        }
        "2" | "2a" | "2da" | "2o" | "2do" => {
            normalized_tokens.push("2");
            has_numeric_prefix = true;
        }
        "3" | "3a" | "3ra" | "3o" | "3ro" | "3er" => {
            normalized_tokens.push("3");
            has_numeric_prefix = true;
        }
        "i" | "primera" | "primero" | "primer" if !rest.is_empty() => {
            normalized_tokens.push("1");
            has_numeric_prefix = true;
        }
        "ii" | "segunda" | "segundo" if !rest.is_empty() => {
            normalized_tokens.push("2");
            has_numeric_prefix = true;
        }
        "iii" | "tercera" | "tercero" | "tercer" if !rest.is_empty() => {
            normalized_tokens.push("3");
            has_numeric_prefix = true;
        }
        _ => {
            // Soportar prefijos numéricos pegados al libro: "1co", "2rey", "3jn", "1corintios".
            if let Some(suffix) = first.strip_prefix('1') {
                if !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_alphabetic()) {
                    normalized_tokens.push("1");
                    normalized_tokens.push(suffix);
                    has_numeric_prefix = true;
                } else {
                    normalized_tokens.push(first);
                }
            } else if let Some(suffix) = first.strip_prefix('2') {
                if !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_alphabetic()) {
                    normalized_tokens.push("2");
                    normalized_tokens.push(suffix);
                    has_numeric_prefix = true;
                } else {
                    normalized_tokens.push(first);
                }
            } else if let Some(suffix) = first.strip_prefix('3') {
                if !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_alphabetic()) {
                    normalized_tokens.push("3");
                    normalized_tokens.push(suffix);
                    has_numeric_prefix = true;
                } else {
                    normalized_tokens.push(first);
                }
            } else {
                normalized_tokens.push(first);
            }
        }
    }

    // Permitir "de" opcional tras prefijo ordinal/numérico (ej. "1ª de Corintios", "Primera de Juan").
    let rest_slice = if has_numeric_prefix && normalized_tokens.len() == 1 {
        if rest.first().copied() == Some("de") && rest.len() >= 2 {
            &rest[1..]
        } else {
            rest
        }
    } else {
        rest
    };

    normalized_tokens.extend_from_slice(rest_slice);

    if normalized_tokens.is_empty() {
        return None;
    }

    Some(normalized_tokens.join(" "))
}

/// Convierte caracteres latinos/españoles con diacríticos a su equivalente ASCII minúscula.
fn fold_spanish_char(ch: char) -> char {
    match ch {
        'á' | 'à' | 'ä' | 'â' | 'ã' | 'å' | 'Á' | 'À' | 'Ä' | 'Â' | 'Ã' | 'Å' => 'a',
        'é' | 'è' | 'ë' | 'ê' | 'É' | 'È' | 'Ë' | 'Ê' => 'e',
        'í' | 'ì' | 'ï' | 'î' | 'Í' | 'Ì' | 'Ï' | 'Î' => 'i',
        'ó' | 'ò' | 'ö' | 'ô' | 'õ' | 'Ó' | 'Ò' | 'Ö' | 'Ô' | 'Õ' => 'o',
        'ú' | 'ù' | 'ü' | 'û' | 'Ú' | 'Ù' | 'Ü' | 'Û' => 'u',
        'ñ' | 'Ñ' => 'n',
        'ç' | 'Ç' => 'c',
        other => other.to_ascii_lowercase(),
    }
}

/// Parsea la porción numérica (capítulo, versículo o rango) según el libro resuelto.
fn parse_numeric_portion(
    ref_raw: &str,
    book: &CanonicalBook,
) -> CoreResult<(i32, Option<i32>, Option<i32>)> {
    let cleaned = normalize_numeric_separators(ref_raw);
    if cleaned.is_empty() {
        return Err(CoreError::InvalidReference(
            "falta capítulo o versículo".to_string(),
        ));
    }

    if cleaned.contains(':') {
        let mut parts = cleaned.split(':');
        let chapter_part = parts.next().unwrap_or_default().trim();
        let verse_part = parts.next().unwrap_or_default().trim();
        if parts.next().is_some() {
            return Err(CoreError::InvalidReference(format!(
                "demasiados separadores en '{ref_raw}'"
            )));
        }

        let chapter = parse_positive_i32(chapter_part, "capítulo")?;
        if book.is_single_chapter() && chapter != 1 {
            return Err(CoreError::InvalidReference(format!(
                "{} solo tiene 1 capítulo (se recibió capítulo {chapter})",
                book.canonical_name
            )));
        }

        let (verse_start, verse_end) = parse_verse_or_range(verse_part)?;
        return Ok((chapter, Some(verse_start), verse_end));
    }

    // Sin separador capítulo:versículo.
    if book.is_single_chapter() {
        let (verse_start, verse_end) = parse_verse_or_range(&cleaned)?;
        Ok((1, Some(verse_start), verse_end))
    } else {
        if cleaned.contains('-') {
            return Err(CoreError::InvalidReference(format!(
                "rango sin versículo no soportado en '{}': '{ref_raw}'",
                book.canonical_name
            )));
        }
        let chapter = parse_positive_i32(&cleaned, "capítulo")?;
        Ok((chapter, None, None))
    }
}

/// Unifica separadores de versículo (`,` y `.` -> `:`) y guiones (`–`, `—`, `−` -> `-`),
/// eliminando espacios alrededor de `:` y `-` pero preservando espacios entre dígitos sueltos.
fn normalize_numeric_separators(raw: &str) -> String {
    let unified: String = raw
        .trim()
        .chars()
        .map(|c| match c {
            ',' | '.' => ':',
            '–' | '—' | '−' => '-',
            other => other,
        })
        .collect();

    let mut out = String::with_capacity(unified.len());
    let chars: Vec<char> = unified.chars().collect();
    for (i, &ch) in chars.iter().enumerate() {
        if ch.is_whitespace() {
            let prev_is_sep = out.ends_with(':') || out.ends_with('-');
            let next_is_sep = chars
                .get(i + 1..)
                .and_then(|slice| slice.iter().find(|c| !c.is_whitespace()))
                .is_some_and(|&c| c == ':' || c == '-');
            if prev_is_sep || next_is_sep {
                continue;
            }
        }
        out.push(ch);
    }

    out
}

/// Parsea un versículo único (`"16"`) o un rango (`"4-7"`).
fn parse_verse_or_range(part: &str) -> CoreResult<(i32, Option<i32>)> {
    let trimmed = part.trim();
    if trimmed.contains('-') {
        let mut bounds = trimmed.split('-');
        let start_str = bounds.next().unwrap_or_default().trim();
        let end_str = bounds.next().unwrap_or_default().trim();
        if bounds.next().is_some() {
            return Err(CoreError::InvalidReference(format!(
                "rango de versículos inválido: '{trimmed}'"
            )));
        }

        let start = parse_positive_i32(start_str, "versículo inicial")?;
        let end = parse_positive_i32(end_str, "versículo final")?;
        if end < start {
            return Err(CoreError::InvalidReference(format!(
                "rango de versículos invertido ({start}-{end})"
            )));
        }

        let normalized_end = if end == start { None } else { Some(end) };
        Ok((start, normalized_end))
    } else {
        let verse = parse_positive_i32(trimmed, "versículo")?;
        Ok((verse, None))
    }
}

/// Parsea un entero estrictamente positivo (`>= 1`) aceptando únicamente dígitos ASCII.
fn parse_positive_i32(raw: &str, field_name: &str) -> CoreResult<i32> {
    if raw.is_empty() || !raw.bytes().all(|b| b.is_ascii_digit()) {
        return Err(CoreError::InvalidReference(format!(
            "{field_name} inválido: '{raw}'"
        )));
    }

    let value = raw.parse::<i32>().map_err(|_| {
        CoreError::InvalidReference(format!("{field_name} fuera de rango: '{raw}'"))
    })?;

    if value <= 0 {
        return Err(CoreError::InvalidReference(format!(
            "{field_name} debe ser mayor que 0 (se recibió {value})"
        )));
    }

    Ok(value)
}

fn format_normalized_label(
    canonical_name: &str,
    chapter: i32,
    verse_start: Option<i32>,
    verse_end: Option<i32>,
) -> String {
    match (verse_start, verse_end) {
        (None, _) => format!("{canonical_name} {chapter}"),
        (Some(start), None) => format!("{canonical_name} {chapter}:{start}"),
        (Some(start), Some(end)) => format!("{canonical_name} {chapter}:{start}-{end}"),
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use super::*;

    #[test]
    fn canonical_table_has_66_books_unique_numbers_and_unique_aliases() {
        assert_eq!(CANONICAL_BOOKS.len(), 66);

        let total_chapters: i32 = CANONICAL_BOOKS.iter().map(|b| b.chapter_count).sum();
        assert_eq!(total_chapters, 1189);

        let mut numbers = HashSet::new();
        let mut aliases = HashSet::new();
        let mut prev_num = 0;

        for book in CANONICAL_BOOKS {
            assert!(
                book.book_number > prev_num,
                "Los números MyBible deben estar estrictamente ordenados"
            );
            prev_num = book.book_number;
            assert!(numbers.insert(book.book_number));
            assert!(!book.aliases.is_empty());

            for &alias in book.aliases {
                assert!(
                    aliases.insert(alias),
                    "Alias duplicado detectado: '{alias}' en {}",
                    book.canonical_name
                );
            }
        }
    }

    #[test]
    fn parses_all_66_canonical_books_by_name_and_short_name() {
        for book in CANONICAL_BOOKS {
            let full_input = format!("{} 1:1", book.canonical_name);
            let parsed_full = parse_reference(&full_input).unwrap();
            assert_eq!(parsed_full.book_number, book.book_number);
            assert_eq!(parsed_full.chapter, 1);
            assert_eq!(parsed_full.verse_start, Some(1));
            assert_eq!(parsed_full.verse_end, None);
            assert_eq!(
                parsed_full.normalized_label,
                format!("{} 1:1", book.canonical_name)
            );

            let short_input = format!("{}. 1:1", book.short_name);
            let parsed_short = parse_reference(&short_input).unwrap();
            assert_eq!(parsed_short.book_number, book.book_number);
            assert_eq!(parsed_short.normalized_label, parsed_full.normalized_label);
        }
    }

    #[test]
    fn lookup_helpers_work_for_numbers_and_names() {
        assert_eq!(all_canonical_books().len(), 66);
        assert_eq!(canonical_book_name(10), Some("Génesis"));
        assert_eq!(canonical_book_name(500), Some("Juan"));
        assert_eq!(canonical_book_name(730), Some("Apocalipsis"));
        assert_eq!(canonical_book_name(999), None);

        let book = book_by_number(380).unwrap();
        assert_eq!(book.canonical_name, "Abdías");
        assert!(book.is_single_chapter());

        assert_eq!(lookup_book("Cantar de los Cantares").unwrap().book_number, 260);
        assert_eq!(lookup_book("1ª Cor.").unwrap().book_number, 530);
        assert!(lookup_book("LibroInexistente").is_none());
    }

    #[test]
    fn parses_whole_chapter_references() {
        let sal = parse_reference("Sal 23").unwrap();
        assert_eq!(sal.book_number, 230);
        assert_eq!(sal.chapter, 23);
        assert_eq!(sal.verse_start, None);
        assert_eq!(sal.verse_end, None);
        assert_eq!(sal.normalized_label, "Salmos 23");

        let jn = parse_reference("Jn 3").unwrap();
        assert_eq!(jn.book_number, 500);
        assert_eq!(jn.chapter, 3);
        assert_eq!(jn.verse_start, None);
        assert_eq!(jn.verse_end, None);
        assert_eq!(jn.normalized_label, "Juan 3");
    }

    #[test]
    fn parses_single_verse_with_colon_comma_dot_and_spaces() {
        for input in [
            "Jn 3:16",
            "Jn. 3:16",
            "Juan 3,16",
            "Juan 3, 16",
            "Juan 3.16",
            "  JUAN   3 : 16  ",
            "Jn3:16",
        ] {
            let parsed = parse_reference(input).unwrap();
            assert_eq!(parsed.book_number, 500, "falló con '{input}'");
            assert_eq!(parsed.chapter, 3, "falló con '{input}'");
            assert_eq!(parsed.verse_start, Some(16), "falló con '{input}'");
            assert_eq!(parsed.verse_end, None, "falló con '{input}'");
            assert_eq!(parsed.normalized_label, "Juan 3:16", "falló con '{input}'");
        }
    }

    #[test]
    fn parses_verse_ranges_with_hyphen_endash_and_emdash() {
        for input in [
            "1 Co 13:4-7",
            "1Co 13:4–7",
            "1ª Corintios 13:4—7",
            "1ra Corintios 13:4 - 7",
            "I Corintios 13,4–7",
            "1. Cor. 13.4-7",
            "1ª de Corintios 13:4-7",
            "Primera de Corintios 13:4-7",
        ] {
            let parsed = parse_reference(input).unwrap();
            assert_eq!(parsed.book_number, 530, "falló con '{input}'");
            assert_eq!(parsed.chapter, 13, "falló con '{input}'");
            assert_eq!(parsed.verse_start, Some(4), "falló con '{input}'");
            assert_eq!(parsed.verse_end, Some(7), "falló con '{input}'");
            assert_eq!(
                parsed.normalized_label, "1 Corintios 13:4-7",
                "falló con '{input}'"
            );
        }
    }

    #[test]
    fn parses_diacritics_nfc_nfd_and_case_variants() {
        let nfc = parse_reference("Génesis 1:1").unwrap();
        let ascii = parse_reference("genesis 1:1").unwrap();
        let nfd = parse_reference("Ge\u{0301}nesis 1:1").unwrap();
        assert_eq!(nfc, ascii);
        assert_eq!(nfc, nfd);
        assert_eq!(nfc.book_number, 10);
        assert_eq!(nfc.normalized_label, "Génesis 1:1");

        let exo = parse_reference("EXODO 20:8-11").unwrap();
        assert_eq!(exo.book_number, 20);
        assert_eq!(exo.normalized_label, "Éxodo 20:8-11");

        let gal = parse_reference("gál 5:22-23").unwrap();
        assert_eq!(gal.book_number, 550);
        assert_eq!(gal.normalized_label, "Gálatas 5:22-23");
    }

    #[test]
    fn parses_spanish_special_book_variants() {
        let cant = parse_reference("Cantar de los Cantares 2:1").unwrap();
        assert_eq!(cant.book_number, 260);
        assert_eq!(cant.normalized_label, "Cantares 2:1");

        let cnt = parse_reference("Cnt 8:6").unwrap();
        assert_eq!(cnt.book_number, 260);
        assert_eq!(cnt.normalized_label, "Cantares 8:6");

        let ap = parse_reference("Ap 14:6-12").unwrap();
        assert_eq!(ap.book_number, 730);
        assert_eq!(ap.normalized_label, "Apocalipsis 14:6-12");

        let hch = parse_reference("Hechos de los Apóstoles 2:38").unwrap();
        assert_eq!(hch.book_number, 510);
        assert_eq!(hch.normalized_label, "Hechos 2:38");

        let stg = parse_reference("Stgo. 1:5").unwrap();
        assert_eq!(stg.book_number, 660);
        assert_eq!(stg.normalized_label, "Santiago 1:5");
    }

    #[test]
    fn roman_numeral_prefixes_do_not_collide_with_isaias() {
        let isa = parse_reference("Is 53:5").unwrap();
        assert_eq!(isa.book_number, 290);
        assert_eq!(isa.normalized_label, "Isaías 53:5");

        let isa_dot = parse_reference("Is. 40:31").unwrap();
        assert_eq!(isa_dot.book_number, 290);

        let sam1 = parse_reference("I Sam 3:10").unwrap();
        assert_eq!(sam1.book_number, 90);
        assert_eq!(sam1.normalized_label, "1 Samuel 3:10");

        let rey2 = parse_reference("II Reyes 5:14").unwrap();
        assert_eq!(rey2.book_number, 120);
        assert_eq!(rey2.normalized_label, "2 Reyes 5:14");

        let jn3 = parse_reference("III Juan 4").unwrap();
        assert_eq!(jn3.book_number, 710);
        assert_eq!(jn3.chapter, 1);
        assert_eq!(jn3.verse_start, Some(4));
        assert_eq!(jn3.normalized_label, "3 Juan 1:4");
    }

    #[test]
    fn parses_all_five_single_chapter_books_implicit_and_explicit() {
        let abd = parse_reference("Abd 12").unwrap();
        assert_eq!(abd.book_number, 380);
        assert_eq!(abd.chapter, 1);
        assert_eq!(abd.verse_start, Some(12));
        assert_eq!(abd.verse_end, None);
        assert_eq!(abd.normalized_label, "Abdías 1:12");

        let flm = parse_reference("Flm 6").unwrap();
        assert_eq!(flm.book_number, 640);
        assert_eq!(flm.chapter, 1);
        assert_eq!(flm.verse_start, Some(6));
        assert_eq!(flm.normalized_label, "Filemón 1:6");

        let jn2 = parse_reference("2 Jn 9").unwrap();
        assert_eq!(jn2.book_number, 700);
        assert_eq!(jn2.chapter, 1);
        assert_eq!(jn2.verse_start, Some(9));
        assert_eq!(jn2.normalized_label, "2 Juan 1:9");

        let jn3 = parse_reference("3 Jn 4").unwrap();
        assert_eq!(jn3.book_number, 710);
        assert_eq!(jn3.chapter, 1);
        assert_eq!(jn3.verse_start, Some(4));
        assert_eq!(jn3.normalized_label, "3 Juan 1:4");

        let jud_implicit = parse_reference("Jud 24").unwrap();
        let jud_explicit = parse_reference("Jud 1:24").unwrap();
        assert_eq!(jud_implicit, jud_explicit);
        assert_eq!(jud_implicit.book_number, 720);
        assert_eq!(jud_implicit.chapter, 1);
        assert_eq!(jud_implicit.verse_start, Some(24));
        assert_eq!(jud_implicit.normalized_label, "Judas 1:24");

        let jud_range = parse_reference("Jud 24-25").unwrap();
        let jud_range_explicit = parse_reference("Judas 1:24–25").unwrap();
        assert_eq!(jud_range, jud_range_explicit);
        assert_eq!(jud_range.verse_start, Some(24));
        assert_eq!(jud_range.verse_end, Some(25));
        assert_eq!(jud_range.normalized_label, "Judas 1:24-25");
    }

    #[test]
    fn parses_numbered_books_without_space_and_with_ordinals() {
        let cor1 = parse_reference("1Co 15:58").unwrap();
        assert_eq!(cor1.book_number, 530);

        let rey1 = parse_reference("1Rey 18:21").unwrap();
        assert_eq!(rey1.book_number, 110);

        let cro2 = parse_reference("2Cró 7:14").unwrap();
        assert_eq!(cro2.book_number, 140);

        let ped2 = parse_reference("2º Ped 1:21").unwrap();
        assert_eq!(ped2.book_number, 680);

        let tim2 = parse_reference("2da Timoteo 3:16-17").unwrap();
        assert_eq!(tim2.book_number, 620);
        assert_eq!(tim2.normalized_label, "2 Timoteo 3:16-17");

        let jn1 = parse_reference("1ªJn 4:8").unwrap();
        assert_eq!(jn1.book_number, 690);
        assert_eq!(jn1.normalized_label, "1 Juan 4:8");
    }

    #[test]
    fn collapses_equal_start_and_end_verse_range() {
        let parsed = parse_reference("Jn 3:16-16").unwrap();
        assert_eq!(parsed.verse_start, Some(16));
        assert_eq!(parsed.verse_end, None);
        assert_eq!(parsed.normalized_label, "Juan 3:16");
    }

    #[test]
    fn rejects_empty_and_whitespace_inputs() {
        assert!(matches!(
            parse_reference(""),
            Err(CoreError::InvalidReference(_))
        ));
        assert!(matches!(
            parse_reference("   \t\n "),
            Err(CoreError::InvalidReference(_))
        ));
    }

    #[test]
    fn rejects_unknown_books_and_missing_numbers() {
        for bad in [
            "Enoc 1:1",
            "4 Juan 1:1",
            "Juan",
            "123",
            "1 3:16",
            "1ª 3:16",
            "Macabeos 2:1",
        ] {
            assert!(
                matches!(parse_reference(bad), Err(CoreError::InvalidReference(_))),
                "debería rechazar '{bad}'"
            );
        }
    }

    #[test]
    fn rejects_zero_negative_and_overflow_numbers() {
        for bad in [
            "Sal 0",
            "Sal -1",
            "Jn 0:16",
            "Jn 3:0",
            "Jn 3:16-0",
            "Jud 0",
            "Jn 999999999999:1",
            "Jn 3:+16",
        ] {
            assert!(
                matches!(parse_reference(bad), Err(CoreError::InvalidReference(_))),
                "debería rechazar '{bad}'"
            );
        }
    }

    #[test]
    fn rejects_inverted_ranges_and_malformed_separators() {
        for bad in [
            "1 Co 13:7-4",
            "Jud 25-24",
            "Jn 3:16-",
            "Jn 3:-16",
            "Jn 3:16:1",
            "Jn 3:4-5-6",
            "Sal 23-24",
            "Sal 23 24",
            "Jn 3:16a",
            "Jud 2:1",
        ] {
            assert!(
                matches!(parse_reference(bad), Err(CoreError::InvalidReference(_))),
                "debería rechazar '{bad}'"
            );
        }
    }

    #[test]
    fn distinguishes_jonas_juan_filipenses_filemon_habacuc_hebreos() {
        assert_eq!(parse_reference("Jon 2:1").unwrap().book_number, 390);
        assert_eq!(parse_reference("Jn 2:1").unwrap().book_number, 500);
        assert_eq!(parse_reference("Fil 4:13").unwrap().book_number, 570);
        assert_eq!(parse_reference("Flm 10").unwrap().book_number, 640);
        assert_eq!(parse_reference("Hab 2:4").unwrap().book_number, 420);
        assert_eq!(parse_reference("Heb 11:1").unwrap().book_number, 650);
    }
}
