defmodule ExVirt.XDR.DataType.Quadruple do
  @moduledoc """
  IEEE 754 quadruple precision, as defined in RFC 4506 section 4.8.

  Elixir floats are double precision, so there is no term for a quadruple.
  `ExVirt.XDR.DataType.Quadruple.Value` holds the sign, exponent and mantissa fields as
  read from the wire, and is the only value this type encodes. Use
  `ExVirt.XDR.DataType.Quadruple.Value.from_float/1` and
  `ExVirt.XDR.DataType.Quadruple.Value.to_float/1` to convert.
  """

  defstruct []

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR.DataType.Quadruple.Value

    @mantissa_max Bitwise.bsl(1, 112) - 1

    def encode(_, %Value{sign: sign, exponent: exponent, mantissa: mantissa})
        when sign in 0..1 and exponent in 0..32_767 and mantissa in 0..@mantissa_max do
      {:ok, <<sign::1, exponent::15, mantissa::112>>}
    end

    def encode(_, _value) do
      {:error, :out_of_bounds}
    end

    def decode(_, binary) when is_binary(binary) do
      case binary do
        <<sign::1, exponent::15, mantissa::112, rest::binary>> ->
          {:ok, %Value{sign: sign, exponent: exponent, mantissa: mantissa}, rest}

        rest ->
          {:error, rest}
      end
    end
  end
end
