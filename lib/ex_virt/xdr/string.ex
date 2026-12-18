defmodule ExVirt.XDR.String do
  @max_length ExVirt.XDR.UnsignedInteger.max_integer()
  defstruct max_length: @max_length

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.String{} = type, string) when is_binary(string) do
      if ascii?(string) do
        XDR.Encoding.encode(%XDR.VariableLengthOpaque{max_length: type.max_length}, string)
      else
        {:error, :not_ascii}
      end
    end

    def encode(_, _) do
      {:error, :not_string}
    end

    def decode(%XDR.String{} = type, binary) when is_binary(binary) do
      XDR.Encoding.decode(%XDR.VariableLengthOpaque{max_length: type.max_length}, binary)
    end

    defp ascii?(<<char, rest::binary>>) when char <= 127, do: ascii?(rest)
    defp ascii?(<<>>), do: true
    defp ascii?(_), do: false
  end
end
