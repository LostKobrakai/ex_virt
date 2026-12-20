defmodule ExVirt.RPC.Procedure do
  @moduledoc """
  One procedure of a program, as the three functions a connection calls.

  `ExVirt.RPC.Remote` generates an implementation per procedure of
  `REMOTE_PROGRAM`. Every one answers the same three questions, so
  `ExVirt.RPC.Connection.call/4` takes the module and needs to know nothing
  else about it.

  The callbacks cover the payload alone. `ExVirt.RPC.Message` wraps one in a
  packet, because the header needs a serial number that only a connection
  hands out.

  An implementation narrows these. `proc/0` returns the one number its
  procedure carries rather than any integer, and `req/1` and `resp/1` name the
  map each payload holds, so a caller reads the shape off the module rather
  than from here.
  """

  alias ExVirt.XDR.Encoding

  @doc """
  The number the header carries for this procedure.
  """
  @callback proc() :: non_neg_integer()

  @doc """
  Encodes an argument map into a request payload.

  A procedure that declares no arguments takes the empty map and returns an
  empty payload, which keeps the call the same shape everywhere.
  """
  @callback req(args :: map()) :: {:ok, iodata()} | {:error, Encoding.error()}

  @doc """
  Decodes a reply payload into a map.

  Returns whatever the payload left over, which a caller checks is empty. A
  procedure that declares no return value hands the payload back beside `nil`.

  This covers a reply the daemon marks `VIR_NET_OK`. An error reply carries a
  `virNetMessageError` whatever the procedure, and `ExVirt.RPC.Error` reads it.
  """
  @callback resp(payload :: binary()) ::
              {:ok, map() | nil, binary()} | {:error, binary()}

end
