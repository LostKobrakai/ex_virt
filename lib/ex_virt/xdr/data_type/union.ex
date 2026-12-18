defmodule ExVirt.XDR.DataType.Union do
  @moduledoc """
  A discriminated union, as defined in RFC 4506 section 4.15.

  `discriminant` is the type that carries the case, which the standard limits
  to an integer, an unsigned integer or an enumeration. `declaration` maps each
  case onto the type of its arm. `default` holds the type for the cases the
  declaration leaves out, and stays `nil` when the union has no default arm.

  A value is a `{case, arm}` pair, and so is the result of a decode.
  """

  defstruct [:discriminant, :declaration, default: nil]

  defimpl ExVirt.XDR.Encoding do
    alias ExVirt.XDR

    def encode(%XDR.DataType.Union{} = type, {identifier, value}) do
      with {:ok, discriminant} <- XDR.Encoding.encode(type.discriminant, identifier),
           {:ok, subtype} <- arm(type, identifier),
           {:ok, arm} <- XDR.Encoding.encode(subtype, value) do
        {:ok, [discriminant, arm]}
      else
        :error -> {:error, :missing_arm}
        {:error, reason} -> {:error, reason}
      end
    end

    def encode(_, _) do
      {:error, :not_union}
    end

    def decode(%XDR.DataType.Union{} = type, binary) when is_binary(binary) do
      with {:ok, identifier, rest} <- XDR.Encoding.decode(type.discriminant, binary),
           {:ok, subtype} <- arm(type, identifier),
           {:ok, value, rest} <- XDR.Encoding.decode(subtype, rest) do
        {:ok, {identifier, value}, rest}
      else
        _ -> {:error, binary}
      end
    end

    defp arm(%XDR.DataType.Union{} = type, identifier) do
      with :error <- Map.fetch(type.declaration, identifier) do
        if type.default, do: {:ok, type.default}, else: :error
      end
    end
  end
end
