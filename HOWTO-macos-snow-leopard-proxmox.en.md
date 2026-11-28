> 🌐 English translation. Original (Português do Brasil): [HOWTO-macos-snow-leopard-proxmox.md](HOWTO-macos-snow-leopard-proxmox.md)

# Installing Mac OS X 10.6 Snow Leopard (retail DVD) on Proxmox VE 9 with OpenCore

**Author:** Roger Luft
**Tested on:** Proxmox VE 9.2.2 (kernel 7.0.2-6-pve, QEMU 11.0), Intel Xeon E5630 host (Westmere, no AVX), OpenCore v21 from the [KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) project, *Mac OS X 10.6 Snow Leopard Retail* ISO.

## Introduction

There are plenty of macOS-on-Proxmox tutorials, but nearly all of them are for Catalina and newer. Snow Leopard brings four traps those tutorials don't cover:

1. **OpenCore doesn't see the Snow Leopard DVD mounted as a CD-ROM.** The retail DVD is a hybrid: ISO9660 (the "WINDOWSSUPPORT" part, for Boot Camp) and an Apple Partition Map (APM) with 2048-byte blocks. The UEFI firmware can't read that layout, and the OpenCore picker only shows *UEFI Shell* and *Reset NVRAM*.
2. **The 10.6 boot.efi shows the Apple logo and drops back to the picker.** For 10.7 and older, OpenCore needs the `AllowRelocationBlock` quirk.
3. **The KVM-Opencore config is made for modern macOS.** It fakes a Xeon Skylake-SP CPU (`Kernel > Emulate > Cpuid1Data`) and injects Lilu, WhateverGreen, AppleALC and friends. The 2009 kernel in 10.6 doesn't know that CPU. Result: kernel panic `Spinlock acquisition timed out` or `pmap_flush_tlbs timeout` with 2+ vCPUs, or the installer frozen at 100% CPU.
4. **10.6 has no virtio driver.** Disk, network and video have to be devices it knows out of the box.

The way out was this: extract the HFS+ partition from the DVD onto a regular GPT disk, put OpenCore's `config.plist` in "legacy mode", and build the VM with "period-correct" hardware.

At the end of the article there is a script that does all of this by itself.

---

## 1. Prerequisites

- Proxmox VE with VT-x/AMD-V enabled in the BIOS (`grep -E 'vmx|svm' /proc/cpuinfo`).
- The retail DVD ISO in `/var/lib/vz/template/iso/`.
- Root access to the host.

If your installer is a `.dmg`, convert it first with `dmg2img arquivo.dmg arquivo.img`.

## 2. Turn on `ignore_msrs` in KVM

macOS reads MSRs that KVM doesn't emulate. Without this, booting usually ends in a kernel panic:

```bash
echo 1 > /sys/module/kvm/parameters/ignore_msrs
echo 0 > /sys/module/kvm/parameters/report_ignored_msrs
# keep the file's other options: replace only the ignore_msrs line (copy in kvm.conf.bak)
[ -f /etc/modprobe.d/kvm.conf ] && cp -p /etc/modprobe.d/kvm.conf /etc/modprobe.d/kvm.conf.bak
sed -i '/^options kvm .*ignore_msrs/d' /etc/modprobe.d/kvm.conf 2>/dev/null
echo 'options kvm ignore_msrs=1 report_ignored_msrs=0' >> /etc/modprobe.d/kvm.conf
update-initramfs -u -k all
```

> This applies to every VM on the host.

## 3. Download OpenCore

```bash
cd /var/lib/vz/template/iso
curl -LO https://github.com/thenickdude/KVM-Opencore/releases/download/v21/OpenCore-v21.iso.gz
gunzip OpenCore-v21.iso.gz
```

## 4. Adjust OpenCore's `config.plist` (legacy mode)

The image has a FAT partition with the `EFI/OC` folder. Mount it:

```bash
L=$(losetup -fP --show /var/lib/vz/template/iso/OpenCore-v21.iso)
mkdir -p /mnt/oc && mount ${L}p1 /mnt/oc
cp /mnt/oc/EFI/OC/config.plist /root/config.plist.original
```

The changes:

| Where | Original (v21) | Legacy mode | Why |
|---|---|---|---|
| `Booter > Quirks > AllowRelocationBlock` | `false` | `true` | Without it, the Apple logo appears and the picker comes back (10.7 and older) |
| `Kernel > Emulate > Cpuid1Data` / `Cpuid1Mask` | CPUID `0x50654` (Skylake-SP) | empty | 10.6 doesn't know that CPU: spinlock/TLB panics and hangs |
| `Kernel > Emulate > DummyPowerManagement` | `true` | `true` (**keep it**) | Without it, AppleIntelCPUPowerManagement loads and hangs the VM |
| `Kernel > Add`: Lilu, WhateverGreen, AppleALC, USBPorts, AGPMInjector, BrcmFirmwareData | `MinKernel` 8/10 or empty | `MinKernel` = `12.0.0` | Kexts without Darwin 10 support. This way they only load from 10.8 up |
| `NVRAM > Add > 7C436110-… > boot-args` | `keepsyms=1` | `-v keepsyms=1` | Verbose boot (optional) |

Editing this in `nano` is a pain, because the CPUID data is `<data>` in base64. The repository ships `lib/oc_legacy_patch.py`, which does it all at once:

```bash
python3 lib/oc_legacy_patch.py /mnt/oc/EFI/OC/config.plist
sync; umount /mnt/oc; losetup -d $L
```

The rest of the KVM-Opencore config works as is. `SecureBootModel` comes set to `Disabled` (10.6 requires that), and the `OpenHfsPlus.efi` and `OpenPartitionDxe.efi` drivers are already loaded. The repository's `opencore/config.plist` is v21 already adjusted.

## 5. Extract the HFS+ installer from the DVD onto a GPT disk

First, read the DVD's Apple partition map to find the `Apple_HFS` partition:

```bash
python3 - <<'EOF'
import struct
f=open("/var/lib/vz/template/iso/Mac_OS_X_10.6_Snow_Leopard_Retail.iso","rb")
sig,bs=struct.unpack(">2sH",f.read(4)); print(sig,bs)
i=1
while True:
    f.seek(i*bs); d=f.read(512)
    if d[:2]!=b"PM": break
    n=struct.unpack(">I",d[4:8])[0]; start,cnt=struct.unpack(">II",d[8:16])
    print(i,d[16:48].split(b"\0")[0],d[48:80].split(b"\0")[0],"offset",start*bs,"tamanho",cnt*bs)
    if i>=n: break
    i+=1
EOF
```

On my DVD the output was (`tamanho` = size):

```
b'ER' 2048
1 b'Apple'     b'Apple_partition_map' offset 2048       tamanho 30720
2 b'Macintosh' b'Apple_Driver_ATAPI'  offset 32768      tamanho 1034455040
3 b'Mac_OS_X'  b'Apple_HFS'           offset 1034489856 tamanho 6737006592
4 b''          b'Apple_Free'          offset 7771496448 tamanho 6144
```

Line 3 is the one that matters. Now create the VM that will receive this disk (section 6), and a volume slightly larger than the partition. In the example, VM 100 on `local-lvm`:

```bash
pvesm alloc local-lvm 100 vm-100-disk-3 6500M
P=$(pvesm path local-lvm:vm-100-disk-3)

# GPT com uma partição HFS+ em 1 MiB; size = tamanho/512
printf 'label: gpt\nstart=2048, size=13158216, type=48465300-0000-11AA-AA11-00306543ECAC, name="Mac OS X Install DVD"\n' | sfdisk $P

# copia só a partição HFS+ do DVD para dentro da partição GPT
dd if=/var/lib/vz/template/iso/Mac_OS_X_10.6_Snow_Leopard_Retail.iso of=$P bs=4M \
   iflag=skip_bytes,count_bytes oflag=seek_bytes \
   skip=1034489856 count=6737006592 seek=1M conv=fsync status=progress
```

(The comments in the block say: "GPT with one HFS+ partition at 1 MiB; size = size/512" and "copy only the DVD's HFS+ partition into the GPT partition".)

`48465300-0000-11AA-AA11-00306543ECAC` is the "Apple HFS+" type GUID. HFS+ does not depend on the device block size, so the partition copied raw works on a 512-byte disk.

## 6. Create the VM

```bash
qm create 100 --name macos-snowleopard --ostype other --machine q35 --bios ovmf \
  --sockets 1 --cores 2 --memory 4096 --balloon 0 \
  --efidisk0 local-lvm:1,efitype=4m,pre-enrolled-keys=0 \
  --sata0 local-lvm:64,cache=unsafe,discard=on,ssd=1 \
  --net0 e1000-82545em,bridge=vmbr0,firewall=0 \
  --vga std --tablet 1 --agent 0
```

Proxmox doesn't accept an `.iso` as a disk (`media=disk`). So import OpenCore as a volume, **straight into ide0**:

```bash
qm disk import 100 /var/lib/vz/template/iso/OpenCore-v21.iso local-lvm --format raw --target-disk ide0
```

> ⚠️ **Gotcha:** don't run `qm set 100 --ide0 local-lvm:vm-100-disk-N --delete unused0`. The `--delete unused0` **deletes the volume** before attaching it. Use `--target-disk` on the import, or just `qm set --ide0 ...`, which already consumes the `unused` entry.

Attach the installer (section 5), set the boot order and the extra QEMU arguments:

```bash
qm set 100 --sata1 local-lvm:vm-100-disk-3,cache=unsafe
qm set 100 --boot "order=ide0;sata1;sata0"
qm set 100 --args '-device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc" -smbios type=2 -device usb-kbd,bus=ehci.0,port=2 -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off -cpu Penryn,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.1,+sse4.2,+popcnt'
```

### Why each piece

| Item | Reason |
|---|---|
| `q35` + `ovmf` + `pre-enrolled-keys=0` | OpenCore is UEFI, and Secure Boot must be off |
| `-cpu Penryn,...` | A CPU that 10.6 knows. Don't use `host`, and don't add `+avx` if the host doesn't have it |
| `+invtsc,vmware-cpuid-freq=on` | Gives macOS the TSC frequency, so the clock doesn't go haywire |
| `isa-applesmc,osk=...` | "Don't Steal Mac OS X" requires the SMC with the OSK key |
| `-smbios type=2` | Baseboard table that macOS expects |
| `sata` (AHCI) | 10.6 has no virtio-blk/scsi driver |
| `e1000-82545em` | The built-in `AppleIntel8254XEthernet` recognizes it |
| `vga std` | VESA framebuffer through GOP. No acceleration, but it works |
| `usb-kbd` on `ehci.0` | USB keyboard. 10.6 has no PS/2 driver |
| `balloon 0`, `agent 0` | There is no driver/agent in the guest |

The final `/etc/pve/qemu-server/100.conf` looked like this:

```
agent: 0
args: -device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc" -smbios type=2 -device usb-kbd,bus=ehci.0,port=2 -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off -cpu Penryn,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.1,+sse4.2,+popcnt
balloon: 0
bios: ovmf
boot: order=ide0;sata1;sata0
cores: 2
efidisk0: local-lvm:vm-100-disk-0,efitype=4m,pre-enrolled-keys=0,size=4M
ide0: local-lvm:vm-100-disk-2,cache=unsafe,size=152M
machine: q35
memory: 4096
name: macos-snowleopard
net0: e1000-82545em=BC:24:11:9F:CE:68,bridge=vmbr0,firewall=0
ostype: other
sata0: local-lvm:vm-100-disk-1,cache=unsafe,discard=on,size=64G,ssd=1
sata1: local-lvm:vm-100-disk-3,cache=unsafe,size=6500M
sockets: 1
tablet: 1
vga: std
```

## 7. Installation

1. `qm start 100` and open the noVNC console.
2. The OpenCore picker shows **"Mac OS X Install DVD"**. Press Enter.
3. In verbose mode the Darwin 10.0 log scrolls by. With legacy mode, the GUI appears in under 1 minute. The screen may sit for a few seconds on `systemShutdown false`, and that's normal.
4. The language selection appears. Pick your language (the original article picks Brazilian Portuguese).
5. On the "Select a disk" screen, **the list is empty**: the 64 GB disk is blank. It was detected, it just has no volume yet.
6. **Utilities > Disk Utility**: select the 64 GB disk, *Partition* tab → 1 partition, *Options* → **GUID Partition Table**, format **Mac OS Extended (Journaled)**. Apply.
7. Close Disk Utility. "Macintosh HD" now shows up in the list. Install onto it.

> Pre-formatting the disk from Linux (hfsprogs) doesn't help: in testing, the installer froze on the welcome screen with an HFS+ volume created by `mkfs.hfsplus`. Use Disk Utility.

Once installed, you can remove `sata1` and leave `boot: order=ide0;sata0`. OpenCore is still needed to boot.

## 8. Automatic script

All of this is packaged in the **fzmacscript** project (`pve-macos-legacy.sh` + `lib/`). It runs on the Proxmox host as root and:

- checks the prerequisites and turns on `ignore_msrs`, if you let it;
- lists the ISOs in `local` and detects the `Apple_HFS` partition by itself (retail DVD APM or raw HFS+);
- asks for VMID, name, storage, disk, cores, RAM, bridge and CPU model, with sensible defaults;
- downloads the latest OpenCore from KVM-Opencore (URL in `urls.conf`) and applies the `config.plist` legacy mode;
- creates the VM, imports OpenCore, builds the installer disk and checks the HFS+ signature;
- adds to the emulated CPU only the flags the host has.

The script's prompts and messages are in Portuguese.

On the Proxmox host itself:

```bash
tar -xzf fzmacscript-linux-vX.YY.tar.gz && cd fzmacscript-vX.YY
./pve-macos-legacy.sh
```

From another machine, the launchers copy everything over SSH and open the interactive session on the host:

```bash
linux/fzmacscript-remote.sh root@192.168.0.24          # Linux/macOS
```

```powershell
.\windows\fzmacscript.ps1 -ProxmoxHost 192.168.0.24   # Windows 10/11 (OpenSSH nativo)
```

Supported storages for the disks: lvm, lvmthin, zfs and dir. Not Ceph/RBD, because the script writes the installer straight to the volume's local path.

## 9. Problems and solutions

| Symptom | Cause / solution |
|---|---|
| Picker only shows *UEFI Shell* and *Reset NVRAM* | DVD attached as a CD. Use the GPT disk from section 5 |
| Apple logo appears and drops back to the picker | `AllowRelocationBlock=true` is missing |
| Kernel panic right at the start | `ignore_msrs` off, or CPU `host`/with AVX |
| Panic `Spinlock acquisition timed out` / `pmap_flush_tlbs timeout` | OpenCore config without legacy mode (fake Skylake-SP CPUID / Lilu). Run `oc_legacy_patch.py` |
| Installer frozen, VM at 100% CPU, clicks don't respond | Same reason as above. Or the disk was pre-formatted from Linux: wipe it (`wipefs -a`) and use Disk Utility |
| Empty destination disk list | Normal with a blank disk: format it in Disk Utility (section 7) |
| Stuck on `systemShutdown false` | Normal for a few seconds. Wait for the GUI |
| No keyboard in the installer | `-device usb-kbd,bus=ehci.0,port=2` is missing |
| `no such logical volume` when attaching OpenCore | You used `--delete unused0`. Re-import with `--target-disk ide0` |

## Credits

- [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore): OpenCore image for KVM/Proxmox
- [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg): OpenCore
- [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM): reference for the QEMU arguments
