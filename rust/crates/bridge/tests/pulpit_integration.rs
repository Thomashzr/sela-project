use std::fs;

use sela_bridge::api::app::init_app;
use sela_bridge::api::notes::save_note;
use sela_bridge::api::pulpit::{
    create_preaching_record, delete_preaching_record, export_sermon_slides_html,
    generate_sermon_slides_html, list_preaching_history, update_preaching_record,
};
use tempfile::tempdir;

#[tokio::test]
async fn pulpit_bridge_preaching_history_crud_and_slides_export_end_to_end() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    // 1. Crear una nota/sermón para asociar el historial de predicación
    let sermon_markdown = "\
## [slide] El amor inagotable de Dios

- Gracia soberana
- Redención en Cristo

> Porque de tal manera amó Dios al mundo... (Jn 3:16)

Notas privadas del predicador que no van a las diapositivas.
";
    let note = save_note(
        None,
        "Sermón de Esperanza".to_string(),
        "sermon".to_string(),
        vec!["evangelio".to_string(), "pulpito".to_string()],
        sermon_markdown.to_string(),
    )
    .await
    .expect("save_note debe crear la nota de sermón");

    // 2. CRUD completo de preaching_history vía bridge
    let initial_for_note = list_preaching_history(Some(note.id.clone()))
        .await
        .expect("list_preaching_history inicial debe tener éxito");
    assert!(initial_for_note.is_empty());

    let created_first = create_preaching_record(
        note.id.clone(),
        "2026-11-21".to_string(),
        "Iglesia Central".to_string(),
        Some("Buena participación en el llamado".to_string()),
        Some(35),
    )
    .await
    .expect("create_preaching_record (1) debe tener éxito");
    assert_eq!(created_first.note_id, note.id);
    assert_eq!(created_first.preached_date, "2026-11-21");
    assert_eq!(created_first.location, "Iglesia Central");
    assert_eq!(
        created_first.audience_notes.as_deref(),
        Some("Buena participación en el llamado")
    );
    assert_eq!(created_first.duration_mins, Some(35));

    let created_second = create_preaching_record(
        note.id.clone(),
        "2026-11-28".to_string(),
        "Iglesia del Norte".to_string(),
        None,
        Some(42),
    )
    .await
    .expect("create_preaching_record (2) debe tener éxito");

    // Listar filtrado por note_id (ordenado por preached_date DESC)
    let listed_for_note = list_preaching_history(Some(note.id.clone()))
        .await
        .expect("list_preaching_history filtrado debe tener éxito");
    assert_eq!(listed_for_note.len(), 2);
    assert_eq!(listed_for_note[0].id, created_second.id);
    assert_eq!(listed_for_note[1].id, created_first.id);

    // Listar global (note_id = None)
    let listed_all = list_preaching_history(None)
        .await
        .expect("list_preaching_history global debe tener éxito");
    assert!(listed_all.iter().any(|r| r.id == created_first.id));
    assert!(listed_all.iter().any(|r| r.id == created_second.id));

    // Actualizar registro
    let updated = update_preaching_record(
        created_first.id,
        "2026-11-22".to_string(),
        "Iglesia Central (Culto Vespertino)".to_string(),
        Some("Se agregó testimonio final".to_string()),
        Some(40),
    )
    .await
    .expect("update_preaching_record debe actualizar el registro");
    assert_eq!(updated.id, created_first.id);
    assert_eq!(updated.note_id, note.id);
    assert_eq!(updated.preached_date, "2026-11-22");
    assert_eq!(updated.location, "Iglesia Central (Culto Vespertino)");
    assert_eq!(
        updated.audience_notes.as_deref(),
        Some("Se agregó testimonio final")
    );
    assert_eq!(updated.duration_mins, Some(40));

    // Eliminar uno y verificar listado restante
    delete_preaching_record(created_second.id)
        .await
        .expect("delete_preaching_record debe eliminar el registro");

    let after_delete = list_preaching_history(Some(note.id.clone()))
        .await
        .expect("list_preaching_history tras delete debe tener éxito");
    assert_eq!(after_delete, vec![updated.clone()]);

    // Validación: eliminar inexistente o fecha inválida debe fallar
    assert!(
        delete_preaching_record(created_second.id).await.is_err(),
        "eliminar registro inexistente debe retornar error"
    );
    assert!(
        create_preaching_record(
            note.id.clone(),
            "28-11-2026".to_string(),
            "Iglesia Sur".to_string(),
            None,
            None,
        )
        .await
        .is_err(),
        "fecha fuera de formato YYYY-MM-DD debe retornar error"
    );

    // 3. Generar y exportar diapositivas HTML a archivo temporal
    let generated = generate_sermon_slides_html(
        note.title.clone(),
        sermon_markdown.to_string(),
    )
    .await
    .expect("generate_sermon_slides_html debe generar el HTML en memoria");
    assert_eq!(generated.title, "Sermón de Esperanza");
    assert_eq!(generated.slide_count, 3); // Portada + [slide] + blockquote bíblico
    assert!(generated.output_path.is_none());
    assert!(generated.html_document.contains("Sermón de Esperanza"));
    assert!(generated
        .html_document
        .contains("El amor inagotable de Dios"));
    assert!(generated.html_document.contains("Jn 3:16"));
    assert!(!generated
        .html_document
        .contains("Notas privadas del predicador"));

    let export_path = root.path().join("exports").join("sermon_esperanza.html");
    let export_path_str = export_path.to_string_lossy().into_owned();
    let exported = export_sermon_slides_html(
        note.title.clone(),
        sermon_markdown.to_string(),
        export_path_str.clone(),
    )
    .await
    .expect("export_sermon_slides_html debe escribir el archivo HTML");
    assert_eq!(exported.title, "Sermón de Esperanza");
    assert_eq!(exported.slide_count, 3);
    assert_eq!(exported.output_path.as_deref(), Some(export_path_str.as_str()));
    assert!(export_path.is_file());

    let disk_html = fs::read_to_string(&export_path).expect("leer HTML exportado");
    assert_eq!(disk_html, exported.html_document);
}
