---
name: module-registries-and-egw
description: Especificación para descargar módulos vía registry.json / MyBible registries, consumir Escuela Sabática (Adventech) y parsear códigos de paginación EGW ({CS 423.1}).
---
# Skill: Repositorios de Módulos, Escuela Sabática y Códigos EGW

## 1. Formato `sela_v1` (`registry.json`)
```json
{
  "registry_name": "Catálogo de Estudio Español",
  "version": 1,
  "modules": [
    {
      "id": "rv1909",
      "type": "bible",
      "short_name": "RV1909",
      "title": "Reina-Valera 1909 (Dominio Público)",
      "language": "es",
      "format": "mybible_zip",
      "url": "https://ejemplo.org/RV1909.SQLite3.zip",
      "sha256": "e3b0c442...",
      "size_bytes": 1843200
    }
  ]
}
```

## 2. Compatibilidad con MyBible Extra Module Registry (`mybible_registry`)
- Los archivos `*.registry.json` comunitarios de MyBible contienen un objeto con `downloads: [...]` (donde cada ítem trae `abr`, `des`, `lng`, `fil`, `url` o `hosts` + `path`).
- Al parsear un `mybible_registry`, mapear `abr` -> `short_name`, `des` -> `title`, `lng` -> `language`, inferir `module_type` según sufijo de `fil` (`.commentaries.SQLite3` -> `commentary`, `.dictionary.SQLite3` -> `dictionary`, resto -> `bible`).
- **Seguridad al descomprimir `.zip`:** Validar cada entrada con `entry.enclosed_name()` (protección *Zip Slip*) y extraer únicamente el archivo `.SQLite3` esperado.

## 3. Escuela Sabática (`Adventech/sabbath-school-lessons`)
- Fuente abierta oficial en GitHub / CDN público de Adventech (`src/es/<YYYY-QQ>/`).
- Estructura por trimestre: `info.yml` (título, fechas, portada), subcarpetas `01/`..`13/` (semanas) con `01.md`..`07.md` (días de sábado a viernes) y frontmatter YAML (`title`, `date`).
- Al renderizar un día: pasar el Markdown a HTML limpio y aplicar el parser de citas en español para envolver referencias bíblicas en `<a href="bible://ref/...">` vinculadas al Link Set activo.

## 4. Códigos de Paginación EGW en EPUB (`{CS 423.1}`)
- Los EPUB oficiales de `egwwritings.org` incrustan marcas de página y párrafo con formato `{ABREV NUM.PARRAFO}` (ej. `{CS 423.1}`, `{DTG 152.3}`, `{PP 44.2}`, `{MC 102.1}`).
- Regex sugerido en `sela_core`: `r"\{([A-ZÁÉÍÓÚÑ0-9]{1,8}\s+\d+(?:\.\d+)?)\}"`.
- Al indexar cada capítulo EPUB en `document_chunks`, extraer el primer/rango de códigos EGW presentes en el bloque y guardarlos en `egw_ref_code`.
- Al copiar una cita viva desde un libro EGW en Flutter, formatear: `> "texto..."
> — [El Conflicto de los Siglos, {CS 423.1}](doc://<module_id>#chapter=24&egw=CS%20423.1)`.
