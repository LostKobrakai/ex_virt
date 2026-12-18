defmodule ExVirt.XDR.DataType.FixedLengthOpaque do
  defstruct [:length]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.FixedLengthOpaque{} = type, opaque)
        when is_binary(opaque) and byte_size(opaque) == type.length do
      {:ok, [opaque, XDR.Encoding.Helpers.padding(type.length)]}
    end

    def encode(_, opaque) when is_binary(opaque) do
      {:error, :length_mismatch}
    end

    def encode(_, _) do
      {:error, :not_opaque}
    end

    def decode(%XDR.DataType.FixedLengthOpaque{} = type, binary) when is_binary(binary) do
      length = type.length
      r_length = XDR.Encoding.Helpers.r_length(type.length)

      case binary do
        <<opaque::binary-size(^length), 0::integer-size(^r_length)-unit(8), rest::binary>> ->
          {:ok, opaque, rest}

        rest ->
          {:error, rest}
      end
    end
  end
end
