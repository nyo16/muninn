defmodule Muninn.ExistsQueryTest do
  use Muninn.IndexCase, async: true

  alias Muninn.Searcher

  # products() all carry status and qty; "Laptop Mini" has neither.
  setup %{tmp_dir: tmp_dir} do
    docs = [%{"title" => "Laptop Mini", "category" => "electronics"} | products()]
    {_index, searcher} = build_searcher(tmp_dir, product_schema(), docs)
    {:ok, searcher: searcher}
  end

  test "field:* on a fast text field counts documents with a value", %{searcher: s} do
    assert {:ok, 5} = Searcher.count(s, "status:*", ["title"])
    assert {:ok, 6} = Searcher.count(s, "category:*", ["title"])
  end

  test "field:* on a fast numeric field", %{searcher: s} do
    assert {:ok, %{"hits" => hits}} = Searcher.search_query(s, "qty:*", ["title"], limit: 10)
    assert length(hits) == 5
    refute Enum.any?(hits, &(&1["doc"]["title"] == "Laptop Mini"))
    assert Enum.all?(hits, &(&1["score"] == 1.0))
  end

  test "combines with other clauses", %{searcher: s} do
    assert {:ok, 3} = Searcher.count(s, "title:laptop", ["title"])
    assert {:ok, 2} = Searcher.count(s, "title:laptop AND status:*", ["title"])
    assert {:ok, 1} = Searcher.count(s, "title:laptop -status:*", ["title"])
  end

  test "non-fast field is an error", %{searcher: s} do
    assert {:error, reason} = Searcher.count(s, "title:*", ["title"])
    assert reason =~ "not a fast field"

    assert {:error, reason} = Searcher.search_query(s, "title:*", ["title"])
    assert reason =~ "not a fast field"
  end
end
