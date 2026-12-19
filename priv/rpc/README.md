# Protocol definitions

Copies of libvirt's XDR data descriptions, taken from tag **v12.8.0**.

| File | Source in libvirt | Carries |
| --- | --- | --- |
| `virnetprotocol.x` | `src/rpc/virnetprotocol.x` | Message framing and `virNetMessageError` |
| `remote_protocol.x` | `src/remote/remote_protocol.x` | `REMOTE_PROGRAM`, its 456 procedures |
| `virkeepaliveprotocol.x` | `src/rpc/virkeepaliveprotocol.x` | `KEEPALIVE_PROGRAM` |

## License

These three files come from libvirt, not from ExVirt. libvirt licenses them
under the GNU Lesser General Public License, version 2.1 or any later version,
and `COPYING.LESSER` here is the copy that satisfies the notice each file
carries. `remote_protocol.x` is copyright Red Hat and Daniel P. Berrange,
`virnetprotocol.x` copyright Red Hat. Both state the terms in their own header.

`virkeepaliveprotocol.x` carries no header. The copy here is byte-identical to
the upstream file, which has none either, so the project's license covers it
rather than a notice of its own.

## Moving to another release

Copy the three files from that tag:

```sh
tag=v12.8.0
for f in src/remote/remote_protocol.x src/rpc/virnetprotocol.x src/rpc/virkeepaliveprotocol.x; do
  curl -fL "https://raw.githubusercontent.com/libvirt/libvirt/$tag/$f" -o "priv/rpc/$(basename "$f")"
done
curl -fL "https://raw.githubusercontent.com/libvirt/libvirt/$tag/COPYING.LESSER" -o priv/rpc/COPYING.LESSER
```

The protocol only ever gains messages, so a newer file stays compatible with an
older daemon. A daemon answers a procedure it does not implement with an error.

## Constants from outside these files

`remote_protocol.x` reads eleven constants it does not define. They live in
libvirt's public headers, which these files do not cover:

- `VIR_UUID_BUFLEN`, and `VIR_SECURITY_LABEL_BUFLEN`,
  `VIR_SECURITY_MODEL_BUFLEN`, `VIR_SECURITY_DOI_BUFLEN`, from
  `include/libvirt/libvirt-host.h`
- `VIR_TYPED_PARAM_INT` through `VIR_TYPED_PARAM_STRING`, from
  `include/libvirt/libvirt-common.h.in`

Copying those headers does not help. `libvirt-common.h` is generated from a
template during libvirt's build, and the three `BUFLEN` values are C
expressions such as `(4096 + 1)` rather than literals. The values are written
out in `ExVirt.XDR.ResolverTest` instead.
