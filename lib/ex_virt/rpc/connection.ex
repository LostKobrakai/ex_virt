defmodule ExVirt.RPC.Connection do
  @moduledoc """
  One connection to a libvirt daemon, over its unix socket.

  The process owns the socket. A caller of `call/4` waits while the process
  reads, so the socket is never read from two places at once.

  A daemon answers more than one call at a time, and its workers finish them in
  whatever order they please, so a reply reaches its caller by the serial number
  of the header rather than by the order it arrives in. The daemon defaults to
  five concurrent requests from one connection and queues the rest.

  Three kinds of packet arrive that answer nobody: an event, a stream, and a
  keepalive ping. A keepalive carries its own program, so the program of a
  packet decides what it is before its procedure does.

  ## Opening

  `start_link/1` returns before the daemon has opened the URI. A call that
  arrives first waits rather than failing, so a caller sees no difference.

  ## Keepalive

  A daemon sends a ping after `keepalive_interval` seconds without hearing from
  a client, and closes the connection after `keepalive_interval *
  (keepalive_count + 1)` seconds. Answering a ping counts as being heard, so
  that alone keeps a connection open.

  Pinging the daemon in turn is what tells a client that the daemon has stopped
  answering, but a daemon only answers a ping once a client has asked whether it
  takes them. `CONNECT_SUPPORTS_FEATURE` asks, with
  `VIR_DRV_FEATURE_PROGRAM_KEEPALIVE`, and a daemon that says no leaves this
  connection answering pings without sending any.

  `:keepalive_interval` sets how long a quiet connection waits before it pings,
  and `:keepalive_timeout` how long it then waits for the pong.
  """

  @behaviour :gen_statem

  alias ExVirt.RPC.Error
  alias ExVirt.RPC.Message
  alias ExVirt.RPC.Remote

  require Logger

  @remote_program Message.remote_program()
  @keepalive_program 0x6B656570
  # VIR_DRV_FEATURE_PROGRAM_KEEPALIVE of src/libvirt_internal.h
  @feature_keepalive 10
  @keepalive_ping 1
  @keepalive_pong 2

  defstruct [
    :socket,
    :uri,
    :owner,
    :handshake_timeout,
    :keepalive_interval,
    :keepalive_timeout,
    :call_timeout,
    keepalive?: false,
    buffer: <<>>,
    serial: 1,
    pending: %{}
  ]

  @doc """
  Opens a connection and asks the daemon for `uri`.

  ## Options

    * `:socket` - path of the daemon's unix socket. Required.
    * `:uri` - the URI the daemon opens, such as `test:///default`. Required.
    * `:name` - a name to register the process under.
    * `:owner` - the process events are sent to. Defaults to the one calling
      this function.
    * `:handshake_timeout` - how long the daemon has to open the URI.
      Defaults to 5000.
    * `:keepalive_interval` - how long a quiet connection waits before it pings
      the daemon. `:infinity` never pings. Defaults to 5000.
    * `:keepalive_timeout` - how long a ping waits for its pong.
      Defaults to 5000.
    * `:call_timeout` - how long a call waits before the connection drops it and
      answers the caller. Defaults to 30000.

  """
  @spec start_link(keyword()) :: :gen_statem.start_ret()
  def start_link(opts) do
    # Captured here rather than in `init/1`, where `self/0` is the connection.
    opts = Keyword.put_new(opts, :owner, self())
    {name, opts} = Keyword.pop(opts, :name)

    case name do
      nil -> :gen_statem.start_link(__MODULE__, opts, [])
      name -> :gen_statem.start_link({:local, name}, __MODULE__, opts, [])
    end
  end

  @doc """
  Calls a procedure and waits for its reply.

  `procedure` is one of the modules under `ExVirt.RPC.Remote`, such as
  `ExVirt.RPC.Remote.Domain.GetXmlDesc`. Anything else comes back as
  `{:error, {:unknown_procedure, procedure}}` without reaching the daemon.

  Returns what the procedure declares as its return value, or `nil` where it
  declares none. A reply the daemon marks as an error comes back as
  `{:error, %ExVirt.RPC.Error{}}`.
  """
  @spec call(:gen_statem.server_ref(), module(), map(), timeout()) ::
          {:ok, map() | nil} | {:error, Error.t() | term()}
  def call(connection, procedure, args \\ %{}, timeout \\ 5_000) do
    :gen_statem.call(connection, {:call, procedure, args}, timeout)
  end

  @doc """
  Closes the connection and stops the process.
  """
  @spec close(:gen_statem.server_ref()) :: :ok
  def close(connection), do: :gen_statem.stop(connection, :normal, :infinity)

  @impl true
  def callback_mode, do: [:state_functions, :state_enter]

  @impl true
  def init(opts) do
    data = %__MODULE__{
      uri: Keyword.fetch!(opts, :uri),
      owner: Keyword.fetch!(opts, :owner),
      handshake_timeout: Keyword.get(opts, :handshake_timeout, 5_000),
      keepalive_interval: Keyword.get(opts, :keepalive_interval, 5_000),
      keepalive_timeout: Keyword.get(opts, :keepalive_timeout, 5_000),
      call_timeout: Keyword.get(opts, :call_timeout, 30_000)
    }

    case :gen_tcp.connect({:local, Keyword.fetch!(opts, :socket)}, 0, [
           :binary,
           active: :once,
           packet: :raw
         ]) do
      {:ok, socket} -> {:ok, :opening, %{data | socket: socket}}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def terminate(_reason, _state, %__MODULE__{socket: socket}) when socket != nil do
    :gen_tcp.close(socket)
  end

  def terminate(_reason, _state, _data), do: :ok

  ## opening

  @doc false
  def opening(:enter, _old, data) do
    {:ok, payload} = Remote.Connect.Open.req(%{name: data.uri, flags: 0})

    case send_call(data, Remote.Connect.Open.proc(), payload) do
      {:ok, data} ->
        {:keep_state, data, [{:state_timeout, data.handshake_timeout, :handshake}]}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  def opening(:state_timeout, :handshake, _data), do: {:stop, :handshake_timeout}

  # A call that arrives before the URI is open waits for it rather than failing.
  def opening({:call, _from}, {:call, _procedure, _args}, _data) do
    {:keep_state_and_data, :postpone}
  end

  def opening(:info, {:tcp, socket, bytes}, data) do
    :ok = :inet.setopts(socket, active: :once)

    case take(%{data | buffer: data.buffer <> bytes}) do
      {:ok, %Message{status: :VIR_NET_OK}, data} ->
        {:next_state, :negotiating, data}

      {:ok, %Message{status: :VIR_NET_ERROR} = message, _data} ->
        {:stop, {:handshake_failed, error(message.payload)}}

      :more ->
        {:keep_state, data}
    end
  end

  def opening(:info, message, data), do: closed(message, data)

  ## negotiating

  @doc false
  def negotiating(:enter, _old, data) do
    {:ok, payload} = Remote.Connect.SupportsFeature.req(%{feature: @feature_keepalive})

    case send_call(data, Remote.Connect.SupportsFeature.proc(), payload) do
      {:ok, data} -> {:keep_state, data, [{:state_timeout, data.handshake_timeout, :negotiate}]}
      {:error, reason} -> {:stop, reason}
    end
  end

  def negotiating(:state_timeout, :negotiate, _data), do: {:stop, :negotiate_timeout}

  def negotiating({:call, _from}, {:call, _procedure, _args}, _data) do
    {:keep_state_and_data, :postpone}
  end

  def negotiating(:info, {:tcp, socket, bytes}, data) do
    :ok = :inet.setopts(socket, active: :once)

    case take(%{data | buffer: data.buffer <> bytes}) do
      {:ok, %Message{status: :VIR_NET_OK, payload: payload}, data} ->
        supported? =
          match?({:ok, %{supported: 1}, <<>>}, Remote.Connect.SupportsFeature.resp(payload))

        {:next_state, :connected, %{data | keepalive?: supported?, pending: %{}}}

      # A daemon that will not answer the question will not answer a ping
      # either, which is the only thing the answer decides.
      {:ok, %Message{status: :VIR_NET_ERROR}, data} ->
        {:next_state, :connected, %{data | keepalive?: false, pending: %{}}}

      :more ->
        {:keep_state, data}
    end
  end

  def negotiating(:info, message, data), do: closed(message, data)

  ## connected

  @doc false
  def connected(:enter, _old, data), do: {:keep_state_and_data, idle(data)}

  def connected({:call, from}, {:call, procedure, args}, data) do
    with {:ok, number} <- procedure_number(procedure),
         {:ok, payload} <- encode(procedure, args) do
      serial = data.serial
      {:ok, data} = send_call(data, number, payload)
      pending = Map.put(data.pending, serial, {from, procedure})

      {:keep_state, %{data | pending: pending},
       [{{:timeout, {:call, serial}}, data.call_timeout, serial} | idle(data)]}
    else
      {:error, reason} -> {:keep_state_and_data, [{:reply, from, {:error, reason}}]}
    end
  end

  def connected(:info, {:tcp, socket, bytes}, data) do
    :ok = :inet.setopts(socket, active: :once)
    {data, actions} = drain(%{data | buffer: data.buffer <> bytes}, [])
    {:keep_state, data, actions ++ idle(data)}
  end

  # Nothing has arrived for a whole interval, so ask the daemon whether it is
  # still there. Any packet at all cancels this, which is how libvirt defines
  # the same timer on its own side.
  def connected(:timeout, :idle, data) do
    :ok = ping(data)
    {:keep_state_and_data, [{{:timeout, :pong}, data.keepalive_timeout, :pong}]}
  end

  def connected({:timeout, :pong}, :pong, _data), do: {:stop, :keepalive_timeout}

  def connected({:timeout, {:call, serial}}, serial, data) do
    case Map.pop(data.pending, serial) do
      {nil, _pending} ->
        :keep_state_and_data

      {{from, _procedure}, pending} ->
        {:keep_state, %{data | pending: pending}, [{:reply, from, {:error, :timeout}}]}
    end
  end

  def connected(:info, message, data), do: closed(message, data)

  ## shared

  defp closed({:tcp_closed, _socket}, data), do: {:stop, :normal, fail(data, :closed)}
  defp closed({:tcp_error, _socket, reason}, data), do: {:stop, reason, fail(data, reason)}
  defp closed(_message, _data), do: :keep_state_and_data

  defp fail(data, reason) do
    for {_serial, {from, _procedure}} <- data.pending do
      :gen_statem.reply(from, {:error, reason})
    end

    %{data | pending: %{}}
  end

  # One packet at a time, so a segment carrying several is read to the end.
  defp drain(data, actions) do
    case take(data) do
      {:ok, message, data} ->
        {data, more} = handle_message(message, data)
        drain(data, actions ++ more)

      :more ->
        {data, actions}
    end
  end

  defp take(data) do
    case Message.decode(data.buffer) do
      {:ok, message, rest} -> {:ok, message, %{data | buffer: rest}}
      {:more, _bytes} -> :more
      {:error, _reason} -> :more
    end
  end

  defp handle_message(
         %Message{prog: @keepalive_program, type: :VIR_NET_MESSAGE, proc: @keepalive_ping},
         data
       ) do
    :ok = ping(data, @keepalive_pong)
    {data, []}
  end

  defp handle_message(
         %Message{prog: @keepalive_program, type: :VIR_NET_MESSAGE, proc: @keepalive_pong},
         data
       ) do
    {data, [{{:timeout, :pong}, :cancel}]}
  end

  # An event. The daemon sends one once a caller has registered for it, so it
  # answers nobody and carries no serial that matches a call. The procedure
  # number says which it is.
  defp handle_message(%Message{prog: @remote_program, type: :VIR_NET_MESSAGE} = message, data) do
    case Remote.decode_event(message.proc, message.payload) do
      {:ok, module, payload} ->
        send(data.owner, {:ex_virt_event, module, payload})

      {:error, reason} ->
        Logger.warning("dropped event #{message.proc}: #{inspect(reason)}")
    end

    {data, []}
  end

  defp handle_message(%Message{type: :VIR_NET_REPLY} = message, data) do
    case Map.pop(data.pending, message.serial) do
      {nil, _pending} ->
        {data, []}

      {{from, procedure}, pending} ->
        {%{data | pending: pending},
         [
           {:reply, from, reply(message, procedure)},
           {{:timeout, {:call, message.serial}}, :cancel}
         ]}
    end
  end

  defp handle_message(%Message{}, data), do: {data, []}

  defp idle(%__MODULE__{keepalive?: false}), do: []
  defp idle(%__MODULE__{keepalive_interval: :infinity}), do: []
  defp idle(%__MODULE__{keepalive_interval: interval}), do: [{:timeout, interval, :idle}]

  # A keepalive is neither a call nor a reply. The daemon takes a packet for one
  # only where the program, the version and `VIR_NET_MESSAGE` all match, and it
  # sends its own ping and pong the same way.
  defp ping(data, proc \\ @keepalive_ping) do
    {:ok, frame} =
      Message.encode(%Message{
        prog: @keepalive_program,
        proc: proc,
        type: :VIR_NET_MESSAGE,
        serial: 0
      })

    :gen_tcp.send(data.socket, frame)
  end

  defp send_call(data, number, payload) do
    {:ok, frame} =
      Message.encode(%Message{
        proc: number,
        type: :VIR_NET_CALL,
        serial: data.serial,
        payload: IO.iodata_to_binary(payload)
      })

    with :ok <- :gen_tcp.send(data.socket, frame) do
      {:ok, %{data | serial: data.serial + 1}}
    end
  end

  defp reply(%Message{status: :VIR_NET_ERROR, payload: payload}, _procedure) do
    error(payload)
  end

  defp reply(%Message{payload: payload}, procedure) do
    case procedure.resp(payload) do
      {:ok, value, <<>>} -> {:ok, value}
      {:ok, _value, rest} -> {:error, {:trailing_bytes, byte_size(rest)}}
      {:error, _rest} -> {:error, :malformed_reply}
    end
  end

  # A caller naming a module that is not a procedure is caught here rather than
  # reaching the daemon. `Remote` knows them all at compile time, so this asks
  # it rather than the code server, which would have to load the module first.
  defp procedure_number(procedure) do
    if Remote.procedure?(procedure) do
      {:ok, procedure.proc()}
    else
      {:error, {:unknown_procedure, procedure}}
    end
  end

  defp encode(procedure, args) do
    with {:ok, payload} <- procedure.req(args) do
      {:ok, IO.iodata_to_binary(payload)}
    end
  end

  defp error(payload) do
    case Error.decode(payload) do
      {:ok, error} -> {:error, error}
      {:error, _rest} -> {:error, :malformed_error}
    end
  end
end
