use std::path::Path;

use rusqlite::Connection;
use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::{import_module, list_modules};
use sela_bridge::api::dictionary::{lookup_dictionary, search_dictionary_topics};
use tempfile::tempdir;

fn create_synthetic_dictionary_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite de diccionario sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Diccionario Strong de Prueba'),
            ('short_name', 'StrongES'),
            ('language', 'es');

        CREATE TABLE dictionary (topic TEXT, definition TEXT);
        INSERT INTO dictionary (topic, definition) VALUES
            ('G2316', '<p><strong>Theós</strong>: Dios. Ver <a href="B:500 3:16">Juan 3:16</a>.</p>'),
            ('H0430', '<p><strong>Elohim</strong>: Dios creador.</p>'),
            ('Santuario', '<p>Lugar sagrado consagrado al culto divino.</p>'),
            ('Santidad', '<p>Pureza moral y espiritual.</p>');
        "#,
    )
    .expect("poblar SQLite de diccionario sintético");
}

#[tokio::test]
async fn dictionary_bridge_end_to_end_import_lookup_and_autocomplete() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");
    let dict_sqlite = root.path().join("strong_es.dictionary.SQLite3");

    create_synthetic_dictionary_sqlite(&dict_sqlite);

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    let dict_module = import_module(
        dict_sqlite.to_string_lossy().into_owned(),
        "dictionary".to_string(),
    )
    .await
    .expect("import_module debe importar diccionario");
    assert_eq!(dict_module.module_type, "dictionary");

    let installed_dicts = list_modules(Some("dictionary".to_string()))
        .await
        .expect("list_modules debe listar diccionarios");
    assert_eq!(installed_dicts.len(), 1);

    let g2316 = lookup_dictionary("G02316".to_string(), vec![])
        .await
        .expect("lookup_dictionary debe resolver código Strong con ceros");
    assert_eq!(g2316.len(), 1);
    assert_eq!(g2316[0].topic, "G2316");
    assert!(g2316[0].definition_html.contains("bible://ref/500/3/16"));

    let h430 = lookup_dictionary("h430".to_string(), vec![dict_module.id.clone()])
        .await
        .expect("lookup_dictionary debe resolver H430 a H0430");
    assert_eq!(h430.len(), 1);
    assert_eq!(h430[0].topic, "H0430");

    let word_with_punct = lookup_dictionary("«Santuario»,".to_string(), vec![])
        .await
        .expect("lookup_dictionary debe limpiar puntuación");
    assert_eq!(word_with_punct.len(), 1);
    assert_eq!(word_with_punct[0].topic, "Santuario");

    let topics = search_dictionary_topics("san".to_string(), Some(dict_module.id), 10)
        .await
        .expect("search_dictionary_topics debe autocompletar");
    assert_eq!(topics, vec!["Santidad", "Santuario"]);
}
