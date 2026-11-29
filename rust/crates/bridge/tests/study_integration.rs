use std::path::Path;

use rusqlite::Connection;
use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::{get_chapter, import_module};
use sela_bridge::api::study::{
    get_commentaries_for_verse, remove_highlight, search_global, upsert_highlight, SearchFiltersDto,
};
use tempfile::tempdir;

fn create_synthetic_bible_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite bíblico sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Biblia Estudio Sela'),
            ('short_name', 'BES'),
            ('language', 'es');

        CREATE TABLE books (
            book_number INTEGER PRIMARY KEY,
            short_name TEXT,
            long_name TEXT
        );
        INSERT INTO books (book_number, short_name, long_name) VALUES
            (500, 'Jn', 'Juan');

        CREATE TABLE verses (
            book_number INTEGER,
            chapter INTEGER,
            verse INTEGER,
            text TEXT
        );
        INSERT INTO verses (book_number, chapter, verse, text) VALUES
            (500, 3, 16, 'Porque de tal manera amó Dios al mundo.');
        "#,
    )
    .expect("poblar SQLite bíblico sintético");
}

fn create_synthetic_commentary_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite de comentario sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Comentario de Prueba Sela'),
            ('short_name', 'CPS'),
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
        INSERT INTO commentaries (
            book_number,
            chapter_number_from,
            verse_number_from,
            chapter_number_to,
            verse_number_to,
            marker,
            text
        ) VALUES (
            500,
            3,
            15,
            3,
            17,
            '3:15-17',
            '<p>Nota sobre el amor salvífico en <a href="B:500 3:16">Jn 3:16</a>.</p>'
        );
        "#,
    )
    .expect("poblar SQLite de comentario sintético");
}

#[tokio::test]
async fn study_bridge_end_to_end_commentary_highlight_and_search() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");
    let bible_sqlite = root.path().join("bes_test.SQLite3");
    let commentary_sqlite = root.path().join("cps_test.commentaries.SQLite3");

    create_synthetic_bible_sqlite(&bible_sqlite);
    create_synthetic_commentary_sqlite(&commentary_sqlite);

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    let bible = import_module(
        bible_sqlite.to_string_lossy().into_owned(),
        "bible".to_string(),
    )
    .await
    .expect("import_module debe importar Biblia");

    let commentary = import_module(
        commentary_sqlite.to_string_lossy().into_owned(),
        "commentary".to_string(),
    )
    .await
    .expect("import_module debe importar comentario");

    let entries = get_commentaries_for_verse(vec![commentary.id.clone()], 500, 3, 16)
        .await
        .expect("get_commentaries_for_verse debe devolver el comentario de rango");
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0].module_id, commentary.id);
    assert_eq!(entries[0].module_short_name, "CPS");
    assert_eq!(entries[0].range_label, "Juan 3:15-17");
    assert!(entries[0].html_content.contains("bible://ref/500/3/16"));

    upsert_highlight(
        500,
        3,
        16,
        "promesa".to_string(),
        "#FDE68A".to_string(),
        Some("Texto clave".to_string()),
    )
    .await
    .expect("upsert_highlight debe guardar el subrayado");

    let highlighted_chapter = get_chapter(bible.id.clone(), 500, 3)
        .await
        .expect("get_chapter debe devolver el versículo subrayado");
    assert_eq!(
        highlighted_chapter[0].highlight_category.as_deref(),
        Some("promesa")
    );
    assert_eq!(
        highlighted_chapter[0].highlight_color.as_deref(),
        Some("#FDE68A")
    );

    remove_highlight(500, 3, 16)
        .await
        .expect("remove_highlight debe eliminar el subrayado");

    let unhighlighted_chapter = get_chapter(bible.id.clone(), 500, 3)
        .await
        .expect("get_chapter debe reflejar subrayado eliminado");
    assert!(unhighlighted_chapter[0].highlight_category.is_none());
    assert!(unhighlighted_chapter[0].highlight_color.is_none());

    let (core_state, _, _) =
        sela_core::AppState::init(data_dir, notes_dir).expect("abrir AppState para indexar");
    let indexed_rows =
        sela_core::index_module(&core_state, &commentary.id).expect("index_module en FTS5");
    assert_eq!(indexed_rows, 1);

    let hits = search_global(
        "salvifico".to_string(),
        SearchFiltersDto {
            source_types: vec!["commentary".to_string()],
            source_ids: vec![],
            limit: 20,
            offset: 0,
        },
    )
    .await
    .expect("search_global debe buscar en FTS5");
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].source_type, "commentary");
    assert_eq!(hits[0].source_id, commentary.id);
    assert!(hits[0].snippet_html.contains("<mark>"));
}
