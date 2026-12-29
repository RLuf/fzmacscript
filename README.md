<div align="center">

# fzmacscript — Legacy Mac OS X on Proxmox VE

**One interactive script that creates a Proxmox VE VM ready to install Mac OS X 10.6 Snow Leopard / 10.7 Lion from the retail DVD, booting through OpenCore in "legacy mode"**

[![Mac OS X 10.6 / 10.7](https://img.shields.io/badge/Mac%20OS%20X-10.6%20Snow%20Leopard%20%C2%B7%2010.7%20Lion-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/RLuf/fzmacscript)
[![Tested on Proxmox VE 9.2.2](https://img.shields.io/badge/Proxmox%20VE-9.2.2%20%C2%B7%20QEMU%2011.0-E57000?style=flat-square&logo=proxmox&logoColor=white)](https://github.com/RLuf/fzmacscript)
[![Bootloader KVM-Opencore](https://img.shields.io/badge/Boot-KVM--Opencore%20(legacy%20mode)-2ea043?style=flat-square)](https://github.com/thenickdude/KVM-Opencore)
[![Version v1.02](https://img.shields.io/badge/Version-v1.02-6f42c1?style=flat-square)](CHANGELOG.md)
[![CI](https://img.shields.io/badge/CI-bash%20%C2%B7%20shellcheck%20%C2%B7%20unittest%20%C2%B7%20PSScriptAnalyzer-555555?style=flat-square&logo=githubactions&logoColor=white)](https://github.com/RLuf/fzmacscript/actions/workflows/ci.yml)
[![License GPL-2.0](https://img.shields.io/badge/License-GPL--2.0-0969da?style=flat-square)](LICENSE)
[![DOI 10.5281/zenodo.25739003](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.25739003-0969da?style=flat-square)](https://doi.org/10.5281/zenodo.25739003)

🌐 **English** · [Português (Brasil)](README.pt-BR.md)

<!-- Drop hero screenshot here, e.g. ![Snow Leopard installer on Proxmox](docs/screenshot.png) -->

</div>

---

## Overview

Most macOS-on-Proxmox guides target Catalina and newer. Mac OS X 10.6 Snow Leopard brings its own set of traps that those guides don't cover: OpenCore can't see the retail DVD, the stock [KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) config panics the 2009 kernel, and 10.6 has no virtio drivers at all.

**fzmacscript** packages the whole manual procedure from the [HOWTO](HOWTO-macos-snow-leopard-proxmox.en.md) into `pve-macos-legacy.sh`, an interactive bash script that runs **on the Proxmox VE host as root**. Every question has a default (just press Enter). It:

- checks the prerequisites (`qm`, `pvesm`, `pvesh`, `curl`, `python3`, `sfdisk`, `losetup`, `gunzip`, `dd`, VT-x/AMD-V) and warns if the host CPU lacks SSE4.2;
- turns on `kvm.ignore_msrs` and makes it persistent, if you allow it (this affects every VM on the host);
- lists the images in `/var/lib/vz/template/iso` (`.iso`, `.img`, `.cdr`) and finds the `Apple_HFS` installer partition on its own (APM retail DVD or raw HFS+/HFSX; a `.dmg` is detected and rejected with the `dmg2img` hint);
- asks for VMID, name, storage, disk size, cores, RAM, bridge and CPU model;
- downloads the latest KVM-Opencore release (URL from [`urls.conf`](urls.conf)) and patches its `config.plist` into legacy mode with [`lib/oc_legacy_patch.py`](lib/oc_legacy_patch.py);
- creates the VM, imports OpenCore, builds the GPT installer disk and checks the HFS+ signature on it;
- adds to the emulated CPU only the flags the host actually has.

> **Language note:** the script's prompts and messages are in **Portuguese (pt-BR)**. Each question shows its default in brackets (`s`/`n` = yes/no), and the [HOWTO](HOWTO-macos-snow-leopard-proxmox.en.md) explains every step in English.

### At a Glance

| Item | Value |
|---|---|
| **Guest** | Mac OS X 10.6 Snow Leopard (retail DVD). The legacy mode also targets 10.7 Lion and older |
| **Host** | Proxmox VE, run as root on the host itself (directly or over SSH) |
| **Tested on** | PVE 9.2.2 (kernel 7.0.2-6-pve, QEMU 11.0), Intel Xeon E5630 (Westmere, no AVX), KVM-Opencore v21 |
| **Bootloader** | Latest [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) release, patched into legacy mode |
| **Disk storages** | `lvm`, `lvmthin`, `zfs`, `dir`. Not Ceph/RBD: the installer is written straight to the volume's local path |
| **Launchers** | Linux/macOS (`ssh`/`scp`) and Windows 10/11 (built-in OpenSSH, PowerShell) |
| **Current version** | v1.02 (see [`CHANGELOG.md`](CHANGELOG.md)) |

---

## Virtual Hardware Profile

10.6 has no virtio drivers, so every device has to be one it knows out of the box.

| Item | Setting | Why |
|---|---|---|
| **Machine / firmware** | `q35` + `ovmf`, `efidisk0` with `pre-enrolled-keys=0` | OpenCore is UEFI, and Secure Boot must be off |
| **CPU** | `-cpu Penryn,kvm=on,vendor=GenuineIntel,...` | A CPU that 10.6 knows. Don't use `host`, and don't add `+avx` if the host lacks it |
| **TSC** | `+invtsc,vmware-cpuid-freq=on` (only if the host has `nonstop_tsc`) | Gives macOS the TSC frequency, so the clock doesn't drift |
| **SMC** | `isa-applesmc,osk=...` | "Don't Steal Mac OS X" requires the SMC with the OSK key |
| **SMBIOS** | `-smbios type=2` | Baseboard table that macOS expects |
| **Disks** | `sata` (AHCI) | 10.6 has no virtio-blk/scsi driver |
| **Network** | `e1000-82545em` | Recognized by the built-in `AppleIntel8254XEthernet` |
| **Video** | `vga std` | VESA framebuffer through GOP. No acceleration, but it works |
| **Keyboard / pointer** | `usb-kbd` on `ehci.0`, `tablet 1` | 10.6 has no PS/2 driver |
| **Guest services** | `balloon 0`, `agent 0` | There is no balloon driver or guest agent for the guest |

---

## Technical Deep Dives

### 1. Why OpenCore Needs a "Legacy Mode"

KVM-Opencore's `config.plist` is built for modern macOS. It fakes a **Xeon Skylake-SP** CPUID (`Kernel > Emulate > Cpuid1Data`, CPUID `0x50654`) and injects **Lilu**, **WhateverGreen**, **AppleALC** and friends. The 10.6 kernel from 2009 does not know that CPU, and those kexts don't support Darwin 10. The result is one of:

- kernel panic `Spinlock acquisition timed out` or `pmap_flush_tlbs timeout` with 2 or more vCPUs;
- the installer frozen with the VM at **100% CPU** and clicks not responding.

On top of that, the 10.6 `boot.efi` shows the Apple logo and drops back to the picker unless the `AllowRelocationBlock` quirk is on (needed by 10.7 and older).

`lib/oc_legacy_patch.py` applies these changes:

| Where | Original (v21) | Legacy mode | Why |
|---|---|---|---|
| `Booter > Quirks > AllowRelocationBlock` | `false` | `true` | Without it, the Apple logo shows up and the picker comes back (10.7 and older) |
| `Kernel > Emulate > Cpuid1Data` / `Cpuid1Mask` | CPUID `0x50654` (Skylake-SP) | empty | 10.6 doesn't know that CPU: spinlock/TLB panics and hangs |
| `Kernel > Emulate > DummyPowerManagement` | `true` | `true` (**keep it**) | Without it, `AppleIntelCPUPowerManagement` loads and hangs the VM |
| `Kernel > Add`: Lilu family kexts | `MinKernel` 8/10 or empty | `MinKernel` = `12.0.0` | No Darwin 10 support; they now load only from 10.8 up |
| `NVRAM > Add > 7C436110-… > boot-args` | `keepsyms=1` | `-v keepsyms=1` | Verbose boot (optional) |

> **`DummyPowerManagement` must stay `true`.** Do not add a `MinKernel` to the `Kernel > Emulate` block to scope the CPUID change: it would switch off `DummyPowerManagement` as well.

The repository keeps the original v21 config, the patched one and the diff in [`opencore/`](opencore/). CI checks that `opencore/config.plist` is exactly what the patch produces from the original. The script asks whether the guest is 10.7 or older (legacy mode on by default) and whether to boot verbose; answering "no" passes `--no-legacy` / `--no-verbose` to the patch.

### 2. Why the DVD Goes on a GPT Disk

The Snow Leopard retail DVD is a hybrid: ISO9660 (the Boot Camp "WINDOWSSUPPORT" part) plus an **Apple Partition Map (APM) with 2048-byte blocks**. The UEFI firmware can't read that layout, so when the DVD is attached as a CD the OpenCore picker only offers *UEFI Shell* and *Reset NVRAM*.

The fix is to copy only the `Apple_HFS` partition onto a regular disk:

1. [`lib/apm_hfs.py`](lib/apm_hfs.py) reads the APM (signature `ER` at block 0) and picks the largest `Apple_HFS` partition, or accepts an image that is already a raw HFS+/HFSX volume (`H+`/`HX` at offset 1024). A UDIF `.dmg` (`koly` trailer) is reported so you can convert it with `dmg2img`.
2. The script allocates a volume on the chosen storage, writes a GPT with one partition of type `48465300-0000-11AA-AA11-00306543ECAC` (Apple HFS+) starting at 1 MiB, and `dd`s the HFS+ partition into it.
3. It reads the volume header back and stops if the `H+`/`HX` signature is missing.

HFS+ does not depend on the device block size, so the partition copied raw from a 2048-byte-block DVD works on a 512-byte disk.

### 3. The Empty Destination Disk List

On the installer's "Select a disk" screen, **the list is empty**. That is expected: the target disk (64 GB by default) is blank. It was detected, it just has no volume yet.

Open **Utilities > Disk Utility**, select the target disk, *Partition* tab → 1 partition, *Options* → **GUID Partition Table**, format **Mac OS Extended (Journaled)**, and apply. Close Disk Utility and "Macintosh HD" shows up in the list.

> Don't pre-format the target disk from Linux (`hfsprogs` / `mkfs.hfsplus`). In testing, the installer froze on the welcome screen with a volume created that way. Use Disk Utility.

---

## VM Architecture & Boot Order

```text
Proxmox VE host (kvm.ignore_msrs=1, report_ignored_msrs=0)
 └─ VM <VMID>  q35 + OVMF (efidisk0: efitype=4m, pre-enrolled-keys=0)
     ├─ boot: order=ide0;sata1;sata0
     ├─ ide0   OpenCore image (latest KVM-Opencore, config.plist in legacy mode)
     │          └─ picker → "Mac OS X Install"
     ├─ sata1  installer disk: GPT, 1 partition type Apple HFS+ at 1 MiB
     │          └─ HFS+ volume copied raw from the DVD's Apple_HFS partition
     ├─ sata0  target disk (blank, 64 GB default; cache=unsafe, discard=on, ssd=1)
     │          └─ format in Disk Utility: GUID + Mac OS Extended (Journaled)
     ├─ net0   e1000-82545em  ·  vga std  ·  tablet 1  ·  balloon 0  ·  agent 0
     └─ args
         ├─ -device isa-applesmc,osk="..."
         ├─ -smbios type=2
         ├─ -device usb-kbd,bus=ehci.0,port=2
         ├─ -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off
         └─ -cpu Penryn,kvm=on,vendor=GenuineIntel
                 [+invtsc,vmware-cpuid-freq=on] [+ssse3,+sse4.1,+sse4.2,+popcnt]
                 (each bracketed flag only if the host CPU has it)
```

After installation you can remove `sata1` and leave `boot: order=ide0;sata0`. OpenCore is still needed to boot.

---

## Quick Start

### On the Proxmox host

Put the retail DVD image in `/var/lib/vz/template/iso/`, then, as root:

```bash
tar -xzf fzmacscript-linux-vX.YY.tar.gz && cd fzmacscript-vX.YY
./pve-macos-legacy.sh
```

To fetch the latest release straight onto the host:

```bash
curl -fsSL https://raw.githubusercontent.com/RLuf/fzmacscript/main/install.sh | bash
```

`install.sh` unpacks into `/root/fzmacscript` by default (pass another directory as the first argument).

### From Linux / macOS

The VM is always created on the Proxmox host. The launcher copies the script and `lib/` to `/root/fzmacscript` over `scp` and opens the interactive session with `ssh -t`:

```bash
linux/fzmacscript-remote.sh root@192.168.0.24
linux/fzmacscript-remote.sh -i ~/.ssh/key -p 2222 pv01   # key, port, ~/.ssh/config alias
```

### From Windows 10/11

Same thing, using the OpenSSH client that ships with Windows:

```powershell
.\windows\fzmacscript.ps1 -ProxmoxHost 192.168.0.24
.\windows\fzmacscript.ps1 -ProxmoxHost pv01 -KeyFile $HOME\.ssh\pv01_ed25519
```

Optional parameters: `-User` (default `root`), `-KeyFile`, `-Port` (default `22`).

### Then, in the noVNC console

1. Pick **"Mac OS X Install"** in the OpenCore picker.
2. With verbose mode the Darwin log scrolls by and the GUI appears in under a minute. A few seconds on `systemShutdown false` is normal.
3. Choose the language, then format the blank target disk in Disk Utility (see [above](#3-the-empty-destination-disk-list)) and install onto "Macintosh HD".

> [!WARNING]
> **The script changes the Proxmox host, not just the VM.** Turning on `kvm.ignore_msrs` applies to **every VM on the host** and is persisted in `/etc/modprobe.d/kvm.conf`. The script also allocates volumes and writes to them directly with `sfdisk` and `dd`. Run it on a host where you are comfortable with that, use a free VMID, and keep backups of anything that matters.

### Reliability

- If the latest KVM-Opencore release can't be downloaded or patched, the script falls back to the tested, pinned OpenCore v21.
- `/etc/modprobe.d/kvm.conf` is edited without wiping other options already in it.
- If the script fails after creating the VM, it prints how to remove the partial VM.
- The Linux launcher defaults to `root@` when no SSH user is configured for the host.

### Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Picker only shows *UEFI Shell* and *Reset NVRAM* | DVD attached as a CD. Use the GPT installer disk |
| Apple logo appears and the picker comes back | `AllowRelocationBlock=true` is missing |
| Kernel panic right at the start | `ignore_msrs` off, or CPU `host`/with AVX |
| Panic `Spinlock acquisition timed out` / `pmap_flush_tlbs timeout` | OpenCore config without legacy mode. Run `oc_legacy_patch.py` |
| Installer frozen, VM at 100% CPU, clicks don't respond | Same as above, or the disk was pre-formatted from Linux: wipe it (`wipefs -a`) and use Disk Utility |
| Empty destination disk list | Normal with a blank disk: format it in Disk Utility |

The full table is in the [HOWTO](HOWTO-macos-snow-leopard-proxmox.en.md#9-problems-and-solutions).

---

## Repository Map

| Path | Contents |
|---|---|
| [`pve-macos-legacy.sh`](pve-macos-legacy.sh) | Interactive script (runs on the Proxmox host as root) |
| [`lib/apm_hfs.py`](lib/apm_hfs.py) | Finds the HFS+ installer volume (APM retail DVD, raw HFS+/HFSX; detects `.dmg`) |
| [`lib/oc_legacy_patch.py`](lib/oc_legacy_patch.py) | Legacy mode for KVM-Opencore's `config.plist` |
| [`linux/fzmacscript-remote.sh`](linux/fzmacscript-remote.sh), [`windows/fzmacscript.ps1`](windows/fzmacscript.ps1) | Remote launchers over SSH (copy and run on the host) |
| [`install.sh`](install.sh) | Downloads the latest release on the host (`gh` or `GITHUB_TOKEN`) |
| [`urls.conf`](urls.conf) | Download URLs (`OPENCORE_API` is read by the script) |
| [`opencore/`](opencore/) | KVM-Opencore v21 `config.plist`: original, patched, and diff |
| [`tests/`](tests/) | Unit tests (run in CI) |
| [`tools/package.sh`](tools/package.sh) | Builds `dist/`: Linux `.tar.gz`, Windows `.zip`, `SHA256SUMS` |
| [`docs/PROMPT-GUI.md`](docs/PROMPT-GUI.md) | Prompt for the planned agent/AI-oriented cross-platform GUI (pt-BR) |
| [`HOWTO-macos-snow-leopard-proxmox.en.md`](HOWTO-macos-snow-leopard-proxmox.en.md) · [`HOWTO-macos-snow-leopard-proxmox.md`](HOWTO-macos-snow-leopard-proxmox.md) | Step-by-step manual procedure, in English and in the original pt-BR (article for Viva o Linux) |
| [`CHANGELOG.md`](CHANGELOG.md) | Release notes |
| [`CITATION.cff`](CITATION.cff) · [`.zenodo.json`](.zenodo.json) | How to cite the project: author, ORCID, license and origins; data of the Zenodo record. DOI for all versions: [10.5281/zenodo.25739003](https://doi.org/10.5281/zenodo.25739003) |
| [`AGENTS.md`](AGENTS.md) | Notes for contributors and coding agents (pt-BR) |

### CI & Releases

CI runs `bash -n` and `shellcheck` on the shell scripts, the Python unit tests on 3.9, 3.11 and 3.13, the `opencore/config.plist` consistency check, and PSScriptAnalyzer on the PowerShell launcher, then test-builds the packages. Pushing a `vN.NN` tag runs the tests, builds `fzmacscript-linux-*.tar.gz`, `fzmacscript-windows-*.zip` and `SHA256SUMS`, and publishes a GitHub release with the notes from the CHANGELOG.

---

## Related Project

[**RLuf/hackintosh-radeon-610m-sequoia**](https://github.com/RLuf/hackintosh-radeon-610m-sequoia) is a sibling project by the same author: Metal 3D and GPU-composited display acceleration on the AMD Radeon 610M under macOS Sequoia, on bare metal. It is a separate project. fzmacscript is about running legacy Mac OS X in Proxmox VMs and contains nothing from that driver.

---

## Credits & Licenses

- **fzmacscript**: Roger Luft. Licensed under the [GPL-2.0](LICENSE).
- [**thenickdude/KVM-Opencore**](https://github.com/thenickdude/KVM-Opencore): OpenCore image for KVM/Proxmox, downloaded at run time and patched into legacy mode (GPL-3.0). [`opencore/`](opencore/) keeps its v21 `config.plist`, original and patched.
- [**acidanthera/OpenCorePkg**](https://github.com/acidanthera/OpenCorePkg): OpenCore ([Configuration reference](https://github.com/acidanthera/OpenCorePkg/blob/master/Docs/Configuration.pdf)).
- [**kholia/OSX-KVM**](https://github.com/kholia/OSX-KVM): reference for the QEMU arguments.
