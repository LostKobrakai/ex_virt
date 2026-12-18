defmodule ExVirt.XDR.EncodingTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias ExVirt.XDR.DataType
  alias ExVirt.XDR.DataType.Quadruple.Value
  alias ExVirt.XDR.Encoding

  @mantissa_max (1 <<< 112) - 1

  @int32 -2_147_483_648..2_147_483_647
  @uint32 0..4_294_967_295
  @int64 -9_223_372_036_854_775_808..9_223_372_036_854_775_807
  @uint64 0..18_446_744_073_709_551_615

  describe "every encoding" do
    test "returns a result for any term, rather than raising" do
      for type <- encodings(), term <- terms() do
        result =
          try do
            Encoding.encode(type, term)
          rescue
            exception -> {:raised, exception.__struct__}
          end

        assert match?({:ok, _}, result) or match?({:error, _}, result),
               "#{inspect(type)} on #{inspect(term)} gave #{inspect(result)}"
      end
    end

    test "rejects a term of the wrong shape with an atom" do
      wrong = [self(), make_ref(), :atom]

      for type <- encodings(), term <- wrong do
        assert {:error, reason} = Encoding.encode(type, term),
               "#{inspect(type)} accepted #{inspect(term)}"

        assert is_atom(reason) or match?({_index, _reason}, reason),
               "#{inspect(type)} on #{inspect(term)} gave #{inspect(reason)}"
      end
    end
  end

  describe "ExVirt.XDR.DataType.Integer" do
    setup do
      %{type: %DataType.Integer{}}
    end

    test "encodes a positive integer as four big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 1) == {:ok, <<0, 0, 0, 1>>}
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, 0x01020304) == {:ok, <<1, 2, 3, 4>>}
    end

    test "encodes a negative integer in two's complement", %{type: type} do
      assert Encoding.encode(type, -1) == {:ok, <<255, 255, 255, 255>>}
      assert Encoding.encode(type, -2) == {:ok, <<255, 255, 255, 254>>}
    end

    test "encodes the bounds of the 32 bit signed range", %{type: type} do
      assert Encoding.encode(type, 2_147_483_647) == {:ok, <<127, 255, 255, 255>>}
      assert Encoding.encode(type, -2_147_483_648) == {:ok, <<128, 0, 0, 0>>}
    end

    test "rejects integers outside the 32 bit signed range", %{type: type} do
      assert Encoding.encode(type, 2_147_483_648) == {:error, :out_of_bounds}
      assert Encoding.encode(type, -2_147_483_649) == {:error, :out_of_bounds}
    end

    test "rejects values that are not integers", %{type: type} do
      assert Encoding.encode(type, 1.0) == {:error, :out_of_bounds}
      assert Encoding.encode(type, "1") == {:error, :out_of_bounds}
      assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
    end

    test "decodes four bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:ok, 1, <<>>}
      assert Encoding.decode(type, <<255, 255, 255, 255>>) == {:ok, -1, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, "tail">>) == {:ok, 1, "tail"}
    end

    property "returns the input as the error when fewer than four bytes are left", %{type: type} do
      check all binary <- binary(max_length: 3) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every value it accepts, leaving trailing bytes untouched", %{type: type} do
      check all int <- integer(@int32), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, int)
        assert byte_size(binary) == 4
        assert Encoding.decode(type, binary <> tail) == {:ok, int, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.UnsignedInteger" do
    setup do
      %{type: %DataType.UnsignedInteger{}}
    end

    test "encodes an integer as four big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, 1) == {:ok, <<0, 0, 0, 1>>}
      assert Encoding.encode(type, 0x01020304) == {:ok, <<1, 2, 3, 4>>}
    end

    test "encodes the bounds of the 32 bit unsigned range", %{type: type} do
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, 4_294_967_295) == {:ok, <<255, 255, 255, 255>>}
    end

    test "rejects integers outside the 32 bit unsigned range", %{type: type} do
      assert Encoding.encode(type, -1) == {:error, :out_of_bounds}
      assert Encoding.encode(type, 4_294_967_296) == {:error, :out_of_bounds}
    end

    test "rejects values that are not integers", %{type: type} do
      assert Encoding.encode(type, 1.0) == {:error, :out_of_bounds}
      assert Encoding.encode(type, "1") == {:error, :out_of_bounds}
      assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
    end

    test "decodes four bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:ok, 1, <<>>}
      assert Encoding.decode(type, <<255, 255, 255, 255>>) == {:ok, 4_294_967_295, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, "tail">>) == {:ok, 1, "tail"}
    end

    property "returns the input as the error when fewer than four bytes are left", %{type: type} do
      check all binary <- binary(max_length: 3) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every value it accepts, leaving trailing bytes untouched", %{type: type} do
      check all int <- integer(@uint32), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, int)
        assert byte_size(binary) == 4
        assert Encoding.decode(type, binary <> tail) == {:ok, int, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.HyperInteger" do
    setup do
      %{type: %DataType.HyperInteger{}}
    end

    test "encodes a positive integer as eight big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, 1) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 1>>}
      assert Encoding.encode(type, 0x0102030405060708) == {:ok, <<1, 2, 3, 4, 5, 6, 7, 8>>}
    end

    test "encodes a negative integer in two's complement", %{type: type} do
      assert Encoding.encode(type, -1) == {:ok, <<255, 255, 255, 255, 255, 255, 255, 255>>}
      assert Encoding.encode(type, -2) == {:ok, <<255, 255, 255, 255, 255, 255, 255, 254>>}
    end

    test "encodes the bounds of the 64 bit signed range", %{type: type} do
      assert Encoding.encode(type, 9_223_372_036_854_775_807) ==
               {:ok, <<127, 255, 255, 255, 255, 255, 255, 255>>}

      assert Encoding.encode(type, -9_223_372_036_854_775_808) ==
               {:ok, <<128, 0, 0, 0, 0, 0, 0, 0>>}
    end

    test "rejects integers outside the 64 bit signed range", %{type: type} do
      assert Encoding.encode(type, 9_223_372_036_854_775_808) == {:error, :out_of_bounds}
      assert Encoding.encode(type, -9_223_372_036_854_775_809) == {:error, :out_of_bounds}
    end

    test "rejects values that are not integers", %{type: type} do
      assert Encoding.encode(type, 1.0) == {:error, :out_of_bounds}
      assert Encoding.encode(type, "1") == {:error, :out_of_bounds}
      assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
    end

    test "decodes eight bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 1>>) == {:ok, 1, <<>>}
      assert Encoding.decode(type, <<255, 255, 255, 255, 255, 255, 255, 255>>) == {:ok, -1, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 1, "tail">>) == {:ok, 1, "tail"}
    end

    property "returns the input as the error when fewer than eight bytes are left", %{type: type} do
      check all binary <- binary(max_length: 7) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every value it accepts, leaving trailing bytes untouched", %{type: type} do
      check all int <- integer(@int64), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, int)
        assert byte_size(binary) == 8
        assert Encoding.decode(type, binary <> tail) == {:ok, int, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.UnsignedHyperInteger" do
    setup do
      %{type: %DataType.UnsignedHyperInteger{}}
    end

    test "encodes an integer as eight big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, 1) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 1>>}
      assert Encoding.encode(type, 0x0102030405060708) == {:ok, <<1, 2, 3, 4, 5, 6, 7, 8>>}
    end

    test "encodes the bounds of the 64 bit unsigned range", %{type: type} do
      assert Encoding.encode(type, 0) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 0>>}

      assert Encoding.encode(type, 18_446_744_073_709_551_615) ==
               {:ok, <<255, 255, 255, 255, 255, 255, 255, 255>>}
    end

    test "rejects integers outside the 64 bit unsigned range", %{type: type} do
      assert Encoding.encode(type, -1) == {:error, :out_of_bounds}
      assert Encoding.encode(type, 18_446_744_073_709_551_616) == {:error, :out_of_bounds}
    end

    test "rejects values that are not integers", %{type: type} do
      assert Encoding.encode(type, 1.0) == {:error, :out_of_bounds}
      assert Encoding.encode(type, "1") == {:error, :out_of_bounds}
      assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
    end

    test "decodes eight bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 1>>) == {:ok, 1, <<>>}

      assert Encoding.decode(type, <<255, 255, 255, 255, 255, 255, 255, 255>>) ==
               {:ok, 18_446_744_073_709_551_615, <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 1, "tail">>) == {:ok, 1, "tail"}
    end

    property "returns the input as the error when fewer than eight bytes are left", %{type: type} do
      check all binary <- binary(max_length: 7) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every value it accepts, leaving trailing bytes untouched", %{type: type} do
      check all int <- integer(@uint64), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, int)
        assert byte_size(binary) == 8
        assert Encoding.decode(type, binary <> tail) == {:ok, int, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Float" do
    setup do
      %{type: %DataType.Float{}, strict: %DataType.Float{strict: true}}
    end

    test "defaults to non-strict" do
      assert %DataType.Float{}.strict == false
    end

    test "encodes a float as four big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 0.0) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, -0.0) == {:ok, <<128, 0, 0, 0>>}
      assert Encoding.encode(type, 1.0) == {:ok, <<63, 128, 0, 0>>}
      assert Encoding.encode(type, -2.25) == {:ok, <<192, 16, 0, 0>>}
    end

    test "rejects values that are not floats", %{type: type, strict: strict} do
      for type <- [type, strict] do
        assert Encoding.encode(type, 1) == {:error, :out_of_bounds}
        assert Encoding.encode(type, "1.0") == {:error, :out_of_bounds}
        assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
      end
    end

    test "decodes four bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<63, 128, 0, 0>>) == {:ok, 1.0, <<>>}
      assert Encoding.decode(type, <<192, 16, 0, 0>>) == {:ok, -2.25, <<>>}
      assert Encoding.decode(type, <<63, 128, 0, 0, "tail">>) == {:ok, 1.0, "tail"}
    end

    test "rounds to the nearest single when not strict", %{type: type} do
      assert Encoding.encode(type, 0.1) == {:ok, <<61, 204, 204, 205>>}
      assert Encoding.decode(type, <<61, 204, 204, 205>>) == {:ok, 0.10000000149011612, <<>>}
    end

    test "encodes an overflow as an infinity when not strict", %{type: type} do
      assert Encoding.encode(type, 1.0e300) == {:ok, <<127, 128, 0, 0>>}
      assert Encoding.encode(type, -1.0e300) == {:ok, <<255, 128, 0, 0>>}
    end

    test "encodes an underflow as a zero when not strict", %{type: type} do
      assert Encoding.encode(type, 1.0e-320) == {:ok, <<0, 0, 0, 0>>}
    end

    test "strict mode accepts a value single precision holds exactly", %{strict: strict} do
      assert Encoding.encode(strict, 0.0) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(strict, -0.0) == {:ok, <<128, 0, 0, 0>>}
      assert Encoding.encode(strict, 0.5) == {:ok, <<63, 0, 0, 0>>}
      assert Encoding.encode(strict, -2.25) == {:ok, <<192, 16, 0, 0>>}
      assert Encoding.encode(strict, 16_777_216.0) == {:ok, <<75, 128, 0, 0>>}

      assert Encoding.encode(strict, 3.4028234663852886e38) ==
               {:ok, <<127, 127, 255, 255>>}
    end

    test "strict mode rejects a value that loses precision", %{strict: strict} do
      assert Encoding.encode(strict, 0.1) == {:error, :not_representable}
      assert Encoding.encode(strict, 16_777_217.0) == {:error, :not_representable}
    end

    test "strict mode rejects an overflow", %{strict: strict} do
      assert Encoding.encode(strict, 1.0e300) == {:error, :not_representable}
      assert Encoding.encode(strict, -1.0e300) == {:error, :not_representable}
      assert Encoding.encode(strict, 3.5e38) == {:error, :not_representable}
    end

    test "strict mode rejects an underflow to zero", %{strict: strict} do
      assert Encoding.encode(strict, 1.0e-320) == {:error, :not_representable}
    end

    test "encodes the infinities and NaN from atoms", %{type: type, strict: strict} do
      for type <- [type, strict] do
        assert Encoding.encode(type, :infinity) == {:ok, <<127, 128, 0, 0>>}
        assert Encoding.encode(type, :negative_infinity) == {:ok, <<255, 128, 0, 0>>}
        assert Encoding.encode(type, :nan) == {:ok, <<127, 192, 0, 0>>}
      end
    end

    test "decodes the infinities and NaN to atoms", %{type: type} do
      assert Encoding.decode(type, <<127, 128, 0, 0>>) == {:ok, :infinity, <<>>}
      assert Encoding.decode(type, <<255, 128, 0, 0>>) == {:ok, :negative_infinity, <<>>}
      assert Encoding.decode(type, <<127, 192, 0, 0>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<127, 128, 0, 0, "tail">>) == {:ok, :infinity, "tail"}
    end

    test "decodes every NaN payload to the same atom", %{type: type} do
      # Signaling, quiet, negative, and a payload in the low bits.
      assert Encoding.decode(type, <<0x7F, 0x80, 0x00, 0x01>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<0x7F, 0xC0, 0x00, 0x00>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<0xFF, 0xC0, 0x00, 0x00>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<0x7F, 0xFF, 0xFF, 0xFF>>) == {:ok, :nan, <<>>}
    end

    property "returns the input as the error when fewer than four bytes are left", %{type: type} do
      check all binary <- binary(max_length: 3) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips a value single precision holds exactly", %{type: type, strict: strict} do
      check all float <- single_float(), tail <- binary() do
        for type <- [type, strict] do
          assert {:ok, binary} = Encoding.encode(type, float)
          assert byte_size(binary) == 4
          assert {:ok, decoded, ^tail} = Encoding.decode(type, binary <> tail)
          assert decoded === float
        end
      end
    end

    property "round-trips the infinities and NaN", %{type: type} do
      check all atom <- member_of([:infinity, :negative_infinity, :nan]), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, atom)
        assert Encoding.decode(type, binary <> tail) == {:ok, atom, tail}
      end
    end

    property "strict mode accepts exactly the values that survive the narrowing", %{
      type: type,
      strict: strict
    } do
      check all float <- float() do
        assert {:ok, binary} = Encoding.encode(type, float)

        case Encoding.decode(type, binary) do
          {:ok, rounded, <<>>} when rounded === float ->
            assert Encoding.encode(strict, float) == {:ok, binary}

          _ ->
            assert Encoding.encode(strict, float) == {:error, :not_representable}
        end
      end
    end
  end

  describe "ExVirt.XDR.DataType.Double" do
    setup do
      %{type: %DataType.Double{}}
    end

    test "encodes a float as eight big-endian bytes", %{type: type} do
      assert Encoding.encode(type, 0.0) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, -0.0) == {:ok, <<128, 0, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, 1.0) == {:ok, <<63, 240, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, -2.25) == {:ok, <<192, 2, 0, 0, 0, 0, 0, 0>>}
    end

    test "holds a value single precision rounds", %{type: type} do
      assert {:ok, binary} = Encoding.encode(type, 0.1)
      assert Encoding.decode(type, binary) == {:ok, 0.1, <<>>}
    end

    test "rejects values that are not floats", %{type: type} do
      assert Encoding.encode(type, 1) == {:error, :not_float}
      assert Encoding.encode(type, "1.0") == {:error, :not_float}
      assert Encoding.encode(type, nil) == {:error, :not_float}
    end

    test "decodes eight bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<63, 240, 0, 0, 0, 0, 0, 0>>) == {:ok, 1.0, <<>>}
      assert Encoding.decode(type, <<192, 2, 0, 0, 0, 0, 0, 0>>) == {:ok, -2.25, <<>>}
      assert Encoding.decode(type, <<63, 240, 0, 0, 0, 0, 0, 0, "tail">>) == {:ok, 1.0, "tail"}
    end

    test "encodes the infinities and NaN from atoms", %{type: type} do
      assert Encoding.encode(type, :infinity) == {:ok, <<127, 240, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, :negative_infinity) == {:ok, <<255, 240, 0, 0, 0, 0, 0, 0>>}
      assert Encoding.encode(type, :nan) == {:ok, <<127, 248, 0, 0, 0, 0, 0, 0>>}
    end

    test "decodes the infinities and NaN to atoms", %{type: type} do
      assert Encoding.decode(type, <<127, 240, 0, 0, 0, 0, 0, 0>>) == {:ok, :infinity, <<>>}

      assert Encoding.decode(type, <<255, 240, 0, 0, 0, 0, 0, 0>>) ==
               {:ok, :negative_infinity, <<>>}

      assert Encoding.decode(type, <<127, 248, 0, 0, 0, 0, 0, 0>>) == {:ok, :nan, <<>>}

      assert Encoding.decode(type, <<127, 240, 0, 0, 0, 0, 0, 0, "tail">>) ==
               {:ok, :infinity, "tail"}
    end

    test "decodes every NaN payload to the same atom", %{type: type} do
      # Signaling, quiet, negative, and a payload in the low bits.
      assert Encoding.decode(type, <<0x7F, 0xF0, 0, 0, 0, 0, 0, 0x01>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<0x7F, 0xF8, 0, 0, 0, 0, 0, 0>>) == {:ok, :nan, <<>>}
      assert Encoding.decode(type, <<0xFF, 0xF8, 0, 0, 0, 0, 0, 0>>) == {:ok, :nan, <<>>}

      assert Encoding.decode(type, <<0x7F, 0xFF, 255, 255, 255, 255, 255, 255>>) ==
               {:ok, :nan, <<>>}
    end

    property "returns the input as the error when fewer than eight bytes are left", %{type: type} do
      check all binary <- binary(max_length: 7) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every float, leaving trailing bytes untouched", %{type: type} do
      check all float <- float(), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, float)
        assert byte_size(binary) == 8
        assert {:ok, decoded, ^tail} = Encoding.decode(type, binary <> tail)
        assert decoded === float
      end
    end

    property "round-trips the infinities and NaN", %{type: type} do
      check all atom <- member_of([:infinity, :negative_infinity, :nan]), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, atom)
        assert Encoding.decode(type, binary <> tail) == {:ok, atom, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Quadruple" do
    setup do
      %{type: %DataType.Quadruple{}}
    end

    test "encodes a value as sixteen big-endian bytes", %{type: type} do
      value = %Value{sign: 0, exponent: 16_383, mantissa: 0}
      assert Encoding.encode(type, value) == {:ok, <<0x3F, 0xFF, 0::112>>}

      value = %Value{sign: 1, exponent: 16_382, mantissa: 0}
      assert Encoding.encode(type, value) == {:ok, <<0xBF, 0xFE, 0::112>>}
    end

    test "rejects anything but a value", %{type: type} do
      assert Encoding.encode(type, 1.0) == {:error, :out_of_bounds}
      assert Encoding.encode(type, :infinity) == {:error, :out_of_bounds}
      assert Encoding.encode(type, nil) == {:error, :out_of_bounds}
      assert Encoding.encode(type, %DataType.Double{}) == {:error, :out_of_bounds}
    end

    test "rejects a value whose fields are out of range", %{type: type} do
      assert Encoding.encode(type, %Value{sign: 2, exponent: 0, mantissa: 0}) ==
               {:error, :out_of_bounds}

      assert Encoding.encode(type, %Value{sign: 0, exponent: 32_768, mantissa: 0}) ==
               {:error, :out_of_bounds}

      assert Encoding.encode(type, %Value{sign: 0, exponent: 0, mantissa: @mantissa_max + 1}) ==
               {:error, :out_of_bounds}

      assert Encoding.encode(type, %Value{sign: 0, exponent: -1, mantissa: 0}) ==
               {:error, :out_of_bounds}
    end

    test "decodes sixteen bytes and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0x3F, 0xFF, 0::112>>) ==
               {:ok, %Value{sign: 0, exponent: 16_383, mantissa: 0}, <<>>}

      assert Encoding.decode(type, <<0x3F, 0xFF, 0::112, "tail">>) ==
               {:ok, %Value{sign: 0, exponent: 16_383, mantissa: 0}, "tail"}
    end

    test "decodes the infinities and the NaN payloads as fields", %{type: type} do
      assert Encoding.decode(type, <<0x7F, 0xFF, 0::112>>) ==
               {:ok, %Value{sign: 0, exponent: 32_767, mantissa: 0}, <<>>}

      assert Encoding.decode(type, <<0xFF, 0xFF, 0::112>>) ==
               {:ok, %Value{sign: 1, exponent: 32_767, mantissa: 0}, <<>>}

      assert Encoding.decode(type, <<0x7F, 0xFF, 1::112>>) ==
               {:ok, %Value{sign: 0, exponent: 32_767, mantissa: 1}, <<>>}
    end

    property "returns the input as the error when fewer than sixteen bytes are left", %{
      type: type
    } do
      check all binary <- binary(max_length: 15) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips every value, leaving trailing bytes untouched", %{type: type} do
      check all value <- quadruple_value(), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, value)
        assert byte_size(binary) == 16
        assert Encoding.decode(type, binary <> tail) == {:ok, value, tail}
      end
    end

    property "decodes every sixteen byte pattern", %{type: type} do
      check all binary <- binary(length: 16), tail <- binary() do
        assert {:ok, %Value{} = value, ^tail} = Encoding.decode(type, binary <> tail)
        assert Encoding.encode(type, value) == {:ok, binary}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Enumeration" do
    setup do
      %{
        type: %DataType.Enumeration{
          declaration: %{red: 0, green: 1, blue: -1, far: 2_147_483_647}
        }
      }
    end

    test "encodes an identifier as the signed integer it maps to", %{type: type} do
      assert Encoding.encode(type, :red) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, :green) == {:ok, <<0, 0, 0, 1>>}
      assert Encoding.encode(type, :blue) == {:ok, <<255, 255, 255, 255>>}
      assert Encoding.encode(type, :far) == {:ok, <<127, 255, 255, 255>>}
    end

    test "accepts any term as an identifier" do
      type = %DataType.Enumeration{declaration: %{"a" => 0, 7 => 1, {:pair, 1} => 2}}

      assert Encoding.encode(type, "a") == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, 7) == {:ok, <<0, 0, 0, 1>>}
      assert Encoding.encode(type, {:pair, 1}) == {:ok, <<0, 0, 0, 2>>}
    end

    test "rejects an identifier the declaration does not list", %{type: type} do
      assert Encoding.encode(type, :purple) == {:error, :invalid_identifier}
      assert Encoding.encode(type, 0) == {:error, :invalid_identifier}
      assert Encoding.encode(type, nil) == {:error, :invalid_identifier}
    end

    test "rejects a declaration whose constant does not fit a signed integer" do
      type = %DataType.Enumeration{
        declaration: %{too_big: 2_147_483_648, not_int: :zero}
      }

      assert Encoding.encode(type, :too_big) == {:error, :invalid_declaration}
      assert Encoding.encode(type, :not_int) == {:error, :invalid_declaration}
    end

    test "decodes a constant back to its identifier and returns the rest", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:ok, :red, <<>>}
      assert Encoding.decode(type, <<255, 255, 255, 255>>) == {:ok, :blue, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, "tail">>) == {:ok, :green, "tail"}
    end

    property "rejects a constant the declaration does not list", %{type: type} do
      constants = Map.values(type.declaration)

      check all int <- filter(integer(@int32), &(&1 not in constants)) do
        binary = <<int::signed-integer-32>>
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "returns the input as the error when fewer than four bytes are left", %{type: type} do
      check all binary <- binary(max_length: 3) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips any identifier of any declaration" do
      check all declaration <- declaration(),
                identifier <- member_of(Map.keys(declaration)),
                tail <- binary() do
        type = %DataType.Enumeration{declaration: declaration}

        assert {:ok, binary} = Encoding.encode(type, identifier)
        assert byte_size(binary) == 4
        assert Encoding.decode(type, binary <> tail) == {:ok, identifier, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Boolean" do
    setup do
      %{type: %DataType.Boolean{}}
    end

    test "encodes false as 0 and true as 1", %{type: type} do
      assert Encoding.encode(type, false) == {:ok, <<0, 0, 0, 0>>}
      assert Encoding.encode(type, true) == {:ok, <<0, 0, 0, 1>>}
    end

    test "rejects values that are not booleans", %{type: type} do
      assert Encoding.encode(type, nil) == {:error, :not_boolean}
      assert Encoding.encode(type, 1) == {:error, :not_boolean}
      assert Encoding.encode(type, "true") == {:error, :not_boolean}
    end

    test "decodes 0 and 1 and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:ok, false, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:ok, true, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, "tail">>) == {:ok, true, "tail"}
    end

    property "rejects any constant other than 0 and 1", %{type: type} do
      check all int <- filter(integer(@int32), &(&1 not in 0..1)) do
        binary = <<int::signed-integer-32>>
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "returns the input as the error when fewer than four bytes are left", %{type: type} do
      check all binary <- binary(max_length: 3) do
        assert Encoding.decode(type, binary) == {:error, binary}
      end
    end

    property "round-trips both booleans, leaving trailing bytes untouched", %{type: type} do
      check all bool <- boolean(), tail <- binary() do
        assert {:ok, binary} = Encoding.encode(type, bool)
        assert Encoding.decode(type, binary <> tail) == {:ok, bool, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.FixedLengthOpaque" do
    test "encodes a payload padded to a multiple of four" do
      assert encoded(%DataType.FixedLengthOpaque{length: 0}, "") == {:ok, <<>>}
      assert encoded(%DataType.FixedLengthOpaque{length: 1}, "a") == {:ok, <<"a", 0, 0, 0>>}
      assert encoded(%DataType.FixedLengthOpaque{length: 3}, "abc") == {:ok, <<"abc", 0>>}
      assert encoded(%DataType.FixedLengthOpaque{length: 4}, "abcd") == {:ok, "abcd"}

      assert encoded(%DataType.FixedLengthOpaque{length: 5}, "abcde") ==
               {:ok, <<"abcde", 0, 0, 0>>}
    end

    test "rejects a payload the declared length does not match" do
      type = %DataType.FixedLengthOpaque{length: 4}

      assert encoded(type, "abc") == {:error, :length_mismatch}
      assert encoded(type, "abcde") == {:error, :length_mismatch}
      assert encoded(type, "") == {:error, :length_mismatch}
    end

    test "decodes the payload and returns the remaining binary" do
      type = %DataType.FixedLengthOpaque{length: 3}

      assert Encoding.decode(type, <<"abc", 0>>) == {:ok, "abc", <<>>}
      assert Encoding.decode(type, <<"abc", 0, "tail">>) == {:ok, "abc", "tail"}

      assert Encoding.decode(%DataType.FixedLengthOpaque{length: 4}, "abcd") ==
               {:ok, "abcd", <<>>}
    end

    test "rejects padding that is not zero" do
      type = %DataType.FixedLengthOpaque{length: 3}

      assert Encoding.decode(type, <<"abc", 9>>) == {:error, <<"abc", 9>>}
    end

    test "rejects a binary that stops short of the length" do
      type = %DataType.FixedLengthOpaque{length: 4}

      assert Encoding.decode(type, "abc") == {:error, "abc"}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    property "round-trips any payload of the declared length" do
      check all length <- integer(0..32),
                opaque <- binary(length: length),
                tail <- binary() do
        type = %DataType.FixedLengthOpaque{length: length}

        assert {:ok, iodata} = Encoding.encode(type, opaque)
        assert rem(IO.iodata_length(iodata), 4) == 0
        assert IO.iodata_length(iodata) < length + 4
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, opaque, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.VariableLengthOpaque" do
    setup do
      %{type: %DataType.VariableLengthOpaque{}}
    end

    test "holds any length an unsigned integer can carry", %{type: type} do
      assert type.max_length == 4_294_967_295
    end

    test "encodes the length, the payload and the padding", %{type: type} do
      assert encoded(type, "") == {:ok, <<0, 0, 0, 0>>}
      assert encoded(type, "a") == {:ok, <<0, 0, 0, 1, "a", 0, 0, 0>>}
      assert encoded(type, "abc") == {:ok, <<0, 0, 0, 3, "abc", 0>>}
      assert encoded(type, "abcd") == {:ok, <<0, 0, 0, 4, "abcd">>}
      assert encoded(type, "abcde") == {:ok, <<0, 0, 0, 5, "abcde", 0, 0, 0>>}
    end

    test "rejects a payload longer than the declared maximum" do
      type = %DataType.VariableLengthOpaque{max_length: 2}

      assert encoded(type, "abc") == {:error, :length_exceeded}
      assert encoded(type, "ab") == {:ok, <<0, 0, 0, 2, "ab", 0, 0>>}
    end

    test "decodes the payload and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 3, "abc", 0>>) == {:ok, "abc", <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 4, "abcd">>) == {:ok, "abcd", <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:ok, "", <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 3, "abc", 0, "tail">>) == {:ok, "abc", "tail"}
    end

    test "rejects a length beyond the declared maximum" do
      type = %DataType.VariableLengthOpaque{max_length: 2}
      binary = <<0, 0, 0, 3, "abc", 0>>

      assert Encoding.decode(type, binary) == {:error, binary}
    end

    test "rejects a payload that stops short of its length", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 8, "abc">>) == {:error, <<0, 0, 0, 8, "abc">>}
      assert Encoding.decode(type, <<0, 0, 0>>) == {:error, <<0, 0, 0>>}
    end

    property "round-trips any payload", %{type: type} do
      check all opaque <- binary(), tail <- binary() do
        assert {:ok, iodata} = Encoding.encode(type, opaque)
        assert rem(IO.iodata_length(iodata), 4) == 0
        assert IO.iodata_length(iodata) < byte_size(opaque) + 8
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, opaque, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.FixedLengthArray" do
    setup do
      %{
        type: %DataType.FixedLengthArray{
          length: 3,
          subtype: %DataType.Integer{}
        }
      }
    end

    test "encodes every element in order", %{type: type} do
      assert encoded(type, [1, -1, 2]) ==
               {:ok, <<0, 0, 0, 1, 255, 255, 255, 255, 0, 0, 0, 2>>}
    end

    test "encodes an empty array as no bytes" do
      type = %DataType.FixedLengthArray{
        length: 0,
        subtype: %DataType.Integer{}
      }

      assert encoded(type, []) == {:ok, <<>>}
    end

    test "rejects a list the declared length does not match", %{type: type} do
      assert encoded(type, [1, 2]) == {:error, :length_mismatch}
      assert encoded(type, [1, 2, 3, 4]) == {:error, :length_mismatch}
      assert encoded(type, []) == {:error, :length_mismatch}
    end

    test "reports the index of an element it cannot encode", %{type: type} do
      assert encoded(type, [1, 2_147_483_648, 3]) == {:error, {1, :out_of_bounds}}
      assert encoded(type, ["one", 2, 3]) == {:error, {0, :out_of_bounds}}
    end

    test "decodes the declared number of elements and returns the rest", %{type: type} do
      binary = <<0, 0, 0, 1, 255, 255, 255, 255, 0, 0, 0, 2>>

      assert Encoding.decode(type, binary) == {:ok, [1, -1, 2], <<>>}
      assert Encoding.decode(type, binary <> "tail") == {:ok, [1, -1, 2], "tail"}
    end

    test "stops at the declared length", %{type: type} do
      # A fourth element stays in the remainder.
      binary = <<0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 3, 0, 0, 0, 4>>

      assert Encoding.decode(type, binary) == {:ok, [1, 2, 3], <<0, 0, 0, 4>>}
    end

    test "decodes an empty array without reading anything" do
      type = %DataType.FixedLengthArray{
        length: 0,
        subtype: %DataType.Integer{}
      }

      assert Encoding.decode(type, <<>>) == {:ok, [], <<>>}
      assert Encoding.decode(type, "tail") == {:ok, [], "tail"}
    end

    test "returns the input when an element cannot be decoded", %{type: type} do
      binary = <<0, 0, 0, 1, 0, 0, 0, 2, 0, 0>>

      assert Encoding.decode(type, binary) == {:error, binary}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    test "threads the remainder through a subtype of varying width" do
      type = %DataType.FixedLengthArray{
        length: 2,
        subtype: %DataType.String{}
      }

      binary = <<0, 0, 0, 3, "abc", 0, 0, 0, 0, 4, "abcd">>

      assert encoded(type, ["abc", "abcd"]) == {:ok, binary}
      assert Encoding.decode(type, binary) == {:ok, ["abc", "abcd"], <<>>}
    end

    property "round-trips any list of the declared length", %{type: type} do
      check all list <- list_of(integer(@int32), length: 3), tail <- binary() do
        assert {:ok, iodata} = Encoding.encode(type, list)
        assert IO.iodata_length(iodata) == 12
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, list, tail}
      end
    end

    property "round-trips any length of array" do
      check all length <- integer(0..16),
                list <- list_of(integer(@int32), length: length),
                tail <- binary() do
        type = %DataType.FixedLengthArray{
          length: length,
          subtype: %DataType.Integer{}
        }

        assert {:ok, iodata} = Encoding.encode(type, list)
        assert IO.iodata_length(iodata) == length * 4
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, list, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.VariableLengthArray" do
    setup do
      %{type: %DataType.VariableLengthArray{subtype: %DataType.Integer{}}}
    end

    test "holds any length an unsigned integer can carry", %{type: type} do
      assert type.max_length == 4_294_967_295
    end

    test "encodes the count and then every element", %{type: type} do
      assert encoded(type, []) == {:ok, <<0, 0, 0, 0>>}
      assert encoded(type, [1]) == {:ok, <<0, 0, 0, 1, 0, 0, 0, 1>>}

      assert encoded(type, [1, -1, 2]) ==
               {:ok, <<0, 0, 0, 3, 0, 0, 0, 1, 255, 255, 255, 255, 0, 0, 0, 2>>}
    end

    test "rejects a list longer than the declared maximum" do
      type = %DataType.VariableLengthArray{
        subtype: %DataType.Integer{},
        max_length: 2
      }

      assert encoded(type, [1, 2, 3]) == {:error, :length_exceeded}
      assert encoded(type, [1, 2]) == {:ok, <<0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 2>>}
    end

    test "reports the index of an element it cannot encode", %{type: type} do
      assert encoded(type, [1, 2_147_483_648, 3]) == {:error, {1, :out_of_bounds}}
      assert encoded(type, ["one"]) == {:error, {0, :out_of_bounds}}
    end

    test "decodes the counted elements and returns the rest", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:ok, [], <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 7>>) == {:ok, [7], <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 2, "tail">>) ==
               {:ok, [1, 2], "tail"}
    end

    test "stops at the count, leaving anything after it", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 2>>) ==
               {:ok, [1], <<0, 0, 0, 2>>}
    end

    test "rejects a count beyond the declared maximum" do
      type = %DataType.VariableLengthArray{
        subtype: %DataType.Integer{},
        max_length: 1
      }

      binary = <<0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 2>>

      assert Encoding.decode(type, binary) == {:error, binary}
    end

    test "rejects a header it cannot read", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0>>) == {:error, <<0, 0, 0>>}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    test "returns the input when an element cannot be decoded", %{type: type} do
      binary = <<0, 0, 0, 2, 0, 0, 0, 1, 0, 0>>

      assert Encoding.decode(type, binary) == {:error, binary}
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:error, <<0, 0, 0, 1>>}
    end

    test "threads the remainder through a subtype of varying width" do
      type = %DataType.VariableLengthArray{subtype: %DataType.String{}}
      binary = <<0, 0, 0, 2, 0, 0, 0, 3, "abc", 0, 0, 0, 0, 4, "abcd">>

      assert encoded(type, ["abc", "abcd"]) == {:ok, binary}
      assert Encoding.decode(type, binary) == {:ok, ["abc", "abcd"], <<>>}
    end

    property "round-trips any list", %{type: type} do
      check all list <- list_of(integer(@int32), max_length: 16), tail <- binary() do
        assert {:ok, iodata} = Encoding.encode(type, list)
        assert IO.iodata_length(iodata) == (length(list) + 1) * 4
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, list, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Structure" do
    setup do
      %{
        type: %DataType.Structure{
          declaration: [
            count: %DataType.UnsignedInteger{},
            offset: %DataType.Integer{}
          ]
        }
      }
    end

    test "encodes the components in the order of the declaration", %{type: type} do
      assert encoded(type, %{count: 1, offset: -1}) ==
               {:ok, <<0, 0, 0, 1, 255, 255, 255, 255>>}

      # The map carries no order of its own.
      assert encoded(type, %{offset: -1, count: 1}) ==
               {:ok, <<0, 0, 0, 1, 255, 255, 255, 255>>}
    end

    test "encodes a declaration without components as no bytes" do
      assert encoded(%DataType.Structure{declaration: []}, %{}) == {:ok, <<>>}
    end

    test "leaves out a name the declaration does not list", %{type: type} do
      assert encoded(type, %{count: 1, offset: -1, extra: :ignored}) ==
               {:ok, <<0, 0, 0, 1, 255, 255, 255, 255>>}
    end

    test "reports the index of a component it cannot encode", %{type: type} do
      assert encoded(type, %{count: -1, offset: 0}) == {:error, {0, :out_of_bounds}}
      assert encoded(type, %{count: 0, offset: 2_147_483_648}) == {:error, {1, :out_of_bounds}}
    end

    test "reports the index of a component the value leaves out", %{type: type} do
      assert encoded(type, %{offset: 0}) == {:error, {0, :missing_component}}
      assert encoded(type, %{count: 0}) == {:error, {1, :missing_component}}
      assert encoded(type, %{}) == {:error, {0, :missing_component}}
    end

    test "decodes the components into a map and returns the rest", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 1, 255, 255, 255, 255>>) ==
               {:ok, %{count: 1, offset: -1}, <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 1, 255, 255, 255, 255, "tail">>) ==
               {:ok, %{count: 1, offset: -1}, "tail"}
    end

    test "decodes a declaration without components without reading anything" do
      type = %DataType.Structure{declaration: []}

      assert Encoding.decode(type, <<>>) == {:ok, %{}, <<>>}
      assert Encoding.decode(type, "tail") == {:ok, %{}, "tail"}
    end

    test "returns the input when a component cannot be decoded", %{type: type} do
      binary = <<0, 0, 0, 1, 255, 255>>

      assert Encoding.decode(type, binary) == {:error, binary}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    test "nests the other container types" do
      type = %DataType.Structure{
        declaration: [
          name: %DataType.String{},
          tags: %DataType.VariableLengthArray{subtype: %DataType.Integer{}},
          inner: %DataType.Structure{
            declaration: [flag: %DataType.Boolean{}]
          }
        ]
      }

      value = %{name: "vm", tags: [7], inner: %{flag: true}}

      binary =
        <<0, 0, 0, 2, "vm", 0, 0, 0, 0, 0, 1, 0, 0, 0, 7, 0, 0, 0, 1>>

      assert encoded(type, value) == {:ok, binary}
      assert Encoding.decode(type, binary) == {:ok, value, <<>>}
    end

    property "round-trips any value of the declaration" do
      type = %DataType.Structure{
        declaration: [
          count: %DataType.UnsignedInteger{},
          name: %DataType.String{},
          tags: %DataType.VariableLengthArray{subtype: %DataType.Integer{}}
        ]
      }

      check all count <- integer(@uint32),
                name <- string(0..127),
                tags <- list_of(integer(@int32), max_length: 8),
                tail <- binary() do
        value = %{count: count, name: name, tags: tags}

        assert {:ok, iodata} = Encoding.encode(type, value)
        assert rem(IO.iodata_length(iodata), 4) == 0
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, value, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Union" do
    setup do
      %{
        type: %DataType.Union{
          discriminant: %DataType.Enumeration{
            declaration: %{number: 0, text: 1, nothing: 2}
          },
          declaration: %{
            number: %DataType.Integer{},
            text: %DataType.String{}
          }
        }
      }
    end

    test "encodes the case and then its arm", %{type: type} do
      assert encoded(type, {:number, 7}) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 7>>}
      assert encoded(type, {:text, "bad"}) == {:ok, <<0, 0, 0, 1, 0, 0, 0, 3, "bad", 0>>}
    end

    test "takes any type the standard allows as a discriminant" do
      type = %DataType.Union{
        discriminant: %DataType.Boolean{},
        declaration: %{
          true => %DataType.Integer{},
          false => %DataType.String{}
        }
      }

      assert encoded(type, {true, 7}) == {:ok, <<0, 0, 0, 1, 0, 0, 0, 7>>}
      assert encoded(type, {false, "no"}) == {:ok, <<0, 0, 0, 0, 0, 0, 0, 2, "no", 0, 0>>}

      type = %DataType.Union{
        discriminant: %DataType.UnsignedInteger{},
        declaration: %{7 => %DataType.Integer{}}
      }

      assert encoded(type, {7, -1}) == {:ok, <<0, 0, 0, 7, 255, 255, 255, 255>>}
    end

    test "falls back to the default arm", %{type: type} do
      type = %{type | default: %DataType.UnsignedInteger{}}

      assert encoded(type, {:nothing, 9}) == {:ok, <<0, 0, 0, 2, 0, 0, 0, 9>>}
      assert Encoding.decode(type, <<0, 0, 0, 2, 0, 0, 0, 9>>) == {:ok, {:nothing, 9}, <<>>}
    end

    test "rejects a case the declaration leaves out", %{type: type} do
      assert encoded(type, {:nothing, 9}) == {:error, :missing_arm}
    end

    test "rejects a case the discriminant does not know", %{type: type} do
      assert encoded(type, {:missing, 9}) == {:error, :invalid_identifier}
    end

    test "reports the reason an arm cannot be encoded", %{type: type} do
      assert encoded(type, {:number, 2_147_483_648}) == {:error, :out_of_bounds}
      assert encoded(type, {:text, "Grüße"}) == {:error, :not_ascii}
    end

    test "decodes the case and its arm, returning the rest", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 7>>) == {:ok, {:number, 7}, <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 3, "bad", 0>>) ==
               {:ok, {:text, "bad"}, <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0, 0, 7, "tail">>) ==
               {:ok, {:number, 7}, "tail"}
    end

    test "returns the input when the discriminant is not a known case", %{type: type} do
      # 3 is outside the enumeration, 2 has no arm.
      assert Encoding.decode(type, <<0, 0, 0, 3, 0, 0, 0, 7>>) ==
               {:error, <<0, 0, 0, 3, 0, 0, 0, 7>>}

      assert Encoding.decode(type, <<0, 0, 0, 2, 0, 0, 0, 7>>) ==
               {:error, <<0, 0, 0, 2, 0, 0, 0, 7>>}
    end

    test "returns the input when the arm cannot be decoded", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0, 0, 0>>) == {:error, <<0, 0, 0, 0, 0, 0>>}
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:error, <<0, 0, 0, 0>>}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    test "nests inside a structure" do
      type = %DataType.Structure{
        declaration: [
          result: %DataType.Union{
            discriminant: %DataType.Boolean{},
            declaration: %{
              true => %DataType.Integer{},
              false => %DataType.String{}
            }
          },
          serial: %DataType.UnsignedInteger{}
        ]
      }

      value = %{result: {false, "oops"}, serial: 2}
      binary = <<0, 0, 0, 0, 0, 0, 0, 4, "oops", 0, 0, 0, 2>>

      assert encoded(type, value) == {:ok, binary}
      assert Encoding.decode(type, binary) == {:ok, value, <<>>}
    end

    property "round-trips every case", %{type: type} do
      check all value <-
                  one_of([
                    tuple({constant(:number), integer(@int32)}),
                    tuple({constant(:text), string(0..127)})
                  ]),
                tail <- binary() do
        assert {:ok, iodata} = Encoding.encode(type, value)
        assert rem(IO.iodata_length(iodata), 4) == 0
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, value, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Void" do
    setup do
      %{type: %DataType.Void{}}
    end

    test "encodes to no bytes", %{type: type} do
      assert Encoding.encode(type, nil) == {:ok, <<>>}
    end

    test "rejects any value but nil", %{type: type} do
      assert Encoding.encode(type, 0) == {:error, :not_void}
      assert Encoding.encode(type, <<>>) == {:error, :not_void}
      assert Encoding.encode(type, false) == {:error, :not_void}
    end

    test "decodes to nil without consuming anything", %{type: type} do
      assert Encoding.decode(type, <<>>) == {:ok, nil, <<>>}
      assert Encoding.decode(type, "tail") == {:ok, nil, "tail"}
    end

    test "carries a void arm of a union" do
      type = %DataType.Union{
        discriminant: %DataType.Enumeration{declaration: %{number: 0, nothing: 1}},
        declaration: %{
          number: %DataType.Integer{},
          nothing: %DataType.Void{}
        }
      }

      assert encoded(type, {:nothing, nil}) == {:ok, <<0, 0, 0, 1>>}
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:ok, {:nothing, nil}, <<>>}

      assert Encoding.decode(type, <<0, 0, 0, 1, "tail">>) == {:ok, {:nothing, nil}, "tail"}
      assert encoded(type, {:nothing, 0}) == {:error, :not_void}
    end

    test "carries a void component of a structure" do
      type = %DataType.Structure{
        declaration: [
          before: %DataType.UnsignedInteger{},
          padding: %DataType.Void{},
          after: %DataType.UnsignedInteger{}
        ]
      }

      value = %{before: 1, padding: nil, after: 2}
      binary = <<0, 0, 0, 1, 0, 0, 0, 2>>

      assert encoded(type, value) == {:ok, binary}
      assert Encoding.decode(type, binary) == {:ok, value, <<>>}
    end

    property "leaves any binary untouched", %{type: type} do
      check all binary <- binary() do
        assert Encoding.decode(type, binary) == {:ok, nil, binary}
      end
    end
  end

  describe "ExVirt.XDR.DataType.Optional" do
    setup do
      %{type: %DataType.Optional{subtype: %DataType.Integer{}}}
    end

    test "encodes an absent value as a false on its own", %{type: type} do
      assert encoded(type, nil) == {:ok, <<0, 0, 0, 0>>}
    end

    test "encodes a present value after a true", %{type: type} do
      assert encoded(type, 7) == {:ok, <<0, 0, 0, 1, 0, 0, 0, 7>>}
      assert encoded(type, 0) == {:ok, <<0, 0, 0, 1, 0, 0, 0, 0>>}
      assert encoded(type, -1) == {:ok, <<0, 0, 0, 1, 255, 255, 255, 255>>}
    end

    test "reports the reason a present value cannot be encoded", %{type: type} do
      assert encoded(type, 2_147_483_648) == {:error, :out_of_bounds}
      assert encoded(type, "seven") == {:error, :out_of_bounds}
    end

    test "decodes both cases and returns the rest", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 0>>) == {:ok, nil, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 7>>) == {:ok, 7, <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 0, "tail">>) == {:ok, nil, "tail"}
      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 7, "tail">>) == {:ok, 7, "tail"}
    end

    test "returns the input when the discriminant is not a boolean", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 2, 0, 0, 0, 7>>) ==
               {:error, <<0, 0, 0, 2, 0, 0, 0, 7>>}
    end

    test "returns the input when the present value cannot be decoded", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0>>) == {:error, <<0, 0, 0, 1, 0, 0>>}
      assert Encoding.decode(type, <<0, 0, 0, 1>>) == {:error, <<0, 0, 0, 1>>}
      assert Encoding.decode(type, <<>>) == {:error, <<>>}
    end

    test "carries an optional string, as the remote protocol declares one" do
      type = %DataType.Optional{subtype: %DataType.String{}}

      assert encoded(type, "test:///default") ==
               {:ok, <<0, 0, 0, 1, 0, 0, 0, 15, "test:///default", 0>>}

      assert encoded(type, nil) == {:ok, <<0, 0, 0, 0>>}

      assert Encoding.decode(type, <<0, 0, 0, 1, 0, 0, 0, 15, "test:///default", 0>>) ==
               {:ok, "test:///default", <<>>}
    end

    test "nests inside a structure" do
      type = %DataType.Structure{
        declaration: [
          name: %DataType.Optional{subtype: %DataType.String{}},
          flags: %DataType.UnsignedInteger{}
        ]
      }

      for {value, binary} <- [
            {%{name: "vm", flags: 1}, <<0, 0, 0, 1, 0, 0, 0, 2, "vm", 0, 0, 0, 0, 0, 1>>},
            {%{name: nil, flags: 1}, <<0, 0, 0, 0, 0, 0, 0, 1>>}
          ] do
        assert encoded(type, value) == {:ok, binary}
        assert Encoding.decode(type, binary) == {:ok, value, <<>>}
      end
    end

    property "round-trips a present and an absent value", %{type: type} do
      check all value <- one_of([constant(nil), integer(@int32)]), tail <- binary() do
        assert {:ok, iodata} = Encoding.encode(type, value)
        assert IO.iodata_length(iodata) == if(is_nil(value), do: 4, else: 8)
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary <> tail) == {:ok, value, tail}
      end
    end
  end

  describe "ExVirt.XDR.DataType.String" do
    setup do
      %{type: %DataType.String{}}
    end

    test "encodes an ascii string behind its length", %{type: type} do
      assert encoded(type, "") == {:ok, <<0, 0, 0, 0>>}
      assert encoded(type, "abcd") == {:ok, <<0, 0, 0, 4, "abcd">>}
      assert encoded(type, "abc") == {:ok, <<0, 0, 0, 3, "abc", 0>>}
    end

    test "accepts the ascii control characters", %{type: type} do
      assert encoded(type, <<0, 1, 31, 127>>) == {:ok, <<0, 0, 0, 4, 0, 1, 31, 127>>}
    end

    test "rejects a byte above the ascii range", %{type: type} do
      assert encoded(type, <<128>>) == {:error, :not_ascii}
      assert encoded(type, <<255>>) == {:error, :not_ascii}
      assert encoded(type, "ok then " <> <<200>>) == {:error, :not_ascii}
    end

    test "rejects text outside the ascii range", %{type: type} do
      assert encoded(type, "Grüße") == {:error, :not_ascii}
      assert encoded(type, "vm 🚀") == {:error, :not_ascii}
    end

    test "decodes a string and returns the remaining binary", %{type: type} do
      assert Encoding.decode(type, <<0, 0, 0, 4, "abcd">>) == {:ok, "abcd", <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 3, "abc", 0>>) == {:ok, "abc", <<>>}
      assert Encoding.decode(type, <<0, 0, 0, 4, "abcd", "tail">>) == {:ok, "abcd", "tail"}
    end

    property "round-trips any ascii string", %{type: type} do
      check all string <- string(0..127) do
        assert {:ok, iodata} = Encoding.encode(type, string)
        assert rem(IO.iodata_length(iodata), 4) == 0
        binary = IO.iodata_to_binary(iodata)
        assert Encoding.decode(type, binary) == {:ok, string, <<>>}
      end
    end

    property "rejects a string with any byte above the ascii range", %{type: type} do
      check all prefix <- string(0..127),
                byte <- integer(128..255),
                suffix <- string(0..127) do
        assert encoded(type, prefix <> <<byte>> <> suffix) == {:error, :not_ascii}
      end
    end
  end

  # One of every type, configured so that nothing is left nil.
  defp encodings do
    [
      %DataType.Integer{},
      %DataType.UnsignedInteger{},
      %DataType.HyperInteger{},
      %DataType.UnsignedHyperInteger{},
      %DataType.Float{},
      %DataType.Float{strict: true},
      %DataType.Double{},
      %DataType.Quadruple{},
      %DataType.Boolean{},
      %DataType.Enumeration{declaration: %{red: 0}},
      %DataType.Void{},
      %DataType.String{},
      %DataType.FixedLengthOpaque{length: 2},
      %DataType.VariableLengthOpaque{},
      %DataType.FixedLengthArray{length: 2, subtype: %DataType.Integer{}},
      %DataType.VariableLengthArray{subtype: %DataType.Integer{}},
      %DataType.Structure{declaration: [count: %DataType.Integer{}]},
      %DataType.Union{
        discriminant: %DataType.Boolean{},
        declaration: %{true => %DataType.Integer{}}
      },
      %DataType.Optional{subtype: %DataType.Integer{}}
    ]
  end

  # A term of every kind the runtime has, including the ones each type accepts.
  defp terms do
    [
      nil,
      true,
      false,
      :atom,
      0,
      -1,
      4_294_967_296,
      1.5,
      :infinity,
      :nan,
      "text",
      <<128>>,
      <<>>,
      [],
      [1],
      [1, 2],
      ["a", "b"],
      {},
      {1},
      {true, 1},
      {1, 2, 3},
      %{},
      %{count: 1},
      %Value{sign: 0, exponent: 1, mantissa: 0},
      %DataType.Integer{},
      self(),
      make_ref(),
      1..2,
      ~D[2026-12-18]
    ]
  end

  # The container types return iodata, so flatten before comparing against the
  # bytes that reach the wire.
  defp encoded(type, value) do
    with {:ok, iodata} <- Encoding.encode(type, value) do
      {:ok, IO.iodata_to_binary(iodata)}
    end
  end

  # Floats that single precision holds exactly, built by narrowing a double and
  # reading the result back. The bounds stay inside the single precision range,
  # so the narrowing never reaches an infinity.
  defp single_float do
    map(float(min: -3.0e38, max: 3.0e38), fn float ->
      <<narrowed::float-32>> = <<float::float-32>>
      narrowed
    end)
  end

  defp quadruple_value do
    gen all sign <- integer(0..1),
            exponent <- integer(0..32_767),
            mantissa <- integer(0..@mantissa_max) do
      %Value{sign: sign, exponent: exponent, mantissa: mantissa}
    end
  end

  # Unique constants, so that the reverse lookup in decode/2 is the exact
  # inverse of the forward lookup in encode/2.
  defp declaration do
    gen all constants <- uniq_list_of(integer(@int32), min_length: 1, max_length: 16) do
      constants
      |> Enum.with_index()
      |> Map.new(fn {constant, index} -> {:"identifier_#{index}", constant} end)
    end
  end
end
