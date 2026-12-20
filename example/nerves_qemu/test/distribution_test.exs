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

      [hostname_one, hostname_two] =
        for peer <- [one, two] do
          address = ExVirt.Nerves.await_ip(peer, "eth0", &match?({192, 168, 105, _}, &1))
          hostname = :"nerves@#{:inet.ntoa(address)}"
          :peer.call(peer, System, :cmd, ["epmd", ["-daemon"]])

          {:ok, _} = :peer.call(peer, Node, :start, [hostname])
          :peer.call(peer, Node, :set_cookie, [test])

          hostname
        end

      assert {:ok, _} = :peer.call(one, NervesQemu.Gossip, :await_connect, [25_000], 30_000)
      assert {:ok, _} = :peer.call(one, NervesQemu.Gossip, :await_connect, [25_000], 30_000)

      assert [hostname_two] == :peer.call(one, Node, :list, [:connected])
      assert [hostname_one] == :peer.call(two, Node, :list, [:connected])
    end
  end
end
