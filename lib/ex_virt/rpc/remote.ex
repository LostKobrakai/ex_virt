defmodule ExVirt.RPC.Remote do
  @moduledoc """
  `REMOTE_PROGRAM`, generated from `remote_protocol.x`.

  Its enumeration holds 456 entries, and they are two different things. 401 are
  procedures, which a client calls. 55 are events, which a daemon sends of its
  own accord once a caller has registered for one. Each gets a module under the
  group it belongs to, so `:domain_get_xml_desc` reaches
  `ExVirt.RPC.Remote.Domain.GetXmlDesc` and `:domain_event_block_job` reaches
  `ExVirt.RPC.Remote.DomainEvents.BlockJob`.

  A procedure implements `ExVirt.RPC.Procedure`:

    * `proc/0` returns the number the header carries
    * `req/1` encodes an argument map into a payload
    * `resp/1` decodes a payload into a map

  One declaring no arguments still takes a map and accepts only an empty one,
  and one declaring no return value hands the payload back beside `nil`. That
  keeps the three the same shape everywhere, so a caller holding a module needs
  to know nothing else about it.

  An event implements `ExVirt.RPC.Event` instead, with `proc/0` and `decode/1`.
  It declares no arguments and no return value and is never called, so the
  three above would say nothing true about it. `decode_event/2` resolves a
  number to its module and decodes in one step.

  They cover the payload alone. `ExVirt.RPC.Message` wraps one in a packet,
  because the header needs a serial number that only a connection can hand out.

  A reply only carries a return value while its status is `VIR_NET_OK`. On
  `VIR_NET_ERROR` the payload holds a `virNetMessageError` instead, whatever the
  procedure, so decoding an error belongs to the connection rather than here.

  Nothing in a data description ties an entry to its payloads. The link is
  libvirt's naming convention: `REMOTE_PROC_CONNECT_OPEN` takes
  `remote_connect_open_args` and returns `remote_connect_open_ret`, while
  `REMOTE_PROC_DOMAIN_EVENT_LIFECYCLE` carries
  `remote_domain_event_lifecycle_msg`. Of the 401 procedures, 224 declare both
  payloads, 149 only arguments, 25 only a return value, and 3 neither.
  """

  alias ExVirt.RPC.Remote.Generator

  generated = Generator.build()

  # An entry carrying a message payload is an event rather than a procedure.
  # It declares no arguments and no return value, and nothing ever calls it.
  {events, procedures} =
    Enum.split_with(generated.procedures, fn {_name, procedure} -> procedure.msg != nil end)

  @table Generator.table(generated.procedures)

  @names procedures |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  @modules Map.new(procedures, fn {name, _} -> {name, Generator.module(name)} end)
  @module_set @modules |> Map.values() |> MapSet.new()

  @event_names events |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  @event_modules Map.new(events, fn {name, _} -> {name, Generator.module(name)} end)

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
  Every event of the description, by the name its module is built from.
  """
  @spec events() :: [atom()]
  def events, do: @event_names

  @doc """
  The module of one event.
  """
  @spec fetch_event_module(atom()) :: {:ok, module()} | :error
  def fetch_event_module(name), do: Map.fetch(@event_modules, name)

  @doc """
  Whether a module is one of the generated procedures.
  """
  @spec procedure?(module()) :: boolean()
  def procedure?(module), do: MapSet.member?(@module_set, module)

  @doc """
  The number and the annotations of one entry, procedure or event.

  `args?`, `ret?` and `msg?` report which payloads it declares, and `msg?`
  tells the two apart. The types themselves belong to the generated modules.
  """
  @spec fetch(atom()) ::
          {:ok,
           %{
             constant: atom(),
             number: integer(),
             args?: boolean(),
             ret?: boolean(),
             msg?: boolean(),
             stream: :read | :write | nil,
             generate: String.t() | nil
           }}
          | :error
  def fetch(name), do: Map.fetch(@table, name)

  for {name, procedure} <- procedures do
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

  for {name, event} <- events do
    body =
      quote do
        @moduledoc """
        `#{unquote(event.constant)} = #{unquote(event.number)}`, as
        `#{unquote(inspect(name))}`.

        An event, so nothing calls it. See `ExVirt.RPC.Event`.
        """

        @behaviour ExVirt.RPC.Event

        @doc """
        The number `#{unquote(event.constant)}` carries in a header.
        """
        @impl ExVirt.RPC.Event
        @spec proc() :: unquote(event.number)
        def proc, do: unquote(event.number)

        @doc """
        Decodes the payload of `#{unquote(event.constant)}`.
        """
        @impl ExVirt.RPC.Event
        @spec decode(binary()) ::
                {:ok, unquote(event.msg_spec), binary()} | {:error, binary()}
        def decode(payload) do
          ExVirt.XDR.Encoding.decode(unquote(event.msg), payload)
        end
      end

    Module.create(Generator.module(name), body, Macro.Env.location(__ENV__))
  end

  @doc """
  Decodes an event into the module that carries it.

  An event names itself by number, so this resolves and decodes in one step.
  A number no event claims, or a payload that does not fit the one it does,
  comes back as an error rather than raising: a daemon is free to send an
  event this release has never heard of.
  """
  @spec decode_event(integer(), binary()) :: {:ok, module(), map()} | {:error, term()}
  def decode_event(number, payload)

  for {name, event} <- events do
    module = Generator.module(name)

    def decode_event(unquote(event.number), payload) do
      case unquote(module).decode(payload) do
        {:ok, value, <<>>} -> {:ok, unquote(module), value}
        {:ok, _value, rest} -> {:error, {:trailing_bytes, byte_size(rest)}}
        {:error, _payload} -> {:error, :malformed_event}
      end
    end
  end

  def decode_event(number, _payload), do: {:error, {:unknown_event, number}}
end
