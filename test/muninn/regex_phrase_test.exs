defmodule Muninn.RegexPhraseTest do
  use Muninn.IndexCase, async: true

  alias Muninn.{Schema, Searcher}

  setup %{tmp_dir: tmp_dir} do
    schema =
      Schema.new()
      |> Schema.add_text_field("title", stored: true)
      |> Schema.add_text_field("note", stored: true, indexed: false)
      |> Schema.add_u64_field("qty", stored: true)

    docs = [
      %{"title" => "laptop pro", "note" => "a", "qty" => 1},
      %{"title" => "pro laptop", "note" => "b", "qty" => 2},
      %{"title" => "laptops ultra pro", "note" => "c", "qty" => 3},
      %{"title" => "desk lamp", "note" => "d", "qty" => 4}
    ]

    {_index, searcher} = build_searcher(tmp_dir, schema, docs)
    {:ok, searcher: searcher}
  end

  defp titles({:ok, %{"hits" => hits}}), do: hits |> Enum.map(& &1["doc"]["title"]) |> Enum.sort()

  test "patterns match terms in phrase order", %{searcher: s} do
    assert titles(Searcher.search_regex_phrase(s, "title", ["lap.*", "pro"])) == ["laptop pro"]
    assert titles(Searcher.search_regex_phrase(s, "title", ["pro", "lap.*"])) == ["pro laptop"]
  end

  test "slop allows gaps between terms", %{searcher: s} do
    assert titles(Searcher.search_regex_phrase(s, "title", ["lap.*", "pro"], slop: 1)) ==
             ["laptop pro", "laptops ultra pro"]
  end

  test "fewer than two patterns is an error tuple, not a NIF panic", %{searcher: s} do
    assert {:error, reason} = Searcher.search_regex_phrase(s, "title", ["lap.*"])
    assert reason =~ "at least two patterns"
    assert {:error, _} = Searcher.search_regex_phrase(s, "title", [])
  end

  test "invalid regex is an error", %{searcher: s} do
    assert {:error, reason} = Searcher.search_regex_phrase(s, "title", ["lap(", "pro"])
    assert reason =~ "regex"
  end

  test "exceeding max_expansions is an error", %{searcher: s} do
    assert {:ok, _} = Searcher.search_regex_phrase(s, "title", [".*", ".*"])

    assert {:error, reason} =
             Searcher.search_regex_phrase(s, "title", [".*", ".*"], max_expansions: 2)

    assert reason =~ "max expansions"
  end

  test "field must be an indexed text field", %{searcher: s} do
    assert {:error, reason} = Searcher.search_regex_phrase(s, "nope", ["a", "b"])
    assert reason =~ "not found"

    assert {:error, reason} = Searcher.search_regex_phrase(s, "qty", ["1", "2"])
    assert reason =~ "not a text field"

    assert {:error, reason} = Searcher.search_regex_phrase(s, "note", ["a", "b"])
    assert reason =~ "not indexed"
  end

  test "limit caps hits", %{searcher: s} do
    assert {:ok, %{"hits" => [_]}} =
             Searcher.search_regex_phrase(s, "title", ["l.*", "p.*"], slop: 2, limit: 1)
  end
end
