# Instalando o Mac OS X 10.6 Snow Leopard (DVD retail) no Proxmox VE 9 com OpenCore

**Autor:** Roger Luft
**Testado em:** Proxmox VE 9.2.2 (kernel 7.0.2-6-pve, QEMU 11.0), host Intel Xeon E5630 (Westmere, sem AVX), OpenCore v21 do projeto [KVM-Opencore](https://github.com/thenickdude/KVM-Opencore), ISO do *Mac OS X 10.6 Snow Leopard Retail*.

## Introdução

Tem tutorial de macOS no Proxmox de monte, mas quase todos são para Catalina pra cima. Com o Snow Leopard aparecem quatro pegadinhas que esses tutoriais não cobrem:

1. **O OpenCore não enxerga o DVD do Snow Leopard montado como CD-ROM.** O DVD retail é um híbrido: ISO9660 (a parte "WINDOWSSUPPORT", do Boot Camp) e Apple Partition Map (APM) com blocos de 2048 bytes. O firmware UEFI não lê esse arranjo, e no picker do OpenCore só aparecem *UEFI Shell* e *Reset NVRAM*.
2. **O boot.efi do 10.6 mostra a maçã e volta pro picker.** Para o 10.7 e anteriores, o OpenCore precisa da quirk `AllowRelocationBlock`.
3. **O config do KVM-Opencore é feito pra macOS moderno.** Ele finge uma CPU Xeon Skylake-SP (`Kernel > Emulate > Cpuid1Data`) e injeta Lilu, WhateverGreen, AppleALC e cia. O kernel de 2009 do 10.6 não conhece essa CPU. Resultado: kernel panic `Spinlock acquisition timed out` ou `pmap_flush_tlbs timeout` com 2+ vCPUs, ou o instalador travado a 100% de CPU.
4. **O 10.6 não tem driver virtio.** Disco, rede e vídeo precisam ser dispositivos que ele conhece de fábrica.

A saída foi esta: extrair a partição HFS+ do DVD para um disco GPT comum, colocar o `config.plist` do OpenCore em "modo legado" e montar a VM com hardware "de época".

No fim do artigo tem um script que faz tudo isso sozinho.

---

## 1. Pré-requisitos

- Proxmox VE com VT-x/AMD-V ligado na BIOS (`grep -E 'vmx|svm' /proc/cpuinfo`).
- A ISO do DVD retail em `/var/lib/vz/template/iso/`.
- Acesso root ao host.

Se o seu instalador for `.dmg`, converta antes com `dmg2img arquivo.dmg arquivo.img`.

## 2. Ligar o `ignore_msrs` no KVM

O macOS lê MSRs que o KVM não emula. Sem isso o boot costuma terminar em kernel panic:

```bash
echo 1 > /sys/module/kvm/parameters/ignore_msrs
echo 0 > /sys/module/kvm/parameters/report_ignored_msrs
# preserva outras opções do arquivo: troca só a linha do ignore_msrs (cópia em kvm.conf.bak)
[ -f /etc/modprobe.d/kvm.conf ] && cp -p /etc/modprobe.d/kvm.conf /etc/modprobe.d/kvm.conf.bak
sed -i '/^options kvm .*ignore_msrs/d' /etc/modprobe.d/kvm.conf 2>/dev/null
echo 'options kvm ignore_msrs=1 report_ignored_msrs=0' >> /etc/modprobe.d/kvm.conf
update-initramfs -u -k all
```

> Isso vale para todas as VMs do host.

## 3. Baixar o OpenCore

```bash
cd /var/lib/vz/template/iso
curl -LO https://github.com/thenickdude/KVM-Opencore/releases/download/v21/OpenCore-v21.iso.gz
gunzip OpenCore-v21.iso.gz
```

## 4. Ajustar o `config.plist` do OpenCore (modo legado)

A imagem tem uma partição FAT com a pasta `EFI/OC`. Monte:

```bash
L=$(losetup -fP --show /var/lib/vz/template/iso/OpenCore-v21.iso)
mkdir -p /mnt/oc && mount ${L}p1 /mnt/oc
cp /mnt/oc/EFI/OC/config.plist /root/config.plist.original
```

As mudanças:

| Onde | Original (v21) | Modo legado | Por quê |
|---|---|---|---|
| `Booter > Quirks > AllowRelocationBlock` | `false` | `true` | Sem isso, a maçã aparece e o picker volta (10.7 e anteriores) |
| `Kernel > Emulate > Cpuid1Data` / `Cpuid1Mask` | CPUID `0x50654` (Skylake-SP) | vazios | O 10.6 não conhece essa CPU: panics de spinlock/TLB e travamento |
| `Kernel > Emulate > DummyPowerManagement` | `true` | `true` (**manter**) | Sem ele, o AppleIntelCPUPowerManagement carrega e trava a VM |
| `Kernel > Add`: Lilu, WhateverGreen, AppleALC, USBPorts, AGPMInjector, BrcmFirmwareData | `MinKernel` 8/10 ou vazio | `MinKernel` = `12.0.0` | Kexts sem suporte ao Darwin 10. Assim só carregam do 10.8 pra cima |
| `NVRAM > Add > 7C436110-… > boot-args` | `keepsyms=1` | `-v keepsyms=1` | Boot verbose (opcional) |

Editar isso no `nano` é chato, porque os dados do CPUID são `<data>` em base64. O repositório traz o `lib/oc_legacy_patch.py`, que faz tudo de uma vez:

```bash
python3 lib/oc_legacy_patch.py /mnt/oc/EFI/OC/config.plist
sync; umount /mnt/oc; losetup -d $L
```

O resto do config do KVM-Opencore já serve como está. `SecureBootModel` vem `Disabled` (o 10.6 exige isso), e os drivers `OpenHfsPlus.efi` e `OpenPartitionDxe.efi` já estão carregados. O `opencore/config.plist` do repositório é o v21 já ajustado.

## 5. Extrair o instalador HFS+ do DVD para um disco GPT

Primeiro, leia o mapa de partição Apple do DVD para achar a partição `Apple_HFS`:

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

No meu DVD saiu:

```
b'ER' 2048
1 b'Apple'     b'Apple_partition_map' offset 2048       tamanho 30720
2 b'Macintosh' b'Apple_Driver_ATAPI'  offset 32768      tamanho 1034455040
3 b'Mac_OS_X'  b'Apple_HFS'           offset 1034489856 tamanho 6737006592
4 b''          b'Apple_Free'          offset 7771496448 tamanho 6144
```

O que interessa é a linha 3. Agora crie a VM, que vai receber esse disco (seção 6), e um volume um pouco maior que a partição. No exemplo, VM 100 em `local-lvm`:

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

`48465300-0000-11AA-AA11-00306543ECAC` é o GUID de tipo "Apple HFS+". O HFS+ não depende do tamanho de bloco do dispositivo, então a partição copiada crua funciona num disco de 512 bytes.

## 6. Criar a VM

```bash
qm create 100 --name macos-snowleopard --ostype other --machine q35 --bios ovmf \
  --sockets 1 --cores 2 --memory 4096 --balloon 0 \
  --efidisk0 local-lvm:1,efitype=4m,pre-enrolled-keys=0 \
  --sata0 local-lvm:64,cache=unsafe,discard=on,ssd=1 \
  --net0 e1000-82545em,bridge=vmbr0,firewall=0 \
  --vga std --tablet 1 --agent 0
```

O Proxmox não aceita `.iso` como disco (`media=disk`). Então importe o OpenCore como volume, **direto no ide0**:

```bash
qm disk import 100 /var/lib/vz/template/iso/OpenCore-v21.iso local-lvm --format raw --target-disk ide0
```

> ⚠️ **Pegadinha:** não faça `qm set 100 --ide0 local-lvm:vm-100-disk-N --delete unused0`. O `--delete unused0` **apaga o volume** antes de anexar. Use `--target-disk` no import, ou só `qm set --ide0 ...`, que já consome o `unused`.

Anexe o instalador (seção 5), defina a ordem de boot e os argumentos extras do QEMU:

```bash
qm set 100 --sata1 local-lvm:vm-100-disk-3,cache=unsafe
qm set 100 --boot "order=ide0;sata1;sata0"
qm set 100 --args '-device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc" -smbios type=2 -device usb-kbd,bus=ehci.0,port=2 -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off -cpu Penryn,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.1,+sse4.2,+popcnt'
```

### Por que cada coisa

| Item | Motivo |
|---|---|
| `q35` + `ovmf` + `pre-enrolled-keys=0` | O OpenCore é UEFI, e o Secure Boot precisa estar desligado |
| `-cpu Penryn,...` | CPU que o 10.6 conhece. Não use `host`, e não ponha `+avx` se o host não tiver |
| `+invtsc,vmware-cpuid-freq=on` | Dá ao macOS a frequência do TSC, sem relógio maluco |
| `isa-applesmc,osk=...` | O "Don't Steal Mac OS X" exige o SMC com a chave OSK |
| `-smbios type=2` | Tabela de placa-mãe que o macOS espera |
| `sata` (AHCI) | O 10.6 não tem driver virtio-blk/scsi |
| `e1000-82545em` | O `AppleIntel8254XEthernet` nativo reconhece |
| `vga std` | Framebuffer VESA via GOP. Sem aceleração, mas funciona |
| `usb-kbd` em `ehci.0` | Teclado USB. O 10.6 não tem driver PS/2 |
| `balloon 0`, `agent 0` | Não existe driver/agente no guest |

O `/etc/pve/qemu-server/100.conf` final ficou assim:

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

## 7. Instalação

1. `qm start 100` e abra o console noVNC.
2. No picker do OpenCore aparece **"Mac OS X Install DVD"**. Dê Enter.
3. Em modo verbose sobe o log do Darwin 10.0. Com o modo legado, a GUI aparece em menos de 1 minuto. A tela pode parar uns segundos em `systemShutdown false`, e isso é normal.
4. Aparece a escolha de idioma. Escolha português do Brasil.
5. Na tela "Selecione o disco", **a lista vem vazia**: o disco de 64 GB está cru. Ele foi detectado, só não tem volume ainda.
6. **Utilitários > Utilitário de Disco**: selecione o disco de 64 GB, aba *Particionar* → 1 partição, *Opções* → **Tabela de Partição GUID**, formato **Mac OS Extended (Journaled)**. Aplique.
7. Feche o Utilitário de Disco. O "Macintosh HD" agora aparece na lista. Instale nele.

> Não adianta pré-formatar o disco pelo Linux (hfsprogs): no teste, o instalador travou na tela de boas-vindas com um volume HFS+ criado pelo `mkfs.hfsplus`. Use o Utilitário de Disco.

Depois de instalado, dá pra remover o `sata1` e deixar `boot: order=ide0;sata0`. O OpenCore continua necessário pro boot.

## 8. Script automático

Tudo isso está empacotado no projeto **fzmacscript** (`pve-macos-legacy.sh` + `lib/`). Ele roda no host Proxmox como root e:

- confere os pré-requisitos e liga o `ignore_msrs`, se você deixar;
- lista as ISOs do `local` e detecta sozinho a partição `Apple_HFS` (APM do DVD retail ou HFS+ cru);
- pergunta VMID, nome, storage, disco, cores, RAM, bridge e modelo de CPU, com padrões sensatos;
- baixa o OpenCore mais recente do KVM-Opencore (URL no `urls.conf`) e aplica o modo legado do `config.plist`;
- cria a VM, importa o OpenCore, gera o disco do instalador e confere a assinatura HFS+;
- adiciona à CPU emulada só as flags que o host tem.

No próprio host Proxmox:

```bash
tar -xzf fzmacscript-linux-vX.YY.tar.gz && cd fzmacscript-vX.YY
./pve-macos-legacy.sh
```

De outra máquina, os launchers copiam tudo por SSH e abrem a sessão interativa no host:

```bash
linux/fzmacscript-remote.sh root@192.168.0.24          # Linux/macOS
```

```powershell
.\windows\fzmacscript.ps1 -ProxmoxHost 192.168.0.24   # Windows 10/11 (OpenSSH nativo)
```

Storages suportados para os discos: lvm, lvmthin, zfs e dir. Ceph/RBD não, porque o script grava o instalador direto no caminho local do volume.

## 9. Problemas e soluções

| Sintoma | Causa / solução |
|---|---|
| Picker só mostra *UEFI Shell* e *Reset NVRAM* | DVD anexado como CD. Use o disco GPT da seção 5 |
| Maçã aparece e volta pro picker | Falta `AllowRelocationBlock=true` |
| Kernel panic logo no início | `ignore_msrs` desligado, ou CPU `host`/com AVX |
| Panic `Spinlock acquisition timed out` / `pmap_flush_tlbs timeout` | Config do OpenCore sem modo legado (CPUID falso de Skylake-SP / Lilu). Rode o `oc_legacy_patch.py` |
| Instalador travado, VM a 100% de CPU, clique não responde | Mesmo motivo acima. Ou o disco foi pré-formatado pelo Linux: apague-o (`wipefs -a`) e use o Utilitário de Disco |
| Lista de disco de destino vazia | Normal com disco cru: formate no Utilitário de Disco (seção 7) |
| Fica em `systemShutdown false` | Normal por alguns segundos. Espere a GUI |
| Sem teclado no instalador | Falta `-device usb-kbd,bus=ehci.0,port=2` |
| `no such logical volume` ao anexar o OpenCore | Você usou `--delete unused0`. Reimporte com `--target-disk ide0` |

## Créditos

- [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore): imagem OpenCore para KVM/Proxmox
- [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg): OpenCore
- [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM): referência dos argumentos de QEMU
