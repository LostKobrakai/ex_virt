defmodule NervesQemuTest do
  use ExUnit.Case

  alias ExVirt.Constants.DomainCreateFlags
  alias ExVirt.Nerves.MAC
  alias ExVirt.RPC.Connection
  alias ExVirt.RPC.Remote

  @vmnet_socket "/opt/homebrew/var/run/socket_vmnet"

  describe "one" do
    setup context do
      connection = connect()
      disk = create_img(context.tmp_dir)

      pty = add_domain_and_query_pty(connection, "exvirt-peer", disk, interface: :user)

      %{pty: pty}
    end

    @tag tmp_dir: true
    test "peer vm", %{pty: pty} do
      {:ok, pid} = ExVirt.Nerves.start_peer(pty, wait_boot: 30_000)

      assert %{} = :peer.call(pid, Nerves.Runtime.KV, :get_all, [])
    end
  end

  describe "vmnet" do
    setup context do
      unless File.exists?(@vmnet_socket) do
        raise "socket_vmnet is not running. Start it with `sudo brew services start socket_vmnet`."
      end

      connection = connect()

      ptys =
        for i <- 1..2 do
          disk = create_img(Path.join(context.tmp_dir, "guest#{i}"))

          add_domain_and_query_pty(connection, "exvirt-vmnet-#{i}", disk,
            interface: :socket_vmnet
          )
        end

      %{ptys: ptys}
    end

    @tag tmp_dir: true
    test "guests take dhcp and answer the host", %{ptys: ptys} do
      [one, two] =
        for pty <- ptys do
          {:ok, pid} = ExVirt.Nerves.start_peer(pty, wait_boot: 30_000)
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

  defp create_img(root) do
    File.mkdir_p!(root)

    disk_path = Path.join(root, "virtual-disk.img")

    {_, 0} =
      System.cmd("fwup", ["-a", "-i", path("firmware"), "-d", disk_path, "-t", "complete"])

    disk_path
  end

  defp connect do
    daemon = ExVirt.fetch_test_daemon!()

    {:ok, connection} =
      Connection.start_link(
        socket: daemon.socket,
        uri: "qemu:///session",
        handshake_timeout: 10_000
      )

    connection
  end

  defp add_domain_and_query_pty(connection, name, disk, opts) do
    {:ok, %{dom: dom}} =
      Connection.call(
        connection,
        Remote.Domain.CreateXml,
        %{
          xml_desc: domain_xml(name, disk, opts),
          flags: DomainCreateFlags.bitmask([:start_autodestroy])
        },
        10_000
      )

    {:ok, %{xml: xml}} =
      Connection.call(connection, Remote.Domain.GetXmlDesc, %{dom: dom, flags: 0}, 10_00)

    [_all, pty] = Regex.run(~r{<serial type='pty'>.*?<source path='([^']+)'}s, xml)
    pty
  end

  defp domain_xml(name, disk, opts) do
    {interface, net_args} = network(Keyword.fetch!(opts, :interface))

    """
    <domain type='#{domain_type()}' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
      <name>#{name}</name>
      <memory unit='MiB'>256</memory>
      <vcpu>1</vcpu>
      <os>
        <type arch='aarch64' machine='virt'>hvm</type>
        <kernel>#{little_loader()}</kernel>
      </os>
      <cpu mode='host-passthrough'/>
      <features>
        <gic version='3'/>
      </features>
      <devices>
        <emulator>#{emulator()}</emulator>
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

  # The guest is aarch64, so a host of another architecture has nothing to
  # accelerate it with and libvirt runs it under emulation instead.
  defp domain_type do
    case {:os.type(), to_string(:erlang.system_info(:system_architecture))} do
      {{:unix, :darwin}, "aarch64" <> _} -> "hvf"
      {{:unix, :linux}, "aarch64" <> _} -> "kvm"
      {_os, _architecture} -> "qemu"
    end
  end

  defp emulator do
    System.find_executable("qemu-system-aarch64") ||
      raise "qemu-system-aarch64 is not on PATH. Install qemu."
  end

  # little_loader only probes the first virtio-mmio slot, and QEMU presents that
  # transport as legacy unless told otherwise. libvirt can place a disk on mmio
  # but cannot pin the slot or set a QEMU global, so the disk stays here.
  defp disk_args(disk) do
    [
      "-global",
      "virtio-mmio.force-legacy=false",
      "-drive",
      "if=none,file=#{disk},format=raw,id=vdisk",
      "-device",
      "virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0"
    ]
  end

  defp qemu_args(args) do
    Enum.map_join(args, "\n", fn arg -> "    <qemu:arg value='#{arg}'/>" end)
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
