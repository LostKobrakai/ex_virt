if Code.ensure_loaded?(VintageNet) do
  defmodule NervesQemu.Gossip do
    def child_spec(_) do
      topologies = [
        gossip_example: [
          strategy: Cluster.Strategy.Gossip,
          config: [
            port: 45892,
            if_addr: "0.0.0.0",
            multicast_addr: "255.255.255.255",
            broadcast_only: true
          ]
        ]
      ]

      Cluster.Supervisor.child_spec([topologies, [name: MyApp.ClusterSupervisor]])
    end

    @doc """
    Starts distribution, naming this node after its address on `interface`.

    The name holds an address rather than the hostname because nothing on a
    guest resolves one: `/etc/erl_inetrc` looks in `/etc/hosts` and then DNS,
    and `mdns_lite` answers other machines' queries without resolving any. The
    gossip strategy sends `Node.self/0` and every receiver calls
    `Node.connect/1` with it, so the name has to work as it stands.

    `cookie` is set once the node is alive, since both forms of
    `:erlang.set_cookie` raise before that. It is also what keeps one cluster
    off another: the strategy broadcasts, so every guest on the segment sees
    every other, and only a matching cookie lets them connect.

    Waits for the interface to take an address, which it does once DHCP
    answers.
    """
    def start_distribution(cookie, interface \\ "eth0", timeout \\ 30_000) do
      System.cmd("epmd", ["-daemon"])

      with {:ok, address} <- await_address(interface, timeout),
           {:ok, _} <- Node.start(:"nerves@#{:inet.ntoa(address)}") do
        Node.set_cookie(cookie)
        {:ok, Node.self()}
      end
    end

    defp await_address(interface, timeout) do
      property = ["interface", interface, "addresses"]

      :ok = VintageNet.subscribe(property)

      ref = make_ref()
      timer = Process.send_after(self(), {:give_up, ref}, timeout)

      result = receive_address(property, ref)

      Process.cancel_timer(timer)

      :ok = VintageNet.unsubscribe(property)

      result
    end

    defp receive_address(property, ref) do
      case ipv4(VintageNet.get(property)) do
        nil ->
          receive do
            {VintageNet, ^property, _old, _new, _meta} -> receive_address(property, ref)
            {:give_up, ^ref} -> {:error, {:no_address, property}}
          end

        address ->
          {:ok, address}
      end
    end

    defp ipv4(nil), do: nil

    defp ipv4(addresses) do
      Enum.find_value(addresses, fn
        %{family: :inet, address: address} -> address
        _other -> nil
      end)
    end

    def await_connect(timeout) do
      :ok = :net_kernel.monitor_nodes(true)

      case Node.list() do
        [node | _] ->
          {:ok, node}

        [] ->
          receive do
            {:nodeup, node} -> {:ok, node}
          after
            timeout -> {:error, :timeout}
          end
      end
    end
  end
end
