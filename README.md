# Sela — Kit de Desarrollo para Agentes IA (Antigravity CLI)

**Sela** es un software open source (licencia **MIT**) de escritorio (Linux, Windows y macOS) para estudio bíblico exegético, lectura de CBA/EGW/Escuela Sabática y preparación de sermones, construido con **Flutter + Rust (`flutter_rust_bridge` v2)**.

## Inicio rápido (4 pasos)

1. **Creá e inicializá el repo primero** (necesario para que el MCP `git` conecte):
   ```bash
   mkdir -p ~/proyectos/sela && cd ~/proyectos/sela
   git init
   # Descomprimí aquí el contenido de sela_agent_kit-v3.zip
   ```
2. **Cargá los MCP** en `~/.gemini/antigravity/mcp_config.json` siguiendo `mcp/README_MCP.md`.
3. **Abrí Antigravity CLI dentro de `~/proyectos/sela`** y elegí **Orchestrator (Neon)** o **Gemini 4 Neon** con `/model`.
4. **Seguí `prompts/ORCHESTRATOR_PLAYBOOK.md`** del Chat 1 al Chat 10 (haciendo `git commit` y `/clear` al cerrar cada chat).

## Subagentes y asignación de modelos

| Subagente | Modelo principal | Esfuerzo / Escalado | Rol |
| :--- | :--- | :--- | :--- |
| `@sela-orchestrator` | **Gemini 4 Neon** | `High` | Tech Lead: coordina subagentes, valida compuertas y evita código directo. |
| `@rust-core-architect` | **Gemini 4 Neon** | `High` *(escalar a **Carbon** si se traba; respaldo **Claude Sonnet 5.5**)* | Motor `sela_core` (SQLite/FTS5, MyBible, descargas, EGW, Escuela Sabática). |
| `@ffi-bridge-engineer` | **Gemini 4 Hydrogen** | `Medium` | DTOs planos en `sela_bridge` y codegen FRB v2. |
| `@flutter-ui-craftsman` | **Gemini 4 Hydrogen** | `Medium` *(escalar a **Neon** en Prompts 2.4 y 3.3)* | Providers Riverpod y widgets minimalistas. |
| `@qa-code-reviewer` | **Gemini 4 Neon** | `High` *(o **Claude Sonnet 5.5**)* | Auditoría de seguridad (SQL, Zip Slip, concurrencia, fronteras). |
