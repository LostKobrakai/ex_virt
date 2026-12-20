defmodule ExVirt do
  @moduledoc """
  Documentation for `ExVirt`.
  """

  def put_test_daemon(daemon) do
    :persistent_term.put({__MODULE__, :daemon}, daemon)
  end

  def fetch_test_daemon! do
    :persistent_term.get({__MODULE__, :daemon})
  end

  def accelerator(_vm_arch = "aarch64") do
    case {:os.type(), to_string(:erlang.system_info(:system_architecture))} do
      {{:unix, :darwin}, "aarch64" <> _} -> "hvf"
      {{:unix, :linux}, "aarch64" <> _} -> "kvm"
      {_os, _architecture} -> "qemu"
    end
  end

  def emulator!(_vm_arch = "aarch64") do
    System.find_executable("qemu-system-aarch64") ||
      raise "qemu-system-aarch64 is not on PATH. Install qemu."
  end

  # libvirt fills its capability cache the first time a guest is created, and
  # two created at that moment answer with `Duplicate hash table key`.
  def warm_capabilities(daemon, uri, arch) do
    {:ok, connection} =
      ExVirt.RPC.Connection.start_link(
        socket: daemon.socket,
        uri: uri,
        handshake_timeout: 20_000
      )

    {:ok, _capabilities} =
      ExVirt.RPC.Connection.call(
        connection,
        ExVirt.RPC.Remote.Connect.GetDomainCapabilities,
        %{
          emulatorbin: emulator!(arch),
          arch: arch,
          machine: "virt",
          virttype: accelerator(arch),
          flags: 0
        },
        30_000
      )

    ExVirt.RPC.Connection.close(connection)
  end
end
