defmodule ExVirt.DaemonTest do
  use ExUnit.Case, async: true

  alias ExVirt.Daemon

  @moduletag :tmp_dir

  # The socket cannot live under `tmp_dir`: a unix socket path is limited to
  # around 100 bytes and the per-test directory name alone spends most of it.
  setup %{tmp_dir: tmp_dir} do
    runtime_dir = Path.expand("tmp/s#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(runtime_dir) end)
    %{root: tmp_dir, runtime_dir: runtime_dir}
  end

  test "start!/2 yields a socket that accepts connections", ctx do
    daemon = start_daemon(ctx)

    assert {:ok, socket} =
             :gen_tcp.connect({:local, daemon.socket}, 0, [:binary, active: false])

    :gen_tcp.close(socket)
  end

  test "start!/2 keeps the socket outside root when runtime_dir is given", ctx do
    daemon = start_daemon(ctx)

    assert daemon.runtime_dir == ctx.runtime_dir
    refute String.starts_with?(daemon.socket, ctx.root)
    assert File.exists?(daemon.socket)
  end

  test "stop/1 removes both directories", ctx do
    daemon = start_daemon(ctx)
    assert File.dir?(ctx.root)
    assert File.dir?(ctx.runtime_dir)

    assert :ok = Daemon.stop(daemon)

    refute File.dir?(ctx.root)
    refute File.dir?(ctx.runtime_dir)
  end

  test "stop/2 keeps the directories when asked", ctx do
    daemon = start_daemon(ctx)

    assert :ok = Daemon.stop(daemon, sweep: false)

    assert File.dir?(ctx.root)
    assert File.dir?(ctx.runtime_dir)
  end

  test "a second daemon reuses a root the first one kept", ctx do
    first = start_daemon(ctx)
    :ok = Daemon.stop(first, sweep: false)

    second = Daemon.start!(ctx.root, runtime_dir: ctx.runtime_dir, idle_timeout_secs: 5)

    try do
      assert File.exists?(second.socket)
    after
      Daemon.stop(second)
    end
  end

  test "sweep!/2 removes directories whose daemon exited", ctx do
    File.mkdir_p!(Path.join(ctx.runtime_dir, "libvirt"))
    File.write!(Path.join(ctx.runtime_dir, "libvirt/libvirtd.pid"), "999999999\n")

    assert :ok = Daemon.sweep!(ctx.root, ctx.runtime_dir)

    refute File.dir?(ctx.root)
    refute File.dir?(ctx.runtime_dir)
  end

  test "sweep!/2 keeps the directories of a running daemon", ctx do
    start_daemon(ctx)

    assert {:error, :daemon_running} = Daemon.sweep!(ctx.root, ctx.runtime_dir)
    assert File.dir?(ctx.root)
    assert File.dir?(ctx.runtime_dir)
  end

  defp start_daemon(ctx) do
    daemon = Daemon.start!(ctx.root, runtime_dir: ctx.runtime_dir, idle_timeout_secs: 5)
    on_exit(fn -> Daemon.stop(daemon) end)
    daemon
  end
end
