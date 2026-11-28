defmodule Muninn.Index do
  @moduledoc """
  Index management for Muninn search engine.

  An index is a searchable collection of documents. Before creating an index,
  you must define a schema that describes the structure of your documents.

  ## Example

      # Create a schema
      schema = Muninn.Schema.new()
        |> Muninn.Schema.add_text_field("title", stored: true)
        |> Muninn.Schema.add_text_field("body", stored: true)

      # Create an index
      {:ok, index} = Muninn.Index.create("/tmp/my_index", schema)

  """

  alias Muninn.{Native, Schema}
  alias Muninn.Schema.Field

  @type t :: reference()

  @sortable_types [:u64, :i64, :f64, :text, :bytes]

  @doc """
  Creates a new index at the specified path with the given schema.

  The index directory will be created if it doesn't exist. If the directory
  already contains an index, an error will be returned.

  ## Parameters

    * `path` - The directory path where the index will be stored
    * `schema` - A `Muninn.Schema` defining the index structure
    * `opts` - Keyword list of options:
      - `:sort_by` - `{field, :asc | :desc}`. Stores documents in this field's
        order **within each segment**: results with equal scores (e.g. `"*"`
        queries) come back in that order segment by segment. A commit can
        produce several segments (one per indexing thread), so this is not a
        global order; use `Muninn.Searcher.search_query_sorted/5` for that.
        The field must be a `fast: true` field of type `:u64`, `:i64`, `:f64`,
        `:text`, or `:bytes` (not `:bool`, not a tie-breaker field). The
        setting is fixed at creation and persisted, so `open/1` restores it.
        Merges re-sort documents, which makes merging large indexes more
        expensive.

  ## Returns

    * `{:ok, index}` - Successfully created index
    * `{:error, reason}` - Failed to create index

  ## Examples

      schema = Muninn.Schema.new()
        |> Muninn.Schema.add_text_field("title", stored: true)
        |> Muninn.Schema.add_i64_field("published_at", stored: true, fast: true)

      {:ok, index} = Muninn.Index.create("/tmp/my_index", schema)

      # Newest documents first within each segment
      {:ok, index} = Muninn.Index.create("/tmp/sorted", schema, sort_by: {"published_at", :desc})

  """
  @spec create(String.t(), Schema.t(), keyword()) :: {:ok, t()} | {:error, atom() | String.t()}
  def create(path, %Schema{} = schema, opts \\ []) do
    with :ok <- Schema.validate(schema),
         {:ok, sort_by} <- validate_sort_by(schema, Keyword.get(opts, :sort_by)) do
      # Convert schema to list of tuples {name, type, stored, indexed, fast, tokenizer}
      fields =
        Enum.map(schema.fields, fn field ->
          {field.name, Atom.to_string(field.type), field.stored, field.indexed, field.fast,
           field.tokenizer || "default"}
        end)

      Native.index_create(path, fields, sort_by)
    end
  end

  defp validate_sort_by(_schema, nil), do: {:ok, nil}

  defp validate_sort_by(%Schema{fields: fields}, {name, order})
       when is_binary(name) and order in [:asc, :desc] do
    case Enum.find(fields, &(&1.name == name)) do
      nil ->
        {:error, "sort_by field '#{name}' not found in schema"}

      %Field{type: type} when type not in @sortable_types ->
        {:error,
         "sort_by field '#{name}' has type #{type}; index sorting supports u64, i64, f64, text, bytes"}

      %Field{fast: false} ->
        {:error, "sort_by field '#{name}' must be a fast field (fast: true)"}

      %Field{} ->
        {:ok, {name, Atom.to_string(order)}}
    end
  end

  defp validate_sort_by(_schema, other) do
    {:error, "invalid :sort_by #{inspect(other)}; expected {field_name, :asc | :desc}"}
  end

  @doc """
  Opens an existing index at the specified path.

  ## Parameters

    * `path` - The directory path where the index is stored

  ## Returns

    * `{:ok, index}` - Successfully opened index
    * `{:error, reason}` - Failed to open index

  ## Examples

      {:ok, index} = Muninn.Index.open("/tmp/my_index")

  """
  @spec open(String.t()) :: {:ok, t()} | {:error, atom()}
  def open(path) do
    Native.index_open(path)
  end
end
