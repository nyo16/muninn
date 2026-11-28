defmodule Muninn.IndexCase do
  @moduledoc """
  Case template for tests that create on-disk indexes.

  Every test gets an ExUnit-managed `tmp_dir` (under the project-root `tmp/`),
  wiped before the test runs. Cleanup therefore never races with NIF
  resources still holding files open.
  """

  use ExUnit.CaseTemplate

  alias Muninn.{Index, IndexReader, IndexWriter, Schema, Searcher}

  using do
    quote do
      @moduletag :tmp_dir

      import Muninn.IndexCase
    end
  end

  @doc """
  Creates an index in `path`, adds `docs`, commits, and returns `{index, searcher}`.
  """
  @spec build_searcher(Path.t(), Schema.t(), [map()]) :: {Index.t(), Searcher.t()}
  def build_searcher(path, %Schema{} = schema, docs) when is_list(docs) do
    {:ok, index} = Index.create(path, schema)
    :ok = IndexWriter.add_documents(index, docs)
    :ok = IndexWriter.commit(index)
    {:ok, reader} = IndexReader.new(index)
    {:ok, searcher} = Searcher.new(reader)
    {index, searcher}
  end

  @doc """
  Product catalogue schema shared by aggregation and sort tests.

  `title` is the full-text field; every other field is a fast field.
  """
  @spec product_schema() :: Schema.t()
  def product_schema do
    Schema.new()
    |> Schema.add_text_field("title", stored: true)
    |> Schema.add_text_field("category", stored: true, fast: true, tokenizer: "raw")
    |> Schema.add_text_field("status", stored: true, fast: true, tokenizer: "raw")
    |> Schema.add_f64_field("price", stored: true, fast: true)
    |> Schema.add_u64_field("qty", stored: true, fast: true)
    |> Schema.add_i64_field("delta", stored: true, fast: true)
  end

  @doc "Documents matching `product_schema/0`."
  @spec products() :: [map()]
  def products do
    [
      %{
        "title" => "Laptop Pro",
        "category" => "electronics",
        "status" => "active",
        "price" => 1200.0,
        "qty" => 5,
        "delta" => -3
      },
      %{
        "title" => "Laptop Air",
        "category" => "electronics",
        "status" => "inactive",
        "price" => 900.0,
        "qty" => 0,
        "delta" => 2
      },
      %{
        "title" => "Desk Lamp",
        "category" => "home",
        "status" => "active",
        "price" => 40.0,
        "qty" => 20,
        "delta" => 7
      },
      %{
        "title" => "Office Chair",
        "category" => "home",
        "status" => "active",
        "price" => 250.0,
        "qty" => 8,
        "delta" => -1
      },
      %{
        "title" => "Novel",
        "category" => "books",
        "status" => "inactive",
        "price" => 15.0,
        "qty" => 100,
        "delta" => 0
      }
    ]
  end
end
