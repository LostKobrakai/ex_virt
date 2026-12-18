defmodule ExVirt.XDR.DataType.Enumeration do
  defstruct [:declaration]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.Enumeration{} = enum, identifier)
        when is_map_key(enum.declaration, identifier) do
      constant = Map.fetch!(enum.declaration, identifier)

      with {:error, _} <- XDR.Encoding.encode(%XDR.DataType.Integer{}, constant) do
        {:error, :invalid_declaration}
      end
    end

    def encode(_, _) do
      {:error, :invalid_identifier}
    end

    def decode(%XDR.DataType.Enumeration{} = enum, binary) when is_binary(binary) do
      reverse_lookup =
        Map.new(enum.declaration, fn {identifier, constant} -> {constant, identifier} end)

      with {:ok, constant, rest} <- XDR.Encoding.decode(%XDR.DataType.Integer{}, binary),
           {:ok, identifier} <- Map.fetch(reverse_lookup, constant) do
        {:ok, identifier, rest}
      else
        _ -> {:error, binary}
      end
    end
  end
end
