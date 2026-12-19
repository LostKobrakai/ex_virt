defmodule ExVirt.RPC.Remote do
  @moduledoc """
  The procedures of `REMOTE_PROGRAM`, generated from `remote_protocol.x`.

  Each of the 456 procedures gets a module of its own, under the group it
  belongs to: `:domain_get_xml_desc` reaches
  `ExVirt.RPC.Remote.Domain.GetXmlDesc`, and `:domain_event_block_job` reaches
  `ExVirt.RPC.Remote.DomainEvents.BlockJob`. Every module holds the same three
  functions:

    * `proc/0` returns the number the header carries
    * `req/1` encodes an argument map into a payload
    * `resp/1` decodes a payload into a map

  A procedure that declares no arguments still takes a map, and accepts only an
  empty one. A procedure that declares no return value still takes the payload,
  and hands it back untouched alongside `nil`, which leaves a caller able to
  check that the reply carried nothing. Both keep the three functions the same
  shape everywhere, so a caller holding a module needs to know nothing else
  about it.

  They cover the payload alone. `ExVirt.RPC.Message` wraps one in a packet,
  because the header needs a serial number that only a connection can hand out.

  A reply only carries a return value while its status is `VIR_NET_OK`. On
  `VIR_NET_ERROR` the payload holds a `virNetMessageError` instead, whatever the
  procedure, so decoding an error belongs to the connection rather than here.

  Nothing in a data description ties a procedure to its payloads. The link is
  libvirt's naming convention: `REMOTE_PROC_CONNECT_OPEN` takes
  `remote_connect_open_args` and returns `remote_connect_open_ret`. Of the 456
  procedures, 224 declare both, 149 only arguments, 25 only a return value, and
  58 neither.
  """

  alias ExVirt.RPC.Remote.Generator

  generated = Generator.build()

  @procedures Generator.table(generated.procedures)
  @names generated.procedures |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  @modules Map.new(generated.procedures, fn {name, _} -> {name, Generator.module(name)} end)
  @module_set @modules |> Map.values() |> MapSet.new()

  @doc """
  Every procedure of the description, by the name its module is built from.
  """
  @spec procedures() :: [atom()]
  def procedures, do: @names

  @doc """
  The module of one procedure.
  """
  @spec fetch_module(atom()) :: {:ok, module()} | :error
  def fetch_module(name), do: Map.fetch(@modules, name)

  @doc """
  Whether a module is one of the generated procedures.
  """
  @spec procedure?(module()) :: boolean()
  def procedure?(module), do: MapSet.member?(@module_set, module)

  @doc """
  The number and the annotations of one procedure.

  `args?` and `ret?` report whether the procedure declares each payload. The
  types themselves belong to the generated modules.
  """
  @spec fetch(atom()) ::
          {:ok,
           %{
             constant: atom(),
             number: integer(),
             args?: boolean(),
             ret?: boolean(),
             stream: :read | :write | nil,
             generate: String.t() | nil
           }}
          | :error
  def fetch(name), do: Map.fetch(@procedures, name)

  for {name, procedure} <- generated.procedures do
    body =
      quote do
        @moduledoc """
        `#{unquote(procedure.constant)} = #{unquote(procedure.number)}`, as
        `#{unquote(inspect(name))}`.
        """

        @behaviour ExVirt.RPC.Procedure

        @doc """
        The number `#{unquote(procedure.constant)}` carries in a header.
        """
        @impl ExVirt.RPC.Procedure
        @spec proc() :: unquote(procedure.number)
        def proc, do: unquote(procedure.number)

        @doc """
        Encodes the arguments of `#{unquote(procedure.constant)}`.
        """
        @impl ExVirt.RPC.Procedure
        if unquote(procedure.args != nil) do
          @spec req(unquote(procedure.args_spec)) ::
                  {:ok, iodata()} | {:error, ExVirt.XDR.Encoding.error()}
          def req(args) do
            ExVirt.XDR.Encoding.encode(unquote(procedure.args), args)
          end
        else
          @spec req(%{}) :: {:ok, []}
          def req(args) when map_size(args) == 0, do: {:ok, []}
        end

        @doc """
        Decodes the return value of `#{unquote(procedure.constant)}`.
        """
        @impl ExVirt.RPC.Procedure
        if unquote(procedure.ret != nil) do
          @spec resp(binary()) ::
                  {:ok, unquote(procedure.ret_spec), binary()} | {:error, binary()}
          def resp(payload) do
            ExVirt.XDR.Encoding.decode(unquote(procedure.ret), payload)
          end
        else
          @spec resp(binary()) :: {:ok, nil, binary()}
          def resp(payload), do: {:ok, nil, payload}
        end
      end

    Module.create(Generator.module(name), body, Macro.Env.location(__ENV__))
  end
end
