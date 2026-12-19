Mix.shell().info("Preparing test VM")

{_, 0} =
  System.cmd("mix", ["firmware"],
    env: [{"MIX_TARGET", "qemu_aarch64"}, {"MIX_ENV", "peer"}],
    into: IO.stream()
  )

daemon = "tmp/libvirtd" |> Path.expand() |> ExVirt.Daemon.start!()
ExVirt.put_test_daemon(daemon)
ExUnit.after_suite(fn _results -> ExVirt.Daemon.stop(daemon) end)

ExVirt.Nerves.MAC.start_link()

ExUnit.start()
