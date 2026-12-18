defmodule ExVirt.XDR.DataType.UnsignedHyperInteger do
  defstruct []

  defimpl ExVirt.XDR.Encoding do
    def encode(_, int) when is_integer(int) and int in 0..18_446_744_073_709_551_615 do
      {:ok, <<int::integer-64>>}
    end

    def encode(_, _int) do
      {:error, :out_of_bounds}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<int::integer-64, rest::binary>> -> {:ok, int, rest}
        rest -> {:error, rest}
      end
    end
  end
end
