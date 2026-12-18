defmodule ExVirt.XDR.DataType.Void do
  @moduledoc """
  The void type, as defined in RFC 4506 section 4.16.

  It takes up no space on the wire. `nil` stands for the absent value, so a
  void arm of a union reads as `{case, nil}` and a void component of a
  structure as `%{name => nil}`.
  """

  defstruct []

  defimpl ExVirt.XDR.Encoding do
    def encode(_, nil), do: {:ok, <<>>}
    def encode(_, _value), do: {:error, :not_void}

    def decode(_, binary) when is_binary(binary), do: {:ok, nil, binary}
  end
end
