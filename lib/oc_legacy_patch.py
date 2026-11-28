#!/usr/bin/env python3
"""Ajusta o config.plist do KVM-Opencore para Mac OS X legado (10.6/10.7).

O config do KVM-Opencore é feito para macOS moderno. No 10.6 ele causa:
- maçã e volta ao picker  -> falta Booter/Quirks/AllowRelocationBlock;
- kernel panic "Spinlock acquisition timed out" / "pmap_flush_tlbs timeout"
  e travamento a 100% de CPU -> CPUID falso de Skylake-SP (Kernel/Emulate)
  e kexts Lilu & cia que não existem para o Darwin 10.

Mudanças (modo legado):
- AllowRelocationBlock = true
- Kernel/Emulate: Cpuid1Data/Cpuid1Mask zerados; DummyPowerManagement = true
- kexts da família Lilu só a partir do Darwin 12 (10.8)
- opcional: -v no boot-args
"""
import plistlib
import sys

LEGACY_MIN = "12.0.0"
LILU_FAMILY = ("Lilu.kext", "WhateverGreen.kext", "AppleALC.kext", "VirtualSMC.kext",
               "USBPorts.kext", "AGPMInjector.kext", "BrcmFirmwareData.kext")
APPLE_BOOT_GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"


def patch_dict(d, legacy=True, verbose=True, log=print):
    if legacy:
        d["Booter"]["Quirks"]["AllowRelocationBlock"] = True
        log("  AllowRelocationBlock -> true")
        emu = d["Kernel"]["Emulate"]
        emu["Cpuid1Data"] = b""
        emu["Cpuid1Mask"] = b""
        emu["DummyPowerManagement"] = True
        log("  Emulate: Cpuid1Data/Mask zerados, DummyPowerManagement=true")
        for k in d["Kernel"]["Add"]:
            if k["BundlePath"] in LILU_FAMILY and k.get("Enabled"):
                k["MinKernel"] = LEGACY_MIN
                log(f"  {k['BundlePath']}: MinKernel {LEGACY_MIN}")
    if verbose:
        nv = d["NVRAM"]["Add"].setdefault(APPLE_BOOT_GUID, {})
        args = nv.get("boot-args", "").split()
        if "-v" not in args:
            args.insert(0, "-v")
        nv["boot-args"] = " ".join(args)
        log(f"  boot-args: {nv['boot-args']}")
    return d


def patch(path, legacy=True, verbose=True):
    with open(path, "rb") as f:
        d = plistlib.load(f)
    patch_dict(d, legacy, verbose)
    with open(path, "wb") as f:
        plistlib.dump(d, f)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("uso: oc_legacy_patch.py config.plist [--no-legacy] [--no-verbose]")
    patch(sys.argv[1], "--no-legacy" not in sys.argv, "--no-verbose" not in sys.argv)
