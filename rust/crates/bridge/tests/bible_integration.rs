use std::path::Path;

use rusqlite::Connection;
use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::{get_books, get_chapter, import_module, list_modules};
use tempfile::tempdir;

fn create_synthetic_bible_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Biblia de Prueba Sela'),
            ('short_name', 'BPS'),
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
            (500, 3, 16, 'Porque de tal manera <n>nota</n> amó Dios al mundo.'),
            (500, 3, 17, 'Porque no envió Dios a su Hijo al mundo para condenar al mundo.');
        "#,
    )
    .expect("poblar SQLite sintético");
}

#[tokio::test]
async fn bible_bridge_end_to_end_import_list_books_and_chapter() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");
    let source_sqlite = root.path().join("bps_test.SQLite3");

    create_synthetic_bible_sqlite(&source_sqlite);

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    let imported = import_module(
        source_sqlite.to_string_lossy().into_owned(),
        "bible".to_string(),
    )
    .await
    .expect("import_module debe importar la Biblia sintética");

    assert_eq!(imported.module_type, "bible");
    assert_eq!(imported.title, "Biblia de Prueba Sela");
    assert_eq!(imported.short_name, "BPS");
    assert_eq!(imported.language, "es");

    let all_bibles = list_modules(Some("bible".to_string()))
        .await
        .expect("list_modules debe listar la Biblia importada");
    assert_eq!(all_bibles.len(), 1);
    assert_eq!(all_bibles[0], imported);

    let books = get_books(imported.id.clone())
        .await
        .expect("get_books debe devolver los libros del módulo");
    assert_eq!(books.len(), 1);
    assert_eq!(books[0].book_number, 500);
    assert_eq!(books[0].short_name, "Jn");
    assert_eq!(books[0].long_name, "Juan");
    assert_eq!(books[0].chapter_count, 1);

    let verses = get_chapter(imported.id, 500, 3)
        .await
        .expect("get_chapter debe devolver los versículos del capítulo");
    assert_eq!(verses.len(), 2);
    assert_eq!(verses[0].book_number, 500);
    assert_eq!(verses[0].chapter, 3);
    assert_eq!(verses[0].verse, 16);
    assert!(verses[0].plain_text.contains("Porque de tal manera"));
    assert!(verses[0].highlight_category.is_none());
    assert!(verses[0].highlight_color.is_none());
    assert!(!verses[0].is_favorite);
    assert!(verses[0].highlight_category_id.is_none());
    assert_eq!(verses[1].verse, 17);
}
