import os
import plistlib
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(__file__)
sys.path.insert(0, os.path.join(HERE, "..", "lib"))
import oc_legacy_patch as ocp  # noqa: E402

ORIGINAL = os.path.join(HERE, "..", "opencore", "config.plist.original-v21")
COMMITTED = os.path.join(HERE, "..", "opencore", "config.plist")


def load(path):
    with open(path, "rb") as f:
        return plistlib.load(f)


def patched(**kw):
    tmp = tempfile.mkdtemp()
    try:
        p = os.path.join(tmp, "config.plist")
        shutil.copy(ORIGINAL, p)
        ocp.patch(p, **kw)
        return load(p)
    finally:
        shutil.rmtree(tmp)


class LegacyPatchTest(unittest.TestCase):
    def test_original_is_modern(self):
        d = load(ORIGINAL)
        self.assertFalse(d["Booter"]["Quirks"]["AllowRelocationBlock"])
        self.assertNotEqual(d["Kernel"]["Emulate"]["Cpuid1Data"], b"")

    def test_relocation_block(self):
        self.assertTrue(patched()["Booter"]["Quirks"]["AllowRelocationBlock"])

    def test_cpuid_cleared_and_dpm_kept(self):
        emu = patched()["Kernel"]["Emulate"]
        self.assertEqual(emu["Cpuid1Data"], b"")
        self.assertEqual(emu["Cpuid1Mask"], b"")
        # DummyPowerManagement precisa continuar ligado, senão o
        # AppleIntelCPUPowerManagement carrega no 10.6 e trava a VM
        self.assertTrue(emu["DummyPowerManagement"])
        self.assertEqual(emu.get("MinKernel", ""), "")

    def test_lilu_family_gated(self):
        for k in patched()["Kernel"]["Add"]:
            if k["BundlePath"] in ocp.LILU_FAMILY and k["Enabled"]:
                self.assertEqual(k["MinKernel"], ocp.LEGACY_MIN, k["BundlePath"])

    def test_verbose_once(self):
        d = patched()
        tmp = tempfile.mkdtemp()
        try:
            p = os.path.join(tmp, "c.plist")
            with open(p, "wb") as f:
                plistlib.dump(d, f)
            ocp.patch(p)
            args = load(p)["NVRAM"]["Add"][ocp.APPLE_BOOT_GUID]["boot-args"].split()
        finally:
            shutil.rmtree(tmp)
        self.assertEqual(args.count("-v"), 1)
        self.assertIn("keepsyms=1", args)

    def test_no_legacy_no_verbose_is_noop(self):
        self.assertEqual(patched(legacy=False, verbose=False), load(ORIGINAL))

    def test_committed_config_matches_patch(self):
        self.assertEqual(load(COMMITTED), patched())


if __name__ == "__main__":
    unittest.main()
