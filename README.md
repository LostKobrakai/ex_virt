# ExVirt

A libvirt client for Elixir that speaks the daemon's own RPC protocol over its
unix socket.

## Status

Early, and not published on Hex.

The protocol layer is in place: every procedure libvirt declares is generated,
framing and error replies are handled, and a connection survives concurrent
calls and keepalives. The layer above it is thin. A caller names procedures as
atoms, passes argument maps, and writes domain XML by hand. Events and streams
arrive and are discarded rather than delivered.

## How it works

libvirt describes its wire protocol in XDR (RFC 4506), in files that ship with
its source. ExVirt keeps copies of three of them under `priv/rpc`, pinned to
libvirt v12.8.0, and reads them while it compiles.

Every procedure becomes a module of its own under `ExVirt.RPC.Remote`, each
implementing `ExVirt.RPC.Procedure`.

Moving to another libvirt release means copying three files. `priv/rpc/README.md`
has the command and lists the constants libvirt defines outside them.

## Usage

```elixir
{:ok, connection} =
  ExVirt.RPC.Connection.start_link(
    socket: "/var/run/libvirt/libvirt-sock",
    uri: "test:///default"
  )

alias ExVirt.Constants.DomainXMLFlags
alias ExVirt.RPC.Remote

{:ok, %{domains: domains}} =
  ExVirt.RPC.Connection.call(connection, Remote.Connect.ListAllDomains, %{
    need_results: 10,
    flags: 0
  })

{:ok, %{xml: xml}} =
  ExVirt.RPC.Connection.call(connection, Remote.Domain.GetXmlDesc, %{
    dom: hd(domains),
    flags: DomainXMLFlags.bitmask([:inactive])
  })
```

Every `flags` field is a libvirt bitmask, and which one depends on the
procedure. `ExVirt.Constants` holds them, one module per enumeration, so the
number comes from a name rather than from libvirt's documentation.

A connection is one `gen_statem` owning one socket. The daemon answers several
calls at once and finishes them in whatever order it likes, so a reply reaches
its caller by the serial number in its header. Keepalive is negotiated with the
daemon and runs on its own timer.

An error reply comes back as `{:error, %ExVirt.RPC.Error{}}`, carrying the
message libvirt sent.

## Testing against a daemon of your own

`ExVirt.Daemon` starts a `libvirtd` that shares nothing with the one on the
machine. Everything it writes stays under a directory you name, and `stop/2`
removes it.

```elixir
daemon = ExVirt.Daemon.start!(Path.expand("tmp/libvirtd"))

{:ok, connection} =
  ExVirt.RPC.Connection.start_link(socket: daemon.socket, uri: "test:///default")

ExVirt.Daemon.stop(daemon)
```

It runs the monolithic `libvirtd` rather than a per-driver daemon, because only
`libvirtd` serves `test:///`. The daemon reaches its directory through a short
symlink under `/tmp`, since a unix socket path holds 103 bytes and libvirt
neither says how much of that it needs nor promises the amount will hold.

## Example

`example/nerves_qemu` boots real [Nerves](https://nerves-project.org) guests
under QEMU through ExVirt, then drives them from the host with Erlang's
`:peer`. The guest runs a single BEAM: erlinit starts
[peer_bridge](https://github.com/fhunleth/peer_bridge) instead of a shell, and
the console tty becomes the control channel.

It covers two network backends. QEMU's own stack leaves a guest alone with the
internet. `socket_vmnet` puts guests on a real routable network where they
reach each other, take DHCP from macOS bootpd, and answer the host.

## Installation

```elixir
def deps do
  [
    {:ex_virt, github: "LostKobrakai/ex_virt"}
  ]
end
```
