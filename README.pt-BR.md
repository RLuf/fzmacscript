<div align="center">

# fzmacscript — Mac OS X legado no Proxmox VE

**Um script interativo que cria no Proxmox VE uma VM pronta para instalar o Mac OS X 10.6 Snow Leopard / 10.7 Lion a partir do DVD retail, com boot pelo OpenCore em "modo legado"**

[![Mac OS X 10.6 / 10.7](https://img.shields.io/badge/Mac%20OS%20X-10.6%20Snow%20Leopard%20%C2%B7%2010.7%20Lion-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/RLuf/fzmacscript)
[![Testado no Proxmox VE 9.2.2](https://img.shields.io/badge/Proxmox%20VE-9.2.2%20%C2%B7%20QEMU%2011.0-E57000?style=flat-square&logo=proxmox&logoColor=white)](https://github.com/RLuf/fzmacscript)
[![Boot KVM-Opencore](https://img.shields.io/badge/Boot-KVM--Opencore%20(modo%20legado)-2ea043?style=flat-square)](https://github.com/thenickdude/KVM-Opencore)
[![Versão v1.02](https://img.shields.io/badge/Vers%C3%A3o-v1.02-6f42c1?style=flat-square)](CHANGELOG.md)
[![CI](https://img.shields.io/badge/CI-bash%20%C2%B7%20shellcheck%20%C2%B7%20unittest%20%C2%B7%20PSScriptAnalyzer-555555?style=flat-square&logo=githubactions&logoColor=white)](https://github.com/RLuf/fzmacscript/actions/workflows/ci.yml)
[![Licença GPL-2.0](https://img.shields.io/badge/Licen%C3%A7a-GPL--2.0-0969da?style=flat-square)](LICENSE)
[![DOI 10.5281/zenodo.25739003](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.25739003-0969da?style=flat-square)](https://doi.org/10.5281/zenodo.25739003)

🌐 [English](README.md) · **Português (Brasil)**

<!-- Coloque o print principal aqui, ex.: ![Instalador do Snow Leopard no Proxmox](docs/screenshot.png) -->

</div>

---

## Visão Geral

Tutorial de macOS no Proxmox tem de monte, mas quase todos são do Catalina pra cima. O Mac OS X 10.6 Snow Leopard traz pegadinhas próprias que esses tutoriais não cobrem: o OpenCore não enxerga o DVD retail, o config padrão do [KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) derruba o kernel de 2009 em panic, e o 10.6 não tem nenhum driver virtio.

O **fzmacscript** empacota todo o procedimento manual do [HOWTO](HOWTO-macos-snow-leopard-proxmox.md) no `pve-macos-legacy.sh`, um script bash interativo que roda **no host Proxmox VE, como root**. Toda pergunta tem valor padrão (é só dar Enter). Ele:

- confere os pré-requisitos (`qm`, `pvesm`, `pvesh`, `curl`, `python3`, `sfdisk`, `losetup`, `gunzip`, `dd`, VT-x/AMD-V) e avisa se a CPU do host não tem SSE4.2;
- liga o `kvm.ignore_msrs` e deixa persistente, se você deixar (isso vale para todas as VMs do host);
- lista as imagens em `/var/lib/vz/template/iso` (`.iso`, `.img`, `.cdr`) e acha sozinho a partição `Apple_HFS` do instalador (APM do DVD retail ou HFS+/HFSX cru; um `.dmg` é detectado e recusado, com a dica do `dmg2img`);
- pergunta VMID, nome, storage, tamanho do disco, cores, RAM, bridge e modelo de CPU;
- baixa a última release do KVM-Opencore (URL no [`urls.conf`](urls.conf)) e coloca o `config.plist` em modo legado com o [`lib/oc_legacy_patch.py`](lib/oc_legacy_patch.py);
- cria a VM, importa o OpenCore, monta o disco GPT do instalador e confere a assinatura HFS+ nele;
- adiciona à CPU emulada só as flags que o host realmente tem.

> **Idioma:** as perguntas e mensagens do script são em **português**. Cada pergunta mostra o padrão entre colchetes (`s`/`n` = sim/não), e o [HOWTO](HOWTO-macos-snow-leopard-proxmox.md) explica cada etapa em detalhe.

### Resumo

| Item | Valor |
|---|---|
| **Guest** | Mac OS X 10.6 Snow Leopard (DVD retail). O modo legado também mira o 10.7 Lion e anteriores |
| **Host** | Proxmox VE, rodando como root no próprio host (direto ou via SSH) |
| **Testado em** | PVE 9.2.2 (kernel 7.0.2-6-pve, QEMU 11.0), Intel Xeon E5630 (Westmere, sem AVX), KVM-Opencore v21 |
| **Bootloader** | Última release do [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore), ajustada para o modo legado |
| **Storages dos discos** | `lvm`, `lvmthin`, `zfs`, `dir`. Ceph/RBD não, porque o instalador é gravado direto no caminho local do volume |
| **Launchers** | Linux/macOS (`ssh`/`scp`) e Windows 10/11 (OpenSSH nativo, PowerShell) |
| **Versão atual** | v1.02 (veja o [`CHANGELOG.md`](CHANGELOG.md)) |

---

## Perfil do Hardware Virtual

O 10.6 não tem driver virtio, então cada dispositivo precisa ser um que ele conheça de fábrica.

| Item | Configuração | Por quê |
|---|---|---|
| **Máquina / firmware** | `q35` + `ovmf`, `efidisk0` com `pre-enrolled-keys=0` | O OpenCore é UEFI, e o Secure Boot precisa estar desligado |
| **CPU** | `-cpu Penryn,kvm=on,vendor=GenuineIntel,...` | CPU que o 10.6 conhece. Não use `host`, e não ponha `+avx` se o host não tiver |
| **TSC** | `+invtsc,vmware-cpuid-freq=on` (só se o host tiver `nonstop_tsc`) | Dá ao macOS a frequência do TSC, sem relógio maluco |
| **SMC** | `isa-applesmc,osk=...` | O "Don't Steal Mac OS X" exige o SMC com a chave OSK |
| **SMBIOS** | `-smbios type=2` | Tabela de placa-mãe que o macOS espera |
| **Discos** | `sata` (AHCI) | O 10.6 não tem driver virtio-blk/scsi |
| **Rede** | `e1000-82545em` | O `AppleIntel8254XEthernet` nativo reconhece |
| **Vídeo** | `vga std` | Framebuffer VESA via GOP. Sem aceleração, mas funciona |
| **Teclado / ponteiro** | `usb-kbd` no `ehci.0`, `tablet 1` | O 10.6 não tem driver PS/2 |
| **Serviços do guest** | `balloon 0`, `agent 0` | Não existe driver de balloon nem agente para o guest |

---

## Mergulho Técnico

### 1. Por que o OpenCore precisa de um "modo legado"

O `config.plist` do KVM-Opencore é feito para macOS moderno. Ele finge uma CPU **Xeon Skylake-SP** (`Kernel > Emulate > Cpuid1Data`, CPUID `0x50654`) e injeta **Lilu**, **WhateverGreen**, **AppleALC** e cia. O kernel de 2009 do 10.6 não conhece essa CPU, e esses kexts não suportam o Darwin 10. O resultado é um destes:

- kernel panic `Spinlock acquisition timed out` ou `pmap_flush_tlbs timeout` com 2 ou mais vCPUs;
- o instalador travado com a VM a **100% de CPU** e o clique sem resposta.

Além disso, o `boot.efi` do 10.6 mostra a maçã e volta pro picker se a quirk `AllowRelocationBlock` não estiver ligada (o 10.7 e anteriores precisam dela).

O `lib/oc_legacy_patch.py` aplica estas mudanças:

| Onde | Original (v21) | Modo legado | Por quê |
|---|---|---|---|
| `Booter > Quirks > AllowRelocationBlock` | `false` | `true` | Sem isso, a maçã aparece e o picker volta (10.7 e anteriores) |
| `Kernel > Emulate > Cpuid1Data` / `Cpuid1Mask` | CPUID `0x50654` (Skylake-SP) | vazios | O 10.6 não conhece essa CPU: panics de spinlock/TLB e travamento |
| `Kernel > Emulate > DummyPowerManagement` | `true` | `true` (**manter**) | Sem ele, o `AppleIntelCPUPowerManagement` carrega e trava a VM |
| `Kernel > Add`: kexts da família Lilu | `MinKernel` 8/10 ou vazio | `MinKernel` = `12.0.0` | Sem suporte ao Darwin 10; assim só carregam do 10.8 pra cima |
| `NVRAM > Add > 7C436110-… > boot-args` | `keepsyms=1` | `-v keepsyms=1` | Boot verbose (opcional) |

> **O `DummyPowerManagement` precisa continuar `true`.** Não ponha `MinKernel` no bloco `Kernel > Emulate` para limitar a mudança do CPUID: isso desligaria o `DummyPowerManagement` junto.

O repositório guarda o config v21 original, o ajustado e o diff em [`opencore/`](opencore/). O CI confere que o `opencore/config.plist` é exatamente o que o patch gera a partir do original. O script pergunta se o guest é 10.7 ou mais antigo (modo legado ligado por padrão) e se o boot deve ser verbose; responder "não" passa `--no-legacy` / `--no-verbose` para o patch.

### 2. Por que o DVD vai para um disco GPT

O DVD retail do Snow Leopard é um híbrido: ISO9660 (a parte "WINDOWSSUPPORT", do Boot Camp) mais um **Apple Partition Map (APM) com blocos de 2048 bytes**. O firmware UEFI não lê esse arranjo, então com o DVD anexado como CD o picker do OpenCore só mostra *UEFI Shell* e *Reset NVRAM*.

A saída é copiar só a partição `Apple_HFS` para um disco comum:

1. O [`lib/apm_hfs.py`](lib/apm_hfs.py) lê o APM (assinatura `ER` no bloco 0) e escolhe a maior partição `Apple_HFS`, ou aceita uma imagem que já é um volume HFS+/HFSX cru (`H+`/`HX` no offset 1024). Um `.dmg` UDIF (trailer `koly`) é avisado, para você converter com o `dmg2img`.
2. O script aloca um volume no storage escolhido, grava uma GPT com uma partição do tipo `48465300-0000-11AA-AA11-00306543ECAC` (Apple HFS+) começando em 1 MiB e copia a partição HFS+ para dentro dela com `dd`.
3. Ele relê o cabeçalho do volume e para se a assinatura `H+`/`HX` não estiver lá.

O HFS+ não depende do tamanho de bloco do dispositivo, então a partição copiada crua de um DVD com blocos de 2048 bytes funciona num disco de 512 bytes.

### 3. A lista de disco de destino vazia

Na tela "Selecione o disco" do instalador, **a lista vem vazia**. É o esperado: o disco de destino (64 GB por padrão) está cru. Ele foi detectado, só não tem volume ainda.

Abra **Utilitários > Utilitário de Disco**, selecione o disco de destino, aba *Particionar* → 1 partição, *Opções* → **Tabela de Partição GUID**, formato **Mac OS Extended (Journaled)**, e aplique. Feche o Utilitário de Disco e o "Macintosh HD" aparece na lista.

> Não pré-formate o disco de destino pelo Linux (`hfsprogs` / `mkfs.hfsplus`). No teste, o instalador travou na tela de boas-vindas com um volume criado assim. Use o Utilitário de Disco.

---

## Arquitetura da VM e Ordem de Boot

```text
Host Proxmox VE (kvm.ignore_msrs=1, report_ignored_msrs=0)
 └─ VM <VMID>  q35 + OVMF (efidisk0: efitype=4m, pre-enrolled-keys=0)
     ├─ boot: order=ide0;sata1;sata0
     ├─ ide0   imagem do OpenCore (última do KVM-Opencore, config.plist em modo legado)
     │          └─ picker → "Mac OS X Install"
     ├─ sata1  disco do instalador: GPT, 1 partição tipo Apple HFS+ em 1 MiB
     │          └─ volume HFS+ copiado cru da partição Apple_HFS do DVD
     ├─ sata0  disco de destino (cru, 64 GB por padrão; cache=unsafe, discard=on, ssd=1)
     │          └─ formatar no Utilitário de Disco: GUID + Mac OS Extended (Journaled)
     ├─ net0   e1000-82545em  ·  vga std  ·  tablet 1  ·  balloon 0  ·  agent 0
     └─ args
         ├─ -device isa-applesmc,osk="..."
         ├─ -smbios type=2
         ├─ -device usb-kbd,bus=ehci.0,port=2
         ├─ -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off
         └─ -cpu Penryn,kvm=on,vendor=GenuineIntel
                 [+invtsc,vmware-cpuid-freq=on] [+ssse3,+sse4.1,+sse4.2,+popcnt]
                 (cada flag entre colchetes só entra se a CPU do host tiver)
```

Depois de instalado, dá pra remover o `sata1` e deixar `boot: order=ide0;sata0`. O OpenCore continua necessário pro boot.

---

## Começo Rápido

### No host Proxmox

Coloque a imagem do DVD retail em `/var/lib/vz/template/iso/` e, como root:

```bash
tar -xzf fzmacscript-linux-vX.YY.tar.gz && cd fzmacscript-vX.YY
./pve-macos-legacy.sh
```

Para baixar a última release direto no host:

```bash
curl -fsSL https://raw.githubusercontent.com/RLuf/fzmacscript/main/install.sh | bash
```

O `install.sh` descompacta em `/root/fzmacscript` por padrão (passe outro diretório como primeiro argumento).

### A partir do Linux / macOS

A VM sempre é criada no host Proxmox. O launcher copia o script e a `lib/` para `/root/fzmacscript` via `scp` e abre a sessão interativa com `ssh -t`:

```bash
linux/fzmacscript-remote.sh root@192.168.0.24
linux/fzmacscript-remote.sh -i ~/.ssh/key -p 2222 pv01   # chave, porta, alias do ~/.ssh/config
```

### A partir do Windows 10/11

A mesma coisa, usando o cliente OpenSSH que já vem no Windows:

```powershell
.\windows\fzmacscript.ps1 -ProxmoxHost 192.168.0.24
.\windows\fzmacscript.ps1 -ProxmoxHost pv01 -KeyFile $HOME\.ssh\pv01_ed25519
```

Parâmetros opcionais: `-User` (padrão `root`), `-KeyFile`, `-Port` (padrão `22`).

### Depois, no console noVNC

1. Escolha **"Mac OS X Install"** no picker do OpenCore.
2. Em modo verbose o log do Darwin rola na tela e a GUI aparece em menos de um minuto. Parar uns segundos em `systemShutdown false` é normal.
3. Escolha o idioma, formate o disco de destino cru no Utilitário de Disco (veja [acima](#3-a-lista-de-disco-de-destino-vazia)) e instale no "Macintosh HD".

> [!WARNING]
> **O script mexe no host Proxmox, não só na VM.** Ligar o `kvm.ignore_msrs` vale para **todas as VMs do host** e fica gravado em `/etc/modprobe.d/kvm.conf`. O script também aloca volumes e grava neles direto com `sfdisk` e `dd`. Rode num host onde você aceite isso, use um VMID livre e mantenha backup do que for importante.

### Confiabilidade

- Se a última release do KVM-Opencore não puder ser baixada ou ajustada, o script volta para o OpenCore v21 fixo, que é o testado.
- O `/etc/modprobe.d/kvm.conf` é editado sem apagar outras opções que já estejam nele.
- Se o script falhar depois de criar a VM, ele mostra como remover a VM incompleta.
- O launcher Linux usa `root@` por padrão quando não há usuário SSH configurado para o host.

### Problemas comuns

| Sintoma | Causa / solução |
|---|---|
| Picker só mostra *UEFI Shell* e *Reset NVRAM* | DVD anexado como CD. Use o disco GPT do instalador |
| Maçã aparece e volta pro picker | Falta `AllowRelocationBlock=true` |
| Kernel panic logo no início | `ignore_msrs` desligado, ou CPU `host`/com AVX |
| Panic `Spinlock acquisition timed out` / `pmap_flush_tlbs timeout` | Config do OpenCore sem modo legado. Rode o `oc_legacy_patch.py` |
| Instalador travado, VM a 100% de CPU, clique não responde | Mesmo motivo acima, ou o disco foi pré-formatado pelo Linux: apague-o (`wipefs -a`) e use o Utilitário de Disco |
| Lista de disco de destino vazia | Normal com disco cru: formate no Utilitário de Disco |

A tabela completa está no [HOWTO](HOWTO-macos-snow-leopard-proxmox.md#9-problemas-e-soluções).

---

## Mapa do Repositório

| Caminho | Conteúdo |
|---|---|
| [`pve-macos-legacy.sh`](pve-macos-legacy.sh) | Script interativo (roda no host Proxmox como root) |
| [`lib/apm_hfs.py`](lib/apm_hfs.py) | Acha o volume HFS+ do instalador (APM do DVD retail, HFS+/HFSX cru; detecta `.dmg`) |
| [`lib/oc_legacy_patch.py`](lib/oc_legacy_patch.py) | Modo legado do `config.plist` do KVM-Opencore |
| [`linux/fzmacscript-remote.sh`](linux/fzmacscript-remote.sh), [`windows/fzmacscript.ps1`](windows/fzmacscript.ps1) | Launchers remotos via SSH (copiam e executam no host) |
| [`install.sh`](install.sh) | Baixa a última release no host (`gh` ou `GITHUB_TOKEN`) |
| [`urls.conf`](urls.conf) | URLs de download (a `OPENCORE_API` é lida pelo script) |
| [`opencore/`](opencore/) | `config.plist` v21 do KVM-Opencore: original, ajustado e diff |
| [`tests/`](tests/) | Testes unitários (rodam no CI) |
| [`tools/package.sh`](tools/package.sh) | Gera o `dist/`: `.tar.gz` Linux, `.zip` Windows, `SHA256SUMS` |
| [`docs/PROMPT-GUI.md`](docs/PROMPT-GUI.md) | Prompt para a futura GUI multiplataforma orientada a agentes/IA |
| [`HOWTO-macos-snow-leopard-proxmox.md`](HOWTO-macos-snow-leopard-proxmox.md) · [`HOWTO-macos-snow-leopard-proxmox.en.md`](HOWTO-macos-snow-leopard-proxmox.en.md) | Passo a passo manual, no original em pt-BR (artigo para o Viva o Linux) e em inglês |
| [`CHANGELOG.md`](CHANGELOG.md) | Notas de versão |
| [`CITATION.cff`](CITATION.cff) · [`.zenodo.json`](.zenodo.json) | Como citar o projeto: autor, ORCID, licença e origens; dados do registro no Zenodo. DOI de todas as versões: [10.5281/zenodo.25739003](https://doi.org/10.5281/zenodo.25739003) |
| [`AGENTS.md`](AGENTS.md) | Notas para quem contribui e para agentes de código |

### CI e Releases

O CI roda `bash -n` e `shellcheck` nos scripts shell, os testes unitários Python no 3.9, 3.11 e 3.13, a conferência do `opencore/config.plist` e o PSScriptAnalyzer no launcher PowerShell, e depois faz um empacotamento de teste. Uma tag `vN.NN` roda os testes, gera `fzmacscript-linux-*.tar.gz`, `fzmacscript-windows-*.zip` e `SHA256SUMS` e publica a release no GitHub com as notas do CHANGELOG.

---

## Projeto Relacionado

O [**RLuf/hackintosh-radeon-610m-sequoia**](https://github.com/RLuf/hackintosh-radeon-610m-sequoia) é um projeto irmão, do mesmo autor: aceleração Metal 3D e composição de tela pela GPU na AMD Radeon 610M no macOS Sequoia, em bare metal. É um projeto à parte. O fzmacscript trata de rodar Mac OS X legado em VMs do Proxmox e não contém nada daquele driver.

---

## Créditos e Licenças

- **fzmacscript**: Roger Luft. Licença [GPL-2.0](LICENSE).
- [**thenickdude/KVM-Opencore**](https://github.com/thenickdude/KVM-Opencore): imagem OpenCore para KVM/Proxmox, baixada na hora e ajustada para o modo legado (GPL-3.0). A pasta [`opencore/`](opencore/) guarda o `config.plist` da v21, original e ajustado.
- [**acidanthera/OpenCorePkg**](https://github.com/acidanthera/OpenCorePkg): OpenCore ([referência de configuração](https://github.com/acidanthera/OpenCorePkg/blob/master/Docs/Configuration.pdf)).
- [**kholia/OSX-KVM**](https://github.com/kholia/OSX-KVM): referência dos argumentos de QEMU.
