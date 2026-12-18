defmodule ExVirt.XDR.DataType.UnsignedInteger do
  defstruct []

  def max_integer, do: 4_294_967_295
end

defimpl ExVirt.XDR.Encoding, for: ExVirt.XDR.DataType.UnsignedInteger do
  alias ExVirt.XDR

  @max XDR.DataType.UnsignedInteger.max_integer()

  def encode(_, int) when is_integer(int) and int in 0..@max do
    {:ok, <<int::integer-32>>}
  end

  def encode(_, _int) do
    {:error, :out_of_bounds}
  end

  def decode(_, binary) when is_binary(binary) do
    case binary do
      <<int::integer-32, rest::binary>> -> {:ok, int, rest}
      rest -> {:error, rest}
    end
  end
end
