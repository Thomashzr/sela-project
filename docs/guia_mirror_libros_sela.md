# Guía Paso a Paso — Crear un Mirror de Libros (EGW, PDF y EPUB) para Sela

Esta guía explica cómo armar un **servidor espejo (mirror) gratuito ($0/mes)** con libros de Elena G. de White (EGW) u otros libros cristianos en **EPUB y PDF** para que cualquier usuario pueda descargarlos en 1 clic desde el **Gestor de Módulos** de **Sela**.

---

## 1. ¿Cómo "transforma" Sela un EPUB o PDF a su formato interno?

**No necesitás convertir tus libros a `.SQLite3` ni a ningún formato propietario.**

Sela lee **`.epub` y `.pdf` nativamente**. Cuando un libro se descarga desde tu mirror (`registry.json` en formato `sela_v1`), el motor Rust (`sela_core`) hace todo automáticamente:
1. Verifica integridad con **SHA-256** (si está presente en `registry.json`).
2. Guarda el archivo en `<data_dir>/modules/books/<id>.epub` (o `.pdf`).
3. Extrae el texto capítulo por capítulo (EPUB) o página por página (PDF) y lo indexa en **SQLite FTS5** (búsqueda global `Ctrl+K`).
4. Detecta automáticamente los **códigos de paginación EGW** con el patrón:
   ```regex
   \{([A-ZÁÉÍÓÚÑ0-9]{1,8}\s+\d+(?:\.\d+)?)\}
   ```
   Ejemplos reconocidos: `{CS 423.1}`, `{DTG 152.3}`, `{CC 45.2}`, `{PP 120}`, `{1MS 88.2}`.
5. Habilita citas vivas `doc://` y la pestaña **EGW / Libros** del Gestor de Módulos (Sela agrupa automáticamente en *EGW / Libros* todos los módulos con `type: "epub"` o `type: "pdf"`, además de los que tengan autor `Elena G. de White` / `Ellen G. White`).

> **Consejo clave para libros de EGW:**
> - **Preferí EPUB antes que PDF:** el EPUB siempre trae texto limpio por capítulos, pesa menos (~0.5–2 MB), se adapta al modo oscuro/claro de Sela y conserva mucho mejor los códigos `{CS 423.1}`.
> - **Si usás PDF:** asegurate de que tenga **texto embebido** (seleccionable) y no sea solo imágenes escaneadas; si no tiene texto, no podrá indexarse en FTS5 ni detectar códigos `{...}`.
> - **Tamaño máximo por archivo:** `512 MiB` (límite de seguridad del descargador de Sela).

---

## 2. Estructura de carpetas local para preparar tu catálogo

Creá una carpeta nueva en tu computadora (fuera del repo de Sela), por ejemplo `sela-libros-mirror/`:

```text
sela-libros-mirror/
├── books/
│   ├── egw_cs_es.epub          # El Conflicto de los Siglos
│   ├── egw_dtg_es.epub         # El Deseado de Todas las Gentes
│   ├── egw_cc_es.epub          # El Camino a Cristo
│   └── otro_libro.pdf          # Cualquier otro libro cristiano en PDF/EPUB
├── metadata.json               # (Opcional) Títulos, siglas y autores personalizados
├── build_registry.py           # Script generador del registry.json (abajo)
└── registry.json               # Archivo generado automáticamente para Sela
```

### Reglas de nombres de archivos (`id`)
- Usá solo minúsculas, números, guiones y guiones bajos (`egw_cs_es.epub`, `spurgeon_discursos_es.pdf`).
- Evitá espacios, tildes o símbolos raros en el nombre del archivo para que las URLs sean limpias y sin problemas de codificación.

---

## 3. Archivo opcional `metadata.json` (títulos, siglas y autores)

Si un EPUB ya trae metadatos internos (`dc:title`, `dc:creator`, `dc:language`), el script los lee automáticamente. Para sobrescribirlos o completar metadatos de archivos PDF, creá un `metadata.json` opcional con la clave igual al nombre del archivo:

```json
{
  "egw_cs_es.epub": {
    "id": "egw_cs_es",
    "short_name": "CS",
    "title": "El Conflicto de los Siglos",
    "author": "Elena G. de White",
    "language": "es"
  },
  "egw_dtg_es.epub": {
    "id": "egw_dtg_es",
    "short_name": "DTG",
    "title": "El Deseado de Todas las Gentes",
    "author": "Elena G. de White",
    "language": "es"
  },
  "egw_cc_es.epub": {
    "id": "egw_cc_es",
    "short_name": "CC",
    "title": "El Camino a Cristo",
    "author": "Elena G. de White",
    "language": "es"
  }
}
```

---

## 4. Script generador `build_registry.py` (convierte tu carpeta al formato `sela_v1`)

Guardá este script como `build_registry.py` (solo usa la biblioteca estándar de Python 3, sin `pip install`):

```python
#!/usr/bin/env python3
"""
Genera un archivo `registry.json` en formato `sela_v1` compatible con Sela
a partir de una carpeta de libros `.epub` y `.pdf`.

Uso:
  python3 build_registry.py \
    --books-dir ./books \
    --base-url https://cdn.tudominio.org/books \
    --registry-name "Biblioteca EGW y Libros Cristianos" \
    --output ./registry.json
"""

import argparse
import hashlib
import json
import re
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from urllib.parse import quote

EGW_CODE_RE = re.compile(r"\{([A-ZÁÉÍÓÚÑ0-9]{1,8}\s+\d+(?:\.\d+)?)\}")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def slugify(text: str) -> str:
    slug = re.sub(r"[^a-z0-9_-]+", "_", text.lower()).strip("_")
    return slug or "book"


def inspect_epub(path: Path) -> dict:
    """Extrae título, autor, idioma (OPF) y cuenta códigos EGW `{CS 423.1}` en el EPUB."""
    info = {"title": None, "author": None, "language": None, "egw_codes": 0}
    try:
        with zipfile.ZipFile(path, "r") as zf:
            # 1. Buscar archivo .opf para metadatos Dublin Core
            opf_names = [n for n in zf.namelist() if n.lower().endswith(".opf")]
            if opf_names:
                root = ET.fromstring(zf.read(opf_names[0]))
                for elem in root.iter():
                    tag = elem.tag.rsplit("}", 1)[-1].lower()
                    val = (elem.text or "").strip()
                    if not val:
                        continue
                    if tag == "title" and not info["title"]:
                        info["title"] = val
                    elif tag == "creator" and not info["author"]:
                        info["author"] = val
                    elif tag == "language" and not info["language"]:
                        info["language"] = val.split("-")[0].lower()

            # 2. Contar códigos EGW `{SIGLA 123.1}` en los XHTML internos
            code_count = 0
            for name in zf.namelist():
                low = name.lower()
                if low.endswith((".xhtml", ".html", ".htm")):
                    text = zf.read(name).decode("utf-8", errors="ignore")
                    code_count += len(EGW_CODE_RE.findall(text))
            info["egw_codes"] = code_count
    except Exception as exc:
        print(f"[AVISO] No se pudieron leer metadatos internos de {path.name}: {exc}")
    return info


def main() -> None:
    parser = argparse.ArgumentParser(description="Generador de registry.json (sela_v1)")
    parser.add_argument("--books-dir", required=True, help="Carpeta con archivos .epub y .pdf")
    parser.add_argument(
        "--base-url",
        required=True,
        help="URL pública HTTPS base donde estarán alojados los libros (ej. https://cdn.tudominio.org/books)",
    )
    parser.add_argument(
        "--registry-name",
        default="Biblioteca Pública Sela",
        help="Nombre visible del repositorio",
    )
    parser.add_argument("--metadata", default="metadata.json", help="JSON opcional de metadatos")
    parser.add_argument("--default-lang", default="es", help="Idioma por defecto (ej. es, en)")
    parser.add_argument("--output", default="registry.json", help="Archivo de salida registry.json")
    args = parser.parse_args()

    books_dir = Path(args.books_dir)
    if not books_dir.is_dir():
        raise SystemExit(f"Error: no existe la carpeta {books_dir}")

    overrides = {}
    meta_path = Path(args.metadata)
    if meta_path.is_file():
        overrides = json.loads(meta_path.read_text(encoding="utf-8"))

    base_url = args.base_url.rstrip("/")
    modules = []
    used_ids = set()

    files = sorted(
        p for p in books_dir.iterdir()
        if p.is_file() and p.suffix.lower() in (".epub", ".pdf")
    )

    for path in files:
        ext = path.suffix.lower().lstrip(".")  # "epub" o "pdf"
        ov = overrides.get(path.name, {})
        epub_info = inspect_epub(path) if ext == "epub" else {}

        mod_id = slugify(ov.get("id") or path.stem)
        base_id = mod_id
        counter = 2
        while mod_id in used_ids:
            mod_id = f"{base_id}_{counter}"
            counter += 1
        used_ids.add(mod_id)

        title = ov.get("title") or epub_info.get("title") or path.stem.replace("_", " ").title()
        short_name = ov.get("short_name") or "".join(w[0] for w in title.split()[:4]).upper() or mod_id[:6].upper()
        author = ov.get("author") or epub_info.get("author")
        language = (ov.get("language") or epub_info.get("language") or args.default_lang).lower()

        digest = sha256_file(path)
        size_bytes = path.stat().st_size
        download_url = f"{base_url}/{quote(path.name)}"

        entry = {
            "id": mod_id,
            "type": ext,          # "epub" | "pdf"
            "short_name": short_name,
            "title": title,
            "language": language,
            "format": ext,        # "epub" | "pdf"
            "url": download_url,
            "sha256": digest,
            "size_bytes": size_bytes,
        }
        if author:
            entry["author"] = author

        modules.append(entry)

        egw_note = f", códigos EGW detectados: {epub_info.get('egw_codes', 0)}" if ext == "epub" else ""
        print(f"[OK] {path.name} -> id={mod_id}, type={ext}, {size_bytes:,} bytes{egw_note}")

    manifest = {
        "registry_name": args.registry_name,
        "version": 1,
        "modules": modules,
    }

    out_path = Path(args.output)
    out_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"\nGenerado {out_path} con {len(modules)} libros.")


if __name__ == "__main__":
    main()
```

### Cómo ejecutarlo
```bash
python3 build_registry.py \
  --books-dir ./books \
  --base-url https://cdn.tudominio.org/books \
  --registry-name "Biblioteca EGW y Libros Cristianos" \
  --output ./registry.json
```

> **Bonus — Normalizar códigos EGW en un EPUB:** si descargaste un EPUB de EGW que trae referencias en formato `[CS 423.1]` (corchetes) en vez de `{CS 423.1}` (llaves), podés convertir `[SIGLA 123.1]` → `{SIGLA 123.1}` dentro de los `.xhtml` del EPUB antes de correr `build_registry.py` para que Sela detecte cada párrafo automáticamente.

---

## 5. Subir tu mirror gratis ($0/mes)

### Opción A — Cloudflare R2 (Recomendada: 10 GB gratis + tráfico ilimitado $0)
1. Creá una cuenta gratuita en [Cloudflare](https://dash.cloudflare.com) y activá **R2 Object Storage**.
2. Creá un bucket (por ejemplo `sela-books`).
3. En **Settings → Public Access**, habilitá un dominio personalizado (ej. `https://books.tudominio.org`) o el subdominio público `r2.dev`.
4. Subí tu carpeta `books/` y el archivo `registry.json` a la raíz del bucket (con `rclone`, Wrangler CLI o desde el panel web).
5. Tu URL final para Sela será:
   ```text
   https://books.tudominio.org/registry.json
   ```

### Opción B — GitHub Releases + GitHub Pages ($0/mes, sin tarjeta)
1. Creá un repositorio nuevo en GitHub (ej. `tu-usuario/sela-books-catalog`).
2. Creá un **Release** con tag `v1` y adjuntá todos tus archivos `.epub` y `.pdf` como assets.
   - Tus URLs directas tendrán el formato:
     `https://github.com/tu-usuario/sela-books-catalog/releases/download/v1/<archivo.epub>`
3. Ejecutá el script apuntando `--base-url` a esa ruta de Release:
   ```bash
   python3 build_registry.py \
     --books-dir ./books \
     --base-url https://github.com/tu-usuario/sela-books-catalog/releases/download/v1 \
     --output ./registry.json
   ```
4. Commiteá `registry.json` a la rama `main` de tu repo.
5. Tu URL final para Sela será la URL raw de GitHub:
   ```text
   https://raw.githubusercontent.com/tu-usuario/sela-books-catalog/main/registry.json
   ```

---

## 6. Probar y cargar el mirror dentro de Sela

1. Abrí **Sela** → **Gestor de Módulos** → pestaña **Repositorios**.
2. Hacé clic en **Agregar URL de repositorio**:
   - **Nombre:** `Biblioteca EGW y Libros`
   - **URL:** la URL HTTPS de tu `registry.json`
   - **Formato:** `sela_v1`
3. Volvé a la pestaña **Catálogo**, filtrá por **EGW / Libros** (o por tu repositorio en el selector) y pulsá **Descargar** en cualquier libro.
4. Sela descargará el EPUB/PDF, verificará su `sha256`, lo indexará en FTS5 y lo dejará disponible al instante en el panel **Biblioteca** y en la búsqueda `Ctrl+K`.

---

## 7. Checklist legal antes de publicar un mirror abierto

- **Publicar abiertamente sin riesgo:** obras en **dominio público** (libros de EGW en ediciones originales anteriores a 1929, clásicos cristianos históricos de Spurgeon, Wesley, Lutero, Bunyan, etc.) o libros propios / con licencia Creative Commons / permiso escrito del autor o editorial.
- **No publicar en un mirror público abierto:** traducciones o ediciones modernas con copyright vigente sin autorización (si son libros tuyos con licencia personal, usalos únicamente mediante importación local o un servidor privado personal).
