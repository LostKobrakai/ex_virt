defmodule NervesQemuTest do
  use ExUnit.Case
  doctest NervesQemu

  test "greets the world" do
    assert NervesQemu.hello() == :world
  end
end
