defmodule ExVirt.XDR.DataType.Double do
  @moduledoc """
  IEEE 754 double precision, as defined in RFC 4506 section 4.7.

  Elixir floats are double precision, so every value maps to 64 bits unchanged.

  Infinities and NaN have no float term in Elixir. They encode and decode as
  `:infinity`, `:negative_infinity` and `:nan`.
  """

  defstruct []

  defimpl ExVirt.XDR.Encoding do
    def encode(_, :infinity), do: {:ok, <<0::1, 2047::11, 0::52>>}
    def encode(_, :negative_infinity), do: {:ok, <<1::1, 2047::11, 0::52>>}

    # Quiet NaN. IEEE 754 allows any non-zero mantissa, decode/2 reads all of
    # them back as :nan.
    def encode(_, :nan), do: {:ok, <<0::1, 2047::11, 1::1, 0::51>>}

    def encode(_, float) when is_float(float) do
      {:ok, <<float::float-64>>}
    end

    def encode(_, _) do
      {:error, :not_float}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<0::1, 2047::11, 0::52, rest::binary>> -> {:ok, :infinity, rest}
        <<1::1, 2047::11, 0::52, rest::binary>> -> {:ok, :negative_infinity, rest}
        # An exponent of all ones with any mantissa left over is a NaN.
        <<_::1, 2047::11, _::52, rest::binary>> -> {:ok, :nan, rest}
        <<float::float-64, rest::binary>> -> {:ok, float, rest}
        rest -> {:error, rest}
      end
    end
  end
end
