---
name: mybible-sqlite-parser
description: Lectura segura (RO) de Biblias, comentarios (CBA/EGW) y diccionarios en formato MyBible (.SQLite3) en Rust.
---
# Skill: MyBible SQLite3 Parser

- Abrir siempre con `OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX`.
- Autodetección de tipo al importar o descomprimir un `.SQLite3`: consultar `sqlite_master` (`verses` -> `bible`, `commentaries` -> `commentary`, `dictionary` -> `dictionary`).
- Consulta de comentarios por rango de capítulos/versículos usando `COALESCE(NULLIF(chapter_number_to, 0), chapter_number_from)` y `COALESCE(NULLIF(verse_number_to, 0), verse_number_from)`.
- Normalizar tags MyBible: `<pb/>` -> salto de párrafo; `<J>...</J>` -> `<span class="jesus">...</span>`; `<S>H1234</S>` -> enlace `strong://H1234` (oculto en `plain_text`); `<f>[1]</f>` -> nota al pie; `<t>...</t>` -> `<em>...</em>`; `<a href='B:490 3:16'>` -> `bible://ref/490/3/16`.
