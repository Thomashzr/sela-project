pub mod reference;

pub use reference::{
    all_canonical_books, book_by_number, canonical_book_name, lookup_book, parse_reference,
    CanonicalBook, ParsedReference, CANONICAL_BOOKS,
};
