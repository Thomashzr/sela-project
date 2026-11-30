# Nota a Futuro — Servidores Espejo y Catálogo Propio de Sela (`sela-catalog`)

> **Estado:** Pendiente / A revisar a futuro (post-v1.0).  
> **Objetivo:** Montar uno o más servidores espejo estáticos por HTTPS (costo $0/mes) para distribuir un catálogo propio de Sela (`registry.json` en formato `sela_v1` o `mybible_registry`) con Biblias, comentarios, diccionarios Strong y libros EPUB/PDF en dominio público o con licencia abierta.

---

## 1. Arquitectura recomendada ($0/mes, sin backend)

1. **Almacenamiento estático de módulos (Mirror principal):**
   - **Cloudflare R2** (10 GB gratis + **tráfico de salida/egress ilimitado gratis**, HTTPS/TLS moderno compatible con `reqwest` + `rustls-tls`).
   - Alternativa/espejo de respaldo: **GitHub Releases** (hasta 2 GB por asset) o un VPS pequeño con Nginx/Caddy.
2. **Manifiesto del catálogo (`registry.json`):**
   - Alojado en el mismo bucket R2 o en **GitHub Pages** (ej. `https://cdn.tudominio.org/registry.json`).
   - Sela lee el catálogo al pulsar **Refrescar** en el Gestor de Módulos, sin necesidad de recompilar ni publicar una nueva versión de la app.
3. **Automatización (pendiente de implementar cuando se active):**
   - Crear un repo separado `sela-catalog` con un script generador que escanee una carpeta de módulos (`.SQLite3.zip`, `.commentaries.SQLite3.zip`, `.dictionary.SQLite3.zip`, `.epub`, `.pdf`), calcule automáticamente `sha256` y `size_bytes`, y genere/valide `registry.json`.

---

## 2. Esquema `sela_v1` soportado por Sela

Referencia del parser: `rust/crates/core/src/registry/manifest.rs`.

```json
{
  "registry_name": "Catálogo Público de Sela",
  "version": 1,
  "modules": [
    {
      "id": "rv1909_es",
      "type": "bible",
      "short_name": "RV1909",
      "title": "Santa Biblia — Reina-Valera 1909",
      "author": "Dominio público",
      "language": "es",
      "format": "mybible_zip",
      "url": "https://cdn.tudominio.org/bibles/RV1909.SQLite3.zip",
      "sha256": "<64-hex-chars>",
      "size_bytes": 1850000
    },
    {
      "id": "strong_es",
      "type": "dictionary",
      "short_name": "StrongES",
      "title": "Diccionario Strong Hebreo/Griego (Dominio Público)",
      "author": "James Strong (1890)",
      "language": "es",
      "format": "mybible_zip",
      "url": "https://cdn.tudominio.org/dictionaries/StrongES.dictionary.SQLite3.zip",
      "sha256": "<64-hex-chars>",
      "size_bytes": 4200000
    },
    {
      "id": "egw_cs_es",
      "type": "epub",
      "short_name": "CS",
      "title": "El Conflicto de los Siglos",
      "author": "Elena G. de White",
      "language": "es",
      "format": "epub",
      "url": "https://cdn.tudominio.org/books/el_conflicto_de_los_siglos.epub",
      "sha256": "<64-hex-chars>",
      "size_bytes": 1200000
    }
  ]
}
```

### Multi-mirror estilo MyBible (opcional)
Si se desea redundancia automática entre varios servidores espejo para `.SQLite3.zip`, se puede servir también un archivo `*.registry.json` en formato `mybible_registry` declarando múltiples `hosts` con `priority` y `url: ["{r2}archivo.zip", "{gh}archivo.zip"]`.

---

## 3. Reglas legales obligatorias (Separación Motor MIT vs. Contenido)

- **Permitido en el catálogo público por defecto:**
  - Biblias en dominio público o licencia abierta redistribuible (RV1909, KJV, WEB, ASV, textos griegos/hebreos abiertos).
  - Diccionarios clásicos en dominio público (Strong 1890, Thayer, BDB).
  - Comentarios clásicos en dominio público (Matthew Henry, Jamieson-Fausset-Brown, Barnes, Clarke).
  - Libros de Elena de White en dominio público (ediciones pre-1929 / textos con permiso expreso) y materiales propios.
- **NO subir al mirror público oficial ni precargar en el repo MIT:**
  - Traducciones con copyright vigente (RVR1960, NVI, NTV, LBLA, DHH), Comentario Bíblico Adventista (CBA) comercial ni compilaciones recientes con derechos reservados.
  - Esos recursos quedan siempre a cargo del usuario final mediante importación local o repositorios externos privados agregados desde la UI.

---

## 4. Cómo activarlo en Sela cuando esté listo

1. Publicar `registry.json` en Cloudflare R2 o GitHub Pages con HTTPS válido.
2. Agregar la entrada correspondiente en `DEFAULT_PUBLIC_SOURCES` dentro de `rust/crates/core/src/registry/mod.rs` y crear una nueva migración `PRAGMA user_version` en `rust/crates/core/src/storage/user_db.rs`.
3. Correr `cargo test --workspace && cargo clippy --workspace -- -D warnings && dart analyze && flutter test`.
