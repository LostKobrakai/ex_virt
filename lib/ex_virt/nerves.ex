defmodule ExVirt.Nerves do
  def install_peer_bridge(%Mix.Release{} = release) do
    peer_bridge_app = release.applications[:peer_bridge]

    bin_dir = Path.join(release.path, "bin")
    File.mkdir_p!(bin_dir)

    target = Path.join(bin_dir, "peer_bridge")

    source =
      Path.join([
        "../lib",
        "peer_bridge-#{peer_bridge_app[:vsn]}",
        "priv/peer_bridge"
      ])

    _ = File.rm(target)
    File.ln_s!(source, target)

    release
  end

  @doc """
  Attaches to the node a Nerves guest runs on `pty`.

  PeerBridge frames the console on both sides, so the guest's own BEAM is the
  peer node. It is reached over that console rather than over distribution, and
  so it has no name: `:peer.start/1` reports `:nonode@nohost` for it, which this
  drops.
  """
  def start_peer(pty, opts \\ []) do
    bridge = Path.join(Application.app_dir(:peer_bridge), "priv/peer_bridge")

    opts
    |> Enum.into(%{
      connection: :standard_io,
      exec: {String.to_charlist(bridge), [~c"--raw-to-link", ~c"-d", String.to_charlist(pty)]}
    })
    |> :peer.start()
    |> case do
      {:ok, pid, _nonode} -> {:ok, pid}
      other -> other
    end
  end

  def await_ip(pid, interface, condition, opts \\ []) when is_function(condition, 1) do
    interval = Keyword.get(opts, :interval, 100)
    attempts = Keyword.get(opts, :attempts, 300)
    interface_cl = String.to_charlist(interface)

    address =
      interval
      |> Stream.interval()
      |> Stream.take(attempts)
      |> Enum.find_value(fn _ ->
        {:ok, interfaces} = :peer.call(pid, :inet, :getifaddrs, [])
        {_name, opts} = List.keyfind(interfaces, interface_cl, 0)

        opts
        |> Keyword.get_values(:addr)
        |> Enum.find(condition)
      end)

    if is_nil(address) do
      raise "Interface #{interface} never took an address matching the provided condition."
    end

    address
  end
end
