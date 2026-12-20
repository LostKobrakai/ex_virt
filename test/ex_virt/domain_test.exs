defmodule ExVirt.DomainTest do
  use ExVirt.DaemonCase, async: true

  alias ExVirt.Domain

  @xml """
  <domain type='test'>
    <name>guest</name>
    <memory unit='KiB'>65536</memory>
    <vcpu>1</vcpu>
    <os><type arch='i686'>hvm</type></os>
  </domain>
  """

  # The test driver rejects VIR_DOMAIN_START_AUTODESTROY, which the default
  # asks for. Its worlds are per connection anyway, so a guest here cannot
  # outlive the test that made it. `example/nerves_qemu` exercises the default
  # against a real hypervisor.
  @flags []

  setup %{daemon: daemon, world: world} do
    {:ok, domain} =
      Domain.start_link(socket: daemon.socket, uri: world, xml: @xml, flags: @flags)

    %{domain: domain}
  end

  describe "start_link/1" do
    test "creates the guest and reports what the daemon says", %{domain: domain} do
      assert Domain.state(domain) == :running
      assert %{name: "guest", uuid: _, id: _} = Domain.domain(domain)
      assert is_pid(Domain.connection(domain))
    end

    test "reads the guest's XML back", %{domain: domain} do
      assert {:ok, xml} = Domain.xml(domain)

      assert xml =~ "<name>guest</name>"
    end
  end

  describe "transitions" do
    test "follow the guest rather than the call", %{domain: domain} do
      assert :ok = Domain.suspend(domain)
      assert await(domain, :paused)

      assert :ok = Domain.resume(domain)
      assert await(domain, :running)
    end

    test "reach :shutoff once the guest stops", %{domain: domain} do
      assert :ok = Domain.destroy(domain)

      assert await(domain, :shutoff)
    end
  end

  describe "an operation the state does not allow" do
    test "is refused without reaching the daemon", %{domain: domain} do
      assert Domain.resume(domain) == {:error, {:invalid_state, :running}}

      assert :ok = Domain.suspend(domain)
      assert await(domain, :paused)

      assert Domain.suspend(domain) == {:error, {:invalid_state, :paused}}
      assert Domain.shutdown(domain) == {:error, {:invalid_state, :paused}}
    end

    test "is refused once the guest is gone", %{domain: domain} do
      assert :ok = Domain.destroy(domain)
      assert await(domain, :shutoff)

      assert Domain.suspend(domain) == {:error, {:invalid_state, :shutoff}}
      assert Domain.destroy(domain) == {:error, {:invalid_state, :shutoff}}
      assert Domain.state(domain) == :shutoff
    end
  end

  describe "the guest's life" do
    test "is tied to a connection this process owns", %{daemon: daemon, world: world} do
      {:ok, domain} =
        Domain.start_link(socket: daemon.socket, uri: world, xml: @xml, flags: @flags)

      connection = Domain.connection(domain)
      assert Process.alive?(connection)

      Process.unlink(domain)
      :ok = :gen_statem.stop(domain)

      # Closing it is what destroys the guest where the daemon supports
      # autodestroy, so the guest cannot outlive this process.
      refute Process.alive?(connection)
    end

    test "ends the process when the connection goes", %{daemon: daemon, world: world} do
      {:ok, domain} =
        Domain.start_link(socket: daemon.socket, uri: world, xml: @xml, flags: @flags)

      Process.unlink(domain)
      reference = Process.monitor(domain)

      :ok = ExVirt.RPC.Connection.close(Domain.connection(domain))

      assert_receive {:DOWN, ^reference, :process, ^domain, _reason}, 5_000
    end
  end

  # There are no notifications, so a change is waited for by asking.
  defp await(domain, state, attempts \\ 100) do
    50
    |> Stream.interval()
    |> Stream.take(attempts)
    |> Enum.find_value(fn _tick -> Domain.state(domain) == state end)
  end
end
