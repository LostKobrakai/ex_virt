defmodule ExVirt.WireTest do
  @moduledoc """
  Pins the RPC framing against a live daemon using hand-built bytes.

  These assertions deliberately bypass every abstraction in the library, so a
  failure here means the wire format itself is wrong rather than the encoder.
  """

  use ExUnit.Case, async: true

  # src/remote/remote_protocol.x
  @remote_program 0x20008086
  @remote_protocol_version 1
  @proc_connect_open 1
  @proc_connect_get_lib_version 157

  # src/rpc/virnetprotocol.x
  @call 0
  @reply 1
  @ok 0

  setup do
    daemon = Application.fetch_env!(:ex_virt, :test_daemon)

    {:ok, socket} =
      :gen_tcp.connect({:local, daemon.socket}, 0, [:binary, active: false, packet: :raw])

    on_exit(fn -> :gen_tcp.close(socket) end)
    %{socket: socket}
  end

  test "the daemon replies to a hand-built CONNECT_OPEN", %{socket: socket} do
    # remote_connect_open_args: remote_string name, unsigned int flags.
    # remote_string is an optional pointer, so the string is preceded by a
    # presence flag. remote_nonnull_string has no such flag.
    name = "test:///default"
    padding = rem(4 - rem(byte_size(name), 4), 4)
    args = <<1::32, byte_size(name)::32, name::binary, 0::size(padding)-unit(8), 0::32>>

    :ok = :gen_tcp.send(socket, packet(@proc_connect_open, 1, args))

    assert {:ok, reply} = :gen_tcp.recv(socket, 0, 5_000)
    assert {header, ""} = unpacket(reply)
    assert header.proc == @proc_connect_open
    assert header.type == @reply
    assert header.status == @ok
    assert header.serial == 1
  end

  test "a reply carries the serial of its call", %{socket: socket} do
    name = "test:///default"
    padding = rem(4 - rem(byte_size(name), 4), 4)
    args = <<1::32, byte_size(name)::32, name::binary, 0::size(padding)-unit(8), 0::32>>
    :ok = :gen_tcp.send(socket, packet(@proc_connect_open, 1, args))
    assert {:ok, _opened} = :gen_tcp.recv(socket, 0, 5_000)

    :ok = :gen_tcp.send(socket, packet(@proc_connect_get_lib_version, 2, <<>>))

    assert {:ok, reply} = :gen_tcp.recv(socket, 0, 5_000)
    # remote_connect_get_lib_version_ret: unsigned hyper lib_ver
    assert {header, <<lib_version::64>>} = unpacket(reply)
    assert header.serial == 2
    assert header.status == @ok
    assert lib_version > 1_000_000
  end

  defp packet(proc, serial, args) do
    body =
      <<@remote_program::32, @remote_protocol_version::32, proc::32, @call::32, serial::32,
        @ok::32>> <> args

    # The length field counts itself, which is why ExVirt cannot use
    # :gen_tcp's own {:packet, 4} framing.
    <<byte_size(body) + 4::32>> <> body
  end

  defp unpacket(<<length::32, rest::binary>>) do
    assert byte_size(rest) == length - 4

    <<prog::32, vers::32, proc::32, type::32, serial::32, status::32, payload::binary>> = rest

    {%{prog: prog, vers: vers, proc: proc, type: type, serial: serial, status: status}, payload}
  end
end
