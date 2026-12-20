# Public headers

Copies of libvirt's public headers, taken from tag **v12.8.0**, the same tag
`../rpc` is pinned to.

`ExVirt.Constants` reads the enumerations out of them while it compiles.
`remote_protocol.x` declares every `flags` field as a plain `unsigned int` and
says nothing about the values it takes, so the meaning lives here instead.

Only the enumerations are read. The `#define`s are not, and neither is
anything else C puts in a header.

## License

These files come from libvirt, not from ExVirt. libvirt licenses them under
the GNU Lesser General Public License, version 2.1 or any later version, and
each one states the terms in its own header. `../rpc/COPYING.LESSER` is the
copy of that license, and covers these files too.

## Moving to another release

Copy the headers from that tag, together with the protocol files in `../rpc`:

```sh
tag=v12.8.0
for f in libvirt-common.h.in libvirt-domain.h libvirt-domain-checkpoint.h \
         libvirt-domain-snapshot.h libvirt-host.h libvirt-interface.h \
         libvirt-network.h libvirt-nodedev.h libvirt-nwfilter.h \
         libvirt-secret.h libvirt-storage.h libvirt-stream.h virterror.h; do
  curl -fL "https://raw.githubusercontent.com/libvirt/libvirt/$tag/include/libvirt/$f" \
    -o "priv/include/$f"
done
```

`libvirt-common.h.in` is the template libvirt generates `libvirt-common.h`
from during its build. The enumerations in it are already written out, so the
template is enough.

A member written in a form the parser does not cover fails the build rather
than being dropped, so a header that changes shape is noticed.
