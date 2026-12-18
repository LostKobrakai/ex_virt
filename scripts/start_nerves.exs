# Runs the Nerves guest of `example/nerves_qemu` through the client.
#
#     mix run scripts/start_nerves.exs
#
# This is the QEMU command that system ships, written as a domain:
#
#     qemu-system-aarch64 -machine virt,accel=hvf -cpu host -smp 1 -m 256M
#       -kernel little_loader.elf
#       -netdev user,id=eth0,hostfwd=tcp:127.0.0.1:10022-:22
#       -device virtio-net-device,netdev=eth0,mac=fe:db:ed:de:d0:01
#       -global virtio-mmio.force-legacy=false
#       -drive if=none,file=virtual-disk.img,format=raw,id=vdisk
#       -device virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0
#       -nographic
#
# `accel=hvf` becomes `<domain type='hvf'>`, which this libvirt reports for
# aarch64, and `-cpu host` becomes a host-passthrough CPU. HVF emulates no
# GICv2, which is what libvirt gives the `virt` machine unless asked otherwise,
# so the interrupt controller is pinned to version 3.
#
# The console goes to a file rather than a pty, because reading a pty means
# `DOMAIN_OPEN_CONSOLE`, and that carries a stream the client cannot hold yet.
#
# The network and the disk both go through `<qemu:commandline>` rather than an
# `<interface>` and a `<disk>`. On the `virt` machine libvirt builds those as
# virtio-pci devices, and little_loader looks for virtio-mmio ones, so a
# libvirt-built disk leaves it reporting that it found no virtio blk device.
# libvirt also only takes `<portForward>` with the passt backend, which macOS
# has no build of.

alias ExVirt.RPC.Connection

slow = 120_000
example = Path.expand("example/nerves_qemu")
images = Path.expand("~/.nerves/artifacts/nerves_system_qemu_aarch64-0.5.5/images")
console = Path.join(example, "console.log")

for path <- [Path.join(images, "little_loader.elf"), Path.join(example, "virtual-disk.img")] do
  File.exists?(path) || raise "missing #{path}"
end

File.rm(console)

root = Path.expand("tmp/vm")

# The root is kept between runs, so a daemon from a previous one may still hold
# its socket and its pid file.
with {:ok, contents} <- File.read(Path.join(root, "run/libvirt/libvirtd.pid")),
     {pid, _rest} <- Integer.parse(String.trim(contents)) do
  System.cmd("kill", ["#{pid}"], stderr_to_stdout: true)
  Process.sleep(500)
end

daemon = ExVirt.Daemon.start!(root, idle_timeout_secs: 300)

{:ok, connection} =
  Connection.start_link(socket: daemon.socket, uri: "qemu:///session", handshake_timeout: slow)

xml = """
<domain type='hvf' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
  <name>exvirt-nerves</name>
  <memory unit='MiB'>256</memory>
  <vcpu>1</vcpu>
  <os>
    <type arch='aarch64' machine='virt'>hvm</type>
    <kernel>#{Path.join(images, "little_loader.elf")}</kernel>
  </os>
  <cpu mode='host-passthrough'/>
  <features>
    <gic version='3'/>
  </features>
  <devices>
    <emulator>/opt/homebrew/bin/qemu-system-aarch64</emulator>
    <serial type='file'>
      <source path='#{console}'/>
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
    <qemu:arg value='if=none,file=#{Path.join(example, "virtual-disk.img")},format=raw,id=vdisk'/>
    <qemu:arg value='-device'/>
    <qemu:arg value='virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0'/>
  </qemu:commandline>
</domain>
"""

ssh_open? = fn ->
  case :gen_tcp.connect(~c"127.0.0.1", 10_022, [:binary, active: false], 500) do
    {:ok, socket} ->
      :gen_tcp.close(socket)
      true

    {:error, _reason} ->
      false
  end
end

try do
  # Flag 2 is VIR_DOMAIN_START_AUTODESTROY, so the daemon stops the guest when
  # this connection closes however this script ends.
  case Connection.call(connection, :domain_create_xml, %{xml_desc: xml, flags: 2}, slow) do
    {:ok, %{dom: dom}} ->
      IO.puts("created #{dom.name} id=#{dom.id}")

      waited =
        Enum.find(1..60, fn second ->
          Process.sleep(1_000)
          ssh_open?.() or second == 60
        end)

      {:ok, state} = Connection.call(connection, :domain_get_state, %{dom: dom, flags: 0}, slow)
      IO.puts("state after #{waited}s: #{inspect(state)}")
      IO.puts("ssh on 127.0.0.1:10022: #{ssh_open?.()}")

      case File.read(console) do
        {:ok, text} when byte_size(text) > 0 ->
          IO.puts("--- console (last 25 lines) ---")
          text |> String.split("\n") |> Enum.take(-25) |> Enum.each(&IO.puts/1)

        _other ->
          IO.puts("console file is empty")
      end

      {:ok, nil} = Connection.call(connection, :domain_destroy, %{dom: dom}, slow)
      IO.puts("destroyed")

    {:error, error} ->
      IO.puts("create failed: #{inspect(error, printable_limit: 600)}")
  end
after
  Connection.close(connection)
  ExVirt.Daemon.stop(daemon, sweep: false)
end
