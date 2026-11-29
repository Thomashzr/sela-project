pub mod fts;

pub use fts::{
    clear_fts_source, index_bible_module, index_commentary_module, index_documents_in_batches,
    index_module, sanitize_fts5_query, search_global, search_global_in_conn, FtsDocument,
    SearchFilters, SearchHit, DEFAULT_SEARCH_LIMIT, FTS_BATCH_SIZE, MAX_SEARCH_LIMIT,
};
