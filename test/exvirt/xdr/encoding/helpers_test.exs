defmodule ExVirt.XDR.Encoding.HelpersTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVirt.XDR.Encoding.Helpers

  describe "r_length/1" do
    test "counts the zero bytes that pad a length to a multiple of four" do
      assert Helpers.r_length(0) == 0
      assert Helpers.r_length(1) == 3
      assert Helpers.r_length(2) == 2
      assert Helpers.r_length(3) == 1
    end

    test "asks for no padding when the length already fits" do
      assert Helpers.r_length(4) == 0
      assert Helpers.r_length(8) == 0
      assert Helpers.r_length(400) == 0
    end

    test "repeats over every block of four" do
      assert Enum.map(0..11, &Helpers.r_length/1) ==
               [0, 3, 2, 1, 0, 3, 2, 1, 0, 3, 2, 1]
    end

    property "pads to a multiple of four" do
      check all length <- integer(0..100_000) do
        assert rem(length + Helpers.r_length(length), 4) == 0
      end
    end

    # RFC 4506 section 4.10 allows 0 to 3 residual bytes. A fourth would leave
    # the reader an empty block it cannot tell from the next field.
    property "never asks for a whole block" do
      check all length <- integer(0..100_000) do
        assert Helpers.r_length(length) in 0..3
      end
    end
  end
end
