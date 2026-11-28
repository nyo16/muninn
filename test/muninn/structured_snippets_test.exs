defmodule Muninn.StructuredSnippetsTest do
  use Muninn.IndexCase, async: true

  alias Muninn.{Schema, Searcher}

  @long_text String.duplicate("filler words without the needle ", 20) <>
               "elixir appears here " <> String.duplicate("more filler text ", 20)

  setup %{tmp_dir: tmp_dir} do
    schema =
      Schema.new()
      |> Schema.add_text_field("title", stored: true)
      |> Schema.add_text_field("body", stored: true)

    docs = [
      %{"title" => "Elixir guide", "body" => "Elixir is great. ELIXIR rocks, elixir!"},
      %{"title" => "Coffee", "body" => "Le café est très bon, un café crème s'il vous plaît"},
      %{"title" => "Long", "body" => @long_text}
    ]

    {_index, searcher} = build_searcher(tmp_dir, schema, docs)
    {:ok, searcher: searcher}
  end

  defp hit_for(hits, title), do: Enum.find(hits, &(&1["doc"]["title"] == title))

  defp highlighted_texts(%{"fragment" => fragment, "highlighted" => ranges}) do
    Enum.map(ranges, fn {start, stop} -> binary_part(fragment, start, stop - start) end)
  end

  defp assert_fragment_in_value(
         %{"fragment" => fragment, "fragment_range" => {start, stop}},
         value
       ) do
    assert 0 <= start and start <= stop and stop <= byte_size(value)
    assert binary_part(value, start, stop - start) == fragment
  end

  test "highlight ranges slice the fragment to the matched term", %{searcher: s} do
    assert {:ok, %{"hits" => hits}} =
             Searcher.search_with_snippets(s, "elixir", ["body"], ["body"], format: :ranges)

    hit = hit_for(hits, "Elixir guide")
    snippet = hit["snippets"]["body"]

    assert highlighted_texts(snippet) == ["Elixir", "ELIXIR", "elixir"]
    assert_fragment_in_value(snippet, hit["doc"]["body"])
  end

  test "multi-byte UTF-8 offsets land on character boundaries", %{searcher: s} do
    assert {:ok, %{"hits" => [hit]}} =
             Searcher.search_with_snippets(s, "café", ["body"], ["body"], format: :ranges)

    snippet = hit["snippets"]["body"]
    texts = highlighted_texts(snippet)

    assert texts == ["café", "café"]
    assert Enum.all?(texts, &String.valid?/1)
    assert_fragment_in_value(snippet, hit["doc"]["body"])
  end

  test "fragment_range locates a fragment cut from the middle of the value", %{searcher: s} do
    assert {:ok, %{"hits" => hits}} =
             Searcher.search_with_snippets(s, "appears", ["body"], ["body"],
               format: :ranges,
               max_snippet_chars: 40
             )

    long = hit_for(hits, "Long")
    snippet = long["snippets"]["body"]
    {start, _stop} = snippet["fragment_range"]

    assert start > 0
    assert String.length(snippet["fragment"]) <= 40
    assert highlighted_texts(snippet) == ["appears"]
    assert_fragment_in_value(snippet, long["doc"]["body"])
  end

  test "a snippet field without a match yields an empty fragment", %{searcher: s} do
    assert {:ok, %{"hits" => [hit]}} =
             Searcher.search_with_snippets(s, "body:café", ["body"], ["title", "body"],
               format: :ranges
             )

    assert hit["snippets"]["title"] == %{
             "fragment" => "",
             "fragment_range" => {0, 0},
             "highlighted" => []
           }
  end

  test "html stays the default format", %{searcher: s} do
    assert {:ok, %{"hits" => hits}} =
             Searcher.search_with_snippets(s, "elixir", ["body"], ["body"])

    assert hit_for(hits, "Elixir guide")["snippets"]["body"] =~ "<b>Elixir</b>"
  end

  test "unknown format is an error", %{searcher: s} do
    assert {:error, reason} =
             Searcher.search_with_snippets(s, "elixir", ["body"], ["body"], format: :json)

    assert reason =~ "invalid :format"

    assert {:error, _} =
             Searcher.search_fuzzy_with_snippets(s, "body", "elixr", ["body"], format: :json)
  end

  describe "search_fuzzy_with_snippets/5" do
    test "html highlights the fuzzy-matched terms", %{searcher: s} do
      assert {:ok, %{"hits" => hits}} =
               Searcher.search_fuzzy_with_snippets(s, "body", "elixr", ["body"])

      # Fragments end at the last token, so the trailing "!" is not included.
      assert hit_for(hits, "Elixir guide")["snippets"]["body"] ==
               "<b>Elixir</b> is great. <b>ELIXIR</b> rocks, <b>elixir</b>"
    end

    test "ranges highlight the fuzzy-matched terms", %{searcher: s} do
      assert {:ok, %{"hits" => hits}} =
               Searcher.search_fuzzy_with_snippets(s, "body", "elixr", ["body"], format: :ranges)

      snippet = hit_for(hits, "Elixir guide")["snippets"]["body"]
      assert highlighted_texts(snippet) == ["Elixir", "ELIXIR", "elixir"]
    end

    test "max_snippet_chars limits the fragment", %{searcher: s} do
      fragment = fn opts ->
        {:ok, %{"hits" => hits}} =
          Searcher.search_fuzzy_with_snippets(
            s,
            "body",
            "appears",
            ["body"],
            [format: :ranges, distance: 0] ++ opts
          )

        hit_for(hits, "Long")["snippets"]["body"]["fragment"]
      end

      assert String.length(fragment.([])) > 40
      assert String.length(fragment.(max_snippet_chars: 40)) <= 40
    end
  end
end
