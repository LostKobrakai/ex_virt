defmodule ExVirt.RPC.ConnectionTest do
  use ExVirt.DaemonCase, async: true

  alias ExVirt.RPC.Connection
  alias ExVirt.Constants.DomainEventID
  alias ExVirt.Constants.DomainEventType
  alias ExVirt.RPC.Error
  alias ExVirt.RPC.Remote

  setup %{daemon: daemon, world: world} do
    {:ok, connection} = Connection.start_link(socket: daemon.socket, uri: world)
    %{connection: connection}
  end

  describe "events" do
    @transient """
    <domain type='test'>
      <name>ephemeral</name>
      <memory unit='MiB'>128</memory>
      <vcpu>1</vcpu>
      <os><type>hvm</type></os>
    </domain>
    """

    test "reach the process that opened the connection", %{connection: connection} do
      assert {:ok, %{callbackID: _}} =
               Connection.call(connection, Remote.Connect.DomainEventCallbackRegisterAny, %{
                 eventID: DomainEventID.value(:lifecycle),
                 dom: nil
               })

      assert {:ok, %{dom: dom}} =
               Connection.call(connection, Remote.Domain.CreateXml, %{
                 xml_desc: @transient,
                 flags: 0
               })

      assert_receive {:ex_virt_event, Remote.DomainEvents.CallbackLifecycle, started}, 5_000
      assert started.msg.dom.name == "ephemeral"
      assert DomainEventType.member(started.msg.event) == :started

      assert {:ok, nil} = Connection.call(connection, Remote.Domain.Destroy, %{dom: dom})

      assert_receive {:ex_virt_event, Remote.DomainEvents.CallbackLifecycle, stopped}, 5_000
      assert DomainEventType.member(stopped.msg.event) == :stopped
    end

    test "go to the owner a caller names", %{daemon: daemon, world: world} do
      test_process = self()
      owner = spawn_link(fn -> receive do: (message -> send(test_process, {:owner, message})) end)

      {:ok, connection} =
        Connection.start_link(socket: daemon.socket, uri: world, owner: owner)

      assert {:ok, _} =
               Connection.call(connection, Remote.Connect.DomainEventCallbackRegisterAny, %{
                 eventID: DomainEventID.value(:lifecycle),
                 dom: nil
               })

      assert {:ok, _} =
               Connection.call(connection, Remote.Domain.CreateXml, %{
                 xml_desc: @transient,
                 flags: 0
               })

      assert_receive {:owner, {:ex_virt_event, Remote.DomainEvents.CallbackLifecycle, _}}, 5_000
      refute_received {:ex_virt_event, _, _}
    end
  end

  describe "call/3" do
    test "returns the decoded return value", %{connection: connection} do
      assert {:ok, info} = Connection.call(connection, Remote.Node.GetInfo)

      assert info.cpus == 16
      assert info.model |> Enum.take_while(&(&1 != 0)) |> List.to_string() == "i686"
    end

    @tag domains: [ExVirt.DaemonCase.domain_xml("alpha")]
    test "returns nil where a procedure declares no return value", %{connection: connection} do
      assert {:ok, %{dom: dom}} =
               Connection.call(connection, Remote.Domain.LookupByName, %{name: "alpha"})

      assert {:ok, nil} = Connection.call(connection, Remote.Domain.Suspend, %{dom: dom})
    end

    @tag domains: [ExVirt.DaemonCase.domain_xml("alpha")]
    test "carries the arguments of a procedure", %{connection: connection} do
      assert {:ok, %{dom: dom}} =
               Connection.call(connection, Remote.Domain.LookupByName, %{name: "alpha"})

      assert dom.name == "alpha"
      assert byte_size(dom.uuid) == 16
    end

    test "returns the error a reply carries", %{connection: connection} do
      assert {:error, %Error{} = error} =
               Connection.call(connection, Remote.Domain.LookupByName, %{name: "nope"})

      assert error.message == "Domain not found"
      assert error.code == 42
    end

    test "names the numbers the error carries", %{connection: connection} do
      assert {:error, %Error{} = error} =
               Connection.call(connection, Remote.Domain.LookupByName, %{name: "nope"})

      assert Error.code_name(error) == :err_no_domain
      assert Error.level_name(error) == :error
      assert is_atom(Error.domain_name(error))
    end

    test "keeps answering after an error", %{connection: connection} do
      assert {:error, %Error{}} =
               Connection.call(connection, Remote.Domain.LookupByName, %{name: "nope"})

      assert {:ok, _info} = Connection.call(connection, Remote.Node.GetInfo)
    end
  end

  describe "concurrent calls" do
    @tag domains: Enum.map(1..12, &ExVirt.DaemonCase.domain_xml("d#{&1}"))
    test "answer each caller with its own reply", %{connection: connection} do
      names = for n <- 1..12, do: "d#{n}"

      results =
        names
        |> Task.async_stream(
          fn name ->
            {name, Connection.call(connection, Remote.Domain.LookupByName, %{name: name})}
          end,
          max_concurrency: 12,
          ordered: false
        )
        |> Enum.map(fn {:ok, result} -> result end)

      for {name, result} <- results do
        assert {:ok, %{dom: %{name: ^name}}} = result
      end

      assert length(results) == 12
    end

    test "survive a reply that arrives out of order", %{connection: connection} do
      # NODE_GET_INFO returns 160 bytes and CONNECT_GET_LIB_VERSION 8, so the
      # daemon's workers finish them in a different order than they were sent.
      tasks =
        for _n <- 1..20 do
          Task.async(fn ->
            {Connection.call(connection, Remote.Node.GetInfo),
             Connection.call(connection, Remote.Connect.GetLibVersion)}
          end)
        end

      for task <- tasks do
        assert {{:ok, %{cpus: 16}}, {:ok, %{lib_ver: version}}} = Task.await(task, 5_000)
        assert version > 1_000_000
      end
    end
  end

  describe "timeouts" do
    setup do
      stub = ExVirt.Test.StubDaemon.start!()
      on_exit(fn -> ExVirt.Test.StubDaemon.stop(stub) end)
      %{stub: stub}
    end

    test "answers a call the daemon leaves unanswered", %{stub: stub} do
      {:ok, connection} =
        Connection.start_link(
          socket: stub.socket,
          uri: "test:///default",
          call_timeout: 50,
          keepalive_interval: :infinity
        )

      assert {:error, :timeout} = Connection.call(connection, Remote.Node.GetInfo, %{}, 1_000)
      assert Process.alive?(connection)
    end

    @tag :capture_log
    test "stops where a ping goes unanswered", %{stub: stub} do
      Process.flag(:trap_exit, true)

      {:ok, connection} =
        Connection.start_link(
          socket: stub.socket,
          uri: "test:///default",
          keepalive_interval: 20,
          keepalive_timeout: 50
        )

      assert_receive {:EXIT, ^connection, :keepalive_timeout}, 1_000
    end

    test "never pings where the interval is infinity", %{stub: stub} do
      {:ok, connection} =
        Connection.start_link(
          socket: stub.socket,
          uri: "test:///default",
          keepalive_interval: :infinity
        )

      Process.sleep(100)

      assert Process.alive?(connection)
    end
  end

  describe "opening" do
    test "answers a call that arrives before the uri is open", %{daemon: daemon, world: world} do
      {:ok, connection} = Connection.start_link(socket: daemon.socket, uri: world)

      assert {:ok, _info} = Connection.call(connection, Remote.Node.GetInfo)
    end

    @tag :capture_log
    test "stops where the daemon refuses the uri", %{daemon: daemon} do
      Process.flag(:trap_exit, true)

      {:ok, connection} = Connection.start_link(socket: daemon.socket, uri: "test:///nope")

      assert_receive {:EXIT, ^connection, {:handshake_failed, {:error, _error}}}, 1_000
    end
  end

  describe "close/1" do
    test "stops the connection", %{connection: connection} do
      ref = Process.monitor(connection)

      assert :ok = Connection.close(connection)
      assert_receive {:DOWN, ^ref, :process, ^connection, :normal}, 1_000
    end
  end
end
