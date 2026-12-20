defmodule ExVirt.RPC.Message do
  @moduledoc """
  Frames one packet of libvirt's RPC protocol.

  A packet holds a length, a header and a payload. The length counts itself,
  which is why `:gen_tcp`'s own `{:packet, 4}` framing does not fit.

  `payload` stays a binary. Its type follows from the header rather than from
  the bytes: `prog` says which program the packet belongs to, `status` says
  whether a reply carries a return value or an error, and `proc` says which
  return value. A reader therefore frames first and decodes the payload later.

  The header itself is a data description, so `ExVirt.XDR.Resolver` builds its
  encoding and `type` and `status` take the identifiers of their enumerations
  rather than numbers.
  """

  alias ExVirt.RPC.Description
  alias ExVirt.XDR.Encoding
  alias ExVirt.XDR.Resolver

  @header_type (case Resolver.resolve(Description.net(), :virNetMessageHeader) do
                  {:ok, type} -> type
                  {:error, reason} -> raise "cannot resolve the header: #{inspect(reason)}"
                end)

  @header_fields [:prog, :vers, :proc, :type, :serial, :status]

  net_consts =
    Map.new(for {:const, name, value} <- Description.net(), is_integer(value), do: {name, value})

  @length_bytes Map.fetch!(net_consts, :VIR_NET_MESSAGE_LEN_MAX)
  @header_bytes Map.fetch!(net_consts, :VIR_NET_MESSAGE_HEADER_MAX)
  @message_max Map.fetch!(net_consts, :VIR_NET_MESSAGE_MAX)
  @payload_max Map.fetch!(net_consts, :VIR_NET_MESSAGE_PAYLOAD_MAX)

  @remote_program 0x20008086
  @protocol_version 1

  defstruct prog: @remote_program,
            vers: @protocol_version,
            proc: nil,
            type: nil,
            serial: nil,
            status: :VIR_NET_OK,
            payload: <<>>

  @type t :: %__MODULE__{
          prog: non_neg_integer(),
          vers: non_neg_integer(),
          proc: integer(),
          type: atom(),
          serial: non_neg_integer(),
          status: atom(),
          payload: binary()
        }

  @doc """
  The program `REMOTE_PROGRAM` gives the procedures of `remote_protocol.x`.
  """
  @spec remote_program() :: non_neg_integer()
  def remote_program, do: @remote_program

  @doc """
  The most bytes one message's payload holds.

  A caller with more than this to send cuts it into several messages, which
  is what a stream does.
  """
  @spec payload_max() :: pos_integer()
  def payload_max, do: @payload_max

  @doc """
  Encodes a message, length field and all.
  """
  @spec encode(t()) :: {:ok, iodata()} | {:error, term()}
  def encode(%__MODULE__{payload: payload}) when byte_size(payload) > @payload_max do
    {:error, {:payload_too_large, byte_size(payload)}}
  end

  def encode(%__MODULE__{} = message) do
    with {:ok, header} <- Encoding.encode(@header_type, Map.take(message, @header_fields)) do
      length = @length_bytes + @header_bytes + byte_size(message.payload)
      {:ok, [<<length::32>>, header, message.payload]}
    end
  end

  @doc """
  Reads the first message of a binary.

  Returns the message and whatever follows it, or `{:more, bytes}` when the
  binary stops short of a whole packet. The count is what the packet still
  needs, which stays a lower bound until the length field itself arrives.
  """
  @spec decode(binary()) ::
          {:ok, t(), binary()} | {:more, pos_integer()} | {:error, term()}
  def decode(binary) when byte_size(binary) < @length_bytes do
    {:more, @length_bytes - byte_size(binary)}
  end

  def decode(<<length::32, _rest::binary>>) when length > @message_max do
    {:error, {:length_too_large, length}}
  end

  def decode(<<length::32, _rest::binary>>) when length < @length_bytes + @header_bytes do
    {:error, {:length_too_small, length}}
  end

  def decode(<<length::32, rest::binary>>) do
    body_bytes = length - @length_bytes

    case rest do
      <<body::binary-size(^body_bytes), remaining::binary>> ->
        with {:ok, header, payload} <- Encoding.decode(@header_type, body) do
          {:ok, struct(__MODULE__, Map.put(header, :payload, payload)), remaining}
        end

      _short ->
        {:more, body_bytes - byte_size(rest)}
    end
  end
end
