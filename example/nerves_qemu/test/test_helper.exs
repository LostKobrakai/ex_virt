Mix.shell().info("Preparing test VM")

{_, 0} =
  System.cmd("mix", ["firmware", "nerves_qemu_peer"],
    env: [{"MIX_TARGET", "qemu_aarch64"}, {"PEER_BRIDGE", "1"}],
    into: IO.stream()
  )

daemon = "tmp/libvirtd" |> Path.expand() |> ExVirt.Daemon.start!()
ExVirt.put_test_daemon(daemon)
ExUnit.after_suite(fn _results -> ExVirt.Daemon.stop(daemon) end)

ExUnit.start()
