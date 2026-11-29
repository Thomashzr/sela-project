# Servidores MCP para Antigravity CLI (Sela)

1. **`context7` (Esencial):** Documentación actualizada de Rust, `flutter_rust_bridge` v2, Flutter, Riverpod, `appflowy_editor` y `pdfrx`.
2. **`git`:** Usado por `@qa-code-reviewer` para auditar diffs antes de cada commit.
   - **Nota importante (`ERROR: . is not a valid Git repository`):** El servidor `mcp-server-git` falla con EOF si abrís Antigravity CLI en una carpeta sin `.git/`. Solución: corré `git init` dentro de tu carpeta `sela/` y abrí la CLI desde ahí, o reemplazá `"."` por la ruta absoluta de tu repo (ej. `"/home/tu_usuario/proyectos/sela"`).
3. **`sqlite-sela-inspector`:** Inspecciona `user_data.sqlite3` (o una copia de prueba de un `.SQLite3` de MyBible). Reemplazá `${HOME}` por tu ruta absoluta real y creá primero la carpeta con `mkdir -p "$HOME/.local/share/sela"`.
4. **`github` (Opcional):** Útil en Fase 5 para CI/CD y releases.
