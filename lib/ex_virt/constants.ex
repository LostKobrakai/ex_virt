defmodule ExVirt.Constants do
  @moduledoc """
  The enumerations of libvirt's public headers, generated from `priv/include`.

  `remote_protocol.x` declares every `flags` field as a plain `unsigned int`,
  and says nothing about which values it takes. The meaning sits in the public
  headers instead, and differs per procedure: `2` means `VIR_DOMAIN_XML_INACTIVE`
  to `ExVirt.RPC.Remote.Domain.GetXmlDesc` and `VIR_DOMAIN_START_AUTODESTROY`
  to `ExVirt.RPC.Remote.Domain.CreateXml`.

  Each enumeration gets a module of its own, named as libvirt names it without
  the `vir`, so `virDomainXMLFlags` reaches `ExVirt.Constants.DomainXMLFlags`.
  Every one implements `ExVirt.Constants.Enum`:

      iex> ExVirt.Constants.DomainXMLFlags.bitmask([:inactive, :secure])
      3

      iex> ExVirt.Constants.DomainXMLFlags.members(3)
      [:secure, :inactive]

      iex> ExVirt.Constants.DomainState.member(1)
      :running

  Nothing ties a procedure to its enumeration. That link lives in libvirt's API
  documentation rather than in anything it ships as data, so a caller picks the
  enumeration the same way they pick the procedure. A reply holding flags
  arrives as the integer it was sent as, for the same reason, and a caller
  reads it through the enumeration they chose.
  """

  alias ExVirt.Constants.Parser

  @priv Path.expand("../../priv/include", __DIR__)
  @headers @priv |> File.ls!() |> Enum.sort()

  for header <- @headers do
    @external_resource Path.join(@priv, header)
  end

  enums = Parser.enums(Enum.map(@headers, &Path.join(@priv, &1)))

  @names Enum.map(enums, &elem(&1, 0))
  @modules Map.new(enums, fn {name, _} ->
             {name, Module.concat(__MODULE__, String.replace_prefix(name, "vir", ""))}
           end)

  @doc """
  Every enumeration, by the name libvirt gives it.
  """
  @spec enumerations() :: [String.t()]
  def enumerations, do: @names

  @doc """
  The module of one enumeration, named as libvirt names it.
  """
  @spec fetch_module(String.t()) :: {:ok, module()} | :error
  def fetch_module(name), do: Map.fetch(@modules, name)

  for {name, entries} <- enums do
    members = Parser.members(entries)
    names = Enum.map(members, &elem(&1, 0))

    value_clauses =
      for {member, value} <- members do
        quote(do: def(value(unquote(member)), do: unquote(value)))
      end

    # Two members may carry the same number, so the reverse only keeps the
    # first of them and a second clause would never match.
    member_clauses =
      for {member, value} <- Enum.uniq_by(members, &elem(&1, 1)) do
        quote(do: def(member(unquote(value)), do: unquote(member)))
      end

    bitmask =
      if String.ends_with?(name, "Flags") do
        quote do
          @impl ExVirt.Constants.Enum
          @spec bitmask([t()]) :: integer()
          def bitmask(members) when is_list(members) do
            Enum.reduce(members, 0, fn member, acc -> Bitwise.bor(acc, value(member)) end)
          end

          # Every member of a flag enumeration holds a single bit, so a member
          # belongs to the bitmask where that bit is set. The ones valued zero
          # name the absence of flags and would otherwise match everything.
          # What the members cover is gathered rather than subtracted, since
          # two of them may name the same bit.
          @impl ExVirt.Constants.Enum
          @spec members(integer()) :: [t()]
          def members(bitmask) when is_integer(bitmask) do
            held =
              for member <- members(),
                  value(member) != 0,
                  Bitwise.band(bitmask, value(member)) != 0,
                  do: member

            covered = Enum.reduce(held, 0, &Bitwise.bor(&2, value(&1)))

            if covered == bitmask do
              held
            else
              raise ArgumentError,
                    "#{unquote(name)} has no member for #{Bitwise.bxor(bitmask, covered)} " <>
                      "of the bitmask #{bitmask}"
            end
          end
        end
      end

    body =
      quote do
        @moduledoc """
        `#{unquote(name)}` of libvirt's public headers.
        """

        @behaviour ExVirt.Constants.Enum

        @typedoc """
        A member of `#{unquote(name)}`.
        """
        @type t() :: unquote(Enum.reduce(names, &{:|, [], [&1, &2]}))

        @impl ExVirt.Constants.Enum
        @spec members() :: [t()]
        def members, do: unquote(names)

        @impl ExVirt.Constants.Enum
        @spec value(t()) :: integer()
        unquote_splicing(value_clauses)

        @impl ExVirt.Constants.Enum
        @spec member(integer()) :: t()
        unquote_splicing(member_clauses)

        unquote(bitmask)
      end

    Module.create(Map.fetch!(@modules, name), body, Macro.Env.location(__ENV__))
  end
end
