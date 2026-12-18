defmodule ExVirt.XDR.DataType.Integer do
  defstruct []

  defimpl ExVirt.XDR.Encoding do
    def encode(_, int) when is_integer(int) and int in -2_147_483_648..2_147_483_647 do
      {:ok, <<int::signed-integer-32>>}
    end

    def encode(_, _int) do
      {:error, :out_of_bounds}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<int::signed-integer-32, rest::binary>> -> {:ok, int, rest}
        rest -> {:error, rest}
      end
    end
  end
end
