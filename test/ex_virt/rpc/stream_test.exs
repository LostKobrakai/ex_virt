defmodule ExVirt.RPC.StreamTest do
  use ExUnit.Case, async: true

  alias ExVirt.FakeDaemon
  alias ExVirt.RPC.Connection
  alias ExVirt.RPC.Message
  alias ExVirt.RPC.Remote
  alias ExVirt.RPC.Stream

  @dom %{name: "guest", uuid: <<0::128>>, id: 1}

  setup do
    # Short on purpose. A unix socket path holds 103 bytes, and ExUnit's
    # :tmp_dir names a test in full, which spends more than that by itself.
    path = "/tmp/exvirt-fake-#{System.unique_integer([:positive])}.sock"
    {:ok, daemon} = start_supervised({FakeDaemon, path})
    {:ok, connection} = Connection.start_link(socket: path, uri: "test:///default")

    %{daemon: daemon, connection: connection}
  end

  defp open(connection, opts \\ []) do
    Stream.open(
      connection,
      Remote.Domain.OpenConsole,
      %{dom: @dom, dev_name: nil, flags: 0},
      opts
    )
  end

  describe "open/4" do
    test "answers with a process carrying the daemon's serial", %{connection: connection} do
      assert {:ok, stream} = open(connection)
      assert is_integer(Stream.serial(stream))
    end

    test "sends the call the procedure describes", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection)

      assert [call] = FakeDaemon.calls(daemon)
      assert call.proc == Remote.Domain.OpenConsole.proc()
      assert call.serial == Stream.serial(stream)
    end
  end

  describe "recv/2" do
    test "hands over what the daemon sent", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "hello ")
      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "world")

      assert {:ok, bytes} = Stream.recv(stream, 1_000)
      assert bytes =~ "hello"
    end

    test "waits for bytes that have not arrived", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      task = Task.async(fn -> Stream.recv(stream, 5_000) end)
      Process.sleep(50)
      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "late")

      assert {:ok, "late"} = Task.await(task)
    end

    test "gives up after its timeout", %{connection: connection} do
      {:ok, stream} = open(connection)

      assert {:error, :timeout} = Stream.recv(stream, 50)
    end

    test "reports the end once the daemon finishes", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_OK)

      assert {:error, :eof} = Stream.recv(stream, 1_000)
    end

    test "hands over what arrived before the end, then the end", %{
      connection: connection,
      daemon: daemon
    } do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "last words")
      FakeDaemon.stream(daemon, serial, :VIR_NET_OK)

      assert {:ok, "last words"} = Stream.recv(stream, 1_000)
      assert {:error, :eof} = Stream.recv(stream, 1_000)
    end

    test "refuses while the stream is active", %{connection: connection} do
      {:ok, stream} = open(connection, active: true)

      assert {:error, :active} = Stream.recv(stream, 50)
    end
  end

  describe "active mode" do
    test "sends what arrives to the owner", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection, active: true)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "pushed")

      assert_receive {:ex_virt_stream, ^stream, {:data, "pushed"}}, 1_000

      FakeDaemon.stream(daemon, serial, :VIR_NET_OK)
      assert_receive {:ex_virt_stream, ^stream, :eof}, 1_000
    end

    test "sends one message where asked for one", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection, active: :once)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "first")
      assert_receive {:ex_virt_stream, ^stream, {:data, "first"}}, 1_000

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "second")
      refute_receive {:ex_virt_stream, ^stream, {:data, "second"}}, 200

      # Held rather than lost, and handed over once asked for again.
      :ok = Stream.setopts(stream, active: :once)
      assert_receive {:ex_virt_stream, ^stream, {:data, "second"}}, 1_000
    end

    test "turns a held buffer over when a passive stream is made active", %{
      connection: connection,
      daemon: daemon
    } do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, "waiting")
      Process.sleep(50)

      :ok = Stream.setopts(stream, active: true)

      assert_receive {:ex_virt_stream, ^stream, {:data, "waiting"}}, 1_000
    end
  end

  describe "send/2" do
    test "puts bytes on the wire with the stream's serial", %{
      connection: connection,
      daemon: daemon
    } do
      {:ok, stream} = open(connection)
      serial = Stream.serial(stream)

      assert :ok = Stream.send(stream, "typed\n")
      Process.sleep(50)

      assert [_call, packet] = FakeDaemon.calls(daemon)
      assert packet.type == :VIR_NET_STREAM
      assert packet.status == :VIR_NET_CONTINUE
      assert packet.serial == serial
      assert packet.payload == "typed\n"
    end
  end

  describe "backpressure" do
    test "stops the connection reading once the buffer fills", %{
      connection: connection,
      daemon: daemon
    } do
      {:ok, stream} = open(connection, high_watermark: 64, low_watermark: 16)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_CONTINUE, String.duplicate("x", 100))
      Process.sleep(100)

      assert :sys.get_state(connection) |> elem(1) |> Map.fetch!(:reading?) == false

      # Taking the bytes puts the connection back to reading.
      assert {:ok, _bytes} = Stream.recv(stream, 1_000)
      Process.sleep(50)

      assert :sys.get_state(connection) |> elem(1) |> Map.fetch!(:reading?) == true
    end
  end

  describe "what the daemon reports" do
    test "an error ends the stream", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection, active: true)
      serial = Stream.serial(stream)

      FakeDaemon.stream(daemon, serial, :VIR_NET_ERROR, <<>>)

      assert_receive {:ex_virt_stream, ^stream, {:error, _reason}}, 1_000
    end

    test "a hole nobody asked for is an error", %{connection: connection, daemon: daemon} do
      {:ok, stream} = open(connection, active: true)
      serial = Stream.serial(stream)

      :ok =
        FakeDaemon.frame(daemon, %Message{
          proc: Remote.Domain.OpenConsole.proc(),
          type: :VIR_NET_STREAM_HOLE,
          status: :VIR_NET_CONTINUE,
          serial: serial,
          payload: <<0::64, 0::32>>
        })

      assert_receive {:ex_virt_stream, ^stream, {:error, :unexpected_hole}}, 1_000
    end
  end
end
