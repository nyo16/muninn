defmodule Muninn.AggregationContractTest do
  @moduledoc """
  Every public builder in `Muninn.Aggregation.{Bucket, Metric}`, with every
  documented option, executed through `Searcher.aggregate/5` against a real
  index. A builder emitting a request Tantivy cannot deserialize fails here.
  """

  use Muninn.IndexCase, async: true

  alias Muninn.Aggregation
  alias Muninn.Aggregation.{Bucket, Metric}
  alias Muninn.Searcher

  # products(): prices 1200, 900, 40, 250, 15
  #   electronics: Laptop Pro (active), Laptop Air (inactive)
  #   home:        Desk Lamp (active), Office Chair (active)
  #   books:       Novel (inactive)

  setup %{tmp_dir: tmp_dir} do
    {_index, searcher} = build_searcher(tmp_dir, product_schema(), products())
    {:ok, searcher: searcher}
  end

  defp run(searcher, agg, query \\ "*") do
    aggs = Aggregation.new() |> Aggregation.add("a", agg)
    assert {:ok, %{"a" => result}} = Searcher.aggregate(searcher, query, ["title"], aggs)
    result
  end

  defp keys(%{"buckets" => buckets}), do: Enum.map(buckets, & &1["key"])
  defp counts(%{"buckets" => buckets}), do: Enum.map(buckets, & &1["doc_count"])

  describe "Bucket.terms/2" do
    test "order by key with min_doc_count drops small buckets", %{searcher: s} do
      result = run(s, Bucket.terms("category", order: %{"_key" => "asc"}, min_doc_count: 2))
      assert keys(result) == ["electronics", "home"]
      assert counts(result) == [2, 2]
    end

    test "size truncates after ordering", %{searcher: s} do
      result = run(s, Bucket.terms("category", size: 1, order: %{"_key" => "desc"}))
      assert keys(result) == ["home"]
    end
  end

  describe "Bucket.range/2" do
    test "counts documents per range", %{searcher: s} do
      ranges = [%{"to" => 50.0}, %{"from" => 50.0, "to" => 1000.0}, %{"from" => 1000.0}]
      assert counts(run(s, Bucket.range("price", ranges))) == [2, 2, 1]
    end
  end

  describe "Bucket.histogram/3" do
    test "offset shifts bucket boundaries", %{searcher: s} do
      result = run(s, Bucket.histogram("price", 500.0, offset: 100.0))
      assert keys(result) == [-400.0, 100.0, 600.0, 1100.0]
      assert counts(result) == [2, 1, 1, 1]
    end

    test "min_doc_count drops empty buckets", %{searcher: s} do
      assert keys(run(s, Bucket.histogram("price", 300.0))) == [0.0, 300.0, 600.0, 900.0, 1200.0]

      assert keys(run(s, Bucket.histogram("price", 300.0, min_doc_count: 1))) ==
               [0.0, 900.0, 1200.0]
    end
  end

  describe "Bucket.filter/1" do
    test "scopes sub-aggregations to a query string", %{searcher: s} do
      agg = Bucket.filter("status:active") |> Aggregation.sub("avg_price", Metric.avg("price"))
      result = run(s, agg)

      assert result["doc_count"] == 3
      assert_in_delta result["avg_price"]["value"], (1200.0 + 40.0 + 250.0) / 3, 1.0e-9
    end
  end

  describe "Bucket.multi_terms/2" do
    test "keys are lists in field order; key_as_string is pipe-joined", %{searcher: s} do
      result = run(s, Bucket.multi_terms(["category", "status"], order: %{"_key" => "asc"}))

      assert keys(result) == [
               ["books", "inactive"],
               ["electronics", "active"],
               ["electronics", "inactive"],
               ["home", "active"]
             ]

      assert Enum.map(result["buckets"], & &1["key_as_string"]) ==
               ["books|inactive", "electronics|active", "electronics|inactive", "home|active"]

      assert counts(result) == [1, 1, 1, 2]
      assert result["sum_other_doc_count"] == 0
    end

    test "size, segment_size, and min_doc_count", %{searcher: s} do
      assert keys(
               run(
                 s,
                 Bucket.multi_terms(["category", "status"], min_doc_count: 2, segment_size: 50)
               )
             ) == [["home", "active"]]

      result =
        run(s, Bucket.multi_terms(["category", "status"], size: 2, order: %{"_key" => "desc"}))

      assert keys(result) == [["home", "active"], ["electronics", "inactive"]]
    end

    test "orders by a sub-aggregation", %{searcher: s} do
      agg =
        Bucket.multi_terms(["category"], order: %{"max_price" => "desc"})
        |> Aggregation.sub("max_price", Metric.max("price"))

      result = run(s, agg)
      assert keys(result) == [["electronics"], ["home"], ["books"]]
      assert Enum.map(result["buckets"], & &1["max_price"]["value"]) == [1200.0, 250.0, 15.0]
    end

    test "show_term_doc_count_error adds error bounds", %{searcher: s} do
      result = run(s, Bucket.multi_terms(["category"], show_term_doc_count_error: true))
      assert result["doc_count_error_upper_bound"] == 0
    end

    test "missing supplies a key for documents without a value", %{tmp_dir: tmp_dir} do
      docs = [%{"title" => "Mystery", "category" => "books", "price" => 5.0} | products()]
      {_index, s} = build_searcher(Path.join(tmp_dir, "missing"), product_schema(), docs)

      without = run(s, Bucket.multi_terms(["category", "status"], order: %{"_key" => "asc"}))

      assert hd(without["buckets"]) == %{
               "key" => ["books", "inactive"],
               "key_as_string" => "books|inactive",
               "doc_count" => 1
             }

      with_missing =
        run(
          s,
          Bucket.multi_terms(["category", {"status", missing: "unknown"}],
            order: %{"_key" => "asc"}
          )
        )

      assert Enum.take(keys(with_missing), 2) == [["books", "inactive"], ["books", "unknown"]]
    end
  end

  describe "Metric single-value builders" do
    test "avg, sum, min, max", %{searcher: s} do
      assert run(s, Metric.avg("price"))["value"] == 481.0
      assert run(s, Metric.sum("price"))["value"] == 2405.0
      assert run(s, Metric.min("price"))["value"] == 15.0
      assert run(s, Metric.max("price"))["value"] == 1200.0
    end

    test "count counts values, not documents", %{searcher: s} do
      assert run(s, Metric.count("qty"))["value"] == 5.0
      assert run(s, Metric.count("qty"), "status:active")["value"] == 3.0
    end

    test "stats", %{searcher: s} do
      assert %{"count" => 5, "sum" => 2405.0, "min" => 15.0, "max" => 1200.0, "avg" => 481.0} =
               run(s, Metric.stats("price"))
    end

    test "cardinality with precision_threshold", %{searcher: s} do
      assert run(s, Metric.cardinality("category", precision_threshold: 100))["value"] == 3.0
    end

    test "percentiles with custom percents", %{searcher: s} do
      values = run(s, Metric.percentiles("price", percents: [50.0]))["values"]
      assert Map.keys(values) == ["50.0"]
      # DDSketch: relative error is bounded at 1%.
      assert_in_delta values["50.0"], 250.0, 250.0 * 0.01 + 1.0e-9
    end
  end

  describe "Metric.sum/2 options" do
    test "none_if_no_match returns nil instead of 0.0 on an empty match set", %{searcher: s} do
      assert run(s, Metric.sum("price"), "title:nomatch")["value"] == 0.0
      assert run(s, Metric.sum("price", none_if_no_match: true), "title:nomatch")["value"] == nil
      assert run(s, Metric.sum("price", none_if_no_match: true))["value"] == 2405.0
    end

    test "missing substitutes a value for documents without the field", %{tmp_dir: tmp_dir} do
      docs = [%{"title" => "Freebie", "category" => "books"} | products()]
      {_index, s} = build_searcher(Path.join(tmp_dir, "missing"), product_schema(), docs)

      assert run(s, Metric.sum("price"))["value"] == 2405.0
      assert run(s, Metric.sum("price", missing: 100.0))["value"] == 2505.0
    end
  end

  describe "Searcher.aggregate/5 :validate_fields" do
    test "default is lenient: an unknown field yields nil", %{searcher: s} do
      assert run(s, Metric.avg("nope"))["value"] == nil
    end

    test "unknown field is an error", %{searcher: s} do
      assert {:error, reason} =
               Searcher.aggregate(s, "*", ["title"], %{"a" => Metric.avg("nope")},
                 validate_fields: true
               )

      assert reason =~ "does not exist"
      assert reason =~ "nope"
    end

    test "non-fast field is an error", %{searcher: s} do
      assert {:error, reason} =
               Searcher.aggregate(s, "*", ["title"], %{"a" => Bucket.terms("title")},
                 validate_fields: true
               )

      assert reason =~ "not a fast field"
    end

    test "fields inside sub-aggregations are validated", %{searcher: s} do
      agg = Bucket.terms("category") |> Aggregation.sub("x", Metric.avg("nope"))

      assert {:error, reason} =
               Searcher.aggregate(s, "*", ["title"], %{"a" => agg}, validate_fields: true)

      assert reason =~ "nope"
    end

    test "valid request is unaffected", %{searcher: s} do
      assert {:ok, %{"a" => %{"value" => 481.0}}} =
               Searcher.aggregate(s, "*", ["title"], %{"a" => Metric.avg("price")},
                 validate_fields: true
               )
    end

    test "empty index has no segments to validate", %{tmp_dir: tmp_dir} do
      {_index, s} = build_searcher(Path.join(tmp_dir, "empty"), product_schema(), [])

      assert {:ok, %{"a" => %{"value" => nil}}} =
               Searcher.aggregate(s, "*", ["title"], %{"a" => Metric.avg("nope")},
                 validate_fields: true
               )
    end
  end
end
