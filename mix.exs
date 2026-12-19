defmodule ExVirt.MixProject do
  use Mix.Project

  def project do
    [
      app: :ex_virt,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      docs: docs()
    ]
  end

  # `ExVirt.RPC.Remote` marks every generated function with `@doc group:`.
  # Listing the titles here sets the order they appear in, which the docs chunk
  # does not carry.
  @doc_groups [
    "Procedure table",
    "Connect",
    "Authentication",
    "Node",
    "Domain",
    "Domain events",
    "Domain snapshots",
    "Domain checkpoints",
    "Network",
    "Network ports",
    "Network filters",
    "Network filter bindings",
    "Interfaces",
    "Storage pools",
    "Storage volumes",
    "Node devices",
    "Secrets"
  ]

  defp docs do
    [
      main: "readme",
      extras: ["README.md"],
      groups_for_docs:
        Enum.map(@doc_groups, fn title -> {title, fn meta -> meta[:group] == title end} end),
      groups_for_modules: [
        Daemon: [ExVirt.Daemon],
        RPC: [~r/^ExVirt\.RPC\./],
        # Listed one by one so the data types keep a group of their own. A
        # regular expression here would take them too.
        XDR: [
          ExVirt.XDR.DataDescription,
          ExVirt.XDR.Encoding,
          ExVirt.XDR.Encoding.Helpers,
          ExVirt.XDR.Resolver
        ],
        "XDR data types": [~r/^ExVirt\.XDR\.DataType/]
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:nimble_parsec, "~> 1.4", runtime: false},
      {:peer_bridge, github: "fhunleth/peer_bridge", runtime: false},
      {:stream_data, "~> 1.4", only: [:dev, :test]},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false, warn_if_outdated: true}
    ]
  end
end
