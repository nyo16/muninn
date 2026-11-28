defmodule Muninn.NumericPropertyTest do
  @moduledoc """
  Oracle tests for numeric fields: range queries and sorted search compared
  against `Enum.filter` / `Enum.sort` over the same generated documents.
  Parameterized so each numeric type runs as its own async module instance.

  Building an index is the expensive step, so each run builds one index from
  generated documents and checks 10 generated queries against it.
  """

  use Muninn.IndexCase,
    async: true,
    parameterize: [
      %{field: "u", search: :search_range_u64, bound: {0, 50}, scale: 1},
      %{field: "i", search: :search_range_i64, bound: {-25, 25}, scale: 1},
      # f64 values are integers/4: exactly representable, never NaN or ±inf.
      %{field: "f", search: :search_range_f64, bound: {-100, 100}, scale: 4}
    ]

  use ExUnitProperties

  alias Muninn.{Schema, Searcher}

  @moduletag :property

  @inclusivity [:both, :lower, :upper, :neither]

  defp schema do
    Schema.new()
    |> Schema.add_text_field("tag", stored: true, tokenizer: "raw")
    |> Schema.add_u64_field("id", stored: true)
    |> Schema.add_u64_field("u", stored: true, fast: true)
    |> Schema.add_i64_field("i", stored: true, fast: true)
    |> Schema.add_f64_field("f", stored: true, fast: true)
  end

  defp value_gen({lo, hi}, 1), do: integer(lo..hi)
  defp value_gen({lo, hi}, scale), do: map(integer(lo..hi), &(&1 / scale))

  defp docs_gen(ctx) do
    gen all values <- list_of(value_gen(ctx.bound, ctx.scale), min_length: 1, max_length: 40) do
      values
      |> Enum.with_index()
      |> Enum.map(fn {v, id} -> %{"tag" => "x", "id" => id, ctx.field => v} end)
    end
  end

  defp index(tmp_dir, docs) do
    path = Path.join(tmp_dir, Integer.to_string(System.unique_integer([:positive])))
    {_index, searcher} = build_searcher(path, schema(), docs)
    searcher
  end

  defp in_range?(v, lo, hi, :both), do: v >= lo and v <= hi
  defp in_range?(v, lo, hi, :lower), do: v >= lo and v < hi
  defp in_range?(v, lo, hi, :upper), do: v > lo and v <= hi
  defp in_range?(v, lo, hi, :neither), do: v > lo and v < hi

  property "range query matches Enum.filter for every inclusivity", %{tmp_dir: tmp_dir} = ctx do
    bound = value_gen(ctx.bound, ctx.scale)

    check all docs <- docs_gen(ctx),
              queries <- list_of({bound, bound, member_of(@inclusivity)}, length: 10),
              max_runs: 10 do
      s = index(tmp_dir, docs)

      for {a, b, inclusive} <- queries do
        {lo, hi} = Enum.min_max([a, b])
        opts = [inclusive: inclusive, limit: 100]

        assert {:ok, %{"hits" => hits}} =
                 apply(Searcher, ctx.search, [s, ctx.field, lo, hi, opts])

        expected =
          docs
          |> Enum.filter(&in_range?(&1[ctx.field], lo, hi, inclusive))
          |> Enum.map(& &1["id"])
          |> Enum.sort()

        assert hits |> Enum.map(& &1["doc"]["id"]) |> Enum.sort() == expected
      end
    end
  end

  property "search_query_sorted matches Enum.sort (ties as multisets)",
           %{tmp_dir: tmp_dir} = ctx do
    check all docs <- docs_gen(ctx),
              queries <- list_of({boolean(), integer(1..40)}, length: 10),
              max_runs: 10 do
      s = index(tmp_dir, docs)

      for {reverse, limit} <- queries do
        assert {:ok, %{"hits" => hits}} =
                 Searcher.search_query_sorted(s, "*", ["tag"], ctx.field,
                   reverse: reverse,
                   limit: limit
                 )

        expected =
          docs
          |> Enum.map(& &1[ctx.field])
          |> Enum.sort(if reverse, do: :desc, else: :asc)
          |> Enum.take(limit)

        # The sequence of sort values is fully determined; which tied document comes first is not.
        assert Enum.map(hits, & &1["sort_value"]) == expected
        assert Enum.all?(hits, &(&1["doc"][ctx.field] == &1["sort_value"]))
      end
    end
  end
end
