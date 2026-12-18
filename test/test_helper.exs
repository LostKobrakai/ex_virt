ExUnit.start()

daemon = ExVirt.Daemon.start!(Path.expand("tmp/libvirtd"))
Application.put_env(:ex_virt, :test_daemon, daemon)
ExUnit.after_suite(fn _results -> ExVirt.Daemon.stop(daemon) end)
