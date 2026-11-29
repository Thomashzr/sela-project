---
name: spanish-bible-citations
description: Gramática, abreviaturas en español, comandos slash (/jn, /cba, /egw) y mapeo a numeración MyBible (10..730).
---
# Skill: Parser de Citas Bíblicas en Español

- Soportar: `"Sal 23"`, `"Jn 3:16"`, `"Juan 3,16"`, `"1 Co 13:4-7"`, `"1ª Corintios 13:4–7"`, `"Jud 24"` (libros de 1 capítulo normalizan `chapter = 1`).
- Normalización previa: minúsculas, quitar tildes, convertir ordinales (`1ª`/`1ra`/`i ` -> `1 `), unificar separadores `,`/`.` a `:` y guiones `–`/`—` a `-`.
- Comandos slash en editor:
  - `/jn 3:16` o `/rv1909 jn 3:16` -> blockquote Markdown con texto bíblico.
  - `/cba dn 8:14` -> extracto del módulo CBA.
  - `/egw dn 8:14` -> extracto de comentarios EGW por versículo.
