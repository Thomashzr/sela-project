pub mod citation_cmd;
pub mod repo;
pub mod watcher;

pub use citation_cmd::{resolve_citation_command, CitationResolution};
pub use repo::{
    extract_citations_from_markdown, get_backlinks_for_verse, list_notes, read_note,
    reindex_note_file, remove_note_by_path, save_note, sync_notes_dir, validate_note_type,
    Backlink, ExtractedCitation, NoteDetail, NoteSummary, VALID_NOTE_TYPES,
};
pub use watcher::{NotesWatcher, DEFAULT_WATCHER_DEBOUNCE};
