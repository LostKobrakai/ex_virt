defmodule ExVirt.RPC.Stream do
  @moduledoc """
  One stream of bytes, over the connection that opened it.

  Seven of libvirt's procedures carry a stream: a console, a guest agent
  channel, a screenshot, a volume transfer, a migration tunnel. `open/4`
  calls one and hands back a process holding the bytes that follow.

  A stream reads and writes. libvirt calls `domain_open_console` a
  readstream, which names where the data mostly goes rather than a
  restriction, so a console both prints and takes what `send/2` gives it.

  ## Active and passive

  Modelled on `:gen_tcp`. A passive stream, the default, hands bytes over
  only when `recv/2` asks. An active one sends them to its owner:

      {:ex_virt_stream, stream, {:data, bytes}}
      {:ex_virt_stream, stream, :eof}
      {:ex_virt_stream, stream, {:error, reason}}

  `setopts/2` moves between them with `active: true`, `active: :once` or
  `active: false`, and `:once` turns itself off after one message.

  ## Reading no faster than the reader

  A daemon sends as fast as the socket takes it, so a reader that falls
  behind would otherwise fill this process. Once the bytes held reach
  `:high_watermark` the connection stops reading its socket, and it starts
  again once a reader has taken them to `:low_watermark` or below. The daemon
  then waits on the socket, which is where waiting belongs.

  This is why a stream wants a connection of its own: pausing one that also
  carries calls would stop those being answered.
  """

  @behaviour :gen_statem

  alias ExVirt.RPC.Connection
  alias ExVirt.RPC.Message

  @enforce_keys [:connection, :serial, :owner]
  defstruct [
    :connection,
    :serial,
    :owner,
    :waiting,
    :done,
    active: false,
    buffer: <<>>,
    paused?: false,
    owns_connection: false,
    high_watermark: 1_048_576,
    low_watermark: 262_144
  ]

  @doc """
  Calls `procedure` and follows the stream it opens.

  ## Options

    * `:owner` - who an active stream sends to. Defaults to the caller.
    * `:active` - `true`, `:once` or `false`. Defaults to `false`.
    * `:high_watermark` - bytes held before the connection stops reading.
      Defaults to 1048576.
    * `:low_watermark` - bytes held before it reads again. Defaults to 262144.
    * `:timeout` - how long the opening call waits. Defaults to 5000.
    * `:owns_connection` - whether closing the stream closes the connection
      too. Defaults to false. A stream opened on a connection of its own
      wants this, so a caller has one thing to close.

  """
  @spec open(:gen_statem.server_ref(), module(), map(), keyword()) ::
          {:ok, pid()} | {:error, term()}
  def open(connection, procedure, args, opts \\ []) do
    opts = Keyword.put_new(opts, :owner, self())

    :gen_statem.start_link(__MODULE__, {connection, procedure, args, opts}, [])
  end

  @doc """
  Takes what the daemon has sent, waiting up to `timeout` for some.

  Hands over everything held at once, since a stream is bytes rather than
  messages. Answers `{:error, :eof}` once the daemon has finished, and
  `{:error, :active}` where the stream sends to an owner instead.
  """
  @spec recv(:gen_statem.server_ref(), timeout()) :: {:ok, binary()} | {:error, term()}
  def recv(stream, timeout \\ 5_000) do
    :gen_statem.call(stream, {:recv, timeout}, :infinity)
  end

  @doc """
  Sends bytes to the other end, cut into as many packets as they need.
  """
  @spec send(:gen_statem.server_ref(), iodata()) :: :ok | {:error, term()}
  def send(stream, bytes), do: :gen_statem.call(stream, {:send, IO.iodata_to_binary(bytes)})

  @doc """
  Changes how the stream hands bytes over. See the module documentation.
  """
  @spec setopts(:gen_statem.server_ref(), keyword()) :: :ok
  def setopts(stream, opts), do: :gen_statem.call(stream, {:setopts, opts})

  @doc """
  The serial the daemon labels this stream with.
  """
  @spec serial(:gen_statem.server_ref()) :: integer()
  def serial(stream), do: :gen_statem.call(stream, :serial)

  @doc """
  Abandons the stream and stops.
  """
  @spec close(:gen_statem.server_ref()) :: :ok
  def close(stream), do: :gen_statem.stop(stream, :normal, :infinity)

  @impl :gen_statem
  def callback_mode, do: :handle_event_function

  @impl :gen_statem
  def init({connection, procedure, args, opts}) do
    timeout = Keyword.get(opts, :timeout, 5_000)

    case Connection.open_stream(connection, procedure, args, self(), timeout) do
      {:ok, serial} ->
        {:ok, :open,
         %__MODULE__{
           connection: connection,
           serial: serial,
           owner: Keyword.fetch!(opts, :owner),
           active: Keyword.get(opts, :active, false),
           owns_connection: Keyword.get(opts, :owns_connection, false),
           high_watermark: Keyword.get(opts, :high_watermark, 1_048_576),
           low_watermark: Keyword.get(opts, :low_watermark, 262_144)
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl :gen_statem
  def terminate(_reason, _state, data) do
    # Only worth saying while the daemon still believes the stream is open.
    if Process.alive?(data.connection) do
      if is_nil(data.done), do: Connection.abort_stream(data.connection, data.serial)
      if data.owns_connection, do: Connection.close(data.connection)
    end

    :ok
  end

  @impl :gen_statem
  def handle_event({:call, from}, :serial, _state, data) do
    {:keep_state_and_data, [{:reply, from, data.serial}]}
  end

  def handle_event({:call, from}, {:send, bytes}, _state, data) do
    {:keep_state_and_data, [{:reply, from, write(data, bytes)}]}
  end

  def handle_event({:call, from}, {:setopts, opts}, _state, data) do
    {data, actions} = flush(%{data | active: Keyword.get(opts, :active, data.active)})

    {:keep_state, data, [{:reply, from, :ok} | actions]}
  end

  def handle_event({:call, from}, {:recv, _timeout}, _state, %__MODULE__{active: active})
      when active != false do
    {:keep_state_and_data, [{:reply, from, {:error, :active}}]}
  end

  def handle_event({:call, from}, {:recv, timeout}, _state, data) do
    cond do
      data.buffer != <<>> ->
        {data, actions} = flush(%{data | waiting: from})
        {:keep_state, data, actions}

      not is_nil(data.done) ->
        {:keep_state_and_data, [{:reply, from, {:error, data.done}}]}

      true ->
        {:keep_state, %{data | waiting: from}, [{{:timeout, :recv}, timeout, from}]}
    end
  end

  def handle_event({:timeout, :recv}, from, _state, data) do
    {:keep_state, %{data | waiting: nil}, [{:reply, from, {:error, :timeout}}]}
  end

  def handle_event(
        :info,
        {:stream, serial, :VIR_NET_CONTINUE, bytes},
        _state,
        %{serial: serial} = data
      ) do
    {data, actions} = flush(%{data | buffer: data.buffer <> bytes})

    {:keep_state, data, actions}
  end

  def handle_event(
        :info,
        {:stream, serial, :VIR_NET_OK, _payload},
        _state,
        %{serial: serial} = data
      ) do
    finish(data, :eof)
  end

  def handle_event(
        :info,
        {:stream, serial, :VIR_NET_ERROR, reason},
        _state,
        %{serial: serial} = data
      ) do
    finish(data, reason)
  end

  def handle_event(:info, _message, _state, _data), do: :keep_state_and_data

  ## handing bytes over, then deciding whether the daemon may send more

  defp flush(data), do: data |> hand_over() |> watermarks()

  # A reader waiting on an empty stream is answered as soon as anything
  # arrives, so there is never both a waiting reader and a full buffer.
  defp hand_over(%__MODULE__{buffer: <<>>} = data), do: {data, []}

  defp hand_over(%__MODULE__{active: false, waiting: nil} = data), do: {data, []}

  defp hand_over(%__MODULE__{active: false} = data) do
    {%{data | buffer: <<>>, waiting: nil},
     [{:reply, data.waiting, {:ok, data.buffer}}, {{:timeout, :recv}, :cancel}]}
  end

  defp hand_over(%__MODULE__{} = data) do
    push(data, {:data, data.buffer})

    {%{data | buffer: <<>>, active: still_active(data.active)}, []}
  end

  defp still_active(:once), do: false
  defp still_active(active), do: active

  defp watermarks({data, actions}) do
    held = byte_size(data.buffer)

    cond do
      not data.paused? and held >= data.high_watermark ->
        :ok = Connection.pause_reads(data.connection)
        {%{data | paused?: true}, actions}

      data.paused? and held <= data.low_watermark ->
        :ok = Connection.resume_reads(data.connection)
        {%{data | paused?: false}, actions}

      true ->
        {data, actions}
    end
  end

  # Whatever is held still goes first: the daemon finishing does not throw
  # away what it already sent.
  defp finish(data, reason) do
    {data, actions} = flush(%{data | done: reason})

    cond do
      data.buffer != <<>> ->
        {:keep_state, data, actions}

      not is_nil(data.waiting) ->
        {:keep_state, %{data | waiting: nil},
         actions ++ [{:reply, data.waiting, {:error, reason}}, {{:timeout, :recv}, :cancel}]}

      data.active != false ->
        push(data, if(reason == :eof, do: :eof, else: {:error, reason}))
        {:keep_state, data, actions}

      true ->
        {:keep_state, data, actions}
    end
  end

  defp push(data, message), do: Kernel.send(data.owner, {:ex_virt_stream, self(), message})

  defp write(data, bytes) do
    bytes
    |> chunks(Message.payload_max())
    |> Enum.reduce_while(:ok, fn chunk, :ok ->
      case Connection.send_stream(data.connection, data.serial, chunk) do
        :ok -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end

  defp chunks(bytes, size) when byte_size(bytes) <= size, do: [bytes]

  defp chunks(bytes, size) do
    <<head::binary-size(^size), rest::binary>> = bytes
    [head | chunks(rest, size)]
  end
end
