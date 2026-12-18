defmodule ExVirt.XDR.DataType.VariableLengthArray do
  @max_length ExVirt.XDR.DataType.UnsignedInteger.max_integer()
  defstruct [:subtype, max_length: @max_length]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.VariableLengthArray{} = type, list)
        when is_list(list) and length(list) <= type.max_length do
      length = length(list)
      {:ok, length_header} = XDR.Encoding.encode(%XDR.DataType.UnsignedInteger{}, length)

      with {:ok, elements} <- XDR.Encoding.encode(fixed(type, length), list) do
        {:ok, [length_header, elements]}
      end
    end

    def encode(_, list) when is_list(list) do
      {:error, :length_exceeded}
    end

    def encode(_, _) do
      {:error, :not_array}
    end

    def decode(%XDR.DataType.VariableLengthArray{} = type, binary) when is_binary(binary) do
      with {:ok, length, without_header} <-
             XDR.Encoding.decode(%XDR.DataType.UnsignedInteger{}, binary),
           true <- length <= type.max_length,
           {:ok, list, rest} <- XDR.Encoding.decode(fixed(type, length), without_header) do
        {:ok, list, rest}
      else
        _ -> {:error, binary}
      end
    end

    defp fixed(%XDR.DataType.VariableLengthArray{} = type, length) do
      %XDR.DataType.FixedLengthArray{length: length, subtype: type.subtype}
    end
  end
end
