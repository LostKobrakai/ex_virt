defmodule Mix.Tasks.ExVirt.Nerves do
  @shortdoc "Prints the paths of a Nerves build as JSON"

  @moduledoc """
  Prints where a Nerves build put its firmware and which system it was built
  against, as a JSON object on one line.

      $ MIX_TARGET=qemu_aarch64 mix ex_virt.nerves
      {"firmware":"/path/_build/qemu_aarch64_dev/nerves/images/app.fw","system":"/path/.nerves/artifacts/nerves_system_qemu_aarch64-0.5.5"}

  | Key | Holds |
  | --- | --- |
  | `firmware` | the firmware image the build wrote |
  | `system` | the directory of the Nerves system, as `NERVES_SYSTEM` |

  A caller running on the host reaches neither. The system is a target
  dependency, so a host build never loads it, and `mix run` refuses to start
  at all while `MIX_TARGET` is set. A task carries no such limit, so this one
  asks `Nerves.build_plan/0` from inside the build that holds the answers and
  writes them somewhere another process can read.

  Run it with the same `MIX_TARGET` and `MIX_ENV` as the build it should
  report on.
  """

  use Mix.Task

  @impl Mix.Task
  def run(_argv) do
    Mix.Task.run("loadpaths")

    plan = Nerves.build_plan()

    %{
      firmware: Path.expand(plan.config[:firmware_path]),
      system: Map.fetch!(plan.env, "NERVES_SYSTEM")
    }
    |> JSON.encode!()
    |> IO.puts()
  end
end
