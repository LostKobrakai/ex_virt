defmodule ExVirt.RPC.Remote.Types do
  @moduledoc """
  The definitions more than one payload names, generated from
  `remote_protocol.x`.

  A procedure module holds the shape of its own payloads as a literal. A
  definition several of them name sits here once instead, and each payload
  calls into it, so the shape is stored once however many procedures reach it.

  The types carry the same names libvirt gives them. Not every function here
  has one: a definition earns a type where it holds a map or a union, since a
  name for `String.t()` would say less than the spec it replaces.
  """

  alias ExVirt.RPC.Remote.Generator

  for {name, body, constructor} <- Generator.build().types do
    if body do
      @type unquote(name)() :: unquote(body)
    end

    if constructor do
      @doc """
      The `#{name}` definition, as the value `ExVirt.XDR.Encoding` reads.
      """
      @spec unquote(name)() :: struct()
      def unquote(name)(), do: unquote(constructor)
    end
  end
end
