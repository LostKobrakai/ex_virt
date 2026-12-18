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
      assert Remote.connect_open_proc() == 1
      assert Remote.connect_close_proc() == 2
      assert Remote.node_get_info_proc() == 6
      assert Remote.domain_lookup_by_name_proc() == 23
      assert Remote.connect_get_lib_version_proc() == 157
    end
  end

  describe "request payloads" do
    test "encode to the bytes libvirtd accepts" do
      assert {:ok, iodata} = Remote.connect_open_req(%{name: "test:///default", flags: 0})

      assert IO.iodata_to_binary(iodata) == @connect_open_args
    end

    test "carry an absent optional as a false on its own" do
      assert {:ok, iodata} = Remote.connect_open_req(%{name: nil, flags: 0})

      assert IO.iodata_to_binary(iodata) == <<0::32, 0::32>>
    end

    test "are empty for a procedure that declares no arguments" do
      assert Remote.connect_close_req() == {:ok, []}
      assert Remote.node_get_info_req() == {:ok, []}
    end

    test "report a component the value leaves out" do
      assert {:error, {_index, :missing_component}} = Remote.connect_open_req(%{flags: 0})
    end
  end

  describe "response payloads" do
    test "decode a reply into a map" do
      assert {:ok, info, <<>>} = Remote.node_get_info_resp(@node_get_info_ret)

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
      assert Remote.connect_open_resp(<<>>) == {:ok, nil, <<>>}
      assert Remote.connect_close_resp(<<>>) == {:ok, nil, <<>>}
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
    test "lists every procedure of the description" do
      assert length(Remote.procedures()) == 456
    end

    test "gives each procedure the three generated functions" do
      missing =
        for name <- Remote.procedures(),
            {:ok, procedure} = Remote.fetch(name),
            {suffix, arity} <- [
              {"_proc", 0},
              {"_req", if(procedure.args?, do: 1, else: 0)},
              {"_resp", 1}
            ],
            not function_exported?(Remote, :"#{name}#{suffix}", arity),
            do: {name, suffix, arity}

      assert missing == []
    end

    test "takes no argument where a procedure declares none" do
      without_args =
        Enum.filter(Remote.procedures(), &match?({:ok, %{args?: false}}, Remote.fetch(&1)))

      assert length(without_args) == 83

      for name <- without_args do
        refute function_exported?(Remote, :"#{name}_req", 1)
        assert function_exported?(Remote, :"#{name}_req", 0)
      end
    end

    test "encodes a request and decodes a response for every procedure" do
      broken =
        for name <- Remote.procedures(),
            {:ok, procedure} = Remote.fetch(name),
            result = round_trip(name, procedure),
            result != :ok,
            do: {name, result}

      assert broken == []
    end
  end

  # Exercises both generated functions against empty input. A procedure with
  # arguments rejects an empty map, which still proves the type is wired up.
  defp round_trip(name, procedure) do
    arguments = if procedure.args?, do: [%{}], else: []

    request =
      case apply(Remote, :"#{name}_req", arguments) do
        {:ok, _iodata} -> :ok
        {:error, {_index, :missing_component}} -> :ok
        other -> {:req, other}
      end

    response =
      case apply(Remote, :"#{name}_resp", [<<>>]) do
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
