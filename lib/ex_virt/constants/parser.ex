defmodule ExVirt.Constants.Parser do
  @moduledoc """
  Reads the enumerations out of libvirt's public headers.

  Every function here runs while `ExVirt.Constants` compiles. Nothing reaches
  run time.

  The headers are C, so this reads only the shape libvirt writes its
  enumerations in: a `typedef enum` with a `vir`-prefixed name, holding members
  whose values are a literal, a shift, or the name of another member. Anything
  else raises rather than being skipped, so a header that gains a form this
  does not cover fails the build instead of dropping a member quietly.
  """

  @typedoc """
  One enumeration: its C name, and its members in the order they are declared.
  """
  @type enumeration :: {String.t(), [{atom(), integer()}]}

  @doc """
  The enumerations of every given header.
  """
  @spec enums([Path.t()]) :: [enumeration()]
  def enums(paths) do
    declarations =
      paths
      |> Enum.map_join("\n", &File.read!/1)
      |> strip_comments()
      |> declarations()

    values = resolve(declarations)

    Enum.map(declarations, fn {name, entries} ->
      {name, Enum.map(entries, fn {key, _expression} -> {key, Map.fetch!(values, key)} end)}
    end)
  end

  @doc """
  The member names of one enumeration, with the prefix its members share
  removed.

  Every member of `virDomainXMLFlags` opens with `VIR_DOMAIN_XML_`, which the
  name of the module already carries. A prefix that would leave a member with
  nothing is shortened until it does not, which is what an enumeration holding
  a single member needs.
  """
  @spec members([{atom(), integer()}]) :: [{atom(), integer()}]
  def members(entries) do
    keys = Enum.map(entries, fn {key, _value} -> Atom.to_string(key) |> String.split("_") end)
    prefix = keys |> Enum.reduce(&common/2) |> shorten(keys)

    Enum.map(Enum.zip(entries, keys), fn {{_key, value}, parts} ->
      {parts
       |> Enum.drop(length(prefix))
       |> Enum.join("_")
       |> String.downcase()
       |> String.to_atom(), value}
    end)
  end

  defp common(left, right) do
    left |> Enum.zip(right) |> Enum.take_while(fn {a, b} -> a == b end) |> Enum.map(&elem(&1, 0))
  end

  defp shorten([], _keys), do: []

  defp shorten(prefix, keys) do
    if Enum.any?(keys, &(length(&1) <= length(prefix))) do
      prefix |> Enum.drop(-1) |> shorten(keys)
    else
      prefix
    end
  end

  defp strip_comments(text), do: Regex.replace(~r{/\*.*?\*/}s, text, "")

  defp declarations(text) do
    ~r/typedef\s+enum\s*\{(.*?)\}\s*(vir[A-Za-z0-9_]+)\s*;/s
    |> Regex.scan(text)
    |> Enum.map(fn [_all, body, name] -> {name, entries(body)} end)
  end

  # The sentinel a header puts behind `VIR_ENUM_SENTINELS` counts the members
  # rather than naming one, and libvirt only defines it for its own build.
  defp entries(body) do
    body
    |> then(&Regex.replace(~r/#\s*ifdef\s+VIR_ENUM_SENTINELS.*?#\s*endif/s, &1, ""))
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
    |> Enum.map(&entry/1)
  end

  defp entry(text) do
    case String.split(text, "=", parts: 2) do
      [key] -> {String.to_atom(String.trim(key)), nil}
      [key, expression] -> {String.to_atom(String.trim(key)), String.trim(expression)}
    end
  end

  # A member may name one from a header read later, so this repeats until
  # nothing new resolves. A member that never resolves is an unknown form.
  defp resolve(declarations) do
    resolve(declarations, %{})
  end

  defp resolve(declarations, values) do
    resolved =
      Enum.reduce(declarations, values, fn {_name, entries}, acc ->
        {acc, _previous} =
          Enum.reduce(entries, {acc, nil}, fn {key, expression}, {acc, previous} ->
            case value(expression, previous, acc) do
              nil -> {acc, previous}
              value -> {Map.put(acc, key, value), value}
            end
          end)

        acc
      end)

    cond do
      map_size(resolved) == map_size(values) -> raise_unresolved(declarations, resolved)
      complete?(declarations, resolved) -> resolved
      true -> resolve(declarations, resolved)
    end
  end

  defp complete?(declarations, values) do
    Enum.all?(declarations, fn {_name, entries} ->
      Enum.all?(entries, fn {key, _expression} -> Map.has_key?(values, key) end)
    end)
  end

  defp raise_unresolved(declarations, values) do
    missing =
      for {name, entries} <- declarations,
          {key, expression} <- entries,
          not Map.has_key?(values, key),
          do: "#{name}.#{key} = #{expression}"

    raise "cannot read these enumeration members:\n  " <> Enum.join(missing, "\n  ")
  end

  # An implicit value follows the member before it, and the first member of an
  # enumeration without one is zero, which is what C says.
  defp value(nil, nil, _values), do: 0
  defp value(nil, previous, _values), do: previous + 1

  defp value(expression, _previous, values) do
    cond do
      captures = Regex.run(~r/^\(?\s*1[UL]*\s*<<\s*(\d+)[UL]*\s*\)?$/, expression) ->
        Bitwise.bsl(1, String.to_integer(Enum.at(captures, 1)))

      captures = Regex.run(~r/^0[xX]([0-9A-Fa-f]+)[UL]*$/, expression) ->
        String.to_integer(Enum.at(captures, 1), 16)

      captures = Regex.run(~r/^(-?\d+)[UL]*$/, expression) ->
        String.to_integer(Enum.at(captures, 1))

      true ->
        Map.get(values, String.to_atom(expression))
    end
  end
end
