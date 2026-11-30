use sela_bridge::api::app::init_app;
use sela_bridge::api::registry::{add_module_source, list_module_sources, remove_module_source};
use tempfile::tempdir;

#[tokio::test]
async fn registry_bridge_lists_adds_and_removes_module_sources() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    let initial_sources = list_module_sources()
        .await
        .expect("list_module_sources debe listar los repositorios públicos precargados");
    let default_count = sela_core::DEFAULT_PUBLIC_SOURCES.len();
    assert_eq!(initial_sources.len(), default_count);
    assert_eq!(default_count, 3);
    assert_eq!(initial_sources[0].id, sela_core::DEFAULT_PUBLIC_SOURCE_ID);
    assert_eq!(
        initial_sources[0].source_format,
        sela_core::DEFAULT_PUBLIC_SOURCE_FORMAT
    );
    assert!(initial_sources[0].enabled);

    let added = add_module_source(
        "Repositorio Comunitario".to_string(),
        "https://example.org/sela/registry.json".to_string(),
        "mybible_registry".to_string(),
    )
    .await
    .expect("add_module_source debe registrar el nuevo repositorio");

    assert!(!added.id.is_empty());
    assert_eq!(added.name, "Repositorio Comunitario");
    assert_eq!(added.url, "https://example.org/sela/registry.json");
    assert_eq!(added.source_format, "mybible_registry");
    assert!(added.enabled);
    assert!(added.last_synced_at.is_none());

    let after_add = list_module_sources()
        .await
        .expect("list_module_sources debe incluir el repositorio agregado");
    assert_eq!(after_add.len(), default_count + 1);
    assert!(after_add.iter().any(|source| source.id == added.id));

    let invalid_url = add_module_source(
        "Repo Inválido".to_string(),
        "ftp://example.org/registry.json".to_string(),
        "sela_v1".to_string(),
    )
    .await;
    assert!(
        invalid_url.is_err(),
        "esquema no http/https debe rechazarse vía FFI"
    );

    remove_module_source(added.id.clone())
        .await
        .expect("remove_module_source debe eliminar el repositorio agregado");

    let after_remove = list_module_sources()
        .await
        .expect("list_module_sources debe reflejar la eliminación");
    assert_eq!(after_remove.len(), default_count);
    assert_eq!(after_remove[0].id, sela_core::DEFAULT_PUBLIC_SOURCE_ID);

    let missing_remove = remove_module_source(added.id).await;
    assert!(
        missing_remove.is_err(),
        "eliminar un repositorio inexistente debe devolver error"
    );
}
