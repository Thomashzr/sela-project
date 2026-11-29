-- ============================================================================
-- SELA — ESQUEMA DE BASE DE DATOS DE USUARIO (user_data.sqlite3)
-- ============================================================================
-- Al abrir en Rust:
--   PRAGMA journal_mode = WAL;
--   PRAGMA synchronous = NORMAL;
--   PRAGMA foreign_keys = ON;
--   PRAGMA temp_store = MEMORY;
-- ============================================================================

-- 1. Repositorios remotos de módulos (oficial dominio público + fuentes del usuario)
CREATE TABLE IF NOT EXISTS module_sources (
    id              TEXT PRIMARY KEY,               -- ej: "official_public", "custom_uuid"
    name            TEXT NOT NULL,
    url             TEXT NOT NULL UNIQUE,           -- URL al registry.json o MyBible .registry.json
    source_format   TEXT NOT NULL DEFAULT 'sela_v1' CHECK (source_format IN (
                        'sela_v1', 'mybible_registry'
                    )),
    enabled         INTEGER NOT NULL DEFAULT 1,
    last_synced_at  TEXT,
    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

-- 2. Registro de módulos instalados localmente
CREATE TABLE IF NOT EXISTS modules (
    id              TEXT PRIMARY KEY,               -- ej: "rv1909", "cba_es", "egw_cs_es"
    module_type     TEXT NOT NULL CHECK (module_type IN (
                        'bible', 'commentary', 'dictionary', 'pdf', 'epub'
                    )),
    title           TEXT NOT NULL,
    short_name      TEXT NOT NULL,                  -- ej: "RV1909", "CBA", "CS"
    language        TEXT NOT NULL DEFAULT 'es',
    author          TEXT,
    source_id       TEXT REFERENCES module_sources(id) ON DELETE SET NULL,
    file_path       TEXT NOT NULL UNIQUE,           -- Relativa a <data_dir>/modules/
    file_hash       TEXT NOT NULL,                  -- SHA-256
    is_indexed      INTEGER NOT NULL DEFAULT 0,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

-- 3. Trimestres de Escuela Sabática descargados offline
CREATE TABLE IF NOT EXISTS sabbath_school_quarterlies (
    id              TEXT PRIMARY KEY,               -- ej: "es/2026-04"
    language        TEXT NOT NULL DEFAULT 'es',
    title           TEXT NOT NULL,
    description     TEXT,
    human_date      TEXT NOT NULL,                  -- ej: "Octubre · Noviembre · Diciembre 2026"
    cover_url       TEXT,
    local_dir       TEXT NOT NULL UNIQUE,           -- Relativa a <data_dir>/modules/sabbath_school/
    downloaded_at   TEXT NOT NULL DEFAULT (datetime('now'))
);

-- 4. Subrayados semánticos (desacoplados del archivo .SQLite3)
CREATE TABLE IF NOT EXISTS highlights (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    book_number     INTEGER NOT NULL,               -- Estándar MyBible (10..730)
    chapter         INTEGER NOT NULL,
    verse           INTEGER NOT NULL,
    category        TEXT NOT NULL CHECK (category IN (
                        'promesa', 'profecia', 'doctrina', 'aplicacion', 'investigar', 'otro'
                    )),
    color_hex       TEXT NOT NULL,
    short_note      TEXT,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now')),
    UNIQUE(book_number, chapter, verse)
);
CREATE INDEX IF NOT EXISTS idx_highlights_ref ON highlights(book_number, chapter, verse);
CREATE INDEX IF NOT EXISTS idx_highlights_cat ON highlights(category);

-- 5. Índice de Notas y Sermones (contenido real en archivos .md planos)
CREATE TABLE IF NOT EXISTS notes_index (
    id              TEXT PRIMARY KEY,
    file_path       TEXT NOT NULL UNIQUE,           -- Relativa a <notes_dir>/
    title           TEXT NOT NULL,
    note_type       TEXT NOT NULL DEFAULT 'note' CHECK (note_type IN ('note', 'sermon', 'illustration')),
    tags_json       TEXT NOT NULL DEFAULT '[]',
    file_mtime      INTEGER NOT NULL,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

-- 6. Grafo de Backlinks (qué notas/sermones citan cada versículo)
CREATE TABLE IF NOT EXISTS note_backlinks (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    note_id         TEXT NOT NULL REFERENCES notes_index(id) ON DELETE CASCADE,
    book_number     INTEGER NOT NULL,
    chapter         INTEGER NOT NULL,
    verse_start     INTEGER NOT NULL,
    verse_end       INTEGER NOT NULL,
    excerpt         TEXT NOT NULL,
    created_at      TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_backlinks_ref
    ON note_backlinks(book_number, chapter, verse_start, verse_end);
CREATE INDEX IF NOT EXISTS idx_backlinks_note ON note_backlinks(note_id);

-- 7. Historial de Predicación
CREATE TABLE IF NOT EXISTS preaching_history (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    note_id         TEXT NOT NULL REFERENCES notes_index(id) ON DELETE CASCADE,
    preached_date   TEXT NOT NULL,                  -- YYYY-MM-DD
    location        TEXT NOT NULL,
    audience_notes  TEXT,
    duration_mins   INTEGER
);
CREATE INDEX IF NOT EXISTS idx_preaching_note ON preaching_history(note_id);

-- 8. Fragmentos y Citas Vivas de PDF / EPUB (incluye códigos EGW ej. "CS 423.1")
CREATE TABLE IF NOT EXISTS document_chunks (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    module_id       TEXT NOT NULL REFERENCES modules(id) ON DELETE CASCADE,
    locator         TEXT NOT NULL,                  -- ej: "page=42" o "chapter=12"
    locator_label   TEXT NOT NULL,                  -- ej: "Pág. 42" o "Cap. 12"
    egw_ref_code    TEXT,                           -- ej: "CS 423.1" si se detectó en el texto
    plain_text      TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_doc_chunks_mod ON document_chunks(module_id, locator);
CREATE INDEX IF NOT EXISTS idx_doc_chunks_egw ON document_chunks(egw_ref_code);

-- 9. Motor de Búsqueda Global Unificado (SQLite FTS5)
CREATE VIRTUAL TABLE IF NOT EXISTS global_fts USING fts5(
    source_type,                                    -- 'bible' | 'commentary' | 'note' | 'pdf' | 'epub' | 'sabbath_school'
    source_id,
    location_key,                                   -- ej: "500:3:16", "page=42", "es/2026-04/01/03"
    title_label,
    body_text,
    tokenize = 'unicode61 remove_diacritics 2'
);

-- 10. Preferencias
CREATE TABLE IF NOT EXISTS app_settings (
    key             TEXT PRIMARY KEY,
    value_json      TEXT NOT NULL,
    updated_at      TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================================
-- REFERENCIA MYBIBLE (.SQLite3 SOLO LECTURA) — 66 LIBROS CANÓNICOS
-- AT: 10 Gén, 20 Éxo, 30 Lev, 40 Núm, 50 Deut, 60 Jos, 70 Jue, 80 Rut,
--     90 1Sam, 100 2Sam, 110 1Rey, 120 2Rey, 130 1Cró, 140 2Cró, 150 Esd,
--     160 Neh, 190 Est, 220 Job, 230 Sal, 240 Prov, 250 Ecl, 260 Cant,
--     290 Isa, 300 Jer, 310 Lam, 330 Eze, 340 Dan, 350 Ose, 360 Joel,
--     370 Amós, 380 Abd, 390 Jon, 400 Miq, 410 Nah, 420 Hab, 430 Sof,
--     440 Hag, 450 Zac, 460 Mal.
-- NT: 470 Mat, 480 Mar, 490 Luc, 500 Juan, 510 Hch, 520 Rom, 530 1Cor,
--     540 2Cor, 550 Gál, 560 Efe, 570 Fil, 580 Col, 590 1Tes, 600 2Tes,
--     610 1Tim, 620 2Tim, 630 Tit, 640 Flm, 650 Heb, 660 Sant, 670 1Ped,
--     680 2Ped, 690 1Jn, 700 2Jn, 710 3Jn, 720 Jud, 730 Apoc.
-- ============================================================================
