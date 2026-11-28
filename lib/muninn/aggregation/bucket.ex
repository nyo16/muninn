defmodule Muninn.Aggregation.Bucket do
  @moduledoc """
  Bucket aggregation builders.

  Bucket aggregations group documents into buckets based on field values,
  ranges, or other criteria.
  """

  @doc """
  Groups documents by field values.

  ## Options

    * `:size` - Maximum number of buckets to return
    * `:min_doc_count` - Minimum document count for a bucket to be included
    * `:order` - Sort order for buckets (e.g., `%{"_count" => "asc"}`)

  ## Examples

      Bucket.terms("category", size: 10)

  """
  @spec terms(String.t(), keyword()) :: map()
  def terms(field, opts \\ []) do
    inner = %{"field" => field}

    inner =
      opts
      |> Enum.reduce(inner, fn
        {:size, v}, acc -> Map.put(acc, "size", v)
        {:order, v}, acc -> Map.put(acc, "order", v)
        {:min_doc_count, v}, acc -> Map.put(acc, "min_doc_count", v)
        _, acc -> acc
      end)

    %{"terms" => inner}
  end

  @doc """
  Groups documents by numeric ranges.

  ## Examples

      Bucket.range("price", [
        %{"to" => 50.0},
        %{"from" => 50.0, "to" => 100.0},
        %{"from" => 100.0}
      ])

  """
  @spec range(String.t(), list(map())) :: map()
  def range(field, ranges) do
    %{"range" => %{"field" => field, "ranges" => ranges}}
  end

  @doc """
  Groups documents into fixed-width numeric buckets.

  ## Options

    * `:offset` - Bucket boundary offset
    * `:min_doc_count` - Minimum document count

  ## Examples

      Bucket.histogram("price", 10.0)

  """
  @spec histogram(String.t(), number(), keyword()) :: map()
  def histogram(field, interval, opts \\ []) do
    inner = %{"field" => field, "interval" => interval}

    inner =
      opts
      |> Enum.reduce(inner, fn
        {:offset, v}, acc -> Map.put(acc, "offset", v)
        {:min_doc_count, v}, acc -> Map.put(acc, "min_doc_count", v)
        _, acc -> acc
      end)

    %{"histogram" => inner}
  end

  @doc """
  Restricts sub-aggregations to documents matching a query.

  `query` uses the same syntax as `Muninn.Searcher.search_query/4` and is
  parsed by Tantivy against the index schema; fields must be named explicitly.

  ## Examples

      Bucket.filter("status:active")
      |> Muninn.Aggregation.sub("avg_price", Muninn.Aggregation.Metric.avg("price"))

  """
  @spec filter(String.t()) :: map()
  def filter(query) when is_binary(query) do
    %{"filter" => query}
  end

  @doc """
  Groups documents by the combination of values in several fields.

  Every field must be a fast field; bytes fields are rejected by Tantivy.

  `fields` is a list whose elements are either a field name or
  `{field, missing: value}`, where `value` is used as the key for documents
  that have no value in that field (otherwise such documents are skipped).

  ## Options

    * `:size` - Maximum number of buckets to return (Tantivy default: 10)
    * `:segment_size` - Buckets collected per segment before merging
    * `:min_doc_count` - Minimum document count for a bucket (Tantivy default: 1)
    * `:order` - e.g. `%{"_count" => "desc"}`, `%{"_key" => "asc"}`, or
      `%{"<sub_agg_name>" => "asc"}`
    * `:show_term_doc_count_error` - Adds `"doc_count_error_upper_bound"` to the result

  ## Result shape

  Each bucket's `"key"` is a **list** with one element per field, in field
  order. `"key_as_string"` joins those values with `|`, so it is ambiguous
  when a value itself contains `|`; prefer `"key"`.

      %{"buckets" => [%{"key" => ["home", "active"], "key_as_string" => "home|active", "doc_count" => 2}],
        "sum_other_doc_count" => 0, "doc_count_error_upper_bound" => 0}

  ## Examples

      Bucket.multi_terms(["category", {"status", missing: "unknown"}], size: 20)

  """
  @spec multi_terms([String.t() | {String.t(), keyword()}], keyword()) :: map()
  def multi_terms([_ | _] = fields, opts \\ []) do
    terms = Enum.map(fields, &multi_terms_field/1)

    inner =
      Enum.reduce(opts, %{"terms" => terms}, fn
        {:size, v}, acc -> Map.put(acc, "size", v)
        {:segment_size, v}, acc -> Map.put(acc, "segment_size", v)
        {:min_doc_count, v}, acc -> Map.put(acc, "min_doc_count", v)
        {:order, v}, acc -> Map.put(acc, "order", v)
        {:show_term_doc_count_error, v}, acc -> Map.put(acc, "show_term_doc_count_error", v)
        _, acc -> acc
      end)

    %{"multi_terms" => inner}
  end

  defp multi_terms_field(field) when is_binary(field), do: %{"field" => field}

  defp multi_terms_field({field, opts}) when is_binary(field) and is_list(opts) do
    case Keyword.fetch(opts, :missing) do
      {:ok, missing} -> %{"field" => field, "missing" => missing}
      :error -> %{"field" => field}
    end
  end
end
