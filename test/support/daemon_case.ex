defmodule ExVirt.DaemonCase do
  use ExUnit.CaseTemplate

  using do
    quote do
      import ExVirt.Daemon
      import ExVirt.DaemonCase
    end
  end

  setup _tags do
    ExVirt.DaemonCase.setup_world()
    :ok
  end

  def setup_world() do
    :ok
  end
end
