defmodule ExVirt.XDR.DataType.Float do
  @moduledoc """
  IEEE 754 single precision, as defined in RFC 4506 section 4.6.

  Elixir floats are double precision. Set `strict: true` to reject every value
  that does not survive the narrowing to 32 bits unchanged. With `strict:
  false` the runtime rounds to the nearest single, overflows to an infinity and
  underflows to a zero without reporting it.

  Infinities and NaN have no float term in Elixir. They encode and decode as
  `:infinity`, `:negative_infinity` and `:nan`.
  """

  defstruct strict: false

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(_, :infinity), do: {:ok, <<0::1, 255::8, 0::23>>}
    def encode(_, :negative_infinity), do: {:ok, <<1::1, 255::8, 0::23>>}

    # Quiet NaN. IEEE 754 allows any non-zero mantissa, decode/2 reads all of
    # them back as :nan.
    def encode(_, :nan), do: {:ok, <<0::1, 255::8, 1::1, 0::22>>}

    def encode(%XDR.DataType.Float{strict: true}, float) when is_float(float) do
      case <<float::float-32>> do
        <<rounded::float-32>> = binary when rounded === float -> {:ok, binary}
        _ -> {:error, :not_representable}
      end
    end

    def encode(_, float) when is_float(float) do
      {:ok, <<float::float-32>>}
    end

    def encode(_, _float) do
      {:error, :out_of_bounds}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<0::1, 255::8, 0::23, rest::binary>> -> {:ok, :infinity, rest}
        <<1::1, 255::8, 0::23, rest::binary>> -> {:ok, :negative_infinity, rest}
        # An exponent of all ones with any mantissa left over is a NaN.
        <<_::1, 255::8, _::23, rest::binary>> -> {:ok, :nan, rest}
        <<float::float-32, rest::binary>> -> {:ok, float, rest}
        rest -> {:error, rest}
      end
    end
  end
end
