defmodule ExVirt.XDR.DataType.Optional do
  @moduledoc """
  Optional data, as defined in RFC 4506 section 4.19.

  The standard defines `type *name` as a union over a boolean, where the value
  follows a TRUE and a FALSE stands alone. `nil` marks the absent value, so a
  present value cannot itself be `nil`.
  """

  defstruct [:subtype]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.Optional{} = type, nil) do
      XDR.Encoding.encode(union(type), {false, nil})
    end

    def encode(%XDR.DataType.Optional{} = type, value) do
      XDR.Encoding.encode(union(type), {true, value})
    end

    def decode(%XDR.DataType.Optional{} = type, binary) when is_binary(binary) do
      with {:ok, {_present, value}, rest} <- XDR.Encoding.decode(union(type), binary) do
        {:ok, value, rest}
      end
    end

    defp union(%XDR.DataType.Optional{} = type) do
      %XDR.DataType.Union{
        discriminant: %XDR.DataType.Boolean{},
        declaration: %{true => type.subtype, false => %XDR.DataType.Void{}}
      }
    end
  end
end
