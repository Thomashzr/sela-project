use anyhow::Context;

use crate::api::app::app_state;

/// Obtiene todas las configuraciones persistentes serializadas como objeto JSON.
pub async fn get_all_settings() -> anyhow::Result<String> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::get_all_settings(state.as_ref())
            .context("Error al obtener las configuraciones de usuario")
    })
    .await
    .context("Fallo en la tarea bloqueante de get_all_settings")?
}

/// Guarda o actualiza una configuración persistente validando clave y valor JSON.
pub async fn set_setting(key: String, value_json: String) -> anyhow::Result<()> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::set_setting(state.as_ref(), &key, &value_json)
            .context("Error al guardar la configuración de usuario")
    })
    .await
    .context("Fallo en la tarea bloqueante de set_setting")?
}
