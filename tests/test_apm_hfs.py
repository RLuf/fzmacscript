import os
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "lib"))
from apm_hfs import find_hfs  # noqa: E402

BS = 2048


def apm_entry(count, start, blocks, name, typ):
    e = bytearray(BS)
    e[0:2] = b"PM"
    struct.pack_into(">III", e, 4, count, start, blocks)
    e[16:16 + len(name)] = name
    e[48:48 + len(typ)] = typ
    return bytes(e)


def build_retail_like(path):
    """Imita o DVD retail: mapa APM + driver + Apple_HFS + Apple_Free."""
    parts = [
        (1, 3, b"Apple", b"Apple_partition_map"),
        (4, 2, b"Macintosh", b"Apple_Driver_ATAPI"),
        (6, 10, b"Mac_OS_X", b"Apple_HFS"),
        (16, 1, b"", b"Apple_Free"),
    ]
    with open(path, "wb") as f:
        f.write(b"ER" + struct.pack(">HI", BS, 17) + bytes(BS - 8))
        for start, blocks, name, typ in parts:
            f.write(apm_entry(len(parts), start, blocks, name, typ))
        f.write(bytes(BS * (17 - 1 - len(parts))))
        # assinatura HFS+ no início da partição (offset 1024 dentro dela)
        f.seek(6 * BS + 1024)
        f.write(b"H+")


class FindHfsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def path(self, name):
        return os.path.join(self.tmp.name, name)

    def test_retail_dvd_apm(self):
        p = self.path("dvd.iso")
        build_retail_like(p)
        self.assertEqual(find_hfs(p), (6 * BS, 10 * BS, "Mac_OS_X"))

    def test_raw_hfs_volume(self):
        p = self.path("raw.img")
        with open(p, "wb") as f:
            f.write(bytes(1024) + b"H+" + bytes(4096))
        self.assertEqual(find_hfs(p), (0, os.path.getsize(p), "HFS_cru"))

    def test_hfsx_volume(self):
        p = self.path("hfsx.img")
        with open(p, "wb") as f:
            f.write(bytes(1024) + b"HX" + bytes(4096))
        self.assertEqual(find_hfs(p)[2], "HFS_cru")

    def test_udif_dmg(self):
        p = self.path("x.dmg")
        with open(p, "wb") as f:
            f.write(bytes(8192) + b"koly" + bytes(508))
        self.assertEqual(find_hfs(p), ("DMG", 0, 0))

    def test_unknown(self):
        p = self.path("lixo.bin")
        with open(p, "wb") as f:
            f.write(os.urandom(16) + bytes(8192))
        self.assertEqual(find_hfs(p)[0], "NADA")


if __name__ == "__main__":
    unittest.main()
