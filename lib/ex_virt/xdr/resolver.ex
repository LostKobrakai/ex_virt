defmodule ExVirt.XDR.Resolver do
  @moduledoc """
  Turns the entries of a data description into types that encode.

  `ExVirt.XDR.DataDescription` reports a description as the source writes it, so
  a name stands wherever the source names a type and an identifier stands
  wherever it names a constant. Resolving replaces both: a name with the type it
  stands for, an identifier with the number its constant holds. A constant may
  hold another identifier, so resolving one follows the chain.

  A description need not define every constant it reads. `remote_protocol.x`
  takes eleven of them from libvirt's public headers. Prepend those as `{:const,
  name, value}` entries to complete a description. A later entry wins, so the
  description keeps its own definition of any name it repeats.

  Four types come from rpcgen rather than RFC 4506: `char`, `unsigned char`,
  `unsigned short`, and `unsigned` written without `int`. Each occupies four
  bytes, so `char model[32]` encodes as 32 four byte values rather than as 32
  bytes.
  """

  alias ExVirt.XDR.DataType

  @scalars %{
    bool: %DataType.Boolean{},
    char: %DataType.Integer{},
    double: %DataType.Double{},
    float: %DataType.Float{},
    hyper: %DataType.HyperInteger{},
    int: %DataType.Integer{},
    quadruple: %DataType.Quadruple{},
    short: %DataType.Integer{},
    unsigned: %DataType.UnsignedInteger{},
    unsigned_char: %DataType.UnsignedInteger{},
    unsigned_hyper: %DataType.UnsignedHyperInteger{},
    unsigned_int: %DataType.UnsignedInteger{},
    unsigned_short: %DataType.UnsignedInteger{},
    void: %DataType.Void{}
  }

  @type error ::
          {:unknown_type, atom()}
          | {:unknown_const, atom()}
          | {:cyclic_type, atom()}

  @doc """
  Resolves the entry a description gives `name`.
  """
  @spec resolve([tuple()], atom()) :: {:ok, term()} | {:error, error()}
  def resolve(description, name) do
    index = index(description)

    with {:ok, entry} <- fetch_type(index, name) do
      entry(entry, index, [name])
    end
  end

  @doc """
  The definitions of a description, keyed by the name each one carries.

  `types` holds every typedef, structure, enumeration and union, and `consts`
  every constant. A reader that follows the names of a description itself needs
  this, because a resolved type keeps none of them: three of libvirt's object
  references resolve to the very same term.
  """
  @spec index([tuple()]) :: %{types: %{atom() => tuple()}, consts: %{atom() => term()}}
  def index(description) do
    Enum.reduce(description, %{consts: %{}, types: %{}}, fn
      {:const, name, value}, index ->
        put_in(index, [:consts, name], value)

      {:typedef, {:declaration, name, _subtype} = declaration}, index ->
        put_in(index, [:types, name], declaration)

      {kind, name, _body} = entry, index when kind in [:struct, :enum, :union] ->
        put_in(index, [:types, name], entry)

      _other, index ->
        index
    end)
  end

  defp fetch_type(index, name) do
    with :error <- Map.fetch(index.types, name) do
      {:error, {:unknown_type, name}}
    end
  end

  defp entry({:declaration, _name, subtype}, index, path) do
    type(subtype, index, path)
  end

  defp entry({:struct, _name, declarations}, index, path) do
    with {:ok, resolved} <- declarations(declarations, index, path) do
      {:ok, %DataType.Structure{declaration: resolved}}
    end
  end

  defp entry({:enum, _name, values}, index, _path) do
    reduce(values, fn {identifier, value} ->
      with {:ok, number} <- number(value, index), do: {:ok, {identifier, number}}
    end)
    |> case do
      {:ok, resolved} -> {:ok, %DataType.Enumeration{declaration: Map.new(resolved)}}
      {:error, _reason} = error -> error
    end
  end

  defp entry({:union, _name, {:switch, declaration, arms, default}}, index, path) do
    with {:ok, discriminant} <- entry(declaration, index, path),
         {:ok, cases} <- arms(arms, discriminant, index, path),
         {:ok, default} <- default(default, index, path) do
      {:ok,
       %DataType.Union{
         discriminant: discriminant,
         declaration: cases |> List.flatten() |> Map.new(),
         default: default
       }}
    end
  end

  defp declarations(declarations, index, path) do
    reduce(declarations, fn {:declaration, name, subtype} ->
      with {:ok, resolved} <- type(subtype, index, path), do: {:ok, {name, resolved}}
    end)
  end

  # A union arm lists every case it covers, so one arm can reach the map more
  # than once. An enumerated discriminant carries identifiers, where any other
  # carries the number behind one.
  defp arms(arms, discriminant, index, path) do
    reduce(arms, fn {labels, declaration} ->
      with {:ok, resolved} <- entry(declaration, index, path) do
        reduce(labels, fn label ->
          with {:ok, key} <- case_key(label, discriminant, index), do: {:ok, {key, resolved}}
        end)
      end
    end)
  end

  defp case_key({:identifier, label}, %DataType.Enumeration{}, _index), do: {:ok, label}
  defp case_key(label, _discriminant, index), do: number(label, index)

  defp default(:none, _index, _path), do: {:ok, nil}
  defp default(declaration, index, path), do: entry(declaration, index, path)

  defp type(scalar, _index, _path) when is_map_key(@scalars, scalar) do
    {:ok, Map.fetch!(@scalars, scalar)}
  end

  defp type({:named, name}, index, path) do
    cond do
      name in path ->
        {:error, {:cyclic_type, name}}

      Map.has_key?(index.types, name) ->
        entry(Map.fetch!(index.types, name), index, [name | path])

      # rpcgen accepts `unsigned` where XDR writes `unsigned int`, and the
      # grammar reads the shorthand as a name rather than as a type.
      is_map_key(@scalars, name) ->
        {:ok, Map.fetch!(@scalars, name)}

      true ->
        {:error, {:unknown_type, name}}
    end
  end

  defp type({:optional, subtype}, index, path) do
    with {:ok, resolved} <- type(subtype, index, path) do
      {:ok, %DataType.Optional{subtype: resolved}}
    end
  end

  defp type({:string, bound}, index, _path) do
    with {:ok, max_length} <- number(bound, index) do
      {:ok, struct!(DataType.String, bounded(max_length, :max_length))}
    end
  end

  defp type({:opaque, {:fixed, bound}}, index, _path) do
    with {:ok, length} <- number(bound, index) do
      {:ok, %DataType.FixedLengthOpaque{length: length}}
    end
  end

  defp type({:opaque, {:variable, bound}}, index, _path) do
    with {:ok, max_length} <- number(bound, index) do
      {:ok, struct!(DataType.VariableLengthOpaque, bounded(max_length, :max_length))}
    end
  end

  defp type({:array, subtype, {:fixed, bound}}, index, path) do
    with {:ok, length} <- number(bound, index),
         {:ok, resolved} <- type(subtype, index, path) do
      {:ok, %DataType.FixedLengthArray{length: length, subtype: resolved}}
    end
  end

  defp type({:array, subtype, {:variable, bound}}, index, path) do
    with {:ok, max_length} <- number(bound, index),
         {:ok, resolved} <- type(subtype, index, path) do
      {:ok,
       struct!(
         DataType.VariableLengthArray,
         [subtype: resolved] ++ bounded(max_length, :max_length)
       )}
    end
  end

  # A declaration without a bound keeps the default of its type.
  defp bounded(nil, _key), do: []
  defp bounded(value, key), do: [{key, value}]

  defp number(:none, _index), do: {:ok, nil}
  defp number(value, _index) when is_integer(value), do: {:ok, value}

  defp number({:identifier, name}, index) do
    case Map.fetch(index.consts, name) do
      {:ok, value} -> number(value, index)
      :error -> {:error, {:unknown_const, name}}
    end
  end

  defp reduce(enumerable, fun) do
    enumerable
    |> Enum.reduce_while({:ok, []}, fn element, {:ok, acc} ->
      case fun.(element) do
        {:ok, resolved} -> {:cont, {:ok, [resolved | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      {:error, _reason} = error -> error
    end
  end
end
