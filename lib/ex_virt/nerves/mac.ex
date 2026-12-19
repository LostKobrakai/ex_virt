defmodule ExVirt.Nerves.MAC do
  @moduledoc """
  Hands out MACs by counting up under a fixed prefix.
  """
  use Agent

  @prefix "02:00:00"

  def start_link(opts \\ []) do
    {name, _opts} = Keyword.pop(opts, :name, __MODULE__)
    Agent.start_link(fn -> 1 end, name: name)
  end

  def next(pool \\ __MODULE__) do
    n = Agent.get_and_update(pool, &{&1, &1 + 1})
    hex = Base.encode16(<<n::24>>, case: :lower)
    Enum.join([@prefix | for(<<pair::binary-2 <- hex>>, do: pair)], ":")
  end
end
