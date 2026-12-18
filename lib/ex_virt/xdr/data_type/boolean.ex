defmodule ExVirt.XDR.DataType.Boolean do
  defstruct []

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    @enum %XDR.DataType.Enumeration{declaration: %{false => 0, true => 1}}

    def encode(_, boolean) when is_boolean(boolean) do
      XDR.Encoding.encode(@enum, boolean)
    end

    def encode(_, _) do
      {:error, :not_boolean}
    end

    def decode(_, binary) when is_binary(binary) do
      XDR.Encoding.decode(@enum, binary)
    end
  end
end
