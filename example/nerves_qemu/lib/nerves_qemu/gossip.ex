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
