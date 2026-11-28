defmodule Muninn.PropertyTest do
  @moduledoc """
  Oracle tests for term counting and query-parser robustness. Numeric range
  and sort properties live in `Muninn.NumericPropertyTest`.
  """

  use Muninn.IndexCase, async: true
  use ExUnitProperties

  alias Muninn.{Schema, Searcher}

  @moduletag :property

  @words ~w(alpha beta gamma delta epsilon)

  defp index(tmp_dir, docs) do
    schema = Schema.new() |> Schema.add_text_field("tag", stored: true, tokenizer: "raw")
    path = Path.join(tmp_dir, Integer.to_string(System.unique_integer([:positive])))
    {_index, searcher} = build_searcher(path, schema, docs)
    searcher
  end

  # One index per run (the expensive part), 10 generated queries checked against it.
  property "count/3 matches Enum.count for term queries", %{tmp_dir: tmp_dir} do
    words_gen = uniq_list_of(member_of(@words), min_length: 1, max_length: 3)

    check all tags <- list_of(member_of(@words), min_length: 1, max_length: 40),
              queries <- list_of(words_gen, length: 10),
              max_runs: 10 do
      s = index(tmp_dir, Enum.map(tags, &%{"tag" => &1}))

      for words <- queries do
        query = Enum.map_join(words, " OR ", &"tag:#{&1}")
        assert {:ok, count} = Searcher.count(s, query, ["tag"])
        assert count == Enum.count(tags, &(&1 in words))
      end
    end
  end

  property "query parser never raises or hangs on arbitrary input", %{tmp_dir: tmp_dir} do
    s = index(tmp_dir, [%{"tag" => "alpha"}])

    check all query <- string(:printable, max_length: 40), max_runs: 200 do
      task = Task.async(fn -> Searcher.search_query(s, query, ["tag"]) end)

      case Task.yield(task, 5_000) || Task.shutdown(task, :brutal_kill) do
        {:ok, {:ok, %{"hits" => _}}} -> :ok
        {:ok, {:error, reason}} when is_binary(reason) -> :ok
        other -> flunk("query #{inspect(query)} returned #{inspect(other)}")
      end
    end
  end
end
