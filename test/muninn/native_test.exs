defmodule Muninn.NativeTest do
  use Muninn.IndexCase, async: true

  alias Muninn.Native

  describe "schema_build/1" do
    test "builds a schema from field list" do
      fields = [
        {"title", "text", true, true, false, "default"},
        {"body", "text", true, false, false, "default"}
      ]

      schema_resource = Native.schema_build(fields)
      assert is_reference(schema_resource)
    end

    test "builds empty schema" do
      fields = []

      schema_resource = Native.schema_build(fields)
      assert is_reference(schema_resource)
    end
  end

  describe "schema_num_fields/1" do
    test "returns number of fields in schema" do
      fields = [
        {"field1", "text", true, true, false, "default"},
        {"field2", "text", false, true, false, "default"}
      ]

      schema = Native.schema_build(fields)
      assert Native.schema_num_fields(schema) == 2
    end

    test "returns 0 for empty schema" do
      fields = []

      schema = Native.schema_build(fields)
      assert Native.schema_num_fields(schema) == 0
    end

    test "counts many fields correctly" do
      fields =
        for i <- 1..10 do
          {"field_#{i}", "text", true, true, false, "default"}
        end

      schema = Native.schema_build(fields)
      assert Native.schema_num_fields(schema) == 10
    end
  end

  describe "index_create/3" do
    test "creates index with schema", %{tmp_dir: tmp_dir} do
      path = tmp_dir

      fields = [{"title", "text", true, true, false, "default"}]

      assert {:ok, index} = Native.index_create(path, fields, nil)
      assert is_reference(index)
    end
  end

  describe "index_open/1" do
    test "opens existing index", %{tmp_dir: tmp_dir} do
      path = tmp_dir

      # Create first
      fields = [{"field", "text", true, true, false, "default"}]
      {:ok, _} = Native.index_create(path, fields, nil)

      # Then open
      assert {:ok, index} = Native.index_open(path)
      assert is_reference(index)
    end

    test "returns error for non-existent index", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "nonexistent")

      assert {:error, reason} = Native.index_open(path)
      assert is_binary(reason)
    end
  end
end
