defmodule ExVirt.XDR.DataDescription do
  @moduledoc """
  Parses the data description language of RFC 4506 section 6.

  A parse returns the definitions in the order the source declares them. The
  bounds of an array, the labels of a union and the value of an enumeration
  entry stay as `{:identifier, name}` when the source names a constant, because
  the constant may come from another file. Resolving those names is a later
  step.

  Lines starting with `%` are skipped. rpcgen copies them verbatim into the C it
  generates, so they hold C rather than XDR.
  """

  import NimbleParsec

  identifier_char = [?a..?z, ?A..?Z, ?0..?9, ?_]

  blank =
    choice([
      ignore(ascii_string([?\s, ?\t, ?\r, ?\n], min: 1)),
      ignore(string("/*"))
      |> repeat(lookahead_not(string("*/")) |> ignore(utf8_char([])))
      |> ignore(string("*/")),
      # rpcgen copies a line starting with a percent sign verbatim into the C
      # it generates, so the line holds C rather than XDR.
      ignore(string("%")) |> repeat(ignore(utf8_char(not: ?\n)))
    ])

  blanks = repeat(blank)

  # A keyword only ends where an identifier would, so "int" does not match the
  # start of "internal".
  keyword = fn name ->
    blanks
    |> ignore(string(name))
    |> lookahead_not(ascii_char(identifier_char))
    |> label("'#{name}'")
  end

  symbol = fn name -> blanks |> ignore(string(name)) |> label("'#{name}'") end

  identifier =
    blanks
    |> ascii_char([?a..?z, ?A..?Z, ?_])
    |> repeat(ascii_char(identifier_char))
    |> reduce(:to_identifier)
    |> label("a name")

  number =
    blanks
    |> choice([
      ignore(string("0x"))
      |> ascii_string([?0..?9, ?a..?f, ?A..?F], min: 1)
      |> map({:to_base, [16]}),
      ignore(string("0")) |> ascii_string([?0..?7], min: 1) |> map({:to_base, [8]}),
      optional(string("-")) |> ascii_string([?0..?9], min: 1) |> reduce(:to_decimal)
    ])

  value = label(choice([number, identifier |> map(:to_reference)]), "a value")

  optional_value = choice([value, empty() |> replace(:unbounded)])

  scalar =
    choice([
      keyword.("unsigned") |> concat(keyword.("int")) |> replace(:unsigned_int),
      keyword.("unsigned") |> concat(keyword.("hyper")) |> replace(:unsigned_hyper),
      keyword.("unsigned") |> concat(keyword.("char")) |> replace(:unsigned_char),
      keyword.("unsigned") |> concat(keyword.("short")) |> replace(:unsigned_short),
      keyword.("unsigned") |> concat(keyword.("long")) |> replace(:unsigned_long),
      keyword.("int") |> replace(:int),
      keyword.("hyper") |> replace(:hyper),
      keyword.("float") |> replace(:float),
      keyword.("double") |> replace(:double),
      keyword.("quadruple") |> replace(:quadruple),
      keyword.("bool") |> replace(:bool),
      # Outside section 6.3, but rpcgen takes these from C and gives each one
      # four bytes on the wire.
      keyword.("char") |> replace(:char),
      keyword.("short") |> replace(:short),
      keyword.("long") |> replace(:long)
    ])

  enum_body =
    symbol.("{")
    |> concat(
      identifier
      |> ignore(symbol.("="))
      |> concat(value)
      |> reduce(:to_pair)
      |> repeat(
        ignore(symbol.(","))
        |> concat(identifier |> ignore(symbol.("=")) |> concat(value) |> reduce(:to_pair))
      )
    )
    |> ignore(symbol.("}"))
    |> tag(:entries)

  struct_body =
    symbol.("{")
    |> times(parsec(:declaration) |> ignore(symbol.(";")), min: 1)
    |> ignore(symbol.("}"))
    |> tag(:declarations)

  case_spec =
    times(ignore(keyword.("case")) |> concat(value) |> ignore(symbol.(":")), min: 1)
    |> tag(:labels)
    |> concat(parsec(:declaration) |> ignore(symbol.(";")))
    |> reduce(:to_case)

  union_body =
    ignore(keyword.("switch"))
    |> ignore(symbol.("("))
    |> concat(parsec(:declaration))
    |> ignore(symbol.(")"))
    |> ignore(symbol.("{"))
    |> concat(times(case_spec, min: 1) |> tag(:cases))
    |> concat(
      choice([
        ignore(keyword.("default"))
        |> ignore(symbol.(":"))
        |> concat(parsec(:declaration))
        |> ignore(symbol.(";"))
        |> tag(:default),
        empty() |> replace(:none)
      ])
    )
    |> ignore(symbol.("}"))
    |> reduce(:to_switch)

  type_specifier =
    choice([
      scalar,
      ignore(keyword.("enum")) |> concat(enum_body) |> reduce(:to_inline_enum),
      ignore(keyword.("struct")) |> concat(struct_body) |> reduce(:to_inline_struct),
      ignore(keyword.("union")) |> concat(union_body) |> reduce(:to_inline_union),
      identifier |> map(:to_named)
    ])

  fixed_bound = ignore(symbol.("[")) |> concat(value) |> ignore(symbol.("]")) |> tag(:fixed)

  variable_bound =
    ignore(symbol.("<")) |> concat(optional_value) |> ignore(symbol.(">")) |> tag(:variable)

  declaration =
    choice([
      keyword.("void") |> replace(:void),
      ignore(keyword.("opaque"))
      |> concat(identifier)
      |> concat(choice([fixed_bound, variable_bound]))
      |> reduce(:to_opaque),
      ignore(keyword.("string"))
      |> concat(identifier)
      |> ignore(symbol.("<"))
      |> concat(optional_value)
      |> ignore(symbol.(">"))
      |> reduce(:to_string_declaration),
      type_specifier
      |> choice([
        ignore(symbol.("*")) |> concat(identifier) |> tag(:optional),
        identifier |> concat(optional(choice([fixed_bound, variable_bound]))) |> tag(:plain)
      ])
      |> reduce(:to_declaration)
    ])

  defcombinatorp(:declaration, declaration)

  # A choice discards the error of every alternative it backtracks out of, so
  # each definition gets its own parser and parse/1 picks one by its keyword.
  defparsecp(
    :constant_def,
    ignore(keyword.("const"))
    |> concat(identifier)
    |> ignore(symbol.("="))
    |> concat(value)
    |> ignore(symbol.(";"))
    |> reduce(:to_const)
  )

  defparsecp(
    :typedef_def,
    ignore(keyword.("typedef"))
    |> concat(parsec(:declaration))
    |> ignore(symbol.(";"))
    |> reduce(:to_typedef)
  )

  defparsecp(
    :enum_def,
    ignore(keyword.("enum"))
    |> concat(identifier)
    |> concat(enum_body)
    |> ignore(symbol.(";"))
    |> reduce(:to_named_enum)
  )

  defparsecp(
    :struct_def,
    ignore(keyword.("struct"))
    |> concat(identifier)
    |> concat(struct_body)
    |> ignore(symbol.(";"))
    |> reduce(:to_named_struct)
  )

  defparsecp(
    :union_def,
    ignore(keyword.("union"))
    |> concat(identifier)
    |> concat(union_body)
    |> ignore(symbol.(";"))
    |> reduce(:to_named_union)
  )

  defparsecp(:blanks, blanks)
  defparsecp(:word, blanks |> ascii_string(identifier_char, min: 1))

  @doc """
  Parses a data description, returning `{:ok, definitions}` or
  `{:error, {line, message}}`.
  """
  def parse(source) when is_binary(source) do
    definitions(source, 1, [])
  end

  # Every parser counts lines from the start of what it is given, so the line a
  # parse stops on adds to the lines already behind it.
  defp definitions(source, first_line, acc) do
    {:ok, _, rest, _context, {blank_lines, _column}, _offset} = blanks(source)
    line = first_line + blank_lines - 1

    if rest == "" do
      {:ok, Enum.reverse(acc)}
    else
      with {:ok, parser} <- parser_for(rest),
           {:ok, [definition], tail, _context, {last_line, _column}, _offset} <- parser.(rest) do
        definitions(tail, line + last_line - 1, [definition | acc])
      else
        :error ->
          {:error, {line, "expected a definition"}}

        {:error, message, _rest, _context, {error_line, _column}, _offset} ->
          {:error, {line + error_line - 1, message}}
      end
    end
  end

  defp parser_for(source) do
    case word(source) do
      {:ok, ["const"], _rest, _context, _position, _offset} -> {:ok, &constant_def/1}
      {:ok, ["typedef"], _rest, _context, _position, _offset} -> {:ok, &typedef_def/1}
      {:ok, ["enum"], _rest, _context, _position, _offset} -> {:ok, &enum_def/1}
      {:ok, ["struct"], _rest, _context, _position, _offset} -> {:ok, &struct_def/1}
      {:ok, ["union"], _rest, _context, _position, _offset} -> {:ok, &union_def/1}
      _ -> :error
    end
  end

  @doc """
  Parses the data description in a file.
  """
  def parse_file(path) do
    with {:ok, source} <- File.read(path) do
      parse(source)
    end
  end

  defp to_identifier(chars), do: List.to_atom(chars)
  defp to_reference(name), do: {:identifier, name}
  defp to_named(name), do: {:named, name}
  defp to_base(digits, base), do: String.to_integer(digits, base)
  defp to_decimal(["-", digits]), do: -String.to_integer(digits)
  defp to_decimal([digits]), do: String.to_integer(digits)
  defp to_pair([name, value]), do: {name, value}
  defp to_case([{:labels, labels}, declaration]), do: {labels, declaration}

  defp to_switch([discriminant, {:cases, cases}, {:default, [declaration]}]) do
    {:switch, discriminant, cases, {:default, declaration}}
  end

  defp to_switch([discriminant, {:cases, cases}, :none]) do
    {:switch, discriminant, cases, :none}
  end

  defp to_inline_enum([{:entries, entries}]), do: {:enum, entries}
  defp to_inline_struct([{:declarations, declarations}]), do: {:struct, declarations}
  defp to_inline_union([body]), do: {:union, body}

  defp to_opaque([name, {bound, [value]}]), do: {:declaration, name, {:opaque, {bound, value}}}
  defp to_string_declaration([name, value]), do: {:declaration, name, {:string, value}}

  defp to_declaration([type, {:optional, [name]}]), do: {:declaration, name, {:optional, type}}
  defp to_declaration([type, {:plain, [name]}]), do: {:declaration, name, type}

  defp to_declaration([type, {:plain, [name, {bound, [value]}]}]) do
    {:declaration, name, {:array, type, {bound, value}}}
  end

  defp to_const([name, value]), do: {:const, name, value}
  defp to_typedef([declaration]), do: {:typedef, declaration}
  defp to_named_enum([name, {:entries, entries}]), do: {:enum, name, entries}
  defp to_named_struct([name, {:declarations, declarations}]), do: {:struct, name, declarations}
  defp to_named_union([name, body]), do: {:union, name, body}
end
