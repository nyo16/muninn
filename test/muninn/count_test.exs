defmodule Muninn.CountTest do
  use Muninn.IndexCase, async: true

  alias Muninn.{Index, IndexReader, IndexWriter, Schema, Searcher}

  describe "count/3" do
    test "returns 0 on empty index", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)
      IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      {:ok, count} = Searcher.count(searcher, "anything", ["title"])
      assert count == 0
    end

    test "returns correct count for matching documents", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      IndexWriter.add_document(index, %{"title" => "Elixir Programming"})
      IndexWriter.add_document(index, %{"title" => "Elixir in Action"})
      IndexWriter.add_document(index, %{"title" => "Phoenix Framework"})
      IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      {:ok, count} = Searcher.count(searcher, "elixir", ["title"])
      assert count == 2
    end

    test "returns 0 for non-matching query", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      IndexWriter.add_document(index, %{"title" => "Elixir Programming"})
      IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      {:ok, count} = Searcher.count(searcher, "rust", ["title"])
      assert count == 0
    end

    test "works with boolean queries", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      IndexWriter.add_document(index, %{"title" => "Elixir and Phoenix"})
      IndexWriter.add_document(index, %{"title" => "Elixir Basics"})
      IndexWriter.add_document(index, %{"title" => "Phoenix Guide"})
      IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      {:ok, count} = Searcher.count(searcher, "elixir AND phoenix", ["title"])
      assert count == 1
    end
  end
end
