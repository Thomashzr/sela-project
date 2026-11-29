use std::fs;

use sela_bridge::api::app::init_app;
use sela_bridge::api::sabbath_school::{
    download_quarterly, get_sabbath_school_day, list_sabbath_school_quarterlies,
};
use tempfile::tempdir;

#[tokio::test]
async fn sabbath_school_bridge_offline_listing_day_rendering_and_validation() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    // Sembrar un trimestre offline en <data_dir>/modules/sabbath_school/es/2026-04/
    let quarterly_dir = data_dir
        .join("modules")
        .join("sabbath_school")
        .join("es")
        .join("2026-04");
    let lesson_dir = quarterly_dir.join("01");
    fs::create_dir_all(&lesson_dir).expect("crear directorio de lección 01");

    fs::write(
        quarterly_dir.join("info.yml"),
        "title: \"El Gran Conflicto\"\nhuman_date: \"Octubre · Noviembre · Diciembre 2026\"\n",
    )
    .expect("escribir info.yml del trimestre");
    fs::write(
        lesson_dir.join("info.yml"),
        "title: \"El conflicto detrás de todo conflicto\"\n",
    )
    .expect("escribir info.yml de la lección");
    fs::write(
        lesson_dir.join("01.md"),
        "---\ntitle: \"Sábado de preparación\"\ndate: \"26/09/2026\"\n---\n\nLee Apoc. 12:7-9 y Jn. 3:16 para comenzar.\n<script>alert('xss')</script>\n",
    )
    .expect("escribir día 01.md");

    let (core_state, _, _) =
        sela_core::AppState::init(data_dir.clone(), notes_dir.clone())
            .expect("abrir AppState para indexar trimestre offline");
    let indexed = sela_core::index_local_quarterly(&core_state, "es/2026-04", None)
        .expect("indexar trimestre local offline");
    assert_eq!(indexed, 1);

    // 1. Listar trimestres offline (refresh_remote = false)
    let es_quarterlies = list_sabbath_school_quarterlies("es".to_string(), false)
        .await
        .expect("list_sabbath_school_quarterlies offline debe tener éxito");
    assert_eq!(es_quarterlies.len(), 1);
    assert_eq!(es_quarterlies[0].id, "es/2026-04");
    assert_eq!(es_quarterlies[0].title, "El Gran Conflicto");
    assert_eq!(
        es_quarterlies[0].human_date,
        "Octubre · Noviembre · Diciembre 2026"
    );
    assert!(es_quarterlies[0].is_downloaded);

    let en_quarterlies = list_sabbath_school_quarterlies("en".to_string(), false)
        .await
        .expect("list_sabbath_school_quarterlies para idioma sin datos debe devolver vacío");
    assert!(en_quarterlies.is_empty());

    // 2. Leer día de lección offline con autolinking de citas y sanitización HTML
    let day = get_sabbath_school_day("es/2026-04".to_string(), 1, 1)
        .await
        .expect("get_sabbath_school_day debe renderizar el día 01");
    assert_eq!(day.lesson_id, "es/2026-04/01");
    assert_eq!(day.day_index, 1);
    assert_eq!(day.title, "Sábado de preparación");
    assert_eq!(day.date_label, "26/09/2026");
    assert!(day
        .html_content
        .contains("<a href=\"bible://ref/730/12/7\">Apoc. 12:7-9</a>"));
    assert!(day
        .html_content
        .contains("<a href=\"bible://ref/500/3/16\">Jn. 3:16</a>"));
    assert!(!day.html_content.to_ascii_lowercase().contains("<script"));

    // 3. Validaciones de entrada vía FFI (sin llamadas de red)
    assert!(
        list_sabbath_school_quarterlies("../es".to_string(), false)
            .await
            .is_err(),
        "código de idioma inválido debe fallar"
    );
    assert!(
        download_quarterly("../bad".to_string()).await.is_err(),
        "quarterly_id inválido en download_quarterly debe fallar antes de red"
    );
    assert!(
        get_sabbath_school_day("es/2026-04".to_string(), 0, 1)
            .await
            .is_err(),
        "lesson_index = 0 debe fallar"
    );
    assert!(
        get_sabbath_school_day("es/2026-04".to_string(), 1, 8)
            .await
            .is_err(),
        "day_index = 8 debe fallar"
    );
    assert!(
        get_sabbath_school_day("es/2026-04".to_string(), 1, 7)
            .await
            .is_err(),
        "día inexistente debe fallar"
    );
}
