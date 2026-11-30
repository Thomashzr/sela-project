use std::path::Path;

use rusqlite::Connection;
use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::{get_chapter, import_module};
use sela_bridge::api::study::{
    delete_highlight_category, get_commentaries_for_verse, list_highlight_categories,
    list_saved_verses, remove_highlight, search_global, toggle_favorite_verse, upsert_highlight,
    upsert_highlight_category, SearchFiltersDto,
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
            (10, 'Gn', 'Génesis'),
            (500, 'Jn', 'Juan');

        CREATE TABLE verses (
            book_number INTEGER,
            chapter INTEGER,
            verse INTEGER,
            text TEXT
        );
        INSERT INTO verses (book_number, chapter, verse, text) VALUES
            (10, 1, 1, 'En el principio creó Dios los cielos y la tierra.'),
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
        highlighted_chapter[0].highlight_category_id.as_deref(),
        Some("promesa")
    );
    assert_eq!(
        highlighted_chapter[0].highlight_color.as_deref(),
        Some("#FDE68A")
    );
    assert!(!highlighted_chapter[0].is_favorite);

    // Categorías personalizadas: listar por defecto, crear, reasignar y eliminar.
    let initial_categories = list_highlight_categories()
        .await
        .expect("list_highlight_categories debe listar las 5 predefinidas");
    assert!(initial_categories.len() >= 5);
    assert!(initial_categories.iter().any(|c| c.id == "promesa" && c.is_default));

    let custom_category = upsert_highlight_category(
        Some("cristologia".to_string()),
        "Cristología".to_string(),
        "#60A5FA".to_string(),
        6,
    )
    .await
    .expect("upsert_highlight_category debe crear categoría personalizada");
    assert_eq!(custom_category.id, "cristologia");
    assert!(!custom_category.is_default);

    upsert_highlight(
        10,
        1,
        1,
        "cristologia".to_string(),
        "#60A5FA".to_string(),
        Some("Creación".to_string()),
    )
    .await
    .expect("upsert_highlight debe aceptar categoría personalizada");

    delete_highlight_category("cristologia".to_string(), Some("promesa".to_string()))
        .await
        .expect("delete_highlight_category debe reasignar y eliminar");

    let genesis_chapter = get_chapter(bible.id.clone(), 10, 1)
        .await
        .expect("get_chapter debe reflejar reasignación de categoría");
    assert_eq!(
        genesis_chapter[0].highlight_category_id.as_deref(),
        Some("promesa")
    );

    // Favoritos + list_saved_verses
    let is_fav_now = toggle_favorite_verse(500, 3, 16, Some("Versículo clave".to_string()))
        .await
        .expect("toggle_favorite_verse debe marcar favorito");
    assert!(is_fav_now);

    let fav_chapter = get_chapter(bible.id.clone(), 500, 3)
        .await
        .expect("get_chapter debe hidratar is_favorite");
    assert!(fav_chapter[0].is_favorite);

    let saved_favorites = list_saved_verses(bible.id.clone(), true, None, "canonical".to_string())
        .await
        .expect("list_saved_verses debe devolver favoritos");
    assert_eq!(saved_favorites.len(), 1);
    assert_eq!(saved_favorites[0].book_number, 500);
    assert_eq!(saved_favorites[0].reference_label, "Juan 3:16");
    assert!(saved_favorites[0].is_favorite);
    assert!(saved_favorites[0].verse_text.contains("amó Dios"));

    let saved_promesas = list_saved_verses(
        bible.id.clone(),
        false,
        Some("promesa".to_string()),
        "canonical".to_string(),
    )
    .await
    .expect("list_saved_verses debe filtrar por categoría");
    assert_eq!(saved_promesas.len(), 2);

    let is_fav_after_unmark = toggle_favorite_verse(500, 3, 16, None)
        .await
        .expect("toggle_favorite_verse debe desmarcar favorito");
    assert!(!is_fav_after_unmark);

    remove_highlight(500, 3, 16)
        .await
        .expect("remove_highlight debe eliminar el subrayado");
    remove_highlight(10, 1, 1)
        .await
        .expect("remove_highlight debe eliminar el subrayado de Génesis");

    let unhighlighted_chapter = get_chapter(bible.id.clone(), 500, 3)
        .await
        .expect("get_chapter debe reflejar subrayado eliminado");
    assert!(unhighlighted_chapter[0].highlight_category.is_none());
    assert!(unhighlighted_chapter[0].highlight_category_id.is_none());
    assert!(unhighlighted_chapter[0].highlight_color.is_none());
    assert!(!unhighlighted_chapter[0].is_favorite);

    let (core_state, _, _) =
        sela_core::AppState::init(data_dir, notes_dir).expect("abrir AppState para indexar");
    let indexed_bible_rows =
        sela_core::index_module(&core_state, &bible.id).expect("index_module Biblia en FTS5");
    assert_eq!(indexed_bible_rows, 2);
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
            book_number: None,
            testament: None,
            exact_phrase: false,
        },
    )
    .await
    .expect("search_global debe buscar en FTS5");
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].source_type, "commentary");
    assert_eq!(hits[0].source_id, commentary.id);
    assert!(hits[0].snippet_html.contains("<mark>"));

    // Búsqueda filtrada por testamento / libro / frase exacta
    let nt_hits = search_global(
        "tal manera".to_string(),
        SearchFiltersDto {
            source_types: vec!["bible".to_string()],
            source_ids: vec![bible.id.clone()],
            limit: 20,
            offset: 0,
            book_number: Some(500),
            testament: Some("NT".to_string()),
            exact_phrase: true,
        },
    )
    .await
    .expect("search_global con filtros NT y frase exacta");
    assert_eq!(nt_hits.len(), 1);
    assert_eq!(nt_hits[0].location_key, "500:3:16");

    let at_only_hits = search_global(
        "Dios".to_string(),
        SearchFiltersDto {
            source_types: vec!["bible".to_string()],
            source_ids: vec![bible.id.clone()],
            limit: 20,
            offset: 0,
            book_number: None,
            testament: Some("AT".to_string()),
            exact_phrase: false,
        },
    )
    .await
    .expect("search_global filtrando por AT");
    assert_eq!(at_only_hits.len(), 1);
    assert_eq!(at_only_hits[0].location_key, "10:1:1");
}
