defmodule ExVirt.XDR.DataType.Quadruple.ValueTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias ExVirt.XDR.DataType.Quadruple.Value

  @mantissa_max (1 <<< 112) - 1
  @exponent_max 32_767

  @fixture "test/fixtures/binary128_vectors.txt"
  @external_resource @fixture

  describe "from_float/1" do
    test "widens a normal double" do
      assert Value.from_float(1.0) == %Value{sign: 0, exponent: 16_383, mantissa: 0}
      assert Value.from_float(2.0) == %Value{sign: 0, exponent: 16_384, mantissa: 0}
      assert Value.from_float(-0.5) == %Value{sign: 1, exponent: 16_382, mantissa: 0}
    end

    test "keeps the sign of a zero" do
      assert Value.from_float(0.0) == %Value{sign: 0, exponent: 0, mantissa: 0}
      assert Value.from_float(-0.0) == %Value{sign: 1, exponent: 0, mantissa: 0}
    end

    test "normalizes a subnormal double" do
      # 2^-1074, the smallest double. Quadruple precision holds it as a normal
      # number, so the mantissa loses its leading one and the exponent counts
      # down from the bias.
      assert Value.from_float(5.0e-324) == %Value{sign: 0, exponent: 15_309, mantissa: 0}

      # The largest subnormal double, 2^-1022 - 2^-1074.
      assert %Value{sign: 0, exponent: 15_360, mantissa: mantissa} =
               Value.from_float(2.225073858507201e-308)

      assert mantissa == ((1 <<< 51) - 1) <<< 61
    end

    test "converts the infinities and NaN" do
      assert Value.from_float(:infinity) == %Value{sign: 0, exponent: 32_767, mantissa: 0}

      assert Value.from_float(:negative_infinity) ==
               %Value{sign: 1, exponent: 32_767, mantissa: 0}

      assert Value.from_float(:nan) == %Value{sign: 0, exponent: 32_767, mantissa: 1 <<< 111}
    end

    property "loses nothing, for every float" do
      check all float <- float() do
        assert {:ok, converted} = float |> Value.from_float() |> Value.to_float()
        assert converted === float
      end
    end

    property "loses nothing, for the smallest doubles" do
      check all float <- float(min: -1.0e-308, max: 1.0e-308) do
        assert {:ok, converted} = float |> Value.from_float() |> Value.to_float()
        assert converted === float
      end
    end

    property "round-trips the infinities and NaN" do
      check all atom <- member_of([:infinity, :negative_infinity, :nan]) do
        assert atom |> Value.from_float() |> Value.to_float() == {:ok, atom}
      end
    end

    property "produces fields that are always in range" do
      check all float <- float() do
        assert %Value{sign: sign, exponent: exponent, mantissa: mantissa} =
                 Value.from_float(float)

        assert sign in 0..1
        assert exponent in 0..@exponent_max
        assert mantissa in 0..@mantissa_max
      end
    end
  end

  describe "to_float/2" do
    test "converts the infinities and every NaN payload" do
      assert Value.to_float(%Value{sign: 0, exponent: 32_767, mantissa: 0}) == {:ok, :infinity}

      assert Value.to_float(%Value{sign: 1, exponent: 32_767, mantissa: 0}) ==
               {:ok, :negative_infinity}

      assert Value.to_float(%Value{sign: 0, exponent: 32_767, mantissa: 1}) == {:ok, :nan}
      assert Value.to_float(%Value{sign: 1, exponent: 32_767, mantissa: 1}) == {:ok, :nan}

      assert Value.to_float(%Value{sign: 0, exponent: 32_767, mantissa: @mantissa_max}) ==
               {:ok, :nan}
    end

    test "keeps the sign of a zero" do
      assert Value.to_float(%Value{sign: 0, exponent: 0, mantissa: 0}) == {:ok, 0.0}
      assert Value.to_float(%Value{sign: 1, exponent: 0, mantissa: 0}) == {:ok, -0.0}
    end

    test "narrows back to a subnormal double" do
      # The three values around the boundary: the smallest double, the largest
      # subnormal, and the smallest normal.
      for float <- [5.0e-324, 2.225073858507201e-308, 2.2250738585072014e-308, -5.0e-324] do
        assert {:ok, converted} = float |> Value.from_float() |> Value.to_float()
        assert converted === float
      end
    end

    test "rejects fields that are out of range" do
      assert Value.to_float(%Value{sign: 2, exponent: 16_383, mantissa: 0}) ==
               {:error, :out_of_bounds}

      assert Value.to_float(%Value{sign: 0, exponent: 16_383, mantissa: @mantissa_max + 1}) ==
               {:error, :out_of_bounds}

      assert Value.to_float(%Value{sign: 0, exponent: -1, mantissa: 0}) ==
               {:error, :out_of_bounds}
    end

    property "returns a term or an error for every value" do
      check all value <- quadruple_value() do
        case Value.to_float(value) do
          {:ok, term} -> assert is_float(term) or term in [:infinity, :negative_infinity, :nan]
          {:error, reason} -> assert reason == :not_representable
        end
      end
    end
  end

  describe "to_float/2 with strict: true" do
    test "is the default" do
      value = %Value{sign: 0, exponent: 16_383, mantissa: 1}

      assert Value.to_float(value) == {:error, :not_representable}
      assert Value.to_float(value, strict: true) == {:error, :not_representable}
    end

    test "rejects a value that needs more mantissa bits" do
      assert Value.to_float(%Value{sign: 0, exponent: 16_383, mantissa: 1}) ==
               {:error, :not_representable}

      # 0.1 in quadruple precision. Double precision rounds it.
      assert Value.to_float(%Value{
               sign: 0,
               exponent: 16_379,
               mantissa: 0x999999999999999999999999999A
             }) == {:error, :not_representable}
    end

    test "rejects an exponent double precision cannot hold" do
      assert Value.to_float(%Value{sign: 0, exponent: 17_407, mantissa: 0}) ==
               {:error, :not_representable}

      assert Value.to_float(%Value{sign: 0, exponent: 15_308, mantissa: 0}) ==
               {:error, :not_representable}
    end

    test "rejects a value just under the smallest double" do
      # 2^-1074 is the smallest double, so any mantissa bit below it is lost.
      assert Value.to_float(%Value{sign: 0, exponent: 15_309, mantissa: 1}) ==
               {:error, :not_representable}

      assert Value.to_float(%Value{sign: 0, exponent: 15_309, mantissa: 0}) == {:ok, 5.0e-324}
    end

    test "rejects a quadruple subnormal" do
      assert Value.to_float(%Value{sign: 0, exponent: 0, mantissa: 1}) ==
               {:error, :not_representable}
    end
  end

  describe "to_float/2 with strict: false" do
    test "rounds to the nearest double" do
      # 0.1 in quadruple precision.
      value = %Value{sign: 0, exponent: 16_379, mantissa: 0x999999999999999999999999999A}

      assert Value.to_float(value, strict: false) == {:ok, 0.1}
    end

    test "rounds up and down around a double" do
      # An ULP of 1.0 is 2^60 in quadruple mantissa bits, so the tie sits at
      # 2^59. Below it the value rounds back to 1.0, above it to the next
      # double up.
      for mantissa <- [1, (1 <<< 59) - 1] do
        value = %Value{sign: 0, exponent: 16_383, mantissa: mantissa}
        assert Value.to_float(value, strict: false) == {:ok, 1.0}
      end

      for mantissa <- [(1 <<< 59) + 1, (1 <<< 60) - 1, (1 <<< 60) + 1] do
        value = %Value{sign: 0, exponent: 16_383, mantissa: mantissa}
        assert Value.to_float(value, strict: false) == {:ok, 1.0000000000000002}
      end
    end

    test "breaks a tie towards the even mantissa" do
      # Half an ULP above 1.0. The kept mantissa is even, so it stays.
      value = %Value{sign: 0, exponent: 16_383, mantissa: 1 <<< 59}
      assert Value.to_float(value, strict: false) == {:ok, 1.0}

      # Half an ULP above the next double up. That mantissa is odd, so the tie
      # rounds away from it.
      value = %Value{sign: 0, exponent: 16_383, mantissa: (1 <<< 60) + (1 <<< 59)}
      assert Value.to_float(value, strict: false) == {:ok, 1.0000000000000004}
    end

    test "returns an infinity for an overflow" do
      assert Value.to_float(%Value{sign: 0, exponent: 20_000, mantissa: 0}, strict: false) ==
               {:ok, :infinity}

      assert Value.to_float(%Value{sign: 1, exponent: 20_000, mantissa: 0}, strict: false) ==
               {:ok, :negative_infinity}

      # The largest double stays finite.
      largest = ((1 <<< 52) - 1) <<< 60

      assert Value.to_float(%Value{sign: 0, exponent: 17_406, mantissa: largest}, strict: false) ==
               {:ok, 1.7976931348623157e308}

      # Half an ULP above it rounds up past every finite double.
      assert Value.to_float(%Value{sign: 0, exponent: 17_406, mantissa: @mantissa_max},
               strict: false
             ) == {:ok, :infinity}
    end

    test "returns a zero for an underflow" do
      assert Value.to_float(%Value{sign: 0, exponent: 1, mantissa: 0}, strict: false) ==
               {:ok, 0.0}

      assert Value.to_float(%Value{sign: 1, exponent: 1, mantissa: 0}, strict: false) ==
               {:ok, -0.0}

      # A quadruple subnormal, far below the smallest double.
      assert Value.to_float(%Value{sign: 0, exponent: 0, mantissa: 1}, strict: false) ==
               {:ok, 0.0}

      # Exactly half the smallest double. The tie rounds to the even zero.
      assert Value.to_float(%Value{sign: 0, exponent: 15_308, mantissa: 0}, strict: false) ==
               {:ok, 0.0}

      # Just over half, which rounds up to the smallest double.
      assert Value.to_float(%Value{sign: 0, exponent: 15_308, mantissa: 1}, strict: false) ==
               {:ok, 5.0e-324}
    end

    test "returns the exact value when there is one" do
      for float <- [0.0, -0.0, 1.0, -2.25, 5.0e-324, 1.7976931348623157e308] do
        value = Value.from_float(float)
        assert Value.to_float(value, strict: false) == {:ok, float}
      end
    end

    test "rejects fields that are out of range" do
      assert Value.to_float(%Value{sign: 2, exponent: 16_383, mantissa: 0}, strict: false) ==
               {:error, :out_of_bounds}
    end

    property "only errors on fields that are out of range" do
      check all value <- quadruple_value() do
        assert {:ok, term} = Value.to_float(value, strict: false)
        assert is_float(term) or term in [:infinity, :negative_infinity, :nan]
      end
    end

    property "agrees with strict mode on the values strict mode accepts" do
      check all value <- quadruple_value() do
        case Value.to_float(value, strict: true) do
          {:ok, term} -> assert Value.to_float(value, strict: false) == {:ok, term}
          {:error, :not_representable} -> assert {:ok, _} = Value.to_float(value, strict: false)
        end
      end
    end

    property "keeps the order of the values it rounds" do
      check all a <- quadruple_value(constant(0)),
                b <- quadruple_value(constant(0)) do
        # For one sign the fields sort in the same order as the values.
        [low, high] = Enum.sort_by([a, b], &{&1.exponent, &1.mantissa})

        assert {:ok, low_float} = Value.to_float(low, strict: false)
        assert {:ok, high_float} = Value.to_float(high, strict: false)

        if is_float(low_float) and is_float(high_float) do
          assert low_float <= high_float
        end
      end
    end
  end

  # The properties above only show that the two conversions agree with each
  # other. These vectors come from Zig's f128, so they also pin the field
  # layout and the rounding against a separate implementation.
  # test/fixtures/binary128_vectors.zig regenerates the file.
  describe "the reference vectors from Zig's f128" do
    test "the fixture holds every vector" do
      {widen, narrow} = Enum.split_with(vectors(), &(elem(&1, 0) == "D"))

      assert length(widen) > 700
      assert length(narrow) > 1700
    end

    test "from_float/1 widens to the same bits" do
      mismatches =
        for {"D", double, quadruple} <- vectors(),
            float = double_from_bits(double),
            actual = Value.from_float(float),
            expected = value_from_bits(quadruple),
            actual != expected do
          {float, actual, expected}
        end

      assert mismatches == [], report(mismatches)
    end

    test "to_float/2 narrows to the same bits when not strict" do
      mismatches =
        for {"Q", quadruple, double} <- vectors(),
            value = value_from_bits(quadruple),
            {:ok, actual} = Value.to_float(value, strict: false),
            expected = double_from_bits(double),
            actual !== expected do
          {value, actual, expected}
        end

      assert mismatches == [], report(mismatches)
    end

    test "to_float/2 accepts exactly the vectors that narrow without loss" do
      mismatches =
        for {"Q", quadruple, _double} <- vectors(),
            value = value_from_bits(quadruple),
            expected = lossless(value),
            actual = strict(value),
            actual != expected do
          {value, actual, expected}
        end

      assert mismatches == [], report(mismatches)
    end
  end

  defp quadruple_value(sign \\ integer(0..1)) do
    gen all sign <- sign,
            exponent <- integer(0..@exponent_max),
            mantissa <- integer(0..@mantissa_max) do
      %Value{sign: sign, exponent: exponent, mantissa: mantissa}
    end
  end

  # An infinity or a NaN pattern is exact, so both modes return its atom. Any
  # other atom comes from an overflow, which only the rounding mode allows.
  defp lossless(%Value{exponent: @exponent_max} = value), do: Value.to_float(value)

  # The narrowing lost nothing when widening the result returns the input,
  # which is what strict mode has to accept.
  defp lossless(value) do
    {:ok, rounded} = Value.to_float(value, strict: false)

    if is_float(rounded) and Value.from_float(rounded) == value do
      {:ok, rounded}
    else
      :rejected
    end
  end

  defp strict(value) do
    case Value.to_float(value, strict: true) do
      {:error, :not_representable} -> :rejected
      other -> other
    end
  end

  defp vectors do
    @fixture
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.map(fn line ->
      [kind, input, expected] = String.split(line)
      {kind, String.to_integer(input, 16), String.to_integer(expected, 16)}
    end)
  end

  defp value_from_bits(bits) do
    <<sign::1, exponent::15, mantissa::112>> = <<bits::128>>
    %Value{sign: sign, exponent: exponent, mantissa: mantissa}
  end

  # The infinities and the NaNs have no double term in Elixir, so they come
  # back from the vectors as the atoms the conversions use.
  defp double_from_bits(bits) do
    case <<bits::64>> do
      <<0::1, 2047::11, 0::52>> -> :infinity
      <<1::1, 2047::11, 0::52>> -> :negative_infinity
      <<_::1, 2047::11, _::52>> -> :nan
      <<float::float-64>> -> float
    end
  end

  defp report(mismatches) do
    sample =
      mismatches
      |> Enum.take(5)
      |> Enum.map_join("\n", fn {input, actual, expected} ->
        "  #{inspect(input)}\n    expected: #{inspect(expected)}\n    actual:   #{inspect(actual)}"
      end)

    "#{length(mismatches)} vectors disagree with the reference:\n#{sample}"
  end
end
