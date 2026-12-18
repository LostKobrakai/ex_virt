defmodule ExVirt.Test.StubDaemon do
  @moduledoc """
  A socket that answers the opening call and nothing else.

  A real daemon answers every call, which leaves no way to reach the deadlines
  `ExVirt.RPC.Connection` keeps. This one answers the two calls a connection
  makes before it serves anything, so it reaches its serving state, and stays
  silent after that, so a call and a keepalive both run out of time.
  """

  alias ExVirt.RPC.Message

  @remote_program 0x20008086
  @connect_open 1
  @connect_supports_feature 60

  # remote_connect_supports_feature_ret holds one int, and a one says the
  # daemon takes keepalive messages. It never answers a ping all the same.
  @supported <<1::signed-32>>

  @enforce_keys [:socket, :pid]
  defstruct [:socket, :pid]

  @type t :: %__MODULE__{socket: Path.t(), pid: pid()}

  @doc """
  Starts listening on a throwaway socket under `tmp/`.
  """
  @spec start!() :: t()
  def start! do
    path = Path.expand("tmp/stub-#{System.unique_integer([:positive])}.sock")
    File.mkdir_p!(Path.dirname(path))
    File.rm(path)

    {:ok, listen} =
      :gen_tcp.listen(0, [
        {:ifaddr, {:local, path}},
        :binary,
        active: false,
        packet: :raw,
        reuseaddr: true
      ])

    pid = spawn_link(fn -> accept(listen) end)
    %__MODULE__{socket: path, pid: pid}
  end

  @doc """
  Stops listening and removes the socket.
  """
  @spec stop(t()) :: :ok
  def stop(%__MODULE__{} = stub) do
    Process.unlink(stub.pid)
    Process.exit(stub.pid, :kill)
    File.rm(stub.socket)
    :ok
  end

  defp accept(listen) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        spawn_link(fn -> serve(socket, <<>>) end)
        accept(listen)

      {:error, :closed} ->
        :ok
    end
  end

  defp serve(socket, buffer) do
    case Message.decode(buffer) do
      {:ok, message, rest} ->
        answer(socket, message)
        serve(socket, rest)

      {:more, bytes} ->
        case :gen_tcp.recv(socket, bytes, :infinity) do
          {:ok, data} -> serve(socket, buffer <> data)
          {:error, _reason} -> :ok
        end

      {:error, _reason} ->
        :ok
    end
  end

  # Everything beyond opening and the feature question goes unanswered on
  # purpose, keepalive included, which is why the program is matched as well: a
  # ping also carries procedure 1.
  defp answer(socket, %Message{prog: @remote_program, type: :VIR_NET_CALL} = message)
       when message.proc in [@connect_open, @connect_supports_feature] do
    payload = if message.proc == @connect_supports_feature, do: @supported, else: <<>>

    {:ok, frame} =
      Message.encode(%Message{
        proc: message.proc,
        type: :VIR_NET_REPLY,
        serial: message.serial,
        status: :VIR_NET_OK,
        payload: payload
      })

    :gen_tcp.send(socket, frame)
  end

  defp answer(_socket, %Message{}), do: :ok
end
