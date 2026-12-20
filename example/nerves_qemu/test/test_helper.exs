# Prepare qemu_aarch64 firmware
Mix.shell().info("Preparing test VM")

target = [{"MIX_TARGET", "qemu_aarch64"}, {"MIX_ENV", "peer"}]
{_, 0} = System.cmd("mix", ["firmware"], env: target, into: IO.stream())
{output, 0} = System.cmd("mix", ["ex_virt.nerves"], env: target)
paths = JSON.decode!(output)
Application.put_env(:nerves_qemu, :paths, paths)

# Start libvirtd
# Written once. Each guest then gets a copy-on-write overlay of it, which
# costs a couple of hundred kilobytes rather than the whole image, so a suite
# with many guests does not write the firmware once per test.
base = Path.expand("tmp/base-disk.img")
File.mkdir_p!(Path.dirname(base))

{_, 0} =
  System.cmd("fwup", ["-a", "-i", paths["firmware"], "-d", base, "-t", "complete"])

Application.put_env(:nerves_qemu, :base_disk, base)

daemon = "tmp/libvirtd" |> Path.expand() |> ExVirt.Daemon.start!()
ExVirt.put_test_daemon(daemon)
ExUnit.after_suite(fn _results -> ExVirt.Daemon.stop(daemon) end)

ExVirt.warm_capabilities(daemon, "qemu:///session", "aarch64")

ExVirt.Nerves.MAC.start_link()

# Run tests
ExUnit.start()
