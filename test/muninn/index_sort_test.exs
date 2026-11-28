defmodule Muninn.IndexSortTest do
  @moduledoc """
  Index sorting orders documents *within each segment*. A single commit can
  produce several segments (one per indexing thread), so these tests recover
  segment boundaries from the tie-breaker field, whose values are consecutive
  within a segment.
  """

  use Muninn.IndexCase, async: true

  alias Muninn.{Index, IndexReader, IndexWriter, Schema, Searcher}

  @n 200

  defp schema do
    Schema.new()
    |> Schema.add_text_field("title", stored: true)
    |> Schema.add_i64_field("ts", stored: true, fast: true)
    |> Schema.add_tie_breaker_field("tie")
  end

  defp docs(values), do: Enum.map(values, &%{"title" => "doc #{&1}", "ts" => &1, "tie" => 0})

  defp add_and_commit(index, values) do
    :ok = IndexWriter.add_documents(index, docs(values))
    :ok = IndexWriter.commit(index)
  end

  defp searcher(index) do
    {:ok, reader} = IndexReader.new(index)
    {:ok, searcher} = Searcher.new(reader)
    searcher
  end

  # [{tie, ts}] in ascending tie order, split into per-segment runs.
  defp segment_runs(searcher) do
    {:ok, %{"hits" => hits}} =
      Searcher.search_query_sorted(searcher, "*", ["title"], "tie", limit: 10_000)

    hits
    |> Enum.map(&{&1["sort_value"], &1["doc"]["ts"]})
    |> Enum.chunk_while(
      [],
      fn
        {tie, _} = hit, [{prev, _} | _] = acc when tie == prev + 1 -> {:cont, [hit | acc]}
        hit, [] -> {:cont, [hit]}
        hit, acc -> {:cont, Enum.reverse(acc), [hit]}
      end,
      fn acc -> {:cont, Enum.reverse(acc), []} end
    )
    |> Enum.map(fn run -> Enum.map(run, &elem(&1, 1)) end)
  end

  defp match_all_ts(searcher) do
    {:ok, %{"hits" => hits}} = Searcher.search_query(searcher, "*", ["title"], limit: 10_000)
    Enum.map(hits, & &1["doc"]["ts"])
  end

  for order <- [:asc, :desc] do
    test "documents are stored in #{order} order within every segment", %{tmp_dir: tmp_dir} do
      {:ok, index} = Index.create(tmp_dir, schema(), sort_by: {"ts", unquote(order)})
      add_and_commit(index, Enum.shuffle(1..@n))
      s = searcher(index)

      runs = segment_runs(s)
      assert runs |> List.flatten() |> Enum.sort() == Enum.to_list(1..@n)

      for run <- runs do
        assert run == Enum.sort(run, unquote(order))
      end

      # Equal-score results come back segment by segment, each in stored order.
      all = match_all_ts(s)

      for run <- runs do
        start = Enum.find_index(all, &(&1 == hd(run)))
        assert Enum.slice(all, start, length(run)) == run
      end
    end
  end

  test "sort setting is restored by Index.open/1", %{tmp_dir: tmp_dir} do
    # Create, write, and drop the first index handle in another process.
    Task.async(fn ->
      {:ok, index} = Index.create(tmp_dir, schema(), sort_by: {"ts", :desc})
      add_and_commit(index, Enum.shuffle(1..50))
    end)
    |> Task.await()

    {:ok, index} = Index.open(tmp_dir)
    # The first handle's writer lock is released by the NIF resource destructor,
    # which runs asynchronously after the Task exits (observed on OTP 27 CI).
    # Muninn has no close API, so wait for the lock instead of assuming it.
    :ok = add_when_unlocked(index, docs(Enum.shuffle(51..@n)), 100)
    :ok = IndexWriter.commit(index)

    runs = segment_runs(searcher(index))
    assert runs |> List.flatten() |> Enum.sort() == Enum.to_list(1..@n)
    assert Enum.any?(runs, fn run -> Enum.any?(run, &(&1 > 50)) end)

    for run <- runs do
      assert run == Enum.sort(run, :desc)
    end
  end

  defp add_when_unlocked(index, docs, attempts) do
    case IndexWriter.add_documents(index, docs) do
      {:error, reason} when attempts > 0 ->
        if reason =~ "LockBusy" do
          Process.sleep(50)
          add_when_unlocked(index, docs, attempts - 1)
        else
          {:error, reason}
        end

      result ->
        result
    end
  end

  describe "sort_by validation" do
    test "rejects unknown, non-fast, and unsupported fields", %{tmp_dir: tmp_dir} do
      s =
        schema()
        |> Schema.add_u64_field("slow", stored: true)
        |> Schema.add_bool_field("flag", fast: true)

      for {sort_by, message} <- [
            {{"nope", :asc}, "not found"},
            {{"slow", :asc}, "must be a fast field"},
            {{"flag", :asc}, "has type bool"},
            {{"tie", :asc}, "has type tie_breaker"},
            {{"ts", :up}, "invalid :sort_by"},
            {"ts", "invalid :sort_by"}
          ] do
        assert {:error, reason} = Index.create(tmp_dir, s, sort_by: sort_by)
        assert reason =~ message
      end

      refute File.exists?(Path.join(tmp_dir, "meta.json"))
    end

    test "accepts fast text and f64 fields", %{tmp_dir: tmp_dir} do
      s =
        Schema.new()
        |> Schema.add_text_field("name", stored: true, fast: true, tokenizer: "raw")
        |> Schema.add_f64_field("score", stored: true, fast: true)

      assert {:ok, _} = Index.create(Path.join(tmp_dir, "text"), s, sort_by: {"name", :asc})
      assert {:ok, _} = Index.create(Path.join(tmp_dir, "f64"), s, sort_by: {"score", :desc})
    end
  end

  describe "tie-breaker field" do
    test "values are assigned by Tantivy, distinct, and sortable", %{tmp_dir: tmp_dir} do
      {:ok, index} = Index.create(tmp_dir, schema())
      add_and_commit(index, 1..@n)

      {:ok, %{"hits" => hits}} =
        Searcher.search_query_sorted(searcher(index), "*", ["title"], "tie", limit: 10_000)

      ties = Enum.map(hits, & &1["sort_value"])
      assert length(ties) == @n
      assert ties == Enum.sort(ties)
      assert ties == Enum.uniq(ties)
      # The supplied "tie" => 0 is ignored.
      refute ties == List.duplicate(0, @n)
      # Not stored.
      refute Enum.any?(hits, &Map.has_key?(&1["doc"], "tie"))

      {:ok, %{"hits" => desc}} =
        Searcher.search_query_sorted(searcher(index), "*", ["title"], "tie",
          reverse: true,
          limit: 10_000
        )

      assert Enum.map(desc, & &1["sort_value"]) == Enum.reverse(ties)
    end

    test "schema validation rejects tie-breaker options" do
      for opts <- [[stored: true], [indexed: true], [fast: false], [tokenizer: "raw"]] do
        field =
          Schema.Field.new(:tie_breaker, "tie", Keyword.merge([indexed: false, fast: true], opts))

        schema = %Schema{fields: [field]}
        assert Schema.validate(schema) == {:error, :invalid_tie_breaker_field}
      end

      assert Schema.validate(Schema.new() |> Schema.add_tie_breaker_field("tie")) == :ok
    end
  end
end
