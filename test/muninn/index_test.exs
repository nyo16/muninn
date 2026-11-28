defmodule Muninn.IndexTest do
  use Muninn.IndexCase, async: true

  alias Muninn.{Index, Schema}

  describe "create/2" do
    test "creates a new index with valid schema", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)
        |> Schema.add_text_field("body", stored: true)

      assert {:ok, index} = Index.create(tmp_dir, schema)
      assert is_reference(index)

      # Verify index directory was created
      assert File.exists?(tmp_dir)
      assert File.dir?(tmp_dir)
    end

    test "returns error for invalid schema", %{tmp_dir: tmp_dir} do
      schema = Schema.new()

      assert {:error, :no_fields} = Index.create(tmp_dir, schema)
    end

    test "returns error for duplicate field names", %{tmp_dir: tmp_dir} do
      schema =
        Schema.new()
        |> Schema.add_text_field("title")
        |> Schema.add_text_field("title")

      assert {:error, :duplicate_field_names} = Index.create(tmp_dir, schema)
    end
  end

  describe "open/1" do
    test "opens an existing index", %{tmp_dir: tmp_dir} do
      # First create an index
      schema =
        Schema.new()
        |> Schema.add_text_field("title", stored: true)

      {:ok, _index} = Index.create(tmp_dir, schema)

      # Now open it
      assert {:ok, index} = Index.open(tmp_dir)
      assert is_reference(index)
    end

    test "returns error for non-existent index", %{tmp_dir: tmp_dir} do
      assert {:error, _reason} = Index.open(Path.join(tmp_dir, "nonexistent_index"))
    end
  end
end
