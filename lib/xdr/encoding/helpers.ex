defmodule ExVirt.XDR.Encoding.Helpers do
  def r_length(length) do
    rem(4 - rem(length, 4), 4)
  end
end
