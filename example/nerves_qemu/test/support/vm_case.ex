defmodule NervesQemu.VmCase do
  @moduledoc """
  What a test needs to run a guest, so each one says what it starts.

  `start_vm/3` gives a guest a disk of its own: a copy-on-write overlay of
  the image `test/test_helper.exs` wrote once, under a directory named after
  the guest, so two guests do not meet. An overlay costs a couple
  of hundred kilobytes, so a suite with many guests does not write the
  firmware once per test, and writes stay in the overlay where one guest
  cannot reach another's.

  A guest is created with `:start_autodestroy` and the process holding it is
  linked to the test, so nothing outlives the test that asked for it.
  """

  use ExUnit.CaseTemplate

  alias ExVirt.Domain

  @vmnet_socket "/opt/homebrew/var/run/socket_vmnet"

  using do
    quote do
      @moduletag :tmp_dir

      import NervesQemu.VmCase
    end
  end

  setup do
    {:ok,
     daemon: ExVirt.fetch_test_daemon!(),
     paths: Application.fetch_env!(:nerves_qemu, :paths),
     base_disk: Application.fetch_env!(:nerves_qemu, :base_disk)}
  end

  @doc """
  Starts a guest named `name`.

  Takes the test context, which carries the daemon to talk to, the paths
  `test/test_helper.exs` set up and the directory the disk goes in. `name`
  gains a suffix drawn from the test, so it names one guest on the daemon
  even while other tests run.

  ## Options

    * `:interface` - `:user` for QEMU's own stack, or `:socket_vmnet` for the
      vmnet segment. Defaults to `:user`.

  """
  @spec start_vm(map(), String.t(), keyword()) :: pid()
  def start_vm(context, name, opts \\ []) do
    %{
      daemon: daemon,
      paths: paths,
      base_disk: base,
      tmp_dir: tmp_dir
    } = context

    # libvirt keys domains by name and a session daemon holds one namespace
    # for all of them, so two tests running at once need different ones. The
    # hash is of the test, which is what tells those two apart.
    name = "#{name}-#{:erlang.phash2({context.module, context.test})}"

    xml =
      ExVirt.Nerves.domain_xml(
        name: name,
        disk: disk(Path.join(tmp_dir, name), base),
        system: Map.fetch!(paths, "system"),
        interface: interface(Keyword.get(opts, :interface, :user))
      )

    {:ok, vm} =
      Domain.start_link(
        socket: daemon.socket,
        uri: "qemu:///session",
        xml: xml,
        connection: [handshake_timeout: 10_000]
      )

    vm
  end

  @doc """
  Refuses to go on unless the vmnet daemon is there, naming how to start it.
  """
  @spec require_vmnet!() :: :ok
  def require_vmnet! do
    if not File.exists?(@vmnet_socket) do
      raise "socket_vmnet is not running. Start it with `sudo brew services start socket_vmnet`."
    end

    :ok
  end

  defp disk(root, base) do
    File.mkdir_p!(root)

    path = Path.join(root, "disk.qcow2")

    {output, status} =
      System.cmd("qemu-img", ["create", "-f", "qcow2", "-F", "raw", "-b", base, path],
        stderr_to_stdout: true
      )

    if status != 0, do: raise("qemu-img failed: #{output}")

    path
  end

  defp interface(:user), do: :user
  defp interface(:socket_vmnet), do: {:socket_vmnet, @vmnet_socket}
end
