//! Tests de latencia con umbrales holgados (≈3-4x del objetivo) para evitar flakiness en CI.

use std::path::Path;
use std::time::{Duration, Instant};

use rusqlite::Connection;
use sela_core::search::SearchFilters;
use sela_core::AppState;
use tempfile::tempdir;

fn bible(path: &Path) {
    let conn = Connection::open(path).expect("crear biblia");
    conn.execute_batch(
        "CREATE TABLE info (name TEXT, value TEXT);
         INSERT INTO info VALUES ('description','Biblia Latencia'),('short_name','BLT'),('language','es');
         CREATE TABLE books (book_number INTEGER PRIMARY KEY, short_name TEXT, long_name TEXT);
         INSERT INTO books VALUES (500,'Jn','Juan');
         CREATE TABLE verses (book_number INTEGER, chapter INTEGER, verse INTEGER, text TEXT);",
    )
    .expect("schema");
    for v in 1..=60 {
        conn.execute(
            "INSERT INTO verses VALUES (500, 3, ?1, ?2)",
            rusqlite::params![v, format!("Porque de tal manera amó Dios al mundo versículo {v}")],
        )
        .expect("insert");
    }
}

fn commentary(path: &Path) {
    let conn = Connection::open(path).expect("crear cba");
    conn.execute_batch(
        "CREATE TABLE info (name TEXT, value TEXT);
         INSERT INTO info VALUES ('description','Comentario Latencia'),('short_name','CLT'),('language','es');
         CREATE TABLE commentaries (book_number INTEGER, chapter_number_from INTEGER, verse_number_from INTEGER,
            chapter_number_to INTEGER, verse_number_to INTEGER, marker TEXT, text TEXT);
         INSERT INTO commentaries VALUES (500,3,16,3,16,'1','Comentario sobre el amor de Dios');",
    )
    .expect("schema");
}

fn dictionary(path: &Path) {
    let conn = Connection::open(path).expect("crear dic");
    conn.execute_batch(
        "CREATE TABLE info (name TEXT, value TEXT);
         INSERT INTO info VALUES ('description','Diccionario Latencia'),('short_name','DLT'),('language','es');
         CREATE TABLE dictionary (topic TEXT, definition TEXT);
         INSERT INTO dictionary VALUES ('amor','Afecto profundo'),('gracia','Favor inmerecido');",
    )
    .expect("schema");
}

fn best_of<T>(runs: usize, mut f: impl FnMut() -> T) -> Duration {
    let mut best = Duration::MAX;
    for _ in 0..runs {
        let t = Instant::now();
        let _ = f();
        best = best.min(t.elapsed());
    }
    best
}

#[test]
fn hot_paths_stay_under_latency_budgets() {
    let root = tempdir().expect("tmp");
    let state = AppState::new(root.path().join("data"), root.path().join("notes")).expect("state");

    let mut ids = Vec::new();
    for (name, kind, build) in [
        ("b.SQLite3", "bible", bible as fn(&Path)),
        ("c.SQLite3", "commentary", commentary),
        ("d.SQLite3", "dictionary", dictionary),
    ] {
        let p = root.path().join(name);
        build(&p);
        let m = sela_core::import_module(&state, &p, kind).expect("import");
        ids.push(m.id);
    }
    sela_core::index_module(&state, &ids[0]).expect("index bible");

    // Calienta caché de conexiones y statements.
    sela_core::get_chapter(&state, &ids[0], 500, 3).expect("warm chapter");

    let chapter = best_of(5, || sela_core::get_chapter(&state, &ids[0], 500, 3).expect("chapter"));
    assert!(chapter < Duration::from_millis(25), "get_chapter {chapter:?}");

    let comm = best_of(5, || {
        sela_core::get_commentaries_for_verse(&state, &[ids[1].clone()], 500, 3, 16).expect("comm")
    });
    assert!(comm < Duration::from_millis(40), "comentarios {comm:?}");

    let dict = best_of(5, || {
        sela_core::lookup_dictionary(&state, "amor", &[ids[2].clone()]).expect("dict")
    });
    assert!(dict < Duration::from_millis(25), "diccionario {dict:?}");

    let search = best_of(5, || {
        sela_core::search_global(&state, "amó Dios", &SearchFilters::default()).expect("search")
    });
    assert!(search < Duration::from_millis(200), "search_global {search:?}");
}
