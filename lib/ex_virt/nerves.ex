defmodule ExVirt.Nerves do
  alias ExVirt.Nerves.MAC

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
  Attaches to the node a Nerves guest runs on.

  PeerBridge frames the console on both sides, so the guest's own BEAM is the
  peer node. It is reached over that console rather than over distribution, and
  so it has no name: `:peer.start/1` reports `:nonode@nohost` for it, which this
  drops.
  """
  @spec start_peer(:gen_statem.server_ref(), keyword() | map()) :: {:ok, pid()} | {:error, term()}
  def start_peer(domain, opts \\ []) do
    with {:ok, pty} <- ExVirt.Domain.console_pty(domain) do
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

  @qemu_ns "http://libvirt.org/schemas/domain/qemu/1.0"

  @doc """
  Builds the domain XML for a Nerves guest under QEMU.

  ## Options

    * `:name` - what libvirt calls the guest. Required.
    * `:disk` - the image holding the firmware, as `fwup` wrote it or as a
      copy-on-write overlay of one. Required.
    * `:system` - the Nerves system's artifact directory, which holds the
      loader the guest boots through. `mix ex_virt.nerves` reports it.
      Required.
    * `:arch` - the guest's architecture. Defaults to `"aarch64"`.
    * `:memory` - MiB of RAM. Defaults to 256.
    * `:disk_format` - how QEMU reads the image. Defaults to `"qcow2"`.
    * `:mac` - the interface's hardware address. Defaults to the next one
      `ExVirt.Nerves.MAC` hands out, which has to be running.
    * `:interface` - `:user` for QEMU's own stack, which reaches the internet
      and nothing else, or `{:socket_vmnet, socket}` for a real routable
      network. Defaults to `:user`.

  ## Why the disk is a QEMU argument

  A Nerves system boots through `little_loader.elf`, which only probes the
  first virtio-mmio slot, and QEMU presents that transport as legacy unless
  told otherwise. libvirt can put a disk on virtio-mmio but cannot pin the
  slot, and has no XML at all for a QEMU global, so the disk goes through
  `<qemu:commandline>` beside `-global virtio-mmio.force-legacy=false`.
  """
  @spec domain_xml(keyword()) :: String.t()
  def domain_xml(opts) do
    arch = Keyword.get(opts, :arch, "aarch64")
    disk = Keyword.fetch!(opts, :disk)
    loader = Path.join(Keyword.fetch!(opts, :system), "images/little_loader.elf")
    mac = Keyword.get_lazy(opts, :mac, &MAC.next/0)
    {interface, net_args} = network(Keyword.get(opts, :interface, :user), mac)

    {:domain, %{type: ExVirt.accelerator(arch), "xmlns:qemu": @qemu_ns},
     [
       {:name, nil, Keyword.fetch!(opts, :name)},
       {:memory, %{unit: "MiB"}, Keyword.get(opts, :memory, 256)},
       {:vcpu, nil, 1},
       {:os, nil,
        [
          {:type, %{arch: arch, machine: "virt"}, "hvm"},
          {:kernel, nil, loader}
        ]},
       {:cpu, %{mode: "host-passthrough"}, nil},
       {:features, nil, [{:gic, %{version: "3"}, nil}]},
       {:devices, nil,
        [
          {:emulator, nil, ExVirt.emulator!(arch)},
          {:serial, %{type: "pty"}, [{:target, %{port: 0}, nil}]}
        ] ++ interface},
       {:"qemu:commandline", nil,
        qemu_args(net_args ++ disk_args(disk, Keyword.get(opts, :disk_format, "qcow2")))}
     ]}
    |> XmlBuilder.generate()
  end

  # libvirt has an element for QEMU's own network stack but none for a unix
  # socket netdev, which is why one answers with devices and the other with
  # arguments.
  defp network(:user, mac) do
    {[
       {:interface, %{type: "user"},
        [{:mac, %{address: mac}, nil}, {:model, %{type: "virtio"}, nil}]}
     ], []}
  end

  defp network({:socket_vmnet, socket}, mac) do
    {[],
     [
       "-netdev",
       "stream,id=net0,addr.type=unix,addr.path=#{socket}",
       "-device",
       "virtio-net-pci,netdev=net0,mac=#{mac}"
     ]}
  end

  defp disk_args(disk, format) do
    [
      "-global",
      "virtio-mmio.force-legacy=false",
      "-drive",
      "if=none,file=#{disk},format=#{format},id=vdisk",
      "-device",
      "virtio-blk-device,drive=vdisk,bus=virtio-mmio-bus.0"
    ]
  end

  defp qemu_args(args) do
    Enum.map(args, fn arg -> {:"qemu:arg", %{value: arg}, nil} end)
  end
end
