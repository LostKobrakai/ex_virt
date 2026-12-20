# NervesQemu

A Nerves firmware that boots under QEMU through ExVirt, and that a host drives
with Erlang's `:peer`. The test suite is the point of the project: it starts
guests through libvirt, waits for each one to answer, and runs code inside
them.

The domain XML picks its accelerator and its emulator at run time: `hvf` on an
Apple silicon Mac, `kvm` on an aarch64 Linux host, and plain emulation
anywhere else, with the binary coming from `PATH`. The guest is aarch64, so a
host of another architecture has nothing to accelerate it with and runs it
slowly rather than not at all.

The `vmnet` test is the exception. It rests on an Apple framework, so it only
runs on macOS.

## Running it

```sh
mix test
```

`test/test_helper.exs` does the setup. It builds the firmware in a subprocess
with `MIX_TARGET=qemu_aarch64 MIX_ENV=peer`, starts a throwaway `libvirtd`
under `tmp/libvirtd`, and stops it again after the suite. Each test writes the
firmware to a disk image of its own with `fwup`, so guests share nothing.

Needed on the host: `qemu`, `libvirt`, `fwup`, and `socket_vmnet` for the test
that uses a real network. The `vmnet` test also needs the application that runs
the suite to hold **Local Network** access under System Settings, since macOS
otherwise refuses a connection from the host to a guest with `EHOSTUNREACH`.

## `MIX_ENV=peer`

A guest that a host drives over `:peer` has no shell on its console, because
the console is the control channel. That difference is one environment rather
than a second release, and it reaches four places:

| Where | What it does |
| --- | --- |
| `config/target.exs` | points erlinit at `peer_bridge` instead of `nbtty` |
| `rel/vm.args.eex` | gives the BEAM `-user peer` in place of the Elixir shell |
| `mix.exs` | adds the release step that installs the `peer_bridge` binary |
| `mix.exs` | `:ex_virt` is a dependency of `:peer` as well as `:dev` and `:test` |

Each part is useless without the others: erlinit alone leaves a guest that
boots and never answers, `-user peer` alone leaves one with no control channel.
Tying them to the environment is what keeps them together.

It also gives the two firmwares build directories of their own,
`_build/qemu_aarch64_peer` and `_build/qemu_aarch64_dev`, so building one does
not overwrite the other's `erlinit.config`.

The default environment is untouched. `MIX_TARGET=qemu_aarch64 mix firmware`
still produces a firmware with `nbtty` and an interactive console.

### Why the environment rather than the release

Nerves writes `erlinit.config` from `post_extract`, which runs during
`loadpaths` — long before any release step, so a release cannot ask for it.
`RELEASE_NAME` is no help either, being set when a release boots rather than
while one is built.

## One BEAM in the guest

erlinit's `--alternate-exec` runs another program to start Erlang and appends
the `erlexec` arguments to it. `peer_bridge` becomes that program and starts
the BEAM itself, so the guest runs a single BEAM rather than one for the
firmware and another for the peer.

`ExVirt.Nerves.start_peer/2` attaches from the host, pointing the host's own
`peer_bridge` at the console pty libvirt allocated for the domain. The pty is
only in the live XML, so the test reads it back after creating the domain.

## Networking

`domain_xml/3` takes the backend by name, and each one answers whether libvirt
has an element for it:

- **`:user`** is QEMU's own stack, as native `<interface type='user'>`. A guest
  on it reaches the internet and nothing else.
- **`:socket_vmnet`** reaches a real routable network. A daemon running as root
  holds the vmnet interface and hands frames to unprivileged QEMU over a unix
  socket, so macOS bootpd serves DHCP, guests reach each other, and the host
  can address a guest back. libvirt has no element for a unix socket netdev, so
  this one is QEMU arguments.

Start the daemon once with `sudo brew services start socket_vmnet`.

Every guest takes a MAC from `ExVirt.Nerves.MAC`, which hands them out in
order. On the vmnet segment the addresses are machine wide, and DHCP keys on
them, so two guests sharing one would collide.

## Why the disk is a QEMU argument

The Nerves system boots through `little_loader.elf`, which reads the U-Boot
environment, picks the active slot, and loads the kernel from the disk. It only
probes the first virtio-mmio slot, and QEMU presents that transport as legacy
unless told otherwise.

libvirt can place a disk on virtio-mmio, but `<address type='virtio-mmio'/>`
accepts no attributes, so it cannot pin the slot, and it has no XML at all for
a QEMU global. Both are required, so the disk stays in `<qemu:commandline>`
beside `-global virtio-mmio.force-legacy=false`.

Booting the kernel directly instead would remove all of it, at the cost of the
slot selection and the failback that `little_loader` performs.

## Learn more

  * Nerves: https://nerves.hexdocs.pm/getting-started.html
  * PeerBridge: https://github.com/fhunleth/peer_bridge
  * socket_vmnet: https://github.com/lima-vm/socket_vmnet
