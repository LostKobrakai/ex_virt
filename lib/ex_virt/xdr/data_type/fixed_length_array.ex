defmodule ExVirt.XDR.DataType.FixedLengthArray do
  defstruct [:length, :subtype]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.FixedLengthArray{} = type, list)
        when is_list(list) and length(list) == type.length do
      do_encode(list, 0, type.subtype, [])
    end

    def encode(_, list) when is_list(list) do
      {:error, :length_mismatch}
    end

    def encode(_, _) do
      {:error, :not_array}
    end

    defp do_encode([], _index, _subtype, acc), do: {:ok, Enum.reverse(acc)}

    defp do_encode([value | rest], index, subtype, acc) do
      case XDR.Encoding.encode(subtype, value) do
        {:ok, iodata} -> do_encode(rest, index + 1, subtype, [iodata | acc])
        {:error, reason} -> {:error, {index, reason}}
      end
    end

    def decode(%XDR.DataType.FixedLengthArray{} = type, binary) when is_binary(binary) do
      with {:error, _rest} <- do_decode(binary, 0, type.length, type.subtype, []) do
        {:error, binary}
      end
    end

    defp do_decode(binary, index, length, _subtype, acc) when index == length do
      {:ok, Enum.reverse(acc), binary}
    end

    defp do_decode(binary, index, length, subtype, acc) do
      case XDR.Encoding.decode(subtype, binary) do
        {:ok, value, rest} -> do_decode(rest, index + 1, length, subtype, [value | acc])
        {:error, _rest} = error -> error
      end
    end
  end
end
