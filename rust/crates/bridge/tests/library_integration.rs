use std::fs::File;
use std::io::Write;
use std::path::Path;

use sela_bridge::api::app::init_app;
use sela_bridge::api::bible::import_module;
use sela_bridge::api::library::{get_document_path, get_epub_chapter_html, resolve_doc_uri};
use tempfile::tempdir;
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipWriter};

/// Crea un EPUB 2.0 mínimo en `path` con los capítulos XHTML proporcionados.
fn create_minimal_epub(path: &Path, title: &str, chapters: &[(&str, &str)]) {
    let file = File::create(path).expect("crear archivo EPUB temporal");
    let mut zip = ZipWriter::new(file);

    let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    zip.start_file("mimetype", stored)
        .expect("escribir mimetype en EPUB");
    zip.write_all(b"application/epub+zip")
        .expect("escribir contenido de mimetype");

    let deflated = SimpleFileOptions::default();

    zip.start_file("META-INF/container.xml", deflated)
        .expect("escribir container.xml");
    zip.write_all(
        br#"<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#,
    )
    .expect("escribir contenido de container.xml");

    let mut manifest_items = String::new();
    let mut spine_items = String::new();
    for (idx, (file_name, _html)) in chapters.iter().enumerate() {
        let item_id = format!("ch{}", idx + 1);
        manifest_items.push_str(&format!(
            "    <item id=\"{item_id}\" href=\"{file_name}\" media-type=\"application/xhtml+xml\"/>\n"
        ));
        spine_items.push_str(&format!("    <itemref idref=\"{item_id}\"/>\n"));
    }

    let opf = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="BookId" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>{title}</dc:title>
    <dc:creator>Elena G. de White</dc:creator>
    <dc:language>es</dc:language>
    <dc:identifier id="BookId">urn:uuid:sela-bridge-library-test</dc:identifier>
  </metadata>
  <manifest>
{manifest_items}  </manifest>
  <spine>
{spine_items}  </spine>
</package>"#
    );
    zip.start_file("OEBPS/content.opf", deflated)
        .expect("escribir content.opf");
    zip.write_all(opf.as_bytes())
        .expect("escribir contenido de content.opf");

    for (file_name, html) in chapters {
        let entry_path = format!("OEBPS/{file_name}");
        zip.start_file(&entry_path, deflated)
            .expect("crear entrada de capítulo EPUB");
        zip.write_all(html.as_bytes())
            .expect("escribir capítulo XHTML");
    }

    zip.finish().expect("finalizar archivo EPUB");
}

#[tokio::test]
async fn library_bridge_end_to_end_epub_path_chapter_html_and_uri_resolution() {
    let root = tempdir().expect("crear directorio temporal");
    let data_dir = root.path().join("data");
    let notes_dir = root.path().join("notes");

    let _app = init_app(
        data_dir.to_string_lossy().into_owned(),
        notes_dir.to_string_lossy().into_owned(),
    )
    .await
    .expect("init_app debe inicializar el estado");

    let epub_src = root.path().join("Conflicto_de_los_Siglos.epub");
    let ch1 = r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head>
    <title>Capítulo 1</title>
    <style>body { color: red; }</style>
  </head>
  <body onload="evil()">
    <h1 onclick="steal()">La Destrucción de Jerusalén</h1>
    <p>Introducción histórica al gran conflicto. {CS 17.1}</p>
    <script>alert('xss');</script>
  </body>
</html>"#;
    let ch2 = r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>Capítulo 2</title></head>
  <body>
    <h2>En el Lugar Santísimo</h2>
    <p>La purificación del santuario anuncia esperanza eterna. {CS 423.1}</p>
  </body>
</html>"#;

    create_minimal_epub(
        &epub_src,
        "El Conflicto de los Siglos",
        &[("ch1.xhtml", ch1), ("ch2.xhtml", ch2)],
    );

    let imported = import_module(
        epub_src.to_string_lossy().into_owned(),
        "epub".to_string(),
    )
    .await
    .expect("import_module debe importar y extraer el EPUB");
    assert_eq!(imported.module_type, "epub");
    assert_eq!(imported.title, "El Conflicto de los Siglos");
    assert!(imported.is_indexed);

    let doc_path = get_document_path(imported.id.clone())
        .await
        .expect("get_document_path debe devolver la ruta absoluta");
    assert!(Path::new(&doc_path).is_absolute());
    assert!(Path::new(&doc_path).is_file());
    assert!(doc_path.ends_with(".epub"));

    let html_ch0 = get_epub_chapter_html(imported.id.clone(), 0)
        .await
        .expect("get_epub_chapter_html(0) debe devolver Cap. 1 sanitizado");
    assert!(html_ch0.contains("La Destrucción de Jerusalén"));
    assert!(html_ch0.contains("{CS 17.1}"));
    assert!(!html_ch0.contains("<script"));
    assert!(!html_ch0.contains("<style"));
    assert!(!html_ch0.contains("onload"));
    assert!(!html_ch0.contains("onclick"));

    let html_ch1 = get_epub_chapter_html(imported.id.clone(), 1)
        .await
        .expect("get_epub_chapter_html(1) debe devolver Cap. 2");
    assert!(html_ch1.contains("En el Lugar Santísimo"));
    assert!(html_ch1.contains("{CS 423.1}"));

    let loc_by_chapter = resolve_doc_uri(format!("doc://{}#chapter=2", imported.id))
        .await
        .expect("resolve_doc_uri por chapter=2 debe resolver");
    assert_eq!(loc_by_chapter.module_id, imported.id);
    assert_eq!(loc_by_chapter.module_title, "El Conflicto de los Siglos");
    assert_eq!(loc_by_chapter.file_path, doc_path);
    assert_eq!(loc_by_chapter.locator, "chapter=2");
    assert_eq!(loc_by_chapter.locator_label, "Cap. 2");
    assert_eq!(loc_by_chapter.egw_ref_code.as_deref(), Some("CS 423.1"));

    let loc_by_egw = resolve_doc_uri(format!("doc://{}#egw=CS%20423.1", imported.id))
        .await
        .expect("resolve_doc_uri por egw=CS 423.1 debe resolver");
    assert_eq!(loc_by_egw.locator, "chapter=2");
    assert_eq!(loc_by_egw.locator_label, "Cap. 2");
    assert_eq!(loc_by_egw.egw_ref_code.as_deref(), Some("CS 423.1"));

    // Módulo inexistente debe propagar error hacia el caller.
    assert!(get_document_path("modulo_inexistente".to_string())
        .await
        .is_err());
    assert!(get_epub_chapter_html(imported.id, 99).await.is_err());
}
