#!/usr/bin/env python3
"""Localiza o volume HFS+ do instalador dentro de uma imagem de Mac OS X.

Suporta:
- DVD retail com Apple Partition Map (APM, assinatura "ER" no bloco 0);
- imagem que já é um volume HFS+/HFSX cru ("H+"/"HX" no offset 1024).

Imprime "<offset_bytes> <tamanho_bytes> <nome>" ou, em erro,
"DMG 0 0" (imagem UDIF .dmg) / "NADA 0 0".
"""
import os
import struct
import sys

MAX_ENTRIES = 64


def find_hfs(path):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        if size >= 512:
            f.seek(size - 512)
            if f.read(4) == b"koly":
                return ("DMG", 0, 0)
        f.seek(0)
        hdr = f.read(8)
        if hdr[:2] == b"ER":
            bs = struct.unpack(">H", hdr[2:4])[0]
            i, n, best = 1, 1, None
            while i <= n and i < MAX_ENTRIES:
                f.seek(i * bs)
                d = f.read(512)
                if d[:2] != b"PM":
                    break
                n = struct.unpack(">I", d[4:8])[0]
                start, cnt = struct.unpack(">II", d[8:16])
                name = d[16:48].split(b"\0")[0].decode(errors="replace") or "-"
                typ = d[48:80].split(b"\0")[0]
                if typ == b"Apple_HFS" and (best is None or cnt * bs > best[1]):
                    best = (start * bs, cnt * bs, name.replace(" ", "_"))
                i += 1
            if best:
                return best
        f.seek(1024)
        if f.read(2) in (b"H+", b"HX"):
            return (0, size, "HFS_cru")
    return ("NADA", 0, 0)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("uso: apm_hfs.py <imagem>")
    print(*find_hfs(sys.argv[1]))
