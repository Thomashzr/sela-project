use anyhow::Context;

use crate::api::app::app_state;

/// Entrada de diccionario léxico o Strong devuelta por `lookup_dictionary`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DictionaryEntryDto {
    pub module_id: String,
    pub module_short_name: String,
    pub topic: String,
    pub definition_html: String,
}

impl From<sela_core::DictionaryEntry> for DictionaryEntryDto {
    fn from(value: sela_core::DictionaryEntry) -> Self {
        Self {
            module_id: value.module_id,
            module_short_name: value.module_short_name,
            topic: value.topic,
            definition_html: value.definition_html,
        }
    }
}

/// Consulta entradas en diccionarios `.dictionary.SQLite3` instalados.
///
/// Limpia puntuación periférica, normaliza códigos Strong (`G02316` <-> `G2316`) y busca
/// coincidencia exacta `COLLATE NOCASE` con fallback por prefijo.
/// Si `module_ids` está vacío, consulta todos los diccionarios instalados.
pub async fn lookup_dictionary(
    query: String,
    module_ids: Vec<String>,
) -> anyhow::Result<Vec<DictionaryEntryDto>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        let entries = sela_core::lookup_dictionary(&state, &query, &module_ids)
            .context("Error al consultar diccionarios instalados")?;
        Ok(entries.into_iter().map(DictionaryEntryDto::from).collect())
    })
    .await
    .context("Fallo en la tarea bloqueante de lookup_dictionary")?
}

/// Autocompleta términos de diccionario por prefijo de forma rápida.
pub async fn search_dictionary_topics(
    prefix: String,
    module_id: Option<String>,
    limit: u32,
) -> anyhow::Result<Vec<String>> {
    let state = app_state()?;
    tokio::task::spawn_blocking(move || {
        sela_core::search_dictionary_topics(&state, &prefix, module_id.as_deref(), limit)
            .context("Error al buscar términos de diccionario por prefijo")
    })
    .await
    .context("Fallo en la tarea bloqueante de search_dictionary_topics")?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_conversions_preserve_all_fields() {
        let core_entry = sela_core::DictionaryEntry {
            module_id: "strong_es".to_string(),
            module_short_name: "Strong".to_string(),
            topic: "G2316".to_string(),
            definition_html: "<p><strong>Theós</strong>: Dios supremo.</p>".to_string(),
        };

        assert_eq!(
            DictionaryEntryDto::from(core_entry),
            DictionaryEntryDto {
                module_id: "strong_es".to_string(),
                module_short_name: "Strong".to_string(),
                topic: "G2316".to_string(),
                definition_html: "<p><strong>Theós</strong>: Dios supremo.</p>".to_string(),
            }
        );
    }
}
