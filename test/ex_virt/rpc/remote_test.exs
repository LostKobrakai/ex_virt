defmodule ExVirt.RPC.RemoteTest do
  use ExUnit.Case, async: true

  alias ExVirt.RPC.Remote

  # The CONNECT_OPEN payload of `ExVirt.WireTest`, which a running libvirtd
  # answers with status 0.
  @connect_open_args Base.decode16!("000000010000000F746573743A2F2F2F64656661756C740000000000")

  # A NODE_GET_INFO reply from a running libvirtd on the test driver. The model
  # occupies the first 128 bytes, as `char model[32]` gives every character four
  # bytes of its own.
  @node_get_info_ret Base.decode16!(
                       "0000006900000036000000380000003600000000000000000000000000000000" <>
                         "0000000000000000000000000000000000000000000000000000000000000000" <>
                         "0000000000000000000000000000000000000000000000000000000000000000" <>
                         "0000000000000000000000000000000000000000000000000000000000000000" <>
                         "0000000000300000000000100000057800000002000000020000000200000002"
                     )

  describe "procedure numbers" do
    test "come from the remote_procedure enumeration" do
      assert Remote.Connect.Open.proc() == 1
      assert Remote.Connect.Close.proc() == 2
      assert Remote.Node.GetInfo.proc() == 6
      assert Remote.Domain.LookupByName.proc() == 23
      assert Remote.Connect.GetLibVersion.proc() == 157
    end
  end

  describe "request payloads" do
    test "encode to the bytes libvirtd accepts" do
      assert {:ok, iodata} = Remote.Connect.Open.req(%{name: "test:///default", flags: 0})

      assert IO.iodata_to_binary(iodata) == @connect_open_args
    end

    test "carry an absent optional as a false on its own" do
      assert {:ok, iodata} = Remote.Connect.Open.req(%{name: nil, flags: 0})

      assert IO.iodata_to_binary(iodata) == <<0::32, 0::32>>
    end

    test "are empty for a procedure that declares no arguments" do
      assert Remote.Connect.Close.req(%{}) == {:ok, []}
      assert Remote.Node.GetInfo.req(%{}) == {:ok, []}
    end

    test "take nothing but an empty map where a procedure declares no arguments" do
      # `Process.get/2` hides the value from the type checker, which reads the
      # spec and would reject this call while compiling rather than leaving it
      # to fail here.
      args = Process.get(:unused, %{flags: 0})

      assert_raise FunctionClauseError, fn -> Remote.Connect.Close.req(args) end
    end

    test "report a component the value leaves out" do
      assert {:error, {_index, :missing_component}} = Remote.Connect.Open.req(%{flags: 0})
    end
  end

  describe "response payloads" do
    test "decode a reply into a map" do
      assert {:ok, info, <<>>} = Remote.Node.GetInfo.resp(@node_get_info_ret)

      assert info.memory == 3_145_728
      assert info.cpus == 16
      assert info.mhz == 1400
      assert info.nodes == 2
      assert info.sockets == 2
      assert info.cores == 2
      assert info.threads == 2
      assert info.model |> Enum.take_while(&(&1 != 0)) |> List.to_string() == "i686"
    end

    test "are nil for a procedure that declares no return value" do
      assert Remote.Connect.Open.resp(<<>>) == {:ok, nil, <<>>}
      assert Remote.Connect.Close.resp(<<>>) == {:ok, nil, <<>>}
    end
  end

  describe "fetch/1" do
    test "carries the number and the annotations of a procedure" do
      assert {:ok, procedure} = Remote.fetch(:domain_lookup_by_name)

      assert procedure.number == 23
      assert procedure.args?
      assert procedure.ret?
      assert procedure.stream == nil
    end

    test "marks the procedures that carry a stream" do
      assert {:ok, %{stream: :read}} = Remote.fetch(:domain_screenshot)
      assert {:ok, %{stream: :write}} = Remote.fetch(:storage_vol_upload)
    end

    test "reports a name no procedure carries" do
      assert Remote.fetch(:nope) == :error
    end
  end

  describe "procedures/0" do
    test "lists the procedures, leaving the events out" do
      assert length(Remote.procedures()) == 401
      assert length(Remote.events()) == 55
      assert :domain_get_xml_desc in Remote.procedures()
      refute :domain_event_lifecycle in Remote.procedures()
    end

    test "gives each procedure a module with the same three functions" do
      missing =
        for name <- Remote.procedures(),
            {:ok, module} = Remote.fetch_module(name),
            Code.ensure_loaded!(module),
            {function, arity} <- [proc: 0, req: 1, resp: 1],
            not function_exported?(module, function, arity),
            do: {name, function, arity}

      assert missing == []
    end

    test "makes every module an ExVirt.RPC.Procedure" do
      without =
        for name <- Remote.procedures(),
            {:ok, module} = Remote.fetch_module(name),
            Code.ensure_loaded!(module),
            behaviours = module.__info__(:attributes)[:behaviour] || [],
            ExVirt.RPC.Procedure not in behaviours,
            do: name

      assert without == []
    end

    test "names every module after the group of its procedure" do
      assert Remote.fetch_module(:domain_get_xml_desc) == {:ok, Remote.Domain.GetXmlDesc}
      assert Remote.fetch_module(:storage_vol_get_info) == {:ok, Remote.StorageVolumes.GetInfo}
      assert Remote.fetch_module(:nope) == :error
    end

    test "keeps the events out of fetch_module/1, which names procedures" do
      assert Remote.fetch_event_module(:domain_event_block_job) ==
               {:ok, Remote.DomainEvents.BlockJob}

      assert Remote.fetch_module(:domain_event_block_job) == :error
      assert Remote.fetch_event_module(:domain_get_xml_desc) == :error
    end

    test "counts the procedures that declare no arguments" do
      without_args =
        Enum.filter(Remote.procedures(), &match?({:ok, %{args?: false}}, Remote.fetch(&1)))

      assert length(without_args) == 28
    end

    test "encodes a request and decodes a response for every procedure" do
      broken =
        for name <- Remote.procedures(),
            {:ok, module} = Remote.fetch_module(name),
            result = round_trip(module),
            result != :ok,
            do: {name, result}

      assert broken == []
    end
  end

  describe "procedure?/1" do
    test "holds for a generated module and for nothing else" do
      assert Remote.procedure?(Remote.Domain.GetXmlDesc)
      refute Remote.procedure?(Remote)
      refute Remote.procedure?(String)
    end

    test "does not hold for an event, which nothing calls" do
      refute Remote.procedure?(Remote.DomainEvents.CallbackLifecycle)
    end
  end

  describe "events" do
    # callbackID, then the nested message: a domain reference, the event and
    # its detail.
    @lifecycle <<7::32>> <>
                 <<4::32>> <>
                 "test" <>
                 <<1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16>> <>
                 <<1::32>> <> <<2::32>> <> <<0::32>>

    test "decode their payload" do
      assert {:ok, decoded, <<>>} = Remote.DomainEvents.CallbackLifecycle.decode(@lifecycle)

      assert decoded.callbackID == 7
      assert decoded.msg.dom.name == "test"
      assert decoded.msg.event == 2
      assert ExVirt.Constants.DomainEventType.member(decoded.msg.event) == :started
    end

    test "carry only the two functions of an event" do
      module = Remote.DomainEvents.CallbackLifecycle
      Code.ensure_loaded!(module)

      assert function_exported?(module, :proc, 0)
      assert function_exported?(module, :decode, 1)
      refute function_exported?(module, :req, 1)
      refute function_exported?(module, :resp, 1)
    end

    test "give every event a module implementing ExVirt.RPC.Event" do
      broken =
        for name <- Remote.events(),
            {:ok, module} = Remote.fetch_event_module(name),
            Code.ensure_loaded!(module),
            behaviours = module.__info__(:attributes)[:behaviour] || [],
            ExVirt.RPC.Event not in behaviours,
            do: name

      assert broken == []
    end

    test "decode every event payload from an empty binary without raising" do
      broken =
        for name <- Remote.events(),
            {:ok, module} = Remote.fetch_event_module(name),
            not match?({:error, <<>>}, module.decode(<<>>)),
            do: {name, module.decode(<<>>)}

      assert broken == []
    end
  end

  describe "decode_event/2" do
    test "resolves a number to its module and decodes" do
      number = Remote.DomainEvents.CallbackLifecycle.proc()

      assert {:ok, Remote.DomainEvents.CallbackLifecycle, decoded} =
               Remote.decode_event(number, @lifecycle)

      assert decoded.callbackID == 7
    end

    test "reports a number that carries no event" do
      number = Remote.Domain.GetXmlDesc.proc()

      assert Remote.decode_event(number, <<>>) == {:error, {:unknown_event, number}}
      assert Remote.decode_event(99_999, <<>>) == {:error, {:unknown_event, 99_999}}
    end

    test "reports a payload that does not fit the event" do
      number = Remote.DomainEvents.CallbackLifecycle.proc()

      assert Remote.decode_event(number, <<1, 2>>) == {:error, :malformed_event}
    end
  end

  # Exercises both generated functions against empty input. A procedure with
  # arguments rejects an empty map, which still proves the type is wired up.
  defp round_trip(module) do
    request =
      case module.req(%{}) do
        {:ok, _iodata} -> :ok
        {:error, {_index, :missing_component}} -> :ok
        other -> {:req, other}
      end

    response =
      case module.resp(<<>>) do
        {:ok, _value, <<>>} -> :ok
        {:error, <<>>} -> :ok
        other -> {:resp, other}
      end

    cond do
      request != :ok -> request
      response != :ok -> response
      true -> :ok
    end
  end
end
