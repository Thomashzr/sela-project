use std::fs;
use std::future::Future;
use std::path::Path;
use std::time::{Duration, Instant};

use rusqlite::Connection;
use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::import_module;
use sela_bridge::api::notes::{
    get_backlinks_for_verse, list_notes, read_note, resolve_citation_command, save_note,
};
use tempfile::tempdir;

fn create_synthetic_bible_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite bíblico sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Reina-Valera 1960 Test'),
            ('short_name', 'RVR60'),
            ('language', 'es');

        CREATE TABLE books (
            book_number INTEGER PRIMARY KEY,
            short_name TEXT,
            long_name TEXT
        );
        INSERT INTO books (book_number, short_name, long_name) VALUES
            (340, 'Dn', 'Daniel'),
            (500, 'Jn', 'Juan');

        CREATE TABLE verses (
            book_number INTEGER,
            chapter INTEGER,
            verse INTEGER,
            text TEXT
        );
        INSERT INTO verses (book_number, chapter, verse, text) VALUES
            (340, 8, 14, 'Y él dijo: Hasta dos mil trescientas tardes y mañanas; luego el santuario será purificado.'),
            (500, 3, 16, 'Porque de tal manera amó Dios al mundo, que ha dado a su Hijo unigénito.');
        "#,
    )
    .expect("poblar SQLite bíblico sintético");
}

fn create_synthetic_cba_sqlite(path: &Path) {
    let conn = Connection::open(path).expect("crear SQLite CBA sintético");
    conn.execute_batch(
        r#"
        CREATE TABLE info (name TEXT, value TEXT);
        INSERT INTO info (name, value) VALUES
            ('description', 'Comentario Bíblico Adventista Test'),
            ('short_name', 'CBA'),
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
            340,
            8,
            14,
            8,
            14,
            '8:14',
            '<p>Purificación del santuario celestial según <a href="B:340 8:14">Dn 8:14</a>.</p>'
        );
        "#,
    )
    .expect("poblar SQLite CBA sintético");
}

async fn wait_until<F, Fut>(timeout: Duration, mut predicate: F) -> bool
where
    F: FnMut() -> Fut,
    Fut: Future<Output = bool>,
{
    let start = Instant::now();
    while start.elapsed() < timeout {
        if predicate().await {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(60)).await;
    }
    predicate().await
}

#[tokio::test]
async fn notes_bridge_end_to_end_crud_backlinks_citations_and_watcher() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");
    fs::create_dir_all(&notes_dir).expect("crear notes_dir previo a init_app");

    // Archivo previo para verificar sync_notes_dir durante init_app.
    let preseeded_path = notes_dir.join("preexistente.md");
    fs::write(
        &preseeded_path,
        "# Nota Preexistente\n\nRecordar la promesa de Juan 3:16.\n",
    )
    .expect("escribir nota preexistente");

    let bible_sqlite = root.path().join("rvr60_test.SQLite3");
    let cba_sqlite = root.path().join("cba_test.commentaries.SQLite3");
    create_synthetic_bible_sqlite(&bible_sqlite);
    create_synthetic_cba_sqlite(&cba_sqlite);

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar estado, sync_notes_dir y NotesWatcher");

    let initial_notes = list_notes(None)
        .await
        .expect("list_notes debe incluir la nota sincronizada al arrancar");
    assert_eq!(initial_notes.len(), 1);
    assert_eq!(initial_notes[0].title, "Nota Preexistente");

    // Crear un sermón vía save_note y consultar list_notes, read_note y get_backlinks_for_verse.
    let saved_sermon = save_note(
        None,
        "El Santuario Celestial".to_string(),
        "sermon".to_string(),
        vec!["profecia".to_string(), "santuario".to_string()],
        "## Punto Principal\n\nEstudiamos Daniel 8:14 y también Juan 3:16.\n".to_string(),
    )
    .await
    .expect("save_note debe crear el sermón");
    assert_eq!(saved_sermon.note_type, "sermon");
    assert_eq!(saved_sermon.tags, vec!["profecia", "santuario"]);
    assert!(notes_dir.join(&saved_sermon.file_path).is_file());

    let sermon_detail = read_note(saved_sermon.id.clone())
        .await
        .expect("read_note debe leer el sermón guardado");
    assert_eq!(sermon_detail.summary.id, saved_sermon.id);
    assert!(sermon_detail.markdown_body.contains("Daniel 8:14"));

    let only_sermons = list_notes(Some("sermon".to_string()))
        .await
        .expect("list_notes filtrado por sermon");
    assert_eq!(only_sermons.len(), 1);
    assert_eq!(only_sermons[0].id, saved_sermon.id);

    let jn_backlinks = get_backlinks_for_verse(500, 3, 16)
        .await
        .expect("get_backlinks_for_verse para Juan 3:16");
    assert_eq!(jn_backlinks.len(), 2);

    let dn_backlinks = get_backlinks_for_verse(340, 8, 14)
        .await
        .expect("get_backlinks_for_verse para Daniel 8:14");
    assert_eq!(dn_backlinks.len(), 1);
    assert_eq!(dn_backlinks[0].note_id, saved_sermon.id);
    assert_eq!(dn_backlinks[0].note_title, "El Santuario Celestial");
    assert_eq!(dn_backlinks[0].note_type, "sermon");

    // Actualizar nota existente preservando id y ruta.
    let updated_sermon = save_note(
        Some(saved_sermon.id.clone()),
        "El Santuario y la Cruz".to_string(),
        "sermon".to_string(),
        vec!["gracia".to_string()],
        "Nueva redacción enfocada en Dan 8:14.\n".to_string(),
    )
    .await
    .expect("save_note debe actualizar el sermón");
    assert_eq!(updated_sermon.id, saved_sermon.id);
    assert_eq!(updated_sermon.file_path, saved_sermon.file_path);

    let jn_after_update = get_backlinks_for_verse(500, 3, 16)
        .await
        .expect("backlinks de Juan 3:16 tras actualizar");
    assert_eq!(jn_after_update.len(), 1);
    assert_eq!(jn_after_update[0].note_title, "Nota Preexistente");

    // Importar Biblia y CBA para verificar resolve_citation_command.
    let bible = import_module(
        bible_sqlite.to_string_lossy().into_owned(),
        "bible".to_string(),
    )
    .await
    .expect("import_module debe importar Biblia");
    let _cba = import_module(
        cba_sqlite.to_string_lossy().into_owned(),
        "commentary".to_string(),
    )
    .await
    .expect("import_module debe importar CBA");

    let resolved_bible = resolve_citation_command("/jn 3:16".to_string(), bible.id.clone())
        .await
        .expect("resolve_citation_command debe resolver /jn 3:16");
    assert_eq!(resolved_bible.header_label, "Juan 3:16 (RVR60)");
    assert_eq!(resolved_bible.source_uri, "bible://ref/500/3/16");
    assert!(resolved_bible
        .content_markdown
        .contains("Porque de tal manera amó Dios al mundo"));

    let resolved_cba = resolve_citation_command("/cba dn 8:14".to_string(), bible.id)
        .await
        .expect("resolve_citation_command debe resolver /cba dn 8:14");
    assert_eq!(resolved_cba.header_label, "Daniel 8:14 (CBA)");
    assert_eq!(resolved_cba.source_uri, "bible://ref/340/8/14");
    assert!(resolved_cba
        .content_markdown
        .contains("Purificación del santuario celestial"));

    // Verificar reindexación automática vía NotesWatcher iniciado en init_app.
    let external_file = notes_dir.join("externo_watcher.md");
    fs::write(
        &external_file,
        "# Apunte Externo\n\nCita nueva: Salmos 23:1.\n",
    )
    .expect("escribir archivo externo en notes_dir");

    let indexed_by_watcher = wait_until(Duration::from_secs(5), || async {
        get_backlinks_for_verse(230, 23, 1)
            .await
            .map(|links| {
                links
                    .iter()
                    .any(|link| link.note_title == "Apunte Externo")
            })
            .unwrap_or(false)
    })
    .await;
    assert!(
        indexed_by_watcher,
        "NotesWatcher debe indexar automáticamente el archivo .md creado en notes_dir"
    );

    // Modificación externa del mismo archivo cambiando a Romanos 8:1.
    fs::write(
        &external_file,
        "# Apunte Externo Editado\n\nAhora citando Rom 8:1.\n",
    )
    .expect("modificar archivo externo en notes_dir");

    let reindexed_by_watcher = wait_until(Duration::from_secs(5), || async {
        let rom_ok = get_backlinks_for_verse(520, 8, 1)
            .await
            .map(|links| {
                links
                    .iter()
                    .any(|link| link.note_title == "Apunte Externo Editado")
            })
            .unwrap_or(false);
        let sal_cleared = get_backlinks_for_verse(230, 23, 1)
            .await
            .map(|links| links.is_empty())
            .unwrap_or(false);
        rom_ok && sal_cleared
    })
    .await;
    assert!(
        reindexed_by_watcher,
        "NotesWatcher debe reindexar automáticamente al modificar el archivo .md"
    );
}
