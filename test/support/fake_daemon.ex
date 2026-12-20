defmodule ExVirt.FakeDaemon do
  @moduledoc """
  A unix socket that answers enough of libvirt's protocol to hold a
  connection open, and lets a test send whatever it likes afterwards.

  libvirt's own test driver serves no stream: it answers
  `virDomainOpenConsole` and `virStorageVolDownload` with "not supported by
  the connection driver". So a stream cannot be exercised against a real
  daemon here, and this stands in, letting a test place packets on the wire
  by hand and watch what `ExVirt.RPC.Connection` does with them.

  It answers `CONNECT_OPEN` with success and `CONNECT_SUPPORTS_FEATURE` with
  an error, which a connection reads as a daemon that will not keep alive.
  That leaves no pings to answer. Every other call is recorded and answered
  with an empty success, which is all a stream's opening call needs.
  """

  use GenServer

  alias ExVirt.RPC.Message
  alias ExVirt.RPC.Remote

  @open Remote.Connect.Open.proc()
  @supports_feature Remote.Connect.SupportsFeature.proc()

  @doc """
  Listens on `path` and answers one connection.
  """
  @spec start_link(Path.t()) :: GenServer.on_start()
  def start_link(path), do: GenServer.start_link(__MODULE__, path)

  @doc """
  The calls it has been sent, oldest first.
  """
  @spec calls(GenServer.server()) :: [Message.t()]
  def calls(daemon), do: GenServer.call(daemon, :calls)

  @doc """
  Puts a stream packet on the wire.
  """
  @spec stream(GenServer.server(), integer(), atom(), binary()) :: :ok
  def stream(daemon, serial, status, payload \\ <<>>) do
    frame(daemon, %Message{
      proc: 0,
      type: :VIR_NET_STREAM,
      status: status,
      serial: serial,
      payload: payload
    })
  end

  @doc """
  Puts any message on the wire, as it is.
  """
  @spec frame(GenServer.server(), Message.t()) :: :ok
  def frame(daemon, %Message{} = message), do: GenServer.call(daemon, {:frame, message})

  @impl GenServer
  def init(path) do
    # So `terminate/2` runs and takes the socket file with it. A supervisor
    # shutting this down would otherwise kill it outright.
    Process.flag(:trap_exit, true)
    File.rm(path)

    {:ok, listener} =
      :gen_tcp.listen(0, [
        :binary,
        ifaddr: {:local, path},
        active: false,
        packet: :raw,
        reuseaddr: true
      ])

    parent = self()
    spawn_link(fn -> accept(listener, parent) end)

    {:ok, %{path: path, listener: listener, socket: nil, buffer: <<>>, calls: []}}
  end

  @impl GenServer
  def handle_call(:calls, _from, state), do: {:reply, Enum.reverse(state.calls), state}

  def handle_call({:frame, message}, _from, state) do
    {:ok, frame} = Message.encode(message)
    {:reply, :gen_tcp.send(state.socket, frame), state}
  end

  def handle_call({:accepted, socket}, _from, state) do
    # Activated only now that this process owns it, so nothing is delivered
    # to the one that accepted it and lost before this knows the socket.
    :ok = :inet.setopts(socket, active: true)

    {:reply, :ok, %{state | socket: socket}}
  end

  @impl GenServer
  def handle_info({:tcp, _socket, bytes}, state) do
    {:noreply, consume(%{state | buffer: state.buffer <> bytes})}
  end

  def handle_info({:tcp_closed, _socket}, state), do: {:noreply, %{state | socket: nil}}
  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state) do
    :gen_tcp.close(state.listener)
    File.rm(state.path)
    :ok
  end

  defp accept(listener, parent) do
    {:ok, socket} = :gen_tcp.accept(listener)
    :ok = :gen_tcp.controlling_process(socket, parent)
    :ok = GenServer.call(parent, {:accepted, socket})
  end

  defp consume(state) do
    case Message.decode(state.buffer) do
      {:ok, message, rest} ->
        state = answer(message, %{state | buffer: rest})
        consume(state)

      _other ->
        state
    end
  end

  defp answer(%Message{type: :VIR_NET_CALL, proc: @open} = message, state) do
    reply(state, message, :VIR_NET_OK)
  end

  # Refused, so the connection settles with keepalive off and nothing pings.
  defp answer(%Message{type: :VIR_NET_CALL, proc: @supports_feature} = message, state) do
    reply(state, message, :VIR_NET_ERROR)
  end

  defp answer(%Message{type: :VIR_NET_CALL} = message, state) do
    reply(%{state | calls: [message | state.calls]}, message, :VIR_NET_OK)
  end

  defp answer(message, state), do: %{state | calls: [message | state.calls]}

  defp reply(state, message, status) do
    {:ok, frame} =
      Message.encode(%Message{
        proc: message.proc,
        type: :VIR_NET_REPLY,
        status: status,
        serial: message.serial,
        payload: <<>>
      })

    :ok = :gen_tcp.send(state.socket, frame)
    state
  end
end
