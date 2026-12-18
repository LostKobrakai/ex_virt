defmodule ExVirt.RPC.Description do
  @moduledoc """
  The data descriptions libvirt's RPC protocol is written in.

  Each one is read at compile time and carried as a literal, so nothing parses
  at run time.

  `remote_protocol.x` and `virnetprotocol.x` both read constants they do not
  define. Those come from libvirt's public headers, which are not data
  descriptions, and three of them are C expressions rather than literals. They
  are written out here and prepended to every description.
  """

  alias ExVirt.RPC.ProcedureAnnotations
  alias ExVirt.XDR.DataDescription

  @priv Path.expand("../../../priv/rpc", __DIR__)

  # include/libvirt/libvirt-host.h and include/libvirt/libvirt-common.h.in
  @consts [
    {:const, :VIR_UUID_BUFLEN, 16},
    {:const, :VIR_SECURITY_LABEL_BUFLEN, 4097},
    {:const, :VIR_SECURITY_MODEL_BUFLEN, 257},
    {:const, :VIR_SECURITY_DOI_BUFLEN, 257},
    {:const, :VIR_TYPED_PARAM_INT, 1},
    {:const, :VIR_TYPED_PARAM_UINT, 2},
    {:const, :VIR_TYPED_PARAM_LLONG, 3},
    {:const, :VIR_TYPED_PARAM_ULLONG, 4},
    {:const, :VIR_TYPED_PARAM_DOUBLE, 5},
    {:const, :VIR_TYPED_PARAM_BOOLEAN, 6},
    {:const, :VIR_TYPED_PARAM_STRING, 7}
  ]

  for file <- ~w(remote_protocol.x virnetprotocol.x virkeepaliveprotocol.x) do
    @external_resource Path.join(@priv, file)
  end

  read = fn file ->
    case DataDescription.parse_file(Path.join(@priv, file)) do
      {:ok, definitions} -> definitions
      {:error, reason} -> raise "cannot read #{file}: #{inspect(reason)}"
    end
  end

  @remote @consts ++ read.("remote_protocol.x")
  @net @consts ++ read.("virnetprotocol.x")
  @keepalive @consts ++ read.("virkeepaliveprotocol.x")

  @remote_annotations (case ProcedureAnnotations.parse_file(Path.join(@priv, "remote_protocol.x")) do
                         {:ok, annotations} -> annotations
                         {:error, reason} -> raise "cannot read annotations: #{inspect(reason)}"
                       end)

  @doc """
  The constants the descriptions read without defining.
  """
  @spec consts() :: [tuple()]
  def consts, do: @consts

  @doc """
  `remote_protocol.x`, which defines `REMOTE_PROGRAM` and its procedures.
  """
  @spec remote() :: [tuple()]
  def remote, do: @remote

  @doc """
  `virnetprotocol.x`, which defines the message framing every program shares.
  """
  @spec net() :: [tuple()]
  def net, do: @net

  @doc """
  `virkeepaliveprotocol.x`, which defines `KEEPALIVE_PROGRAM`.
  """
  @spec keepalive() :: [tuple()]
  def keepalive, do: @keepalive

  @doc """
  The annotations libvirt writes above each entry of `enum remote_procedure`,
  keyed by the entry they precede.
  """
  @spec remote_annotations() :: %{atom() => keyword()}
  def remote_annotations, do: @remote_annotations
end
