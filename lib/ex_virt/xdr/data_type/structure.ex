defmodule ExVirt.XDR.DataType.Structure do
  @moduledoc """
  A structure, as defined in RFC 4506 section 4.14.

  `declaration` is an ordered list of `{name, subtype}` pairs, which keyword
  syntax writes as `[count: %ExVirt.XDR.DataType.UnsignedInteger{}]`. The value is a map
  keyed by those names. The order of the declaration sets the order on the
  wire, so the map needs no order of its own.
  """

  defstruct [:declaration]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    # Any name the declaration leaves out stays out of the encoding.
    def encode(%XDR.DataType.Structure{} = type, value) when is_map(value) do
      do_encode(type.declaration, 0, value, [])
    end

    def encode(_, _) do
      {:error, :not_structure}
    end

    defp do_encode([], _index, _value, acc), do: {:ok, Enum.reverse(acc)}

    defp do_encode([{name, subtype} | rest], index, value, acc) do
      with {:ok, component} <- Map.fetch(value, name),
           {:ok, iodata} <- XDR.Encoding.encode(subtype, component) do
        do_encode(rest, index + 1, value, [iodata | acc])
      else
        :error -> {:error, {index, :missing_component}}
        {:error, reason} -> {:error, {index, reason}}
      end
    end

    def decode(%XDR.DataType.Structure{} = type, binary) when is_binary(binary) do
      with {:error, _rest} <- do_decode(type.declaration, binary, %{}) do
        {:error, binary}
      end
    end

    defp do_decode([], binary, acc), do: {:ok, acc, binary}

    defp do_decode([{name, subtype} | rest], binary, acc) do
      case XDR.Encoding.decode(subtype, binary) do
        {:ok, component, remainder} -> do_decode(rest, remainder, Map.put(acc, name, component))
        {:error, _rest} = error -> error
      end
    end
  end
end
