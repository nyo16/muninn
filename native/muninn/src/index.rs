use rustler::ResourceArc;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex};
use tantivy::{Index, IndexSettings, IndexSortByField, IndexWriter, Order, TantivyDocument};

use crate::schema::{build_schema, SchemaDef};

/// Resource wrapper for Tantivy Index
/// We use Arc<Mutex<>> to ensure thread safety and RefUnwindSafe
/// The writer is lazily created and kept alive for the lifetime of the index
pub struct IndexResource {
    pub index: Arc<Mutex<Index>>,
    pub writer: Arc<Mutex<Option<IndexWriter<TantivyDocument>>>>,
}

#[rustler::resource_impl]
impl rustler::Resource for IndexResource {}

/// Creates a new index at the specified path with the given schema.
///
/// `sort_by` is an optional `(field, "asc" | "desc")` pair: documents are then stored in that
/// fast field's order within every segment (and re-sorted on merge). The setting is persisted in
/// `meta.json`, so `open_index` restores it.
pub fn create_index(
    path: String,
    schema_def: SchemaDef,
    sort_by: Option<(String, String)>,
) -> Result<ResourceArc<IndexResource>, String> {
    // Build the schema first
    let schema = build_schema(schema_def)?;

    let sort_by_field = match sort_by {
        None => None,
        Some((field, order)) => {
            let order = match order.as_str() {
                "asc" => Order::Asc,
                "desc" => Order::Desc,
                other => {
                    return Err(format!(
                        "Invalid sort order '{}': expected asc or desc",
                        other
                    ))
                }
            };
            Some(IndexSortByField { field, order })
        }
    };

    // Create the directory if it doesn't exist
    let index_path = Path::new(&path);
    fs::create_dir_all(index_path)
        .map_err(|e| format!("Failed to create index directory: {}", e))?;

    // Create index
    let index = Index::builder()
        .schema(schema)
        .settings(IndexSettings {
            sort_by_field,
            ..Default::default()
        })
        .create_in_dir(index_path)
        .map_err(|e| format!("Failed to create index: {}", e))?;

    Ok(ResourceArc::new(IndexResource {
        index: Arc::new(Mutex::new(index)),
        writer: Arc::new(Mutex::new(None)),
    }))
}

/// Opens an existing index at the specified path
pub fn open_index(path: String) -> Result<ResourceArc<IndexResource>, String> {
    let index_path = Path::new(&path);

    let index =
        Index::open_in_dir(index_path).map_err(|e| format!("Failed to open index: {}", e))?;

    Ok(ResourceArc::new(IndexResource {
        index: Arc::new(Mutex::new(index)),
        writer: Arc::new(Mutex::new(None)),
    }))
}
