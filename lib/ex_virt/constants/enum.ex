defmodule ExVirt.Constants.Enum do
  @moduledoc """
  One enumeration of libvirt's public headers.

  `ExVirt.Constants` generates an implementation per enumeration. The members
  carry the names libvirt gives them with the prefix the enumeration already
  says removed, so `VIR_DOMAIN_XML_INACTIVE` of `virDomainXMLFlags` reaches
  `ExVirt.Constants.DomainXMLFlags` as `:inactive`.

  An enumeration libvirt names `...Flags` holds a bitmask, and those
  implementations carry `c:bitmask/1` as well. The rest hold one value at a
  time, where a bitmask would mean nothing.
  """

  @doc """
  Every member, in the order the header declares them.
  """
  @callback members() :: [atom()]

  @doc """
  The number behind one member.
  """
  @callback value(member :: atom()) :: integer()

  @doc """
  The member behind one number.

  Raises where no member carries it, which for a bitmask is any combination of
  more than one.
  """
  @callback member(value :: integer()) :: atom()

  @doc """
  Several members as one bitmask.

  Only an enumeration of flags has this.
  """
  @callback bitmask(members :: [atom()]) :: integer()

  @doc """
  The members a bitmask holds, as the reverse of `c:bitmask/1`.

  A member valued zero names the absence of flags rather than one, so it never
  comes back: an empty bitmask gives an empty list. A bit no member claims
  raises, since reading a field through the wrong enumeration is the way that
  happens.

  Two members may hold the same bit, where libvirt reads one field two ways.
  Both come back, because nothing in the value says which was meant.

  Only an enumeration of flags has this. Nothing calls it on a reply. The
  protocol declares a field holding flags as a plain integer and says nothing
  about which enumeration it belongs to, so a caller decodes one themselves.
  """
  @callback members(bitmask :: integer()) :: [atom()]

  @optional_callbacks bitmask: 1, members: 1
end
