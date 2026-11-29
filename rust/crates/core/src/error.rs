use thiserror::Error;

/// Errores tipados del dominio y almacenamiento de Sela.
#[derive(Debug, Error)]
pub enum CoreError {
    #[error("Módulo no encontrado: {0}")]
    ModuleNotFound(String),

    #[error("Nota no encontrada: {0}")]
    NoteNotFound(String),

    #[error("Módulo inválido: {0}")]
    InvalidModule(String),

    #[error("Referencia bíblica inválida: {0}")]
    InvalidReference(String),

    #[error("Entrada inválida: {0}")]
    InvalidInput(String),

    #[error("Error de red al descargar módulo: {0}")]
    Network(String),

    #[error("Hash SHA-256 inválido para el archivo descargado")]
    ChecksumMismatch,

    #[error("Error de base de datos: {0}")]
    Database(#[from] rusqlite::Error),

    #[error("Error de E/S: {0}")]
    Io(#[from] std::io::Error),
}

/// Alias de resultado estándar para `sela_core`.
pub type CoreResult<T> = Result<T, CoreError>;
