defmodule ExVirt.Daemon do
  @moduledoc """
  Runs an isolated `libvirtd`.

  Configuration, logs and driver state sit under `root`. The socket and PID
  file sit under a runtime directory, which defaults to `<root>/run`. Daemons
  with different directories share nothing, so several can run side by side.

  ## Why the sockets live outside `root`

  A unix socket path holds 104 bytes counting the terminator, leaving 103 for
  the path. That is a constant of the operating system, not a setting: XNU
  declares `char sun_path[104]` and Linux 108. Nothing can raise it.

  libvirt builds its socket paths by appending to the directories it is given,
  and neither says how much it needs nor promises that the amount will hold. It
  has reached 40 bytes for a guest's monitor,
  `/libvirt/qemu/lib/qmp-XXXXXX/qmp.monitor`, and a release may make it longer.
  Its own defaults leave room, because `/run/libvirt` and `~/.config/libvirt`
  are short. A `root` chosen by a caller does not: anything inside a project, a
  deep checkout, or a per-test directory from ExUnit's `:tmp_dir` tag can spend
  the whole budget by itself.

  So the daemon is never told where `root` is. It is told a symlink to it,
  `/tmp/exvirt-$USER/<digest of root>`, and builds everything under that. The
  files still land in `root`, since the kernel follows the link when it opens
  them, but the path libvirt holds stays short however deep `root` sits. The
  digest keeps one root's daemon apart from another's and keeps the link stable,
  so a second `start!/2` on the same root still finds the first one's pid file.

  This works because a unix socket is bound to the path as written, and the
  kernel resolves the link afterwards. Nothing in libvirt expands it first.

  `:link_dir` moves the link for a caller who wants it somewhere other than
  `/tmp`. Nothing checks its length: libvirt neither says how much it appends
  nor promises the amount will hold, so a check would be a guess dressed as a
  guarantee. Too long shows up as `Unable to initialize network sockets` when
  the daemon starts, or `Monitor path ... too big for destination` while it
  probes an emulator.

  `start!/2` runs the monolithic `libvirtd`, not a per-driver daemon. Only
  `libvirtd` serves the `test:///` driver: `virtqemud` accepts no driver type
  but its own, and `virtproxyd` calls `virConnectSetIdentity`, which the test
  driver does not implement.

  The daemon exits once `:idle_timeout_secs` passes with no client connected.
  That timer stops while any client is connected, so a daemon in use stays up,
  and a daemon whose caller exited first shuts down on its own. Both directories
  outlives the process, so `sweep!/1` removes the root of a daemon that already
  exited.
  """

  @enforce_keys [:root, :runtime_dir, :config_dir, :link_dir, :socket, :os_pid]
  defstruct [:root, :runtime_dir, :config_dir, :link_dir, :socket, :os_pid]

  @type t :: %__MODULE__{
          root: Path.t(),
          runtime_dir: Path.t(),
          config_dir: Path.t(),
          link_dir: Path.t(),
          socket: Path.t(),
          os_pid: pos_integer()
        }

  @doc """
  Starts a daemon rooted at `root` and waits until its socket accepts
  connections.

  ## Options

    * `:binary` - path to the `libvirtd` executable. Defaults to the one found
      on `PATH`.
    * `:link_dir` - the short path the daemon reaches `root` through. Defaults
      to `/tmp/exvirt-$USER/<digest of root>`, and is removed on `stop/2`.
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

    link = Keyword.get(opts, :link_dir, link_dir(root))
    runtime_dir = Path.join(link, "run")
    config_dir = Path.join(link, "config")
    idle_timeout = Keyword.get(opts, :idle_timeout_secs, 30)

    check_not_running!(runtime_dir)

    File.mkdir_p!(root)
    relink!(link, root)
    Enum.each([runtime_dir, config_dir, Path.join(link, "cache")], &File.mkdir_p!/1)

    case System.cmd(binary, ["-d", "-t", Integer.to_string(idle_timeout)],
           env: env(link, runtime_dir, config_dir),
           stderr_to_stdout: true
         ) do
      {_output, 0} ->
        :ok

      {output, status} ->
        sweep!(root)
        raise "#{binary} exited with #{status}: #{output}"
    end

    pid = await(fn -> read_pid(runtime_dir) end, 5_000)

    daemon = %__MODULE__{
      root: root,
      runtime_dir: runtime_dir,
      config_dir: config_dir,
      link_dir: link,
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
  Stops the daemon and removes the directories it was given.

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
      sweep!(daemon.root)
      File.rm(daemon.link_dir)
    end

    :ok
  end

  @doc """
  Removes `root` unless a daemon is still running under it.

  Reads the PID file at `<root>/run/libvirt/libvirtd.pid`, so this also applies
  to a root left behind by an earlier run. Returns `{:error, :daemon_running}`
  when that PID is alive.
  """
  @spec sweep!(Path.t()) :: :ok | {:error, :daemon_running}
  def sweep!(root) do
    if daemon_running?(Path.join(root, "run")) do
      {:error, :daemon_running}
    else
      File.rm_rf!(root)
      :ok
    end
  end

  # The short name `root` is reached by. One per root, named from a digest of
  # it, so daemons stay apart and a second start on the same root still finds
  # the pid file of the first.
  defp link_dir(root) do
    digest =
      :crypto.hash(:sha256, Path.expand(root))
      |> Base.url_encode64(padding: false)
      |> binary_part(0, 10)

    Path.join(["/tmp", "exvirt-#{System.get_env("USER", "nobody")}", digest])
  end

  # libvirtd holds a lock on its pid file for as long as it runs, and reports a
  # second one starting on the same directory as `Unable to obtain pidfile`.
  # Naming the process that holds it says more, and leaves the caller to decide
  # what to do about it rather than this function stopping it for them.
  defp check_not_running!(runtime_dir) do
    if os_pid = read_pid(runtime_dir) do
      if alive?(os_pid) do
        raise """
        a daemon is already running on this runtime directory, as process #{os_pid}:

            #{Path.join(runtime_dir, "libvirt/libvirtd.pid")}

        It holds a lock on that pid file until it exits, which it does once \
        `:idle_timeout_secs` passes with no client connected. Stop it with \
        `ExVirt.Daemon.stop/2`, or wait for it.
        """
      end
    end

    :ok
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

  # Every path here goes through the link, so that nothing libvirt builds out of
  # them is longer than it has to be.
  defp env(link, runtime_dir, config_dir) do
    %{
      "XDG_RUNTIME_DIR" => runtime_dir,
      "XDG_CONFIG_HOME" => config_dir,
      "XDG_CACHE_HOME" => Path.join(link, "cache")
    }
  end

  defp relink!(link, root) do
    File.mkdir_p!(Path.dirname(link))

    case File.read_link(link) do
      {:ok, ^root} -> :ok
      _other -> File.rm_rf!(link) && File.ln_s!(root, link)
    end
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
