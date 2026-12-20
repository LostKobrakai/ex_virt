defmodule NervesQemuTest do
  use ExUnit.Case

  alias ExVirt.Domain
  alias ExVirt.Nerves.MAC
  alias ExVirt.RPC.Stream

  @vmnet_socket "/opt/homebrew/var/run/socket_vmnet"

  describe "one" do
    setup context do
      disk = create_img(context.tmp_dir)
      vm = start_domain("exvirt-peer", disk, interface: :user)

      %{vm: vm}
    end

    @tag tmp_dir: true
    test "peer vm", %{vm: vm} do
      # The state comes from a lifecycle event the daemon sent, so this is the
      # event path working against a real hypervisor rather than the test
      # driver.
      assert Domain.state(vm) == :running

      {:ok, pid} = ExVirt.Nerves.start_peer(pty(vm), wait_boot: 30_000)

      assert %{} = :peer.call(pid, Nerves.Runtime.KV, :get_all, [])
    end
  end

  describe "console" do
    setup context do
      disk = create_img(context.tmp_dir)
      # No peer attached: `peer_bridge` would be holding the same console.
      vm = start_domain("exvirt-console", disk, interface: :user)

      %{vm: vm}
    end

    @tag tmp_dir: true
    test "carries the guest's bytes over the connection", %{vm: vm} do
      assert {:ok, console} = Domain.console(vm)
      assert is_integer(Stream.serial(console))

      # The guest boots into peer_bridge, whose console is a framed channel
      # rather than a terminal, so these are its bytes and not a prompt.
      assert {:ok, bytes} = Stream.recv(console, 30_000)
      assert byte_size(bytes) > 0

      assert :ok = Stream.send(console, "\n")

      # Closing the console leaves the guest alone, which is the whole reason
      # it runs on a connection of its own.
      :ok = Stream.close(console)
      assert Domain.state(vm) == :running
    end
  end

  describe "vmnet" do
    setup context do
      unless File.exists?(@vmnet_socket) do
        raise "socket_vmnet is not running. Start it with `sudo brew services start socket_vmnet`."
      end

      vms =
        for i <- 1..2 do
          disk = create_img(Path.join(context.tmp_dir, "guest#{i}"))
          start_domain("exvirt-vmnet-#{i}", disk, interface: :socket_vmnet)
        end

      %{vms: vms}
    end

    @tag tmp_dir: true
    test "guests take dhcp and answer the host", %{vms: vms} do
      [one, two] =
        for vm <- vms do
          assert Domain.state(vm) == :running
          {:ok, pid} = ExVirt.Nerves.start_peer(pty(vm), wait_boot: 30_000)
          pid
        end

      # Nothing configures these. The firmware asks for DHCP on eth0 and bootpd
      # answers, so an address here means the guest is on the vmnet segment.
      address_one = ExVirt.Nerves.await_ip(one, "eth0", &match?({192, 168, 105, _}, &1))
      address_two = ExVirt.Nerves.await_ip(two, "eth0", &match?({192, 168, 105, _}, &1))

      refute address_one == address_two

      receiver = udp_receiver(two, 4000)
      udp_send(one, address_two, 4000, "hello from one")
      assert {:ok, {^address_one, _, "hello from one"}} = Task.await(receiver, 25_000)

      # Last, because it is the only part that needs anything of the host.
      receiver = udp_receiver(one, 4000)
      host_udp_send(address_one, 4000, "hello from the host")
      assert {:ok, {{192, 168, 105, _}, _, "hello from the host"}} = Task.await(receiver, 25_000)
    end
  end

  # A copy-on-write overlay of the image test_helper.exs wrote, so a guest
  # costs a couple of hundred kilobytes and no time worth measuring however
  # large the firmware is. Writes stay in the overlay, so guests sharing the
  # base cannot reach each other's.
  defp create_img(root) do
    File.mkdir_p!(root)

    base = Application.fetch_env!(:nerves_qemu, :base_disk)
    disk_path = Path.join(root, "disk.qcow2")

    {output, status} =
      System.cmd("qemu-img", ["create", "-f", "qcow2", "-F", "raw", "-b", base, disk_path],
        stderr_to_stdout: true
      )

    if status != 0, do: raise("qemu-img failed: #{output}")

    disk_path
  end

  # One process and one connection per guest, which is also what destroys it:
  # the default flags carry `:start_autodestroy`, so a guest cannot outlive
  # the test that started it.
  defp start_domain(name, disk, opts) do
    daemon = ExVirt.fetch_test_daemon!()

    {:ok, vm} =
      Domain.start_link(
        socket: daemon.socket,
        uri: "qemu:///session",
        xml: domain_xml(name, disk, opts),
        connection: [handshake_timeout: 10_000]
      )

    vm
  end

  # libvirt allocates the console pty as the guest starts, so it appears in
  # the live XML rather than in what the domain was created from.
  defp pty(vm) do
    {:ok, xml} = Domain.xml(vm)

    [_all, pty] = Regex.run(~r{<serial type='pty'>.*?<source path='([^']+)'}s, xml)
    pty
  end

  defp domain_xml(name, disk, opts) do
    {interface, net_args} = network(Keyword.fetch!(opts, :interface))
    accelerator = ExVirt.accelerator("aarch64")
    emulator = ExVirt.emulator!("aarch64")

    """
    <domain type='#{accelerator}' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
      <name>#{escape(name)}</name>
      <memory unit='MiB'>256</memory>
      <vcpu>1</vcpu>
      <os>
        <type arch='aarch64' machine='virt'>hvm</type>
        <kernel>#{escape(little_loader())}</kernel>
      </os>
      <cpu mode='host-passthrough'/>
      <features>
        <gic version='3'/>
      </features>
      <devices>
        <emulator>#{escape(emulator)}</emulator>
        <serial type='pty'>
          <target port='0'/>
        </serial>
    #{interface}
      </devices>
      <qemu:commandline>
    #{qemu_args(net_args ++ disk_args(disk))}
      </qemu:commandline>
    </domain>
    """
  end

  # Returns the devices fragment and the QEMU arguments for a network backend.
  #
  # `:user` is QEMU's own stack. It reaches the internet and nothing else, so a
  # guest on it is alone.
  #
  # `:socket_vmnet` reaches a real routable network. A daemon running as root
  # holds the vmnet interface and hands frames to unprivileged QEMU over a unix
  # socket. macOS bootpd serves DHCP on that segment, the host sits on the
  # gateway address, and the host can address a guest back. libvirt has an
  # element for the first backend but none for a unix socket netdev, which is
  # why one returns a fragment and the other returns arguments.
  defp network(:user) do
    {"""
     <interface type='user'>
       <mac address='#{MAC.next()}'/>
       <model type='virtio'/>
     </interface>
     """, []}
  end

  defp network(:socket_vmnet) do
    {"",
     [
       "-netdev",
       "stream,id=net0,addr.type=unix,addr.path=#{@vmnet_socket}",
       "-device",
       "virtio-net-pci,netdev=net0,mac=#{MAC.next()}"
     ]}
  end

  # The loader of the Nerves system the firmware was built against, which boots
  # it from the disk.
  defp little_loader, do: Path.join(path("system"), "images/little_loader.elf")

  defp path(key) do
    :nerves_qemu
    |> Application.fetch_env!(:paths)
    |> Map.fetch!(key)
  end

  # little_loader only probes the first virtio-mmio slot, and QEMU presents that
  # transport as legacy unless told otherwise. libvirt can place a disk on mmio
  # but cannot pin the slot or set a QEMU global, so the disk stays here.
  defp disk_args(disk) do
    [
      "-global",
      "virtio-mmio.force-legacy=false",
      "-drive",
      "if=none,file=#{disk},format=qcow2,id=vdisk",
      "-device",
      "virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0"
    ]
  end

  defp qemu_args(args) do
    Enum.map_join(args, "\n", fn arg -> "    <qemu:arg value='#{escape(arg)}'/>" end)
  end

  # A path reaches the XML from a directory ExUnit names after the test, so
  # it carries whatever the test is called. An apostrophe in one would end an
  # attribute early.
  defp escape(value) do
    value
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("'", "&apos;")
    |> String.replace("\"", "&quot;")
  end

  defp host_udp_send(address, port, payload) do
    # The receiver opens its socket from another process, so give it a moment.
    Process.sleep(1_000)

    {:ok, socket} = :gen_udp.open(0, [:binary])
    result = :gen_udp.send(socket, address, port, payload)
    :gen_udp.close(socket)

    # macOS grants local network access per application, and refuses with
    # EHOSTUNREACH until the application that launched this suite holds it. The
    # grant follows the terminal or editor, not the beam, so the same checkout
    # passes from one and fails from another. Apple's own binaries are exempt,
    # which is why the guest still answers `ping` and `nc` either way.
    case result do
      :ok ->
        :ok

      {:error, :ehostunreach} ->
        flunk("""
        The beam cannot reach #{:inet.ntoa(address)}, which answers ping from the same host.

        Grant the application that runs this suite access under
        System Settings > Privacy & Security > Local Network.
        """)

      {:error, reason} ->
        flunk("sending to #{:inet.ntoa(address)} failed with #{inspect(reason)}")
    end
  end

  # The socket has to outlive the call that opens it, so the guest blocks in
  # recv while this returns. `Code.eval_string` keeps both in one call, which
  # leaves one process in the guest holding the socket.
  defp udp_receiver(pid, port) do
    Task.async(fn ->
      {result, _bindings} =
        :peer.call(
          pid,
          Code,
          :eval_string,
          [
            """
            {:ok, socket} = :gen_udp.open(#{port}, [:binary, active: false])
            result = :gen_udp.recv(socket, 0, 15_000)
            :gen_udp.close(socket)
            result
            """
          ],
          20_000
        )

      result
    end)
  end

  defp udp_send(pid, address, port, payload) do
    # The receiver opens its socket from another process, so give it a moment.
    Process.sleep(1_000)

    :peer.call(pid, Code, :eval_string, [
      """
      {:ok, socket} = :gen_udp.open(0, [:binary])
      :gen_udp.send(socket, #{inspect(address)}, #{port}, #{inspect(payload)})
      """
    ])
  end
end
