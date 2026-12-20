defmodule NervesQemu.DistributionTest do
  use NervesQemu.VmCase, async: true

  alias ExVirt.Domain

  describe "libcluster" do
    setup context do
      require_vmnet!()

      vms =
        for i <- 1..2 do
          start_vm(context, "exvirt-vmnet-#{i}", interface: :socket_vmnet)
        end

      %{vms: vms}
    end

    test "eventually connects via gossip", %{vms: vms, test: test} do
      [one, two] =
        for vm <- vms do
          assert Domain.state(vm) == :running
          {:ok, pid} = ExVirt.Nerves.start_peer(vm, wait_boot: 30_000)
          pid
        end

      # The cookie is the test's own, so two tests gossiping on the segment at
      # the same time cannot join each other's cluster.
      [node_one, node_two] =
        for peer <- [one, two] do
          {:ok, node} =
            :peer.call(peer, NervesQemu.Gossip, :start_distribution, [test], 10_000)

          node
        end

      assert {:ok, _} = :peer.call(one, NervesQemu.Gossip, :await_connect, [10_000], 15_000)
      assert {:ok, _} = :peer.call(two, NervesQemu.Gossip, :await_connect, [10_000], 15_000)

      assert [node_two] == :peer.call(one, Node, :list, [:connected])
      assert [node_one] == :peer.call(two, Node, :list, [:connected])
    end
  end
end
