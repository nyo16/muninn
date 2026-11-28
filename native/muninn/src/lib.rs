// Suppress warnings from rustler macro internals
#![allow(unused_must_use)]

mod atoms {
    rustler::atoms! {
        ok,
        error,
        // Error atoms
        not_found,
        invalid_schema,
        io_error,
        index_error,
    }
}

mod aggregation;
mod index;
mod reader;
mod schema;
mod searcher;
mod writer;

// NIF entry point
#[rustler::nif]
fn schema_build(
    schema_def: schema::SchemaDef,
) -> Result<rustler::ResourceArc<schema::SchemaResource>, rustler::Error> {
    schema::schema_build(schema_def)
}

#[rustler::nif]
fn schema_num_fields(schema: rustler::ResourceArc<schema::SchemaResource>) -> usize {
    schema.schema.fields().count()
}

#[rustler::nif]
fn index_create(
    path: String,
    schema_def: schema::SchemaDef,
    sort_by: Option<(String, String)>,
) -> Result<rustler::ResourceArc<index::IndexResource>, String> {
    index::create_index(path, schema_def, sort_by)
}

#[rustler::nif]
fn index_open(path: String) -> Result<rustler::ResourceArc<index::IndexResource>, String> {
    index::open_index(path)
}

#[rustler::nif]
fn writer_add_document(
    index: rustler::ResourceArc<index::IndexResource>,
    document: rustler::Term,
) -> Result<(), String> {
    writer::writer_add_document(index, document)
}

#[rustler::nif(schedule = "DirtyIo")]
fn writer_commit(index: rustler::ResourceArc<index::IndexResource>) -> Result<(), String> {
    writer::writer_commit(index)
}

#[rustler::nif]
fn writer_rollback(index: rustler::ResourceArc<index::IndexResource>) -> Result<(), String> {
    writer::writer_rollback(index)
}

#[rustler::nif]
fn writer_delete_term(
    index: rustler::ResourceArc<index::IndexResource>,
    field_name: String,
    value: rustler::Term,
) -> Result<(), String> {
    writer::writer_delete_term(index, field_name, value)
}

#[rustler::nif]
fn reader_new(
    index: rustler::ResourceArc<index::IndexResource>,
) -> Result<rustler::ResourceArc<reader::ReaderResource>, String> {
    reader::reader_new(index)
}

#[rustler::nif]
fn searcher_new(
    reader: rustler::ResourceArc<reader::ReaderResource>,
) -> Result<rustler::ResourceArc<searcher::SearcherResource>, String> {
    searcher::searcher_new(reader)
}

#[rustler::nif]
fn searcher_search_term<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query: searcher::TermQueryDef,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_term(env, searcher, query, limit)
}

#[rustler::nif]
fn searcher_search_query<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_query(env, searcher, query_string, default_fields, limit)
}

#[rustler::nif]
fn searcher_search_with_snippets<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    snippet_fields: Vec<String>,
    max_snippet_chars: usize,
    format: searcher::SnippetFormat,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_with_snippets(
        env,
        searcher,
        query_string,
        default_fields,
        snippet_fields,
        max_snippet_chars,
        format,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_prefix<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    prefix: String,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_prefix(env, searcher, field_name, prefix, limit)
}

#[rustler::nif]
fn searcher_search_range_u64<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    lower: u64,
    upper: u64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_range_u64(
        env,
        searcher,
        field_name,
        lower,
        upper,
        lower_inclusive,
        upper_inclusive,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_range_i64<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    lower: i64,
    upper: i64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_range_i64(
        env,
        searcher,
        field_name,
        lower,
        upper,
        lower_inclusive,
        upper_inclusive,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_range_f64<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    lower: f64,
    upper: f64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_range_f64(
        env,
        searcher,
        field_name,
        lower,
        upper,
        lower_inclusive,
        upper_inclusive,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_fuzzy<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    term: String,
    distance: u8,
    transposition_cost_one: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_fuzzy(
        env,
        searcher,
        field_name,
        term,
        distance,
        transposition_cost_one,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_fuzzy_prefix<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    prefix: String,
    distance: u8,
    transposition_cost_one: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_fuzzy_prefix(
        env,
        searcher,
        field_name,
        prefix,
        distance,
        transposition_cost_one,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_fuzzy_with_snippets<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    term: String,
    snippet_fields: Vec<String>,
    distance: u8,
    transposition_cost_one: bool,
    max_snippet_chars: usize,
    format: searcher::SnippetFormat,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_fuzzy_with_snippets(
        env,
        searcher,
        field_name,
        term,
        snippet_fields,
        distance,
        transposition_cost_one,
        max_snippet_chars,
        format,
        limit,
    )
}

#[rustler::nif]
fn searcher_count(
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
) -> Result<u64, String> {
    searcher::searcher_count(searcher, query_string, default_fields)
}

#[rustler::nif]
fn searcher_search_regex<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    pattern: String,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_regex(env, searcher, field_name, pattern, limit)
}

#[rustler::nif]
fn searcher_search_regex_phrase<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    field_name: String,
    patterns: Vec<String>,
    slop: u32,
    max_expansions: u32,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_regex_phrase(
        env,
        searcher,
        field_name,
        patterns,
        slop,
        max_expansions,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_more_like_this<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    document_fields: std::collections::HashMap<String, String>,
    min_doc_freq: u64,
    min_term_freq: usize,
    max_doc_freq: u64,
    min_word_length: usize,
    max_word_length: usize,
    max_query_terms: usize,
    boost_factor: f32,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_more_like_this(
        env,
        searcher,
        document_fields,
        min_doc_freq,
        min_term_freq,
        max_doc_freq,
        min_word_length,
        max_word_length,
        max_query_terms,
        boost_factor,
        limit,
    )
}

#[rustler::nif]
fn searcher_search_query_sorted<'a>(
    env: rustler::Env<'a>,
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    sort_field: String,
    reverse: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    searcher::searcher_search_query_sorted(
        env,
        searcher,
        query_string,
        default_fields,
        sort_field,
        reverse,
        limit,
    )
}

#[rustler::nif(schedule = "DirtyCpu")]
fn searcher_aggregate(
    searcher: rustler::ResourceArc<searcher::SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    aggs_json: String,
    validate_fields: bool,
) -> Result<String, String> {
    aggregation::searcher_aggregate(
        searcher,
        query_string,
        default_fields,
        aggs_json,
        validate_fields,
    )
}

rustler::init!("Elixir.Muninn.Native");
