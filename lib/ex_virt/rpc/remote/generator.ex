defmodule ExVirt.RPC.Remote.Generator do
  @moduledoc """
  Reads `remote_protocol.x` into the pieces `ExVirt.RPC.Remote` defines itself
  from.

  Every function here runs while that module compiles. Nothing here reaches run
  time, so `procedures/0` reads and resolves the description afresh on each call
  rather than holding it, which keeps the resolved types out of this module.
  """

  alias ExVirt.RPC.Description
  alias ExVirt.XDR.DataType
  alias ExVirt.XDR.Resolver

  @type procedure :: %{
          constant: atom(),
          number: integer(),
          args: Macro.t() | nil,
          ret: Macro.t() | nil,
          msg: Macro.t() | nil,
          stream: :read | :write | nil,
          generate: String.t() | nil,
          group: String.t()
        }

  # The entity a procedure acts on, taken from the prefix of its name. The order
  # sets the order the groups appear in the documentation.
  @groups [
    {"connect", "Connect"},
    {"auth", "Authentication"},
    {"node", "Node"},
    {"domain", "Domain"},
    {"domain_event", "Domain events"},
    {"domain_snapshot", "Domain snapshots"},
    {"domain_checkpoint", "Domain checkpoints"},
    {"network", "Network"},
    {"network_port", "Network ports"},
    {"nwfilter", "Network filters"},
    {"nwfilter_binding", "Network filter bindings"},
    {"interface", "Interfaces"},
    {"storage_pool", "Storage pools"},
    {"storage_vol", "Storage volumes"},
    {"node_device", "Node devices"},
    {"secret", "Secrets"}
  ]

  # A longer prefix wins, so network_port does not land under network.
  @by_length Enum.sort_by(@groups, fn {prefix, _label} -> -String.length(prefix) end)
  @order @groups |> Enum.map(&elem(&1, 1)) |> Enum.with_index() |> Map.new()

  @doc """
  The group titles, in the order they belong in.

  `mix.exs` repeats them, because a project configuration is read before this
  module compiles.
  """
  @spec groups() :: [String.t()]
  def groups, do: Enum.map(@groups, &elem(&1, 1))

  @doc """
  The group a procedure belongs to, from the prefix of its name.
  """
  @spec group(atom()) :: String.t()
  def group(name) do
    {_prefix, label} = entry(name)
    label
  end

  @doc """
  The module a procedure gets, under `ExVirt.RPC.Remote`.

  The group becomes the namespace and the rest of the name becomes the module
  in it, so `:domain_event_block_job` reaches
  `ExVirt.RPC.Remote.DomainEvents.BlockJob`. Every group is named after a
  prefix its procedures share, which is what leaves a name to strip.
  """
  @spec module(atom()) :: module()
  def module(name) do
    {prefix, label} = entry(name)

    rest =
      name
      |> Atom.to_string()
      |> String.replace_prefix(prefix <> "_", "")

    Module.concat([ExVirt.RPC.Remote, camelize(label), camelize(rest)])
  end

  defp entry(name) do
    text = Atom.to_string(name)

    Enum.find(@by_length, fn {prefix, _label} ->
      text == prefix or String.starts_with?(text, prefix <> "_")
    end)
  end

  defp camelize(text) do
    text |> String.split(~r/[\s_]+/) |> Enum.map_join(&String.capitalize/1)
  end

  @doc """
  Everything `ExVirt.RPC.Remote` defines itself from.

  `procedures` comes sorted by group and then by name, so the documentation
  lists each entity together. `types` holds the definitions that earned a type
  of their own, and every procedure's typespecs already refer to them.
  """
  @spec build() :: %{
          procedures: [{atom(), procedure()}],
          types: [{atom(), Macro.t(), Macro.t()}]
        }
  def build do
    description = Description.remote()
    annotations = Description.remote_annotations()
    index = Resolver.index(description)
    named = Map.new(named_types(description, index), &{&1, true})

    # Sharing a constructor pays by the byte, so it covers every definition a
    # declaration names more than once. Giving one a type of its own pays by
    # how much easier a reader finds it, which `remote_nonnull_string` and
    # `remote_uuid` do not: `String.t()` and `binary()` say more than a name.
    resolved =
      Map.new(shared_types(description, index), fn name ->
        {:ok, type} = Resolver.resolve(description, name)
        {name, type}
      end)

    # Keyed by the resolved term, so a name drops out wherever two definitions
    # resolve alike. A substitution wants exactly that, since the name left
    # builds the same value. The list below keeps its own key, so every
    # definition still reaches a type of its own.
    shared = Map.new(resolved, fn {name, type} -> {type, name} end)

    types =
      for {name, type} <- Enum.sort(resolved) do
        {name,
         if(Map.has_key?(named, name), do: spec(Map.fetch!(index.types, name), index, named)),
         build_constructor(type, Map.delete(shared, type))}
      end

    procedures =
      description
      |> entries()
      |> Enum.map(&procedure(&1, description, index, named, shared, annotations))
      |> Enum.sort_by(fn {name, procedure} -> {Map.fetch!(@order, procedure.group), name} end)

    %{procedures: procedures, types: drop_unused(types, procedures)}
  end

  # A named type that no payload reaches needs no function to build it.
  defp drop_unused(types, procedures) do
    called =
      procedures
      |> Enum.flat_map(fn {_name, procedure} ->
        [procedure.args, procedure.ret, procedure.msg]
      end)
      |> Enum.concat(Enum.map(types, &elem(&1, 2)))
      |> Enum.reject(&is_nil/1)
      |> Enum.flat_map(&calls/1)
      |> MapSet.new()

    Enum.map(types, fn {name, spec, constructor} ->
      {name, spec, if(name in called, do: constructor)}
    end)
  end

  defp calls(ast) do
    {_ast, names} =
      Macro.prewalk(ast, [], fn
        {{:., _dot, [_module, name]}, _meta, []} = node, acc when is_atom(name) ->
          {node, [name | acc]}

        node, acc ->
          {node, acc}
      end)

    names
  end

  @doc """
  The procedures as a table of what a caller may read at run time.

  The payload types stay out of it. They reach the generated functions as
  literals, and carrying them here as well would store every type twice and
  would give a reader of the table a type covering all 456 of them, which costs
  seconds of compilation.
  """
  @spec table([{atom(), procedure()}]) :: %{atom() => map()}
  def table(procedures) do
    Map.new(procedures, fn {name, procedure} ->
      {name,
       procedure
       |> Map.drop([:args, :ret, :msg, :args_spec, :ret_spec, :msg_spec])
       |> Map.put(:args?, procedure.args != nil)
       |> Map.put(:ret?, procedure.ret != nil)
       |> Map.put(:msg?, procedure.msg != nil)}
    end)
  end

  @doc """
  The declarations a procedure takes and returns, as typespecs.

  A structure becomes a map with required keys, which is how
  `ExVirt.XDR.DataType.Structure` reads a value, and an enumeration becomes the
  identifiers it lists rather than the numbers behind them.

  The walk follows the declarations rather than a resolved type, because
  resolving drops the names a reference needs. It stops at any name
  `named_types/2` picked out and writes a reference to it.
  """
  @spec spec(term(), map(), %{atom() => term()}) :: Macro.t()
  def spec({:named, name}, _index, named) when is_map_key(named, name) do
    quote(do: ExVirt.RPC.Remote.Types.unquote(name)())
  end

  def spec({:named, name}, index, named) do
    index.types |> Map.fetch!(name) |> spec(index, named)
  end

  def spec({:declaration, _name, subtype}, index, named), do: spec(subtype, index, named)

  def spec({:optional, subtype}, index, named) do
    quote(do: unquote(spec(subtype, index, named)) | nil)
  end

  def spec({:array, subtype, _bound}, index, named), do: [spec(subtype, index, named)]
  def spec({:string, _bound}, _index, _named), do: quote(do: String.t())
  def spec({:opaque, _bound}, _index, _named), do: quote(do: binary())

  def spec({:struct, declarations}, index, named), do: structure(declarations, index, named)

  def spec({:struct, _name, declarations}, index, named) do
    structure(declarations, index, named)
  end

  def spec({:enum, entries}, _index, _named), do: identifiers(entries)
  def spec({:enum, _name, entries}, _index, _named), do: identifiers(entries)

  def spec({:union, switch}, index, named), do: union(switch, index, named)
  def spec({:union, _name, switch}, index, named), do: union(switch, index, named)

  def spec(scalar, _index, _named) when is_atom(scalar) do
    case scalar do
      :void ->
        quote(do: nil)

      :bool ->
        quote(do: boolean())

      :float ->
        quote(do: float() | :infinity | :negative_infinity | :nan)

      :double ->
        quote(do: float() | :infinity | :negative_infinity | :nan)

      :quadruple ->
        quote(do: %ExVirt.XDR.DataType.Quadruple.Value{})

      unsigned
      when unsigned in [
             :unsigned_int,
             :unsigned_hyper,
             :unsigned_char,
             :unsigned_short,
             :unsigned,
             :unsigned_long
           ] ->
        quote(do: non_neg_integer())

      _signed ->
        quote(do: integer())
    end
  end

  @doc """
  The definitions worth a type of their own, as `{name, typespec}`.

  A definition earns one where more than one declaration names it and its own
  type holds a map or a union, at any depth. The first half leaves a definition
  named once inline, where a reference would only add a hop. The second leaves
  out `remote_nonnull_string` and `remote_uuid`, which carry no structure for a
  name to hide, however often a declaration names them.
  """
  @spec named_types([tuple()], map()) :: [atom()]
  def named_types(description, index) do
    description
    |> shared_types(index)
    |> Enum.filter(&composite?(Map.fetch!(index.types, &1), index))
  end

  @doc """
  The definitions worth a constructor of their own.

  Any definition more than one declaration names earns one, whatever its shape,
  because sharing saves the bytes of every occurrence beyond the first.
  """
  @spec shared_types([tuple()], map()) :: [atom()]
  def shared_types(description, index) do
    counts =
      description
      |> Enum.filter(&(elem(&1, 0) in [:struct, :typedef]))
      |> Enum.flat_map(&references(&1, index))
      |> Enum.frequencies()

    for({name, count} <- counts, count >= 2, do: name) |> Enum.sort()
  end

  defp references(term, index) do
    case term do
      {:named, name} -> if Map.has_key?(index.types, name), do: [name], else: []
      tuple when is_tuple(tuple) -> Enum.flat_map(Tuple.to_list(tuple), &references(&1, index))
      list when is_list(list) -> Enum.flat_map(list, &references(&1, index))
      _other -> []
    end
  end

  # A map or a union anywhere under the name, seen through the wrappers that
  # hold one: an optional, an array, a typedef of either.
  defp composite?(term, index) do
    case term do
      {:struct, _declarations} -> true
      {:struct, _name, _declarations} -> true
      {:union, _switch} -> true
      {:union, _name, _switch} -> true
      {:named, name} -> composite?(Map.fetch!(index.types, name), index)
      {:declaration, _name, subtype} -> composite?(subtype, index)
      {:optional, subtype} -> composite?(subtype, index)
      {:array, subtype, _bound} -> composite?(subtype, index)
      _other -> false
    end
  end

  defp structure(declarations, index, named) do
    fields =
      Enum.map(declarations, fn {:declaration, key, subtype} ->
        {key, spec(subtype, index, named)}
      end)

    {:%{}, [], fields}
  end

  defp identifiers(entries) do
    entries |> Enum.map(&elem(&1, 0)) |> Enum.sort() |> alternatives()
  end

  defp union({:switch, _discriminant, cases, default}, index, named) do
    arms =
      for {labels, declaration} <- cases, label <- labels do
        quote(do: {unquote(case_label(label, index)), unquote(spec(declaration, index, named))})
      end

    case default do
      :none ->
        alternatives(arms)

      {:default, declaration} ->
        alternatives(arms ++ [quote(do: {term(), unquote(spec(declaration, index, named))})])
    end
  end

  defp case_label({:identifier, name}, index), do: Map.fetch!(index.consts, name)
  defp case_label(value, _index), do: value

  @doc """
  A resolved type as the code that builds it.

  Every subterm that one of the named types also resolves to becomes a call to
  that type's function, so a payload holds the shape once however many
  declarations name it. Keying on the resolved term is safe here where it would
  not be for a typespec: three object references resolve alike, and a call to
  any of them returns the same value.
  """
  @spec constructor(struct(), %{term() => atom()}) :: Macro.t()
  def constructor(type, shared) do
    case Map.fetch(shared, type) do
      {:ok, function} -> quote(do: ExVirt.RPC.Remote.Types.unquote(function)())
      :error -> build_constructor(type, shared)
    end
  end

  defp build_constructor(%DataType.Structure{declaration: declaration}, shared) do
    fields =
      Enum.map(declaration, fn {key, subtype} -> {key, constructor(subtype, shared)} end)

    quote(do: %DataType.Structure{declaration: unquote(fields)})
  end

  defp build_constructor(%DataType.Optional{subtype: subtype}, shared) do
    quote(do: %DataType.Optional{subtype: unquote(constructor(subtype, shared))})
  end

  defp build_constructor(%DataType.FixedLengthArray{length: length, subtype: subtype}, shared) do
    quote do
      %DataType.FixedLengthArray{
        length: unquote(length),
        subtype: unquote(constructor(subtype, shared))
      }
    end
  end

  defp build_constructor(%DataType.VariableLengthArray{} = type, shared) do
    quote do
      %DataType.VariableLengthArray{
        max_length: unquote(type.max_length),
        subtype: unquote(constructor(type.subtype, shared))
      }
    end
  end

  defp build_constructor(%DataType.Union{} = type, shared) do
    arms =
      Enum.map(type.declaration, fn {discriminant, arm} ->
        {discriminant, constructor(arm, shared)}
      end)

    quote do
      %DataType.Union{
        discriminant: unquote(Macro.escape(type.discriminant)),
        declaration: unquote({:%{}, [], arms}),
        default: unquote(constructor_or_nil(type.default, shared))
      }
    end
  end

  defp build_constructor(leaf, _shared), do: Macro.escape(leaf)

  defp constructor_or_nil(nil, _shared), do: nil
  defp constructor_or_nil(type, shared), do: constructor(type, shared)

  defp entries(description) do
    [{:enum, :remote_procedure, entries}] =
      for {:enum, :remote_procedure, _values} = entry <- description, do: entry

    entries
  end

  defp procedure({constant, number}, description, index, named, shared, annotations) do
    base =
      constant
      |> Atom.to_string()
      |> String.replace_prefix("REMOTE_PROC_", "")
      |> String.downcase()

    name = String.to_atom(base)
    annotation = Map.get(annotations, constant, [])
    args = :"remote_#{base}_args"
    ret = :"remote_#{base}_ret"

    # The payload of an event, which the daemon sends on its own rather than in
    # answer to a call. No procedure declares one beside arguments or a return
    # value, so the three never meet.
    msg = :"remote_#{base}_msg"

    {name,
     %{
       constant: constant,
       number: number,
       args: payload_constructor(args, description, index, shared),
       ret: payload_constructor(ret, description, index, shared),
       msg: payload_constructor(msg, description, index, shared),
       args_spec: payload_spec(args, index, named),
       ret_spec: payload_spec(ret, index, named),
       msg_spec: payload_spec(msg, index, named),
       stream: stream(annotation),
       generate: Keyword.get(annotation, :generate),
       group: group(name)
     }}
  end

  defp payload_constructor(name, description, index, shared) do
    case resolve(name, description, index) do
      nil -> nil
      type -> build_constructor(type, shared)
    end
  end

  defp payload_spec(name, index, named) do
    case Map.fetch(index.types, name) do
      {:ok, entry} -> spec(entry, index, named)
      :error -> nil
    end
  end

  defp resolve(name, description, index) do
    if Map.has_key?(index.types, name) do
      case Resolver.resolve(description, name) do
        {:ok, type} -> type
        {:error, reason} -> raise "cannot resolve #{name}: #{inspect(reason)}"
      end
    end
  end

  defp stream(annotation) do
    cond do
      Keyword.has_key?(annotation, :readstream) -> :read
      Keyword.has_key?(annotation, :writestream) -> :write
      true -> nil
    end
  end

  defp alternatives(options) do
    Enum.reduce(options, fn option, acc -> {:|, [], [option, acc]} end)
  end
end
