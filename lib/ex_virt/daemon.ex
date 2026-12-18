defmodule ExVirt.Daemon do
  @moduledoc """
  Runs an isolated `libvirtd`.

  Configuration, logs and driver state sit under `root`. The socket and PID
  file sit under a runtime directory, which defaults to `<root>/run`. Daemons
  with different directories share nothing, so several can run side by side.

  A unix socket path is limited to around 100 bytes, and the socket lands at
  `<runtime_dir>/libvirt/libvirt-sock`. Point `:runtime_dir` at a short path
  when `root` is deep. The system temporary directory on macOS spends about half
  the budget on its own, as do the per-test directories that ExUnit's `:tmp_dir`
  tag creates. A path that does not fit makes `libvirtd` exit with `Unable to
  initialize network sockets`.

  `start!/2` runs the monolithic `libvirtd`, not a per-driver daemon. Only
  `libvirtd` serves the `test:///` driver: `virtqemud` accepts no driver type
  but its own, and `virtproxyd` calls `virConnectSetIdentity`, which the test
  driver does not implement.

  The daemon exits once `:idle_timeout_secs` passes with no client connected.
  That timer stops while any client is connected, so a daemon in use stays up,
  and a daemon whose caller exited first shuts down on its own. Both directories
  outlive the process, so `sweep!/2` removes the directories of a daemon that
  already exited.
  """

  @enforce_keys [:root, :runtime_dir, :socket, :os_pid]
  defstruct [:root, :runtime_dir, :socket, :os_pid]

  @type t :: %__MODULE__{
          root: Path.t(),
          runtime_dir: Path.t(),
          socket: Path.t(),
          os_pid: pos_integer()
        }

  @doc """
  Starts a daemon rooted at `root` and waits until its socket accepts
  connections.

  ## Options

    * `:binary` - path to the `libvirtd` executable. Defaults to the one found
      on `PATH`.
    * `:runtime_dir` - directory holding the socket and PID file. Defaults to
      `<root>/run`. Use a short path to stay within the socket path limit.
    * `:idle_timeout_secs` - seconds with no client connected before the daemon
      exits. Defaults to `30`.

  """
  @spec start!(Path.t(), keyword()) :: t()
  def start!(root, opts \\ []) do
    binary =
      Keyword.get_lazy(opts, :binary, fn ->
        System.find_executable("libvirtd") ||
          raise """
          libvirtd not found on PATH.
          Install it with `brew install libvirt` or your distribution's package manager.
          """
      end)

    runtime_dir = Keyword.get(opts, :runtime_dir, Path.join(root, "run"))
    idle_timeout = Keyword.get(opts, :idle_timeout_secs, 30)

    File.mkdir_p!(runtime_dir)
    Enum.each(~w(config cache), &File.mkdir_p!(Path.join(root, &1)))

    case System.cmd(binary, ["-d", "-t", Integer.to_string(idle_timeout)],
           env: env(root, runtime_dir),
           stderr_to_stdout: true
         ) do
      {_output, 0} ->
        :ok

      {output, status} ->
        sweep!(root, runtime_dir)
        raise "#{binary} exited with #{status}: #{output}"
    end

    pid = await(fn -> read_pid(runtime_dir) end, 5_000)

    daemon = %__MODULE__{
      root: root,
      runtime_dir: runtime_dir,
      socket: Path.join([runtime_dir, "libvirt", "libvirt-sock"]),
      os_pid: pid
    }

    await(
      fn ->
        case :gen_tcp.connect(
               {:local, daemon.socket},
               0,
               [:binary, active: false, packet: :raw]
             ) do
          {:ok, port} -> :gen_tcp.close(port)
          {:error, _reason} -> nil
        end
      end,
      5_000
    )

    daemon
  end

  @doc """
  Stops the daemon and removes both of its directories.

  ## Options

    * `:sweep` - whether to remove the directories. Pass `false` to keep them,
      which keeps both of the things a daemon writes under `<root>/cache`: its
      own log beside the log of every guest it ran, and what the QEMU driver
      learned of each emulator. Probing those again costs several seconds, so a
      run against `qemu:///session` is far quicker on a root a previous one
      kept. Defaults to `true`.

  """
  @spec stop(t(), keyword()) :: :ok
  def stop(%__MODULE__{} = daemon, opts \\ []) do
    kill(daemon.os_pid)
    await(fn -> not alive?(daemon.os_pid) end, 5000)

    if Keyword.get(opts, :sweep, true) do
      sweep!(daemon.root, daemon.runtime_dir)
    end

    :ok
  end

  @doc """
  Removes `root` and `runtime_dir` unless a daemon is still running.

  Reads the PID file under `runtime_dir`, so this also applies to directories
  left behind by an earlier run. Returns `{:error, :daemon_running}` when that
  PID is alive.
  """
  @spec sweep!(Path.t(), Path.t()) :: :ok | {:error, :daemon_running}
  def sweep!(root, runtime_dir) do
    if daemon_running?(runtime_dir) do
      {:error, :daemon_running}
    else
      File.rm_rf!(runtime_dir)
      File.rm_rf!(root)
      :ok
    end
  end

  defp daemon_running?(runtime_dir) do
    case read_pid(runtime_dir) do
      nil -> false
      os_pid -> alive?(os_pid)
    end
  end

  defp read_pid(runtime_dir) do
    with {:ok, contents} <- File.read(Path.join(runtime_dir, "libvirt/libvirtd.pid")),
         {os_pid, _rest} <- Integer.parse(String.trim(contents)) do
      os_pid
    else
      _ -> nil
    end
  end

  defp env(root, runtime_dir) do
    %{
      "XDG_RUNTIME_DIR" => runtime_dir,
      "XDG_CONFIG_HOME" => Path.join(root, "config"),
      "XDG_CACHE_HOME" => Path.join(root, "cache")
    }
  end

  defp alive?(os_pid) do
    match?({_, 0}, kill(os_pid, ["-0"]))
  end

  defp await(fun, timeout) do
    task =
      Task.async(fn ->
        Enum.find_value(Stream.interval(25), fn _ ->
          fun.()
        end)
      end)

    Task.await(task, timeout)
  end

  defp kill(os_pid, flags \\ []) do
    System.cmd("kill", flags ++ ["#{os_pid}"], stderr_to_stdout: true)
  end
end
