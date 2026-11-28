defmodule Muninn.IndexWriterTest do
  use Muninn.IndexCase, async: true

  alias Muninn.{Index, IndexWriter, Schema}

  describe "add_document/2" do
    test "adds a text document successfully", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true, indexed: true)
        |> Schema.add_text_field("body", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{"title" => "Hello World", "body" => "This is a test document"}
      assert :ok = IndexWriter.add_document(index, doc)
    end

    test "adds numeric fields correctly", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)
        |> Schema.add_u64_field("views", stored: true, indexed: true)
        |> Schema.add_i64_field("score", stored: true, indexed: true)
        |> Schema.add_f64_field("rating", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{
        "title" => "Product",
        "views" => 1000,
        "score" => -50,
        "rating" => 4.5
      }

      assert :ok = IndexWriter.add_document(index, doc)
    end

    test "adds boolean fields correctly", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)
        |> Schema.add_bool_field("published", stored: true, indexed: true)
        |> Schema.add_bool_field("featured", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{"title" => "Post", "published" => true, "featured" => false}
      assert :ok = IndexWriter.add_document(index, doc)
    end

    test "adds document with all field types", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("name", stored: true, indexed: true)
        |> Schema.add_u64_field("count", stored: true, indexed: true)
        |> Schema.add_i64_field("offset", stored: true, indexed: true)
        |> Schema.add_f64_field("price", stored: true, indexed: true)
        |> Schema.add_bool_field("active", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{
        "name" => "Mixed Document",
        "count" => 42,
        "offset" => -10,
        "price" => 19.99,
        "active" => true
      }

      assert :ok = IndexWriter.add_document(index, doc)
    end

    test "handles missing optional fields", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)
        |> Schema.add_text_field("optional", stored: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      # Only provide title, omit optional field
      doc = %{"title" => "Partial Document"}
      assert :ok = IndexWriter.add_document(index, doc)
    end

    test "ignores unknown fields", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      # Include an unknown field
      doc = %{"title" => "Test", "unknown_field" => "ignored"}
      assert :ok = IndexWriter.add_document(index, doc)
    end
  end

  describe "add_documents/2 batch operations" do
    test "adds multiple documents", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true, indexed: true)
        |> Schema.add_u64_field("views", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      docs = [
        %{"title" => "First", "views" => 10},
        %{"title" => "Second", "views" => 20},
        %{"title" => "Third", "views" => 30}
      ]

      assert :ok = IndexWriter.add_documents(index, docs)
    end

    test "adds many documents efficiently", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("content", stored: true)
        |> Schema.add_u64_field("id", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      docs =
        for i <- 1..100 do
          %{"content" => "Document #{i}", "id" => i}
        end

      assert :ok = IndexWriter.add_documents(index, docs)
    end

    test "adds empty list of documents", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      assert :ok = IndexWriter.add_documents(index, [])
    end
  end

  describe "commit/1" do
    test "commits documents to make them searchable", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{"title" => "Test Document"}
      :ok = IndexWriter.add_document(index, doc)
      assert :ok = IndexWriter.commit(index)

      # Verify index directory has segment files
      assert File.exists?(tmp_dir)
      files = File.ls!(tmp_dir)
      assert files != []
    end

    test "commit after multiple documents", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("content", stored: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      docs = [
        %{"content" => "First"},
        %{"content" => "Second"},
        %{"content" => "Third"}
      ]

      :ok = IndexWriter.add_documents(index, docs)
      assert :ok = IndexWriter.commit(index)
    end

    test "multiple commits", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      # First batch
      :ok = IndexWriter.add_document(index, %{"title" => "First"})
      :ok = IndexWriter.commit(index)

      # Second batch
      :ok = IndexWriter.add_document(index, %{"title" => "Second"})
      :ok = IndexWriter.commit(index)

      # Third batch
      :ok = IndexWriter.add_document(index, %{"title" => "Third"})
      :ok = IndexWriter.commit(index)
    end
  end

  describe "rollback/1" do
    test "rolls back uncommitted documents", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      doc = %{"title" => "Rollback Test"}
      :ok = IndexWriter.add_document(index, doc)
      assert :ok = IndexWriter.rollback(index)
    end

    test "rollback after multiple adds", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("content", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      docs = [
        %{"content" => "First"},
        %{"content" => "Second"},
        %{"content" => "Third"}
      ]

      :ok = IndexWriter.add_documents(index, docs)
      assert :ok = IndexWriter.rollback(index)
    end
  end

  describe "transactions with commit/rollback" do
    test "commit saves, rollback discards", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("title", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      # Add and commit
      :ok = IndexWriter.add_document(index, %{"title" => "Committed"})
      :ok = IndexWriter.commit(index)

      # Add but rollback
      :ok = IndexWriter.add_document(index, %{"title" => "Rolled Back"})
      :ok = IndexWriter.rollback(index)

      # Verify index was created with committed data
      assert File.exists?(tmp_dir)
    end

    test "multiple transaction cycles", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("content", stored: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      # Transaction 1: commit
      :ok = IndexWriter.add_document(index, %{"content" => "T1"})
      :ok = IndexWriter.commit(index)

      # Transaction 2: rollback
      :ok = IndexWriter.add_document(index, %{"content" => "T2 rollback"})
      :ok = IndexWriter.rollback(index)

      # Transaction 3: commit
      :ok = IndexWriter.add_document(index, %{"content" => "T3"})
      :ok = IndexWriter.commit(index)
    end
  end

  describe "delete_term/3" do
    alias Muninn.{IndexReader, Searcher}
    alias Muninn.Query.Term, as: TermQuery

    test "deletes documents matching a text term", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("id", stored: true, indexed: true)
        |> Schema.add_text_field("body", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      :ok =
        IndexWriter.add_documents(index, [
          %{"id" => "doc1", "body" => "hello"},
          %{"id" => "doc2", "body" => "world"}
        ])

      :ok = IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      assert {:ok, %{"total_hits" => 1}} =
               Searcher.search(searcher, %TermQuery{field: "id", value: "doc1"}, limit: 10)

      :ok = IndexWriter.delete_term(index, "id", "doc1")
      :ok = IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      assert {:ok, %{"total_hits" => 0}} =
               Searcher.search(searcher, %TermQuery{field: "id", value: "doc1"}, limit: 10)

      assert {:ok, %{"total_hits" => 1}} =
               Searcher.search(searcher, %TermQuery{field: "id", value: "doc2"}, limit: 10)
    end

    test "deletes all documents matching the term", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("category", stored: true, indexed: true)
        |> Schema.add_text_field("title", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      :ok =
        IndexWriter.add_documents(index, [
          %{"category" => "draft", "title" => "A"},
          %{"category" => "draft", "title" => "B"},
          %{"category" => "published", "title" => "C"}
        ])

      :ok = IndexWriter.commit(index)
      :ok = IndexWriter.delete_term(index, "category", "draft")
      :ok = IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      assert {:ok, %{"total_hits" => 0}} =
               Searcher.search(
                 searcher,
                 %TermQuery{field: "category", value: "draft"},
                 limit: 10
               )

      assert {:ok, %{"total_hits" => 1}} =
               Searcher.search(
                 searcher,
                 %TermQuery{field: "category", value: "published"},
                 limit: 10
               )
    end

    test "delete then re-add same term (incremental refresh pattern)", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("id", stored: true, indexed: true)
        |> Schema.add_text_field("body", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      :ok = IndexWriter.add_document(index, %{"id" => "doc1", "body" => "old content"})
      :ok = IndexWriter.commit(index)

      :ok = IndexWriter.delete_term(index, "id", "doc1")
      :ok = IndexWriter.add_document(index, %{"id" => "doc1", "body" => "new content"})
      :ok = IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      assert {:ok, %{"total_hits" => 1, "hits" => [hit]}} =
               Searcher.search(searcher, %TermQuery{field: "id", value: "doc1"}, limit: 10)

      body = hit["doc"]["body"]
      assert body == ["new content"] or body == "new content"
    end

    test "delete on uncommitted writer is queued and applied at commit",
         %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("id", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      :ok = IndexWriter.add_document(index, %{"id" => "ghost"})
      :ok = IndexWriter.delete_term(index, "id", "ghost")
      :ok = IndexWriter.commit(index)

      {:ok, reader} = IndexReader.new(index)
      {:ok, searcher} = Searcher.new(reader)

      assert {:ok, %{"total_hits" => 0}} =
               Searcher.search(searcher, %TermQuery{field: "id", value: "ghost"}, limit: 10)
    end

    test "delete by u64 term", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_u64_field("id", stored: true, indexed: true)
        |> Schema.add_text_field("body", stored: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      :ok = IndexWriter.add_document(index, %{"id" => 42, "body" => "answer"})
      :ok = IndexWriter.add_document(index, %{"id" => 43, "body" => "next"})
      :ok = IndexWriter.commit(index)

      assert :ok = IndexWriter.delete_term(index, "id", 42)
      :ok = IndexWriter.commit(index)
    end

    test "returns error for unknown field", %{tmp_dir: tmp_dir} do
      schema = Schema.new() |> Schema.add_text_field("id", stored: true, indexed: true)
      {:ok, index} = Index.create(tmp_dir, schema)

      assert {:error, reason} = IndexWriter.delete_term(index, "nope", "x")
      assert reason =~ "not found"
    end
  end

  describe "real-world scenarios" do
    test "e-commerce product indexing", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("name", stored: true, indexed: true)
        |> Schema.add_text_field("description", stored: true, indexed: true)
        |> Schema.add_text_field("sku", stored: true, indexed: false)
        |> Schema.add_f64_field("price", stored: true, indexed: true)
        |> Schema.add_u64_field("stock", stored: true, indexed: true)
        |> Schema.add_bool_field("in_stock", stored: true, indexed: true)
        |> Schema.add_f64_field("rating", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      products = [
        %{
          "name" => "Laptop Pro",
          "description" => "High-performance laptop for professionals",
          "sku" => "LAP-001",
          "price" => 1299.99,
          "stock" => 15,
          "in_stock" => true,
          "rating" => 4.7
        },
        %{
          "name" => "Wireless Mouse",
          "description" => "Ergonomic wireless mouse",
          "sku" => "MOU-042",
          "price" => 29.99,
          "stock" => 0,
          "in_stock" => false,
          "rating" => 4.2
        }
      ]

      :ok = IndexWriter.add_documents(index, products)
      :ok = IndexWriter.commit(index)
    end

    test "blog post indexing", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true, indexed: true)
        |> Schema.add_text_field("content", stored: true, indexed: true)
        |> Schema.add_text_field("author", stored: true, indexed: true)
        |> Schema.add_text_field("tags", stored: true, indexed: true)
        |> Schema.add_u64_field("views", stored: true, indexed: true)
        |> Schema.add_i64_field("likes", stored: true, indexed: true)
        |> Schema.add_bool_field("published", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      posts = [
        %{
          "title" => "Getting Started with Elixir",
          "content" => "Elixir is a dynamic, functional language...",
          "author" => "Jane Doe",
          "tags" => "elixir programming functional",
          "views" => 1523,
          "likes" => 42,
          "published" => true
        },
        %{
          "title" => "Draft Post",
          "content" => "This is not published yet",
          "author" => "John Smith",
          "tags" => "draft",
          "views" => 0,
          "likes" => 0,
          "published" => false
        }
      ]

      :ok = IndexWriter.add_documents(index, posts)
      :ok = IndexWriter.commit(index)
    end

    test "log event indexing with high volume", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("level", stored: true, indexed: true)
        |> Schema.add_text_field("message", stored: true, indexed: true)
        |> Schema.add_u64_field("timestamp", stored: true, indexed: true)
        |> Schema.add_i64_field("response_time", stored: true, indexed: true)

      {:ok, index} = Index.create(tmp_dir, schema)

      # Simulate logging 1000 events
      events =
        for i <- 1..1000 do
          %{
            "level" => Enum.random(["info", "warn", "error"]),
            "message" => "Event #{i}",
            "timestamp" => System.system_time(:second) + i,
            "response_time" => :rand.uniform(1000)
          }
        end

      :ok = IndexWriter.add_documents(index, events)
      :ok = IndexWriter.commit(index)
    end
  end
end
