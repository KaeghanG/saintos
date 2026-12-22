#!/usr/bin/env python3
"""Pack the SaintOS boot splash into an extra initrd (an uncompressed newc cpio archive).

    make-splash-initrd.py ROOTFS OUTPUT

aerynOS's kernel package ships a prebuilt initrd with Plymouth and its stock themes. blsforme (moss boot
sync) adds every /usr/lib/kernel/initrd.d/*.initrd to the boot entry, sorted by name with the kernel's
own initrds, and the kernel unpacks them in order, so this archive (named 60-*, after 50-default)
lays plymouthd.conf and the saintos theme over the stock ones. Only data files: the theme uses the
two-step engine that the stock initrd already has.
"""
import os
import pathlib
import sys

MTIME = 1767225600  # 2026-01-01, fixed so the archive is reproducible


def entry(out, ino, name, mode, data=b""):
    name_b = name.encode() + b"\0"
    fields = (ino, mode, 0, 0, 2 if mode & 0o040000 else 1, MTIME, len(data), 0, 0, 0, 0, len(name_b), 0)
    out += b"070701" + b"".join(b"%08X" % f for f in fields) + name_b
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(out) % 4)


def main():
    rootfs, output = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    theme = pathlib.Path("usr/share/plymouth/themes/saintos")
    files = [pathlib.Path("etc/plymouth/plymouthd.conf")]
    files += sorted(p.relative_to(rootfs) for p in (rootfs / theme).iterdir() if p.is_file())
    for f in files:
        if not (rootfs / f).is_file():
            sys.exit(f"make-splash-initrd: missing {rootfs / f}")
    if not (rootfs / theme / "saintos.plymouth").is_file():
        sys.exit("make-splash-initrd: the theme has no saintos.plymouth")

    dirs = sorted({p.as_posix() for f in files for p in f.parents if p.as_posix() != "."},
                  key=lambda d: (d.count("/"), d))
    out, ino = bytearray(), 1
    for d in dirs:
        entry(out, ino, d, 0o040755)
        ino += 1
    for f in files:
        entry(out, ino, f.as_posix(), 0o100644, (rootfs / f).read_bytes())
        ino += 1
    entry(out, 0, "TRAILER!!!", 0)
    out += b"\0" * (-len(out) % 512)

    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(out)
    os.chmod(output, 0o644)
    print(f"make-splash-initrd: {len(files)} files, {len(out) // 1024} KiB -> {output}")


if __name__ == "__main__":
    main()
