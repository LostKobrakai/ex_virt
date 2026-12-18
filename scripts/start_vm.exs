# Drives a real guest through the client, from an isolated daemon.
#
#     mix run scripts/start_vm.exs
#
# Unlike the test suite, which talks to the test driver, this opens
# `qemu:///session` and asks QEMU to run something. The daemon keeps its
# capability cache under the throwaway root, so every run probes the QEMU
# binaries afresh and the first calls take a while.

alias ExVirt.RPC.Connection

# Long enough for a cold capability probe.
slow = 120_000

# A fixed root, kept on the way out. The QEMU driver caches what it learns of
# each emulator under it, so only the first run pays for the probing.
root = Path.expand("tmp/vm")
capabilities = Path.join(root, "cache/libvirt/qemu/cache/capabilities")
cached? = File.dir?(capabilities)
IO.puts("daemon root: #{root} (cache #{if cached?, do: "warm", else: "cold"})")

daemon = ExVirt.Daemon.start!(root, idle_timeout_secs: 120)

{:ok, connection} =
  Connection.start_link(
    socket: daemon.socket,
    uri: "qemu:///session",
    handshake_timeout: slow
  )

report = fn label, result ->
  IO.puts("#{String.pad_trailing(label, 26)} #{inspect(result, limit: 6, printable_limit: 220)}")
  result
end

try do
  {:ok, %{type: type}} = Connection.call(connection, :connect_get_type, %{}, slow)
  report.("driver", type)

  {:ok, %{hv_ver: version}} = Connection.call(connection, :connect_get_version, %{}, slow)
  report.("hypervisor version", version)

  {:ok, %{capabilities: capabilities}} =
    Connection.call(connection, :connect_get_capabilities, %{}, slow)

  # The capabilities list every architecture QEMU was built for, Alpha and
  # friends included, so the guest is chosen rather than taken as it comes.
  guests =
    Regex.scan(~r{<guest>.*?</guest>}s, capabilities)
    |> Enum.flat_map(fn [block] ->
      with [_, arch] <- Regex.run(~r{<arch name='([^']+)'>}, block),
           [_, emulator] <- Regex.run(~r{<emulator>([^<]+)</emulator>}, block) do
        machines =
          Regex.scan(~r{<machine[^>]*>([^<]+)</machine>}, block) |> Enum.map(&List.last/1)

        [{arch, emulator, machines}]
      else
        _ -> []
      end
    end)

  IO.puts("guests: #{inspect(Enum.map(guests, fn {arch, _e, m} -> {arch, length(m)} end))}")

  wanted = [{"aarch64", "virt"}, {"x86_64", "q35"}, {"x86_64", "pc"}]

  guest =
    Enum.find_value(wanted, fn {arch, machine} ->
      Enum.find_value(guests, fn
        {^arch, emulator, machines} ->
          case Enum.find(machines, &String.starts_with?(&1, machine)) do
            nil -> nil
            found -> [nil, arch, emulator, found]
          end

        _other ->
          nil
      end)
    end)

  case guest do
    [_all, arch, emulator, machine] ->
      report.("guest", {arch, machine})
      report.("emulator", emulator)

      xml = """
      <domain type='qemu'>
        <name>exvirt-demo</name>
        <memory unit='MiB'>128</memory>
        <vcpu>1</vcpu>
        <os>
          <type arch='#{arch}' machine='#{machine}'>hvm</type>
        </os>
        <devices>
          <emulator>#{emulator}</emulator>
        </devices>
      </domain>
      """

      # Flag 1 is VIR_DOMAIN_START_PAUSED and 2 VIR_DOMAIN_START_AUTODESTROY.
      # Autodestroy leaves the daemon to stop the guest when this connection
      # closes, whatever happens to this script.
      case Connection.call(
             connection,
             :domain_create_xml,
             %{xml_desc: xml, flags: 2},
             slow
           ) do
        {:ok, %{dom: dom}} ->
          report.("created", {dom.name, dom.id})

          {:ok, state} =
            Connection.call(connection, :domain_get_state, %{dom: dom, flags: 0}, slow)

          report.("state", state)

          {:ok, nil} = Connection.call(connection, :domain_destroy, %{dom: dom}, slow)
          report.("destroyed", :ok)

        {:error, error} ->
          report.("create failed", error)
      end

    nil ->
      IO.puts("no guest with an emulator and a machine in the capabilities")
  end
after
  Connection.close(connection)
  ExVirt.Daemon.stop(daemon, sweep: false)
  IO.puts("daemon stopped, root kept for the next run")
end
