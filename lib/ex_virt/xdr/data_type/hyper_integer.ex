defmodule ExVirt.XDR.DataType.HyperInteger do
  defstruct []

  defimpl ExVirt.XDR.Encoding do
    def encode(_, int)
        when is_integer(int) and int in -9_223_372_036_854_775_808..9_223_372_036_854_775_807 do
      {:ok, <<int::signed-integer-64>>}
    end

    def encode(_, _int) do
      {:error, :out_of_bounds}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<int::signed-integer-64, rest::binary>> -> {:ok, int, rest}
        rest -> {:error, rest}
      end
    end
  end
end
