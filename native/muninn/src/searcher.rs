use rustler::ResourceArc;
use std::collections::HashMap;
use std::ops::Bound;
use std::panic::RefUnwindSafe;
use tantivy::collector::{Count, TopDocs};
use tantivy::query::{
    BooleanQuery, FuzzyTermQuery, MoreLikeThisQuery, Query, QueryParser, RangeQuery,
    RegexPhraseQuery, RegexQuery, TermQuery,
};
use tantivy::schema::{FieldType, OwnedValue};
use tantivy::snippet::{Snippet, SnippetGenerator};
use tantivy::{Order, Searcher, TantivyDocument, Term};

use crate::reader::ReaderResource;

/// Resource wrapper for Tantivy Searcher
pub struct SearcherResource {
    pub searcher: Searcher,
}

unsafe impl Send for SearcherResource {}
unsafe impl Sync for SearcherResource {}
impl RefUnwindSafe for SearcherResource {}

#[rustler::resource_impl]
impl rustler::Resource for SearcherResource {}

/// Snippet output format requested from Elixir (`:html` or `:ranges`).
#[derive(Clone, Copy, rustler::NifUnitEnum)]
pub enum SnippetFormat {
    /// HTML string with `<b>` around matches.
    Html,
    /// `%{"fragment", "fragment_range", "highlighted"}` with byte offsets.
    Ranges,
}

/// Query definition passed from Elixir
#[derive(Debug, rustler::NifStruct)]
#[module = "Muninn.Query.Term"]
pub struct TermQueryDef {
    pub field: String,
    pub value: String,
}

/// Creates a new Searcher from an IndexReader
pub fn searcher_new(
    reader_res: ResourceArc<ReaderResource>,
) -> Result<ResourceArc<SearcherResource>, String> {
    let searcher = reader_res.reader.searcher();

    Ok(ResourceArc::new(SearcherResource { searcher }))
}

/// Performs a term query search, returns native Elixir terms
pub fn searcher_search_term<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    query_def: TermQueryDef,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Get the field
    let field = schema
        .get_field(&query_def.field)
        .map_err(|_| format!("Field '{}' not found in schema", query_def.field))?;

    // Build the query based on field type
    let query: Box<dyn Query> = {
        let field_entry = schema.get_field_entry(field);
        match field_entry.field_type() {
            FieldType::Str(_) => {
                // For text fields, create a term query
                let term = tantivy::Term::from_field_text(field, &query_def.value);
                Box::new(TermQuery::new(term, Default::default()))
            }
            _ => {
                return Err(format!(
                    "Field '{}' is not a text field. Only text fields are currently supported for term queries.",
                    query_def.field
                ));
            }
        }
    };

    // Execute the search
    let top_docs = searcher
        .search(&*query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    // Convert results to Elixir format
    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map(env, &schema, &doc, score);
        hits.push(hit_map);
    }

    // Build the result map
    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Performs a query using Tantivy's QueryParser with natural syntax
/// Supports: field:value, AND/OR, phrase queries "exact match", etc.
pub fn searcher_search_query<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Convert default field names to Field references
    let mut fields = Vec::new();
    for field_name in &default_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Field '{}' not found in schema", field_name))?;
        fields.push(field);
    }

    if fields.is_empty() {
        return Err("At least one default field must be provided".to_string());
    }

    // Create QueryParser with default fields
    let query_parser = QueryParser::for_index(searcher.index(), fields);

    // Parse the query string
    let query = query_parser
        .parse_query(&query_string)
        .map_err(|e| format!("Failed to parse query '{}': {}", query_string, e))?;

    // Execute the search
    let top_docs = searcher
        .search(&*query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    // Convert results to Elixir format
    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map(env, &schema, &doc, score);
        hits.push(hit_map);
    }

    // Build the result map
    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Performs a query with snippet highlighting
/// Returns matching words highlighted in context
pub fn searcher_search_with_snippets<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    snippet_fields: Vec<String>,
    max_snippet_chars: usize,
    format: SnippetFormat,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Convert default field names to Field references
    let mut fields = Vec::new();
    for field_name in &default_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Field '{}' not found in schema", field_name))?;
        fields.push(field);
    }

    if fields.is_empty() {
        return Err("At least one default field must be provided".to_string());
    }

    // Create QueryParser with default fields
    let query_parser = QueryParser::for_index(searcher.index(), fields);

    // Parse the query string
    let query = query_parser
        .parse_query(&query_string)
        .map_err(|e| format!("Failed to parse query '{}': {}", query_string, e))?;

    // Execute the search
    let top_docs = searcher
        .search(&*query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    // Create snippet generators for requested fields
    let mut snippet_generators = HashMap::new();
    for field_name in &snippet_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Snippet field '{}' not found in schema", field_name))?;

        // Check if field is a text field
        let field_entry = schema.get_field_entry(field);
        if !matches!(field_entry.field_type(), FieldType::Str(_)) {
            continue; // Skip non-text fields
        }

        let mut generator = SnippetGenerator::create(searcher, &*query, field)
            .map_err(|e| format!("Failed to create snippet generator: {}", e))?;

        generator.set_max_num_chars(max_snippet_chars);
        snippet_generators.insert(field_name.clone(), generator);
    }

    // Convert results to Elixir format with snippets
    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map_with_snippets(
            env,
            &schema,
            &doc,
            score,
            &snippet_generators,
            format,
        );
        hits.push(hit_map);
    }

    // Build the result map
    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Performs a prefix search for autocomplete/typeahead
/// Searches for terms starting with the given prefix
pub fn searcher_search_prefix<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    prefix: String,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Get the field
    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    // Check if field is a text field
    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::Str(_)) {
        return Err(format!(
            "Field '{}' is not a text field. Prefix search only works on text fields.",
            field_name
        ));
    }

    // Create a regex pattern for prefix matching
    // Note: Tantivy's RegexQuery uses tantivy-fst which has limitations
    // We use a simple approach: ^prefix[a-z]* for lowercase text
    if prefix.is_empty() {
        return Err("Prefix cannot be empty".to_string());
    }

    let escaped_prefix = regex::escape(&prefix.to_lowercase());
    // Match the prefix followed by any word characters
    // [a-z0-9]* allows zero or more alphanumeric chars (matches exact term too)
    let pattern = format!("{}[a-z0-9]*", escaped_prefix);

    let regex_query = RegexQuery::from_pattern(&pattern, field)
        .map_err(|e| format!("Failed to create prefix query: {}", e))?;

    // Execute the search
    let top_docs = searcher
        .search(&regex_query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    // Convert results to Elixir format
    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map(env, &schema, &doc, score);
        hits.push(hit_map);
    }

    // Build the result map
    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Performs a range query on a u64 field
pub fn searcher_search_range_u64<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    lower: u64,
    upper: u64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    // Check field type
    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::U64(_)) {
        return Err(format!("Field '{}' is not a u64 field", field_name));
    }

    let lower_bound = if lower_inclusive {
        Bound::Included(Term::from_field_u64(field, lower))
    } else {
        Bound::Excluded(Term::from_field_u64(field, lower))
    };

    let upper_bound = if upper_inclusive {
        Bound::Included(Term::from_field_u64(field, upper))
    } else {
        Bound::Excluded(Term::from_field_u64(field, upper))
    };

    let range_query = RangeQuery::new(lower_bound, upper_bound);

    execute_query(env, searcher, &schema, &range_query, limit)
}

/// Performs a range query on an i64 field
pub fn searcher_search_range_i64<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    lower: i64,
    upper: i64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::I64(_)) {
        return Err(format!("Field '{}' is not an i64 field", field_name));
    }

    let lower_bound = if lower_inclusive {
        Bound::Included(Term::from_field_i64(field, lower))
    } else {
        Bound::Excluded(Term::from_field_i64(field, lower))
    };

    let upper_bound = if upper_inclusive {
        Bound::Included(Term::from_field_i64(field, upper))
    } else {
        Bound::Excluded(Term::from_field_i64(field, upper))
    };

    let range_query = RangeQuery::new(lower_bound, upper_bound);

    execute_query(env, searcher, &schema, &range_query, limit)
}

/// Performs a range query on an f64 field
pub fn searcher_search_range_f64<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    lower: f64,
    upper: f64,
    lower_inclusive: bool,
    upper_inclusive: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::F64(_)) {
        return Err(format!("Field '{}' is not an f64 field", field_name));
    }

    let lower_bound = if lower_inclusive {
        Bound::Included(Term::from_field_f64(field, lower))
    } else {
        Bound::Excluded(Term::from_field_f64(field, lower))
    };

    let upper_bound = if upper_inclusive {
        Bound::Included(Term::from_field_f64(field, upper))
    } else {
        Bound::Excluded(Term::from_field_f64(field, upper))
    };

    let range_query = RangeQuery::new(lower_bound, upper_bound);

    execute_query(env, searcher, &schema, &range_query, limit)
}

/// Performs a fuzzy search with Levenshtein distance
pub fn searcher_search_fuzzy<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    term: String,
    distance: u8,
    transposition_cost_one: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Validate field exists
    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    // Validate field is text type
    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::Str(_)) {
        return Err(format!(
            "Field '{}' must be a text field. Fuzzy search only works on text fields.",
            field_name
        ));
    }

    // Validate distance
    if distance > 2 {
        return Err("Distance must be between 0 and 2".to_string());
    }

    // Create Tantivy fuzzy query
    let tantivy_term = Term::from_field_text(field, &term);
    let fuzzy_query = FuzzyTermQuery::new(tantivy_term, distance, transposition_cost_one);

    // Execute and return results
    execute_query(env, searcher, &schema, &fuzzy_query, limit)
}

/// Performs a fuzzy prefix search combining autocomplete with typo tolerance
pub fn searcher_search_fuzzy_prefix<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    prefix: String,
    distance: u8,
    transposition_cost_one: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Validate field exists
    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    // Validate field is text type
    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::Str(_)) {
        return Err(format!(
            "Field '{}' must be a text field. Fuzzy prefix search only works on text fields.",
            field_name
        ));
    }

    // Validate distance
    if distance > 2 {
        return Err("Distance must be between 0 and 2".to_string());
    }

    // Create Tantivy fuzzy prefix query
    let tantivy_term = Term::from_field_text(field, &prefix);
    let fuzzy_query = FuzzyTermQuery::new_prefix(tantivy_term, distance, transposition_cost_one);

    // Execute and return results
    execute_query(env, searcher, &schema, &fuzzy_query, limit)
}

/// Performs fuzzy search with highlighted snippets
pub fn searcher_search_fuzzy_with_snippets<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    term: String,
    snippet_fields: Vec<String>,
    distance: u8,
    transposition_cost_one: bool,
    max_snippet_chars: usize,
    format: SnippetFormat,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Validate field exists
    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    // Validate field is text type
    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::Str(_)) {
        return Err(format!(
            "Field '{}' must be a text field. Fuzzy search only works on text fields.",
            field_name
        ));
    }

    // Validate distance
    if distance > 2 {
        return Err("Distance must be between 0 and 2".to_string());
    }

    // Create Tantivy fuzzy query
    let tantivy_term = Term::from_field_text(field, &term);
    let fuzzy_query = FuzzyTermQuery::new(tantivy_term, distance, transposition_cost_one);

    // Execute search
    let top_docs = searcher
        .search(&fuzzy_query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    // FuzzyTermQuery reports no query terms, so a SnippetGenerator built from it never
    // highlights anything. Highlight the concrete index terms the automaton matched instead.
    let highlight_query =
        BooleanQuery::new_multiterms_query(expand_fuzzy_terms(searcher, &fuzzy_query, field)?);

    // Create snippet generators for requested fields
    let mut snippet_generators: HashMap<String, SnippetGenerator> = HashMap::new();
    for snippet_field_name in &snippet_fields {
        let snippet_field = schema
            .get_field(snippet_field_name)
            .map_err(|_| format!("Snippet field '{}' not found in schema", snippet_field_name))?;

        let mut generator = SnippetGenerator::create(searcher, &highlight_query, snippet_field)
            .map_err(|e| format!("Failed to create snippet generator: {}", e))?;

        generator.set_max_num_chars(max_snippet_chars);

        snippet_generators.insert(snippet_field_name.clone(), generator);
    }

    // Generate results with snippets
    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map_with_snippets(
            env,
            &schema,
            &doc,
            score,
            &snippet_generators,
            format,
        );
        hits.push(hit_map);
    }

    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Returns every term in `field` (across all segments) accepted by the fuzzy query's automaton.
fn expand_fuzzy_terms(
    searcher: &Searcher,
    query: &FuzzyTermQuery,
    field: tantivy::schema::Field,
) -> Result<Vec<Term>, String> {
    let mut texts = std::collections::BTreeSet::new();

    for segment_reader in searcher.segment_readers() {
        let inverted_index = segment_reader
            .inverted_index(field)
            .map_err(|e| format!("Failed to read inverted index: {}", e))?;
        let automaton = query
            .automaton()
            .map_err(|e| format!("Failed to build fuzzy automaton: {}", e))?;
        let mut stream = inverted_index
            .terms()
            .search(automaton)
            .into_stream()
            .map_err(|e| format!("Failed to stream terms: {}", e))?;

        while stream.advance() {
            if let Ok(text) = std::str::from_utf8(stream.key()) {
                texts.insert(text.to_string());
            }
        }
    }

    Ok(texts
        .iter()
        .map(|text| Term::from_field_text(field, text))
        .collect())
}

/// Helper function to execute a query and return results
fn execute_query<'a>(
    env: rustler::Env<'a>,
    searcher: &Searcher,
    schema: &tantivy::schema::Schema,
    query: &dyn Query,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let top_docs = searcher
        .search(query, &TopDocs::with_limit(limit).order_by_score())
        .map_err(|e| format!("Search failed: {}", e))?;

    let total_hits = top_docs.len();
    let mut hits = Vec::new();

    for (score, doc_address) in top_docs {
        let doc: TantivyDocument = searcher
            .doc(doc_address)
            .map_err(|e| format!("Failed to retrieve document: {}", e))?;

        let hit_map = document_to_hit_map(env, schema, &doc, score);
        hits.push(hit_map);
    }

    use rustler::types::map;
    use rustler::Encoder;

    let result_map = map::map_new(env)
        .map_put("total_hits".encode(env), total_hits.encode(env))
        .ok()
        .unwrap()
        .map_put("hits".encode(env), hits.encode(env))
        .ok()
        .unwrap();

    Ok(result_map)
}

/// Converts a Tantivy document to an Elixir hit map with score
fn document_to_hit_map<'a>(
    env: rustler::Env<'a>,
    schema: &tantivy::schema::Schema,
    doc: &TantivyDocument,
    score: f32,
) -> rustler::Term<'a> {
    use rustler::types::map;
    use rustler::Encoder;

    // Create the document map
    let mut doc_fields: HashMap<String, rustler::Term> = HashMap::new();

    for field in schema.fields() {
        let field_name = field.1.name().to_string();
        let values: Vec<_> = doc.get_all(field.0).collect();

        // Take the first value (for now, we don't support multi-valued fields)
        if let Some(value) = values.first() {
            // Convert CompactDocValue to OwnedValue
            let owned_value: tantivy::schema::OwnedValue = (*value).into();
            match owned_value {
                tantivy::schema::OwnedValue::Str(s) => {
                    doc_fields.insert(field_name, s.as_str().encode(env));
                }
                tantivy::schema::OwnedValue::U64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::I64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::F64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::Bool(b) => {
                    doc_fields.insert(field_name, b.encode(env));
                }
                tantivy::schema::OwnedValue::Bytes(ref b) => {
                    let mut binary = rustler::NewBinary::new(env, b.len());
                    binary.as_mut_slice().copy_from_slice(b);
                    let bin: rustler::Binary = binary.into();
                    doc_fields.insert(field_name, bin.encode(env));
                }
                _ => {}
            }
        }
    }

    // Convert HashMap to Elixir map
    let doc_map = doc_fields.encode(env);

    // Create the hit map with score and doc
    map::map_new(env)
        .map_put("score".encode(env), score.encode(env))
        .ok()
        .unwrap()
        .map_put("doc".encode(env), doc_map)
        .ok()
        .unwrap()
}

/// Converts a Tantivy document to an Elixir hit map with snippets
fn document_to_hit_map_with_snippets<'a>(
    env: rustler::Env<'a>,
    schema: &tantivy::schema::Schema,
    doc: &TantivyDocument,
    score: f32,
    snippet_generators: &HashMap<String, SnippetGenerator>,
    format: SnippetFormat,
) -> rustler::Term<'a> {
    use rustler::types::map;
    use rustler::Encoder;

    // Create the document map
    let mut doc_fields: HashMap<String, rustler::Term> = HashMap::new();

    for field in schema.fields() {
        let field_name = field.1.name().to_string();
        let values: Vec<_> = doc.get_all(field.0).collect();

        // Take the first value (for now, we don't support multi-valued fields)
        if let Some(value) = values.first() {
            // Convert CompactDocValue to OwnedValue
            let owned_value: tantivy::schema::OwnedValue = (*value).into();
            match owned_value {
                tantivy::schema::OwnedValue::Str(s) => {
                    doc_fields.insert(field_name, s.as_str().encode(env));
                }
                tantivy::schema::OwnedValue::U64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::I64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::F64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::Bool(b) => {
                    doc_fields.insert(field_name, b.encode(env));
                }
                tantivy::schema::OwnedValue::Bytes(ref b) => {
                    let mut binary = rustler::NewBinary::new(env, b.len());
                    binary.as_mut_slice().copy_from_slice(b);
                    let bin: rustler::Binary = binary.into();
                    doc_fields.insert(field_name, bin.encode(env));
                }
                _ => {} // Skip unsupported types
            }
        }
    }

    // Convert HashMap to Elixir map
    let doc_map = doc_fields.encode(env);

    // Generate snippets for requested fields
    let mut snippets_map: HashMap<String, rustler::Term> = HashMap::new();

    for (field_name, generator) in snippet_generators {
        let snippet_term = match format {
            SnippetFormat::Html => generator.snippet_from_doc(doc).to_html().encode(env),
            SnippetFormat::Ranges => {
                // Offsets must index into the value returned in "doc", which is the field's
                // first value; `snippet_from_doc` would join and trim all values instead.
                let text = schema
                    .get_field(field_name)
                    .ok()
                    .and_then(|field| doc.get_first(field))
                    .and_then(|value| match OwnedValue::from(value) {
                        OwnedValue::Str(s) => Some(s),
                        _ => None,
                    })
                    .unwrap_or_default();
                snippet_ranges_term(env, &generator.snippet(&text))
            }
        };
        snippets_map.insert(field_name.clone(), snippet_term);
    }

    let snippets_elixir_map = snippets_map.encode(env);

    // Create the hit map with score, doc, and snippets
    map::map_new(env)
        .map_put("score".encode(env), score.encode(env))
        .ok()
        .unwrap()
        .map_put("doc".encode(env), doc_map)
        .ok()
        .unwrap()
        .map_put("snippets".encode(env), snippets_elixir_map)
        .ok()
        .unwrap()
}

/// Encodes a snippet as `%{"fragment", "fragment_range", "highlighted"}`.
///
/// `fragment_range` is the byte range of the fragment in the field value; each `highlighted`
/// range is a byte range relative to the fragment.
fn snippet_ranges_term<'a>(env: rustler::Env<'a>, snippet: &Snippet) -> rustler::Term<'a> {
    use rustler::types::map;
    use rustler::Encoder;

    let range = snippet.fragment_range();
    let highlighted: Vec<(usize, usize)> = snippet
        .highlighted()
        .iter()
        .map(|r| (r.start, r.end))
        .collect();

    map::map_new(env)
        .map_put("fragment".encode(env), snippet.fragment().encode(env))
        .ok()
        .unwrap()
        .map_put(
            "fragment_range".encode(env),
            (range.start, range.end).encode(env),
        )
        .ok()
        .unwrap()
        .map_put("highlighted".encode(env), highlighted.encode(env))
        .ok()
        .unwrap()
}

/// Counts documents matching a query without retrieving them
pub fn searcher_count(
    searcher_res: ResourceArc<SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
) -> Result<u64, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let mut fields = Vec::new();
    for field_name in &default_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Field '{}' not found in schema", field_name))?;
        fields.push(field);
    }

    if fields.is_empty() {
        return Err("At least one default field must be provided".to_string());
    }

    let query_parser = QueryParser::for_index(searcher.index(), fields);
    let query = query_parser
        .parse_query(&query_string)
        .map_err(|e| format!("Failed to parse query '{}': {}", query_string, e))?;

    let count = searcher
        .search(&*query, &Count)
        .map_err(|e| format!("Count failed: {}", e))?;

    Ok(count as u64)
}

/// Performs a regex query on a specific field
pub fn searcher_search_regex<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    pattern: String,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    let field_entry = schema.get_field_entry(field);
    if !matches!(field_entry.field_type(), FieldType::Str(_)) {
        return Err(format!(
            "Field '{}' is not a text field. Regex search only works on text fields.",
            field_name
        ));
    }

    let regex_query = RegexQuery::from_pattern(&pattern, field)
        .map_err(|e| format!("Invalid regex pattern '{}': {}", pattern, e))?;

    execute_query(env, searcher, &schema, &regex_query, limit)
}

/// Performs a phrase query where every phrase position is a regex over indexed terms.
///
/// `patterns[i]` must match the term at position `i` of the phrase (with `slop` allowing gaps).
/// Tantivy asserts at least two patterns, so that is checked here before construction.
pub fn searcher_search_regex_phrase<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    field_name: String,
    patterns: Vec<String>,
    slop: u32,
    max_expansions: u32,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    if patterns.len() < 2 {
        return Err("Regex phrase query requires at least two patterns".to_string());
    }

    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    let field = schema
        .get_field(&field_name)
        .map_err(|_| format!("Field '{}' not found in schema", field_name))?;

    let has_positions = match schema.get_field_entry(field).field_type() {
        FieldType::Str(options) => options
            .get_indexing_options()
            .is_some_and(|indexing| indexing.index_option().has_positions()),
        _ => {
            return Err(format!(
                "Field '{}' is not a text field. Regex phrase search only works on text fields.",
                field_name
            ))
        }
    };

    if !has_positions {
        return Err(format!(
            "Field '{}' is not indexed with positions. Regex phrase search requires an indexed text field.",
            field_name
        ));
    }

    let terms: Vec<(usize, String)> = patterns.into_iter().enumerate().collect();
    let mut query = RegexPhraseQuery::new_with_offset_and_slop(field, terms, slop);
    query.set_max_expansions(max_expansions);

    execute_query(env, searcher, &schema, &query, limit)
}

/// Performs a MoreLikeThis query to find similar documents
pub fn searcher_search_more_like_this<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    document_fields: HashMap<String, String>,
    min_doc_freq: u64,
    min_term_freq: usize,
    max_doc_freq: u64,
    min_word_length: usize,
    max_word_length: usize,
    max_query_terms: usize,
    boost_factor: f32,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    if document_fields.is_empty() {
        return Err("Document fields map cannot be empty".to_string());
    }

    // Convert field name/value pairs to (Field, Vec<OwnedValue>)
    let mut doc_fields_vec: Vec<(tantivy::schema::Field, Vec<OwnedValue>)> = Vec::new();
    for (field_name, text_value) in &document_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Field '{}' not found in schema", field_name))?;
        doc_fields_vec.push((field, vec![OwnedValue::Str(text_value.clone())]));
    }

    // Build the MoreLikeThis query
    let mut builder = MoreLikeThisQuery::builder()
        .with_min_doc_frequency(min_doc_freq)
        .with_min_term_frequency(min_term_freq)
        .with_max_query_terms(max_query_terms)
        .with_boost_factor(boost_factor);

    if max_doc_freq < u64::MAX {
        builder = builder.with_max_doc_frequency(max_doc_freq);
    }

    if min_word_length > 0 {
        builder = builder.with_min_word_length(min_word_length);
    }

    if max_word_length > 0 {
        builder = builder.with_max_word_length(max_word_length);
    }

    let query = builder.with_document_fields(doc_fields_vec);

    execute_query(env, searcher, &schema, &query, limit)
}

/// Performs a search sorted by a fast field value instead of relevance score
pub fn searcher_search_query_sorted<'a>(
    env: rustler::Env<'a>,
    searcher_res: ResourceArc<SearcherResource>,
    query_string: String,
    default_fields: Vec<String>,
    sort_field: String,
    reverse: bool,
    limit: usize,
) -> Result<rustler::Term<'a>, String> {
    let searcher = &searcher_res.searcher;
    let schema = searcher.index().schema();

    // Parse the query
    let mut fields = Vec::new();
    for field_name in &default_fields {
        let field = schema
            .get_field(field_name)
            .map_err(|_| format!("Field '{}' not found in schema", field_name))?;
        fields.push(field);
    }

    if fields.is_empty() {
        return Err("At least one default field must be provided".to_string());
    }

    let query_parser = QueryParser::for_index(searcher.index(), fields);
    let query = query_parser
        .parse_query(&query_string)
        .map_err(|e| format!("Failed to parse query '{}': {}", query_string, e))?;

    // Resolve sort field
    let sort_field_ref = schema
        .get_field(&sort_field)
        .map_err(|_| format!("Sort field '{}' not found in schema", sort_field))?;

    let field_entry = schema.get_field_entry(sort_field_ref);
    let order = if reverse { Order::Desc } else { Order::Asc };

    use rustler::types::map;
    use rustler::Encoder;

    // Dispatch based on field type
    match field_entry.field_type() {
        FieldType::U64(_) => {
            let collector =
                TopDocs::with_limit(limit).order_by_fast_field::<u64>(&sort_field, order);
            let top_docs = searcher
                .search(&*query, &collector)
                .map_err(|e| format!("Search failed: {}", e))?;

            let total_hits = top_docs.len();
            let mut hits = Vec::new();

            for (sort_value, doc_address) in top_docs {
                let doc: TantivyDocument = searcher
                    .doc(doc_address)
                    .map_err(|e| format!("Failed to retrieve document: {}", e))?;

                let mut doc_fields: HashMap<String, rustler::Term> = HashMap::new();
                build_doc_fields(env, &schema, &doc, &mut doc_fields);
                let doc_map = doc_fields.encode(env);

                let hit = map::map_new(env)
                    .map_put("sort_value".encode(env), sort_value.encode(env))
                    .ok()
                    .unwrap()
                    .map_put("doc".encode(env), doc_map)
                    .ok()
                    .unwrap();
                hits.push(hit);
            }

            let result = map::map_new(env)
                .map_put("total_hits".encode(env), total_hits.encode(env))
                .ok()
                .unwrap()
                .map_put("hits".encode(env), hits.encode(env))
                .ok()
                .unwrap();
            Ok(result)
        }
        // Tie-breaker fields are i64 fast fields whose values Tantivy assigns.
        FieldType::I64(_) | FieldType::TieBreaker => {
            let collector =
                TopDocs::with_limit(limit).order_by_fast_field::<i64>(&sort_field, order);
            let top_docs = searcher
                .search(&*query, &collector)
                .map_err(|e| format!("Search failed: {}", e))?;

            let total_hits = top_docs.len();
            let mut hits = Vec::new();

            for (sort_value, doc_address) in top_docs {
                let doc: TantivyDocument = searcher
                    .doc(doc_address)
                    .map_err(|e| format!("Failed to retrieve document: {}", e))?;

                let mut doc_fields: HashMap<String, rustler::Term> = HashMap::new();
                build_doc_fields(env, &schema, &doc, &mut doc_fields);
                let doc_map = doc_fields.encode(env);

                let hit = map::map_new(env)
                    .map_put("sort_value".encode(env), sort_value.encode(env))
                    .ok()
                    .unwrap()
                    .map_put("doc".encode(env), doc_map)
                    .ok()
                    .unwrap();
                hits.push(hit);
            }

            let result = map::map_new(env)
                .map_put("total_hits".encode(env), total_hits.encode(env))
                .ok()
                .unwrap()
                .map_put("hits".encode(env), hits.encode(env))
                .ok()
                .unwrap();
            Ok(result)
        }
        FieldType::F64(_) => {
            let collector =
                TopDocs::with_limit(limit).order_by_fast_field::<f64>(&sort_field, order);
            let top_docs = searcher
                .search(&*query, &collector)
                .map_err(|e| format!("Search failed: {}", e))?;

            let total_hits = top_docs.len();
            let mut hits = Vec::new();

            for (sort_value, doc_address) in top_docs {
                let doc: TantivyDocument = searcher
                    .doc(doc_address)
                    .map_err(|e| format!("Failed to retrieve document: {}", e))?;

                let mut doc_fields: HashMap<String, rustler::Term> = HashMap::new();
                build_doc_fields(env, &schema, &doc, &mut doc_fields);
                let doc_map = doc_fields.encode(env);

                let hit = map::map_new(env)
                    .map_put("sort_value".encode(env), sort_value.encode(env))
                    .ok()
                    .unwrap()
                    .map_put("doc".encode(env), doc_map)
                    .ok()
                    .unwrap();
                hits.push(hit);
            }

            let result = map::map_new(env)
                .map_put("total_hits".encode(env), total_hits.encode(env))
                .ok()
                .unwrap()
                .map_put("hits".encode(env), hits.encode(env))
                .ok()
                .unwrap();
            Ok(result)
        }
        _ => Err(format!(
            "Sort field '{}' must be a numeric or tie-breaker field (u64, i64, f64, tie_breaker)",
            sort_field
        )),
    }
}

/// Helper to extract document fields into a HashMap for Elixir encoding
fn build_doc_fields<'a>(
    env: rustler::Env<'a>,
    schema: &tantivy::schema::Schema,
    doc: &TantivyDocument,
    doc_fields: &mut HashMap<String, rustler::Term<'a>>,
) {
    use rustler::Encoder;

    for field in schema.fields() {
        let field_name = field.1.name().to_string();
        let values: Vec<_> = doc.get_all(field.0).collect();

        if let Some(value) = values.first() {
            let owned_value: tantivy::schema::OwnedValue = (*value).into();
            match owned_value {
                tantivy::schema::OwnedValue::Str(s) => {
                    doc_fields.insert(field_name, s.as_str().encode(env));
                }
                tantivy::schema::OwnedValue::U64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::I64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::F64(n) => {
                    doc_fields.insert(field_name, n.encode(env));
                }
                tantivy::schema::OwnedValue::Bool(b) => {
                    doc_fields.insert(field_name, b.encode(env));
                }
                tantivy::schema::OwnedValue::Bytes(ref b) => {
                    let mut binary = rustler::NewBinary::new(env, b.len());
                    binary.as_mut_slice().copy_from_slice(b);
                    let bin: rustler::Binary = binary.into();
                    doc_fields.insert(field_name, bin.encode(env));
                }
                _ => {}
            }
        }
    }
}
