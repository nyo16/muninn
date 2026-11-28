# Changelog

All notable changes to this project will be documented in this file.

## [0.6.0] - 2026-11-28

### Added
- **Multi-terms aggregation**: `Bucket.multi_terms/2` groups by several fast fields (`key` is a list; per-field `missing:`; `:size`, `:segment_size`, `:min_doc_count`, `:order`, `:show_term_doc_count_error`)
- **Sum options**: `Metric.sum/2` with `:missing` and `:none_if_no_match` (`nil` instead of `0.0` when nothing matched)
- **Aggregation field validation**: `Searcher.aggregate/5` option `validate_fields: true` returns an error for unknown or non-fast fields instead of empty/`nil` results (default `false`)
- **Index sorting**: `Index.create/3` option `sort_by: {field, :asc | :desc}` stores documents in that fast field's order within each segment; persisted and restored by `Index.open/1`
- **Tie-breaker fields**: `Schema.add_tie_breaker_field/2`; sortable via `Searcher.search_query_sorted/5`
- **Structured snippets**: `format: :ranges` for `Searcher.search_with_snippets/5` and `Searcher.search_fuzzy_with_snippets/5` returns `fragment`, `fragment_range`, and `highlighted` byte offsets
- **Regex phrase queries**: `Searcher.search_regex_phrase/4` with `:slop`, `:max_expansions`, `:limit`
- Documented `field:*` exists queries (fast fields) for `Searcher.search_query/4` and `Searcher.count/3`

### Fixed
- `Bucket.filter/1` now takes a query string (`Bucket.filter("status:active")`). The documented map form never worked: Tantivy rejected it with `missing field 'type'`
- `Searcher.search_fuzzy_with_snippets/5` never highlighted anything (snippets were always `""`) and ignored `:max_snippet_chars`

### Removed
- `Muninn.hello/0` (`mix new` placeholder)

### Changed
- Updated Tantivy from 0.26.1 to 0.27.0 (crates.io)
  - Query parser: fixes for exponential parse time, panics on malformed input, `*^2` boosts
  - Aggregation fixes (multivalued double counting, cross-segment numeric term merging) and large speedups
  - Range queries with fractional bounds on integer fields no longer match truncated values
  - `en_stem` now uses `frostem` (replaces unmaintained `rust-stemmers`)
- Updated Rustler crate from 0.37 to 0.39 and Hex `rustler` to 0.38
  - Resources now registered via `#[rustler::resource_impl]`; removed deprecated `resource!` macro and `on_load` hook
- Updated `rustler_precompiled` from 0.8 to 0.10
- NIF arities changed (`index_create/3`, `searcher_aggregate/5`, snippet NIFs, new `searcher_search_regex_phrase/6`); precompiled artifacts and checksums must be regenerated for the release
- Test suite: shared `Muninn.IndexCase` (ExUnit `:tmp_dir`), aggregation contract tests, StreamData property tests, and a 90% coverage gate (`mix test --cover` in CI)
- CI split into setup/format/credo (`--strict`)/dialyzer/rust/test jobs with build caching; release workflow publishes from a draft release, generates and commits checksums, and publishes to Hex from the `hex` environment
- Updated `credo` to 1.7.19

## [0.5.5] - 2026-06-13

### Changed
- Updated Tantivy from 0.26.0 to 0.26.1 (crates.io)
  - Aggregation memory accounting fix: composite/parent-bucket collectors now measure only the active bucket instead of summing across all buckets
  - Minor aggregation performance improvements (inlining)
  - No public API changes

## [0.5.4] - 2026-04-11

### Changed
- Switched Tantivy dependency from git (commit 51f340f) to crates.io release 0.26.0
- Extended internal FieldDef tuple from 4 to 6 elements (added fast, tokenizer)

### Added
- **Bytes field type**: `Schema.add_bytes_field/3` for binary data storage and retrieval
- **Custom tokenizers**: Per-field tokenizer option for text fields (`default`, `raw`, `en_stem`, `whitespace`)
- **Fast fields**: `fast: true` option on numeric/bool/text fields for columnar storage
- **Count collector**: `Searcher.count/3` for lightweight document counting without retrieval
- **Regex queries**: `Searcher.search_regex/4` for programmatic regex pattern matching on text fields
- **MoreLikeThis queries**: `Searcher.search_more_like_this/3` for finding similar documents by term distribution
- **Sort by field value**: `Searcher.search_query_sorted/5` for sorting results by fast field instead of BM25 score
- **Aggregations**: Full aggregation framework with JSON pass-through NIF
  - `Searcher.aggregate/5` for executing aggregations over search results
  - `Muninn.Aggregation` builder DSL with `new/0`, `add/3`, `sub/3`
  - `Muninn.Aggregation.Bucket` — terms, range, histogram, filter bucket aggregations
  - `Muninn.Aggregation.Metric` — avg, sum, min, max, stats, count, cardinality, percentiles

### Tantivy 0.26.0 Highlights (since previous git pin)
- **Bugfixes**: Fixed phrase query prefixed with `*`, vint buffer overflow during index creation, integer overflow in `ExpUnrolledLinkedList` for large datasets, integer overflow in segment sorting and merge policy truncation, merging of intermediate aggregation results, deduplicate doc counts in term aggregation for multi-valued fields, lenient elastic range queries with trailing closing parentheses
- **Features**: Filter aggregation, composite aggregation, include/exclude filtering for term aggregations, regex support in query parser, TermQuery fallback for non-indexed fast fields, fast field support for Bytes values, natural-order-with-none-highest in TopDocs ordering, stemming behind feature flag
- **Performance**: High cardinality aggregation speed improvements, saturated posting list optimization, lazy scorers, union performance improvements, seek_danger for efficient intersections

## [0.5.3] - 2026-02-16

### Changed
- Updated Tantivy to latest main branch (commit 51f340f)
  - Replaced HyperLogLogPlus with Apache DataSketches HLL for improved cardinality estimation
  - Fixed intersection optimization bug in seek_into_the_danger_zone()
  - Fixed union performance regression
  - Aggregation collector refactoring (one per request instead of one per bucket)
  - Updated dependencies: lru 0.16.3, lz4_flex 0.12, hashbrown 0.16.1

## [0.5.2] - 2025-12-31

### Fixed
- Updated macOS runners for precompiled NIF builds (GitHub retired all macos-13 variants)
  - aarch64-apple-darwin (Apple Silicon): macos-14
  - x86_64-apple-darwin (Intel): macos-15-intel

## [0.5.1] - 2025-12-31

### Fixed
- Updated CI workflow to use Rust 1.92.0 (was 1.85.0)
- Updated release workflow to explicitly use Rust 1.92.0 for precompiled binaries

## [0.5.0] - 2025-12-31

### Changed
- Upgraded to Tantivy 0.26.0 from git main branch (commit b11605f)
- Updated Rust requirement to 1.92+ (rustler 0.37.2 requires Rust 1.91+)
- Updated rustler to 0.37.2
- Updated all Rust dependencies to latest compatible versions
- Fixed TopDocs API usage for Tantivy 0.26.0 compatibility (added `.order_by_score()`)

## [0.4.0] - 2025-11-27

### Added
- Precompiled NIF binaries for all major platforms
- RustlerPrecompiled support for faster installation
- CI/CD workflows for automated releases
- Range query support (u64, i64, f64) with QueryParser syntax
- Fuzzy search with Levenshtein distance for typo tolerance
- Fuzzy prefix search for autocomplete with typo tolerance
- Highlighted snippets for fuzzy search results

### Changed
- Upgraded to Tantivy 0.25 (requires Rust 1.85+)
- License updated to Apache 2.0

## [0.3.0] - 2025-11-15

### Added
- Range queries with flexible boundary control
- QueryParser range syntax: `field:[low TO high]`
- Open-ended ranges with wildcards: `field:[1000 TO *]`

## [0.2.0] - 2025-11-10

### Added
- Advanced query parser with boolean operators (AND, OR)
- Phrase queries with exact matching
- Field-specific search syntax
- Highlighted snippets for search results
- Prefix search for autocomplete functionality

## [0.1.0] - 2025-11-01

### Added
- Initial release
- Schema definition with text, u64, i64, f64, bool field types
- Index creation and management
- Document indexing with batch operations
- Basic term search
- Transaction support (commit/rollback)
