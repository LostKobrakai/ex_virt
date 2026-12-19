defmodule ExVirt.DaemonTest do
  use ExUnit.Case, async: true

  alias ExVirt.Daemon

  @moduletag :tmp_dir

  # A root may sit as deep as ExUnit's tag puts it: the daemon reaches it
  # through a short link rather than being handed the path itself.
  setup %{tmp_dir: tmp_dir} do
    %{root: tmp_dir}
  end

  test "start!/2 yields a socket that accepts connections", ctx do
    daemon = start_daemon(ctx)

    assert {:ok, socket} =
             :gen_tcp.connect({:local, daemon.socket}, 0, [:binary, active: false])

    :gen_tcp.close(socket)
  end

  test "start!/2 reaches the socket through the link, not through root", ctx do
    daemon = start_daemon(ctx)

    try do
      refute String.starts_with?(daemon.socket, ctx.root)
      assert String.starts_with?(daemon.socket, daemon.link_dir)
      assert File.exists?(daemon.socket)
      # The same file, reached either way.
      assert File.exists?(Path.join(ctx.root, "run/libvirt/libvirt-sock"))
    after
      Daemon.stop(daemon)
    end
  end

  test "stop/1 removes the root and the link", ctx do
    daemon = start_daemon(ctx)
    assert File.dir?(ctx.root)

    assert :ok = Daemon.stop(daemon)

    refute File.dir?(ctx.root)
    assert File.read_link(daemon.link_dir) == {:error, :enoent}
  end

  test "start!/2 reaches a deep root through a short link" do
    root = Path.expand("tmp/" <> String.duplicate("deep-directory-name/", 6) <> "d")
    daemon = Daemon.start!(root, idle_timeout_secs: 5)

    try do
      # Whatever libvirt appends goes on the link, not on the root.
      assert File.read_link!(daemon.link_dir) == root
      assert byte_size(daemon.config_dir) < byte_size(root)
      assert String.starts_with?(daemon.config_dir, daemon.link_dir)

      # The files themselves land under the root all the same.
      assert File.dir?(Path.join(root, "config/libvirt"))
    after
      Daemon.stop(daemon)
      File.rm_rf!(Path.expand("tmp/deep-directory-name"))
    end
  end

  test "stop/1 removes the link and stop/2 keeps it" do
    root = Path.expand("tmp/link-sweep-#{System.unique_integer([:positive])}")

    kept = Daemon.start!(root, idle_timeout_secs: 5)
    assert :ok = Daemon.stop(kept, sweep: false)
    assert File.read_link(kept.link_dir) == {:ok, root}

    swept = Daemon.start!(root, idle_timeout_secs: 5)
    assert :ok = Daemon.stop(swept)
    assert File.read_link(swept.link_dir) == {:error, :enoent}
    refute File.dir?(root)
  end

  test "stop/2 keeps the directories when asked", ctx do
    daemon = start_daemon(ctx)

    assert :ok = Daemon.stop(daemon, sweep: false)

    assert File.dir?(ctx.root)
    assert File.dir?(Path.join(ctx.root, "run"))
  end

  test "a second daemon reuses a root the first one kept", ctx do
    first = start_daemon(ctx)
    :ok = Daemon.stop(first, sweep: false)

    second = Daemon.start!(ctx.root, idle_timeout_secs: 5)

    try do
      assert File.exists?(second.socket)
    after
      Daemon.stop(second)
    end
  end

  test "start!/2 names the daemon already running on the directory", ctx do
    daemon = start_daemon(ctx)

    # libvirtd would report only `Unable to obtain pidfile`.
    message =
      assert_raise RuntimeError, fn ->
        Daemon.start!(ctx.root, idle_timeout_secs: 5)
      end

    assert message.message =~ "already running"
    assert message.message =~ "process #{daemon.os_pid}"
    assert alive?(daemon.os_pid)
  end

  test "sweep!/1 removes a root whose daemon exited", ctx do
    File.mkdir_p!(Path.join(ctx.root, "run/libvirt"))
    File.write!(Path.join(ctx.root, "run/libvirt/libvirtd.pid"), "999999999\n")

    assert :ok = Daemon.sweep!(ctx.root)

    refute File.dir?(ctx.root)
  end

  test "sweep!/1 keeps the root of a running daemon", ctx do
    start_daemon(ctx)

    assert {:error, :daemon_running} = Daemon.sweep!(ctx.root)
    assert File.dir?(ctx.root)
  end

  defp alive?(os_pid) do
    match?({_, 0}, System.cmd("kill", ["-0", Integer.to_string(os_pid)], stderr_to_stdout: true))
  end

  defp start_daemon(ctx) do
    daemon = Daemon.start!(ctx.root, idle_timeout_secs: 5)
    on_exit(fn -> Daemon.stop(daemon) end)
    daemon
  end
end
