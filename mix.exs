defmodule Muninn.MixProject do
  use Mix.Project

  @version "0.5.5"
  @source_url "https://github.com/nyo16/muninn"

  def project do
    [
      app: :muninn,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [
        summary: [threshold: 90],
        ignore_modules: [Muninn.Native, Muninn.IndexCase]
      ],
      # Keep the PLT where CI caches it (priv/plts). Without this dialyxir
      # writes under _build and the cache never hits. CI runs dialyzer in the
      # test env, which compiles test/support (ExUnit.CaseTemplate).
      dialyzer: [
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts",
        plt_add_apps: [:ex_unit]
      ],
      aliases: aliases(),
      description: description(),
      package: package(),
      docs: docs(),
      name: "Muninn",
      source_url: @source_url
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Muninn.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # Production dependencies
      {:rustler, ">= 0.0.0", optional: true},
      {:rustler_precompiled, "~> 0.10"},
      {:jason, "~> 1.4"},

      # Development dependencies
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:stream_data, "~> 1.1", only: [:dev, :test]}
    ]
  end

  defp description do
    """
    A fast, full-text search engine for Elixir, powered by Tantivy (Rust).
    Features include fuzzy matching, range queries, highlighting, and autocomplete.
    """
  end

  defp package do
    [
      name: "muninn",
      files:
        ~w(lib images native/muninn/src native/muninn/Cargo.toml native/muninn/Cargo.lock native/muninn/.cargo .formatter.exs mix.exs README.md LICENSE CHANGELOG.md checksum-*.exs),
      licenses: ["Apache-2.0"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/master/CHANGELOG.md"
      },
      maintainers: ["Niko"]
    ]
  end

  defp docs do
    [
      main: "Muninn",
      source_ref: "v#{@version}",
      source_url: @source_url,
      extras: ["README.md", "LICENSE", "CHANGELOG.md"]
    ]
  end

  defp aliases do
    [docs: ["docs", &copy_images/1]]
  end

  defp copy_images(_) do
    File.mkdir_p!("doc/images")
    File.cp!("images/header.png", "doc/images/header.png")
    File.cp!("images/logo.png", "doc/images/logo.png")
  end
end
