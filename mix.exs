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

  # `ExVirt.RPC.Remote` puts every procedure in a module under the group it
  # belongs to. Listing the groups here gives each namespace a section of its
  # own, in the order they belong in. A project configuration is read before
  # that module compiles, so it cannot ask the generator for them.
  @procedure_groups [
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
      # The sidebar carries 456 procedures, so it shows each one as the name it
      # has inside its group rather than repeating the namespace on every line.
      nest_modules_by_prefix: [
        ExVirt.Constants,
        ExVirt.XDR.DataType | Enum.map(@procedure_groups, &prefix/1)
      ],
      groups_for_modules:
        [
          Daemon: [ExVirt.Daemon],
          Domain: [ExVirt.Domain],
          # Listed one by one so the generated procedures do not land here. A
          # regular expression over the namespace would take all 456 of them.
          RPC: [
            ExVirt.RPC.Connection,
            ExVirt.RPC.Description,
            ExVirt.RPC.Error,
            ExVirt.RPC.Event,
            ExVirt.RPC.Message,
            ExVirt.RPC.Procedure,
            ExVirt.RPC.ProcedureAnnotations,
            ExVirt.RPC.Remote,
            ExVirt.RPC.Remote.Generator,
            ExVirt.RPC.Remote.Types
          ],
          Constants: [
            ExVirt.Constants,
            ExVirt.Constants.Enum,
            ExVirt.Constants.Parser
          ],
          "libvirt enumerations": [~r/^ExVirt\.Constants\./],
          XDR: [
            ExVirt.XDR.DataDescription,
            ExVirt.XDR.Encoding,
            ExVirt.XDR.Encoding.Helpers,
            ExVirt.XDR.Resolver
          ],
          "XDR data types": [~r/^ExVirt\.XDR\.DataType/]
        ] ++ Enum.map(@procedure_groups, &{:"Procedures: #{&1}", [namespace(&1)]})
    ]
  end

  defp prefix(label) do
    Module.concat(
      ExVirt.RPC.Remote,
      label |> String.split(" ") |> Enum.map_join(&String.capitalize/1)
    )
  end

  defp namespace(label), do: ~r/^#{Regex.escape(inspect(prefix(label)))}\./

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :xmerl]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:nerves, "~> 2.0-dev", runtime: false},
      {:nimble_parsec, "~> 1.4", runtime: false},
      {:xml_builder, "~> 2.4"},
      {:peer_bridge, github: "fhunleth/peer_bridge", runtime: false},
      {:stream_data, "~> 1.4", only: [:dev, :test]},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false, warn_if_outdated: true}
    ]
  end
end
