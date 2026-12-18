defmodule ExVirt.XDR.DataType.Quadruple.Value do
  @moduledoc """
  The three fields of an IEEE 754 quadruple precision number.

  `sign` is 0 or 1, `exponent` is 0..32767 and holds the bias of 16383, and
  `mantissa` is 0..2^112-1. The fields are stored as read from the wire, so
  every one of the 2^128 bit patterns has a value here, including the
  infinities, every NaN payload, and the subnormals no Elixir float can hold.

  `from_float/1` is exact. Quadruple precision covers the whole range and
  precision of an Elixir float, so no value is lost or rounded.

  `to_float/2` is not, and takes a `:strict` option for what to do about it.
  """

  import Bitwise

  defstruct [:sign, :exponent, :mantissa]

  @mantissa_bits 112
  @mantissa_max (1 <<< @mantissa_bits) - 1
  @exponent_max 32_767

  @quadruple_bias 16_383

  # The smallest exponent a quadruple normal holds. Subnormals share it, since
  # they drop the implicit leading one rather than count further down.
  @quadruple_min_exponent 1 - @quadruple_bias

  @double_bias 1023
  @double_mantissa_bits 52
  # All ones, which double precision reserves for the infinities and the NaNs.
  @double_exponent_max 2047
  @double_hidden_bit 1 <<< @double_mantissa_bits
  @double_min_exponent 1 - @double_bias
  @double_min_subnormal_exponent @double_min_exponent - @double_mantissa_bits

  # Bits the mantissa gains when widening from double to quadruple precision.
  @widening @mantissa_bits - @double_mantissa_bits

  # A double subnormal is a quadruple normal, so its exponent counts from the
  # smallest double, 2^-1074, rather than from the bias.
  @subnormal_bias @quadruple_bias + @double_min_subnormal_exponent

  @doc """
  Converts an Elixir float, `:infinity`, `:negative_infinity` or `:nan` into a
  value.
  """
  def from_float(:infinity), do: %__MODULE__{sign: 0, exponent: @exponent_max, mantissa: 0}

  def from_float(:negative_infinity),
    do: %__MODULE__{sign: 1, exponent: @exponent_max, mantissa: 0}

  # Quiet NaN. IEEE 754 allows any non-zero mantissa, to_float/1 reads all of
  # them back as :nan.
  def from_float(:nan),
    do: %__MODULE__{sign: 0, exponent: @exponent_max, mantissa: 1 <<< (@mantissa_bits - 1)}

  def from_float(float) when is_float(float) do
    case <<float::float-64>> do
      <<sign::1, 0::11, 0::52>> ->
        %__MODULE__{sign: sign, exponent: 0, mantissa: 0}

      <<sign::1, 0::11, mantissa::52>> ->
        # Re-seat the implicit leading one the double left out, then left-align
        # what remains of the mantissa.
        leading = bit_size_of(mantissa) - 1

        %__MODULE__{
          sign: sign,
          exponent: leading + @subnormal_bias,
          mantissa: (mantissa - (1 <<< leading)) <<< (@mantissa_bits - leading)
        }

      <<sign::1, exponent::11, mantissa::52>> ->
        %__MODULE__{
          sign: sign,
          exponent: exponent - @double_bias + @quadruple_bias,
          mantissa: mantissa <<< @widening
        }
    end
  end

  @doc """
  Converts a value into an Elixir float, `:infinity`, `:negative_infinity` or
  `:nan`.

  ## Options

    * `:strict` - `true` by default. Returns `{:error, :not_representable}`
      unless double precision holds the value exactly. Set it to `false` to
      round to the nearest double instead, ties to even, which returns an
      infinity for a value too large to hold and a zero for one too small.

  Returns `{:error, :out_of_bounds}` when a field is outside its range,
  whatever the option.
  """
  def to_float(value, opts \\ [])

  def to_float(%__MODULE__{sign: 0, exponent: @exponent_max, mantissa: 0}, _opts),
    do: {:ok, :infinity}

  def to_float(%__MODULE__{sign: 1, exponent: @exponent_max, mantissa: 0}, _opts),
    do: {:ok, :negative_infinity}

  def to_float(%__MODULE__{sign: sign, exponent: @exponent_max, mantissa: mantissa}, _opts)
      when sign in 0..1 and mantissa in 0..@mantissa_max,
      do: {:ok, :nan}

  def to_float(%__MODULE__{sign: sign, exponent: exponent, mantissa: mantissa} = value, opts)
      when sign in 0..1 and exponent in 0..(@exponent_max - 1)//1 and mantissa in 0..@mantissa_max do
    float = nearest_double(sign, exponent, mantissa)

    if Keyword.get(opts, :strict, true) and from_float(float) != value do
      {:error, :not_representable}
    else
      {:ok, float}
    end
  end

  def to_float(%__MODULE__{}, _opts), do: {:error, :out_of_bounds}

  defp nearest_double(sign, 0, 0), do: zero(sign)

  # Quadruple subnormals carry no implicit leading one.
  defp nearest_double(sign, 0, mantissa),
    do: round_to_double(sign, mantissa, @quadruple_min_exponent - @mantissa_bits)

  defp nearest_double(sign, exponent, mantissa) do
    round_to_double(
      sign,
      (1 <<< @mantissa_bits) + mantissa,
      exponent - @quadruple_bias - @mantissa_bits
    )
  end

  # Rounds significand * 2^scale to the nearest double.
  defp round_to_double(sign, significand, scale) do
    bits = bit_size_of(significand)

    drop =
      if bits - 1 + scale >= @double_min_exponent do
        bits - (@double_mantissa_bits + 1)
      else
        # Below the smallest double normal every result shares one scale, so
        # the count of bits to drop follows from the scale alone.
        @double_min_subnormal_exponent - scale
      end

    build_double(sign, round_half_even(significand, drop), scale + drop)
  end

  defp round_half_even(significand, drop) when drop > 0 do
    kept = significand >>> drop
    dropped = band(significand, (1 <<< drop) - 1)
    half = 1 <<< (drop - 1)

    cond do
      dropped > half -> kept + 1
      dropped < half -> kept
      band(kept, 1) == 1 -> kept + 1
      true -> kept
    end
  end

  defp build_double(sign, 0, _scale), do: zero(sign)

  # Rounding up carried into the next exponent.
  defp build_double(sign, significand, scale) when significand >= @double_hidden_bit * 2,
    do: build_double(sign, significand >>> 1, scale + 1)

  defp build_double(sign, significand, scale) when significand >= @double_hidden_bit do
    case scale + @double_mantissa_bits + @double_bias do
      exponent when exponent >= @double_exponent_max -> infinity(sign)
      exponent -> double(sign, exponent, significand - @double_hidden_bit)
    end
  end

  defp build_double(sign, significand, _scale), do: double(sign, 0, significand)

  defp zero(0), do: 0.0
  defp zero(1), do: -0.0

  defp infinity(0), do: :infinity
  defp infinity(1), do: :negative_infinity

  defp double(sign, exponent, mantissa) do
    <<float::float-64>> = <<sign::1, exponent::11, mantissa::52>>
    float
  end

  defp bit_size_of(integer) when integer > 0 do
    integer |> Integer.digits(2) |> length()
  end
end
