defmodule ExVirt.RPC.MessageTest do
  use ExUnit.Case, async: true

  alias ExVirt.RPC.Message

  # The CONNECT_OPEN call of `ExVirt.WireTest`, which a running libvirtd answers
  # with status 0. Length prefix, 24 byte header, then the payload.
  @connect_open Base.decode16!(
                  "00000038" <>
                    "200080860000000100000001000000000000000100000000" <>
                    "000000010000000F746573743A2F2F2F64656661756C740000000000"
                )

  @connect_open_payload Base.decode16!("000000010000000F746573743A2F2F2F64656661756C740000000000")

  # The reply to it: a bare header, no payload.
  @connect_open_reply Base.decode16!(
                        "0000001C" <> "200080860000000100000001000000010000000100000000"
                      )

  describe "encode/1" do
    test "builds the packet libvirtd accepts" do
      message = %Message{
        proc: 1,
        type: :VIR_NET_CALL,
        serial: 1,
        status: :VIR_NET_OK,
        payload: @connect_open_payload
      }

      assert {:ok, iodata} = Message.encode(message)
      assert IO.iodata_to_binary(iodata) == @connect_open
    end

    test "counts the length field in the length" do
      assert {:ok, iodata} = Message.encode(%Message{proc: 2, type: :VIR_NET_CALL, serial: 7})
      binary = IO.iodata_to_binary(iodata)

      assert <<length::32, _rest::binary>> = binary
      assert length == byte_size(binary)
      assert length == 28
    end

    test "rejects a payload beyond the protocol maximum" do
      message = %Message{proc: 1, type: :VIR_NET_CALL, serial: 1, payload: <<0>>}

      assert {:error, {:payload_too_large, _size}} =
               Message.encode(%{message | payload: :binary.copy(<<0>>, 33_554_409)})
    end
  end

  describe "decode/1" do
    test "reads a reply and returns what follows it" do
      assert {:ok, message, "rest"} = Message.decode(@connect_open_reply <> "rest")

      assert %Message{
               prog: 0x20008086,
               vers: 1,
               proc: 1,
               type: :VIR_NET_REPLY,
               serial: 1,
               status: :VIR_NET_OK,
               payload: <<>>
             } = message
    end

    test "keeps the payload as a binary, since its type needs the header first" do
      assert {:ok, message, <<>>} = Message.decode(@connect_open)
      assert message.payload == @connect_open_payload
    end

    test "asks for more bytes when the length field is incomplete" do
      assert {:more, 2} = Message.decode(<<0, 0>>)
      assert {:more, 4} = Message.decode(<<>>)
    end

    test "asks for the bytes a packet still needs" do
      short = binary_part(@connect_open, 0, 40)

      assert {:more, 16} = Message.decode(short)
    end

    test "rejects a length beyond the protocol maximum" do
      assert {:error, {:length_too_large, 33_554_433}} =
               Message.decode(<<33_554_433::32, 0::unit(8)-size(24)>>)
    end

    test "rejects a length too small to hold a header" do
      assert {:error, {:length_too_small, 8}} = Message.decode(<<8::32, 0, 0, 0, 0>>)
    end
  end

  test "round-trips a message through encode and decode" do
    message = %Message{
      proc: 23,
      type: :VIR_NET_REPLY,
      serial: 99,
      status: :VIR_NET_ERROR,
      payload: <<1, 2, 3, 4>>
    }

    assert {:ok, iodata} = Message.encode(message)
    assert {:ok, ^message, <<>>} = Message.decode(IO.iodata_to_binary(iodata))
  end
end
