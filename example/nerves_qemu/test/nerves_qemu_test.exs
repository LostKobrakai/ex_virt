defmodule NervesQemuTest do
  use ExUnit.Case

  alias ExVirt.RPC.Connection

  setup context do
    daemon = ExVirt.fetch_test_daemon!()

    disk = create_img(context.tmp_dir)

    {:ok, connection} =
      Connection.start_link(
        socket: daemon.socket,
        uri: "qemu:///session",
        handshake_timeout: 10_000
      )

    {:ok, %{dom: dom}} =
      Connection.call(
        connection,
        :domain_create_xml,
        %{xml_desc: domain_xml("exvirt-peer", disk), flags: 2},
        10_000
      )

    {:ok, %{xml: xml}} =
      Connection.call(connection, :domain_get_xml_desc, %{dom: dom, flags: 0}, 10_00)

    [_all, pty] = Regex.run(~r{<serial type='pty'>.*?<source path='([^']+)'}s, xml)

    %{pty: pty}
  end

  @tag tmp_dir: true
  test "peer vm", %{pty: pty} do
    {:ok, pid} = ExVirt.Nerves.start_peer(pty, wait_boot: 30_000)

    assert %{} = :peer.call(pid, Nerves.Runtime.KV, :get_all, []) |> IO.inspect()
  end

  def domain_xml(name, disk) do
    """
    <domain type='hvf' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
      <name>#{name}</name>
      <memory unit='MiB'>256</memory>
      <vcpu>1</vcpu>
      <os>
        <type arch='aarch64' machine='virt'>hvm</type>
        <kernel>#{Path.expand("~/.nerves/artifacts/nerves_system_qemu_aarch64-0.5.5/images/little_loader.elf")}</kernel>
      </os>
      <cpu mode='host-passthrough'/>
      <features>
        <gic version='3'/>
      </features>
      <devices>
        <emulator>/opt/homebrew/bin/qemu-system-aarch64</emulator>
        <serial type='pty'>
          <target port='0'/>
        </serial>
      </devices>
      <qemu:commandline>
        <qemu:arg value='-netdev'/>
        <qemu:arg value='user,id=eth0,hostfwd=tcp:127.0.0.1:10022-:22'/>
        <qemu:arg value='-device'/>
        <qemu:arg value='virtio-net-device,netdev=eth0,mac=fe:db:ed:de:d0:01'/>
        <qemu:arg value='-global'/>
        <qemu:arg value='virtio-mmio.force-legacy=false'/>
        <qemu:arg value='-drive'/>
        <qemu:arg value='if=none,file=#{disk},format=raw,id=vdisk'/>
        <qemu:arg value='-device'/>
        <qemu:arg value='virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0'/>
      </qemu:commandline>
    </domain>
    """
  end

  def create_img(root) do
    # Built by test_helper.exs, which sets both of these. This runs on the host,
    # so Mix.Project.build_path/0 here would name the host build instead.
    fw_path = "_build/qemu_aarch64_peer/nerves/images/nerves_qemu.fw"
    disk_path = Path.join(root, "virtual-disk.img")

    {_, 0} =
      System.cmd("fwup", ["-a", "-i", fw_path, "-d", disk_path, "-t", "complete"])

    disk_path
  end
end
