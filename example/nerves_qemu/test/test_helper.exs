Mix.shell().info("Preparing test VM")

target = [{"MIX_TARGET", "qemu_aarch64"}, {"MIX_ENV", "peer"}]

{_, 0} = System.cmd("mix", ["firmware"], env: target, into: IO.stream())
{output, 0} = System.cmd("mix", ["ex_virt.nerves"], env: target)

Application.put_env(:nerves_qemu, :paths, JSON.decode!(output))

daemon = "tmp/libvirtd" |> Path.expand() |> ExVirt.Daemon.start!()
ExVirt.put_test_daemon(daemon)
ExUnit.after_suite(fn _results -> ExVirt.Daemon.stop(daemon) end)

ExVirt.warm_capabilities(daemon, "qemu:///session", "aarch64")

ExVirt.Nerves.MAC.start_link()

ExUnit.start()
