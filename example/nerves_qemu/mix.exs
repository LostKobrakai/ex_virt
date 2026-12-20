defmodule NervesQemu.MixProject do
  use Mix.Project

  @app :nerves_qemu
  @version "0.1.0"
  @all_targets [:qemu_aarch64]

  def project do
    [
      app: @app,
      version: @version,
      elixir: "~> 1.20",
      archives: [nerves_bootstrap: "~> 1.17"],
      listeners: listeners(Mix.target(), Mix.env()),
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: releases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :runtime_tools],
      mod: {NervesQemu.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  def cli do
    [preferred_targets: [run: :host, test: :host]]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # Dependencies for all targets
      {:nerves, "~> 2.0-dev", runtime: false},
      {:logger_backends, "~> 1.0"},
      {:ring_logger, "~> 0.11.0"},
      {:toolshed, "~> 0.5.0"},
      {:libcluster, "~> 3.6"},
      {:ex_virt, path: "../../", only: [:dev, :test, :peer], runtime: false},

      # Lets a host node drive this one with `:peer` over the console tty.
      {:peer_bridge, github: "fhunleth/peer_bridge"},

      # Allow Nerves.Runtime on host to support development, testing and CI.
      # See config/host.exs for usage.
      {:nerves_runtime, "~> 0.13.12"},

      # Dependencies for all targets except :host
      {:nerves_pack, "~> 0.7.1", targets: @all_targets},

      # Dependencies for specific targets
      # NOTE: It's generally low risk and recommended to follow minor version
      # bumps to Nerves systems. Since these include Linux kernel and Erlang
      # version updates, please review their release notes in case
      # changes to your application are needed.
      {:nerves_system_qemu_aarch64, "~> 0.1", runtime: false, targets: :qemu_aarch64}
    ]
  end

  def releases do
    # Erlang distribution is not started automatically.
    # See https://nerves-pack.hexdocs.pm/readme.html#erlang-distribution
    [
      nerves_qemu: [
        overwrite: true,
        cookie: "#{@app}_cookie",
        include_erts: &Nerves.erts/0,
        steps: steps(Mix.env()),
        strip_beams: Mix.env() == :prod or [keep: ["Docs"]]
      ]
    ]
  end

  # `MIX_ENV=peer` builds a firmware whose BEAM comes up as a `:peer` node
  # waiting for a host to attach, rather than running a shell. The rest of that
  # follows from the same environment, in config/target.exs and rel/vm.args.eex.
  defp steps(:peer), do: [&Nerves.init_release/1, &ExVirt.Nerves.install_peer_bridge/1, :assemble]
  defp steps(_env), do: [&Nerves.init_release/1, :assemble]

  # Uncomment the following line if using Phoenix > 1.8.
  # defp listeners(:host, :dev), do: [Phoenix.CodeReloader]
  defp listeners(_, _), do: []
end
