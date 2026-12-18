defmodule ExVirt.XDR.DataType.VariableLengthOpaque do
  @max_length ExVirt.XDR.DataType.UnsignedInteger.max_integer()
  defstruct max_length: @max_length

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.VariableLengthOpaque{} = type, opaque)
        when is_binary(opaque) and byte_size(opaque) <= type.max_length do
      length = byte_size(opaque)
      {:ok, length_header} = XDR.Encoding.encode(%XDR.DataType.UnsignedInteger{}, length)
      {:ok, padded} = XDR.Encoding.encode(%XDR.DataType.FixedLengthOpaque{length: length}, opaque)
      {:ok, [length_header, padded]}
    end

    def encode(_, opaque) when is_binary(opaque) do
      {:error, :length_exceeded}
    end

    def encode(_, _) do
      {:error, :not_opaque}
    end

    def decode(%XDR.DataType.VariableLengthOpaque{} = type, binary) when is_binary(binary) do
      with {:ok, length, without_header} <-
             XDR.Encoding.decode(%XDR.DataType.UnsignedInteger{}, binary),
           true <- length <= type.max_length,
           {:ok, opaque, rest} <-
             XDR.Encoding.decode(%XDR.DataType.FixedLengthOpaque{length: length}, without_header) do
        {:ok, opaque, rest}
      else
        _ -> {:error, binary}
      end
    end
  end
end
