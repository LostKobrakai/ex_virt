defmodule ExVirt.XDR.Encoding.Helpers do
  @padding {<<>>, <<0>>, <<0, 0>>, <<0, 0, 0>>}

  def r_length(length) do
    rem(4 - rem(length, 4), 4)
  end

  @doc """
  The zero bytes that pad a length to a multiple of four.
  """
  def padding(length) do
    elem(@padding, r_length(length))
  end
end
