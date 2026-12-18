defmodule ExVirt.DaemonCase do
  @moduledoc """
  Runs each test against its own test driver world.

  Every connection to a file-backed `test://` URI gets a private copy of the
  world, so tests holding connections at the same time cannot see each other's
  domains. Connections to `test:///default` share a single world, which is why
  these tests do not use it.

  The world file has to sit on the daemon's own filesystem. That holds while the
  daemon runs on this machine.

  Set `@tag domains: [xml]` to place domains in the world. Each entry is a
  `<domain type='test'>` element.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      @moduletag :tmp_dir

      import ExVirt.Daemon
      import ExVirt.DaemonCase
    end
  end

  setup tags do
    ExVirt.DaemonCase.setup_world(tags)
  end

  @doc """
  Writes the world file for a test and returns its daemon and URI.
  """
  def setup_world(tags) do
    daemon = Application.fetch_env!(:ex_virt, :test_daemon)
    path = Path.join(tags.tmp_dir, "world.xml")
    domains = Map.get(tags, :domains, [])

    File.write!(path, "<node>\n#{Enum.join(domains, "\n")}\n</node>\n")

    {:ok, daemon: daemon, world: "test://" <> path}
  end

  @doc """
  Builds a `<domain type='test'>` element for use in `@tag domains:`.
  """
  def domain_xml(name) do
    """
    <domain type='test'>
      <name>#{name}</name>
      <memory unit='KiB'>65536</memory>
      <os><type arch='i686'>hvm</type></os>
    </domain>
    """
  end
end
