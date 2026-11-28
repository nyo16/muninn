defmodule Muninn do
  @moduledoc """
  Full-text search for Elixir, powered by [Tantivy](https://github.com/quickwit-oss/tantivy).

  The public API is split across:

    * `Muninn.Schema` - field definitions
    * `Muninn.Index` - creating and opening on-disk indexes
    * `Muninn.IndexWriter` - adding, deleting, and committing documents
    * `Muninn.IndexReader` / `Muninn.Searcher` - querying
    * `Muninn.Aggregation` - analytics over matching documents
  """
end
