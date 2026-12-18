defmodule ExVirt.XDR.FixedLengthArray do
  defstruct [:length, :subtype]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.FixedLengthArray{} = type, list)
        when is_list(list) and length(list) == type.length do
      do_encode(list, 0, type.subtype, [])
    end

    def encode(_, opaque) when is_list(opaque) do
      {:error, :length_mismatch}
    end

    defp do_encode([], _index, _subtype, acc) do
      {:ok, acc |> Enum.reverse() |> IO.iodata_to_binary()}
    end

    defp do_encode([value | rest], index, subtype, acc) do
      case XDR.Encoding.encode(subtype, value) do
        {:ok, binary} -> do_encode(rest, index + 1, subtype, [binary | acc])
        {:error, reason} -> {:error, {index, reason}}
      end
    end

    def decode(%XDR.FixedLengthArray{} = type, binary) when is_binary(binary) do
      do_decode(binary, 0, type.length, type.subtype, [])
    end

    # The declared length bounds the walk. Whatever follows the last element
    # stays in the remainder for the next field to read.
    defp do_decode(binary, index, length, _subtype, acc) when index == length do
      {:ok, Enum.reverse(acc), binary}
    end

    defp do_decode(binary, index, length, subtype, acc) do
      case XDR.Encoding.decode(subtype, binary) do
        {:ok, value, rest} -> do_decode(rest, index + 1, length, subtype, [value | acc])
        {:error, reason} -> {:error, {index, reason}}
      end
    end
  end
end
