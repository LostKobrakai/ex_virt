defmodule ExVirt.RPC.Event do
  @moduledoc """
  One message a daemon sends of its own accord.

  `ExVirt.RPC.Remote` generates an implementation per event of
  `REMOTE_PROGRAM`. An event is not a procedure and is never called: it
  declares no arguments and no return value, and no client ever sends one. It
  only arrives, as a `VIR_NET_MESSAGE` packet, once a caller has registered
  for it.

  libvirt still gives each a number from the same enumeration the procedures
  use, which is how a connection tells one event from another. Nothing else
  about a procedure applies, so these carry their own two functions rather
  than `ExVirt.RPC.Procedure`'s three.

  `ExVirt.RPC.Remote.decode_event/2` resolves a number to its module and
  decodes in one step, which is what `ExVirt.RPC.Connection` uses. Reach for
  the module itself when the event is already known.
  """

  @doc """
  The number the header carries for this event.
  """
  @callback proc() :: non_neg_integer()

  @doc """
  Decodes the payload of this event.

  Returns whatever the payload left over, which a caller checks is empty.
  """
  @callback decode(payload :: binary()) :: {:ok, map(), binary()} | {:error, binary()}
end
