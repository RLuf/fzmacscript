#!/usr/bin/env bash
# pve-macos-legacy.sh — cria uma VM pronta para instalar Mac OS X legado
# (Snow Leopard 10.6 / Lion 10.7) a partir do DVD retail, no Proxmox VE,
# usando OpenCore (thenickdude/KVM-Opencore).
#
# Roda no HOST Proxmox, como root. Interativo; tudo tem valor padrão (Enter).
#
# O que faz:
#   1. Confere pré-requisitos (qm, pvesm, VT-x/AMD-V, python3, sfdisk...)
#   2. Liga kvm.ignore_msrs (opcional, recomendado pelo macOS)
#   3. Baixa o OpenCore do KVM-Opencore e aplica os ajustes p/ macOS legado
#   4. Lê o mapa de partição Apple (APM) do DVD e extrai a partição HFS+
#      do instalador para um disco GPT (o OpenCore não enxerga o DVD como CD)
#   5. Cria a VM (q35 + OVMF, Penryn, SATA, e1000, vga std, applesmc)
#
# Projeto: https://github.com/RLuf/fzmacscript
# Autor: Roger Luft (com uma mãozinha do Fabio)
# Licença: GPLv2

set -euo pipefail

OSK='ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc'
OPENCORE_API='https://api.github.com/repos/thenickdude/KVM-Opencore/releases/latest'
# versão testada com o modo legado; usada se a última release falhar no download ou no patch
OPENCORE_V21='https://github.com/thenickdude/KVM-Opencore/releases/download/v21/OpenCore-v21.iso.gz'
HFS_GUID='48465300-0000-11AA-AA11-00306543ECAC'
WORKDIR="${WORKDIR:-/var/tmp/pve-macos-legacy}"
BASEDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIBDIR="$BASEDIR/lib"
# urls.conf (NOME=URL) sobrescreve as URLs padrão, se existir ao lado do script
if [[ -f $BASEDIR/urls.conf ]]; then
    _oc=$(sed -n 's/^OPENCORE_API=//p' "$BASEDIR/urls.conf" | tail -1)
    [[ -n $_oc ]] && OPENCORE_API=$_oc
    _oc=$(sed -n 's/^OPENCORE_V21=//p' "$BASEDIR/urls.conf" | tail -1)
    [[ -n $_oc ]] && OPENCORE_V21=$_oc
fi

c_ok=$'\e[1;32m'; c_warn=$'\e[1;33m'; c_err=$'\e[1;31m'; c_q=$'\e[1;36m'; c_0=$'\e[0m'
info() { echo "${c_ok}==>${c_0} $*"; }
warn() { echo "${c_warn}AVISO:${c_0} $*" >&2; }
die()  { echo "${c_err}ERRO:${c_0} $*" >&2; exit 1; }

# ask VAR "pergunta" "padrão"
ask() {
    local __var=$1 __q=$2 __def=${3:-} __ans
    read -r -p "${c_q}?${c_0} ${__q} [${__def}]: " __ans
    printf -v "$__var" '%s' "${__ans:-$__def}"
}
# yesno "pergunta" s|n  -> retorna 0 p/ sim
yesno() {
    local __ans __def=${2:-s}
    read -r -p "${c_q}?${c_0} $1 (s/n) [${__def}]: " __ans
    __ans=${__ans:-$__def}
    [[ $__ans =~ ^[sSyY] ]]
}

LOOPDEV=''; MNT=''; VM_CREATED=''; VM_DONE=''
cleanup() {
    local rc=$?
    [[ -n $MNT ]] && mountpoint -q "$MNT" && umount "$MNT" || true
    [[ -n $LOOPDEV ]] && losetup -d "$LOOPDEV" 2>/dev/null || true
    # falhou depois do 'qm create': avisa da VM incompleta (não apaga nada sozinho)
    if [[ -n $VM_CREATED && -z $VM_DONE ]] && ((rc != 0)); then
        echo "${c_warn}AVISO:${c_0} a VM ${VM_CREATED} ficou criada pela metade. Para remover: qm destroy ${VM_CREATED} --purge" >&2
    fi
}
trap cleanup EXIT

# ---------------------------------------------------------------- checagens
[[ $EUID -eq 0 ]] || die "rode como root no host Proxmox."
[[ -f $LIBDIR/apm_hfs.py && -f $LIBDIR/oc_legacy_patch.py ]] || die "faltam os módulos em ${LIBDIR} (copie a pasta inteira do fzmacscript)."
for b in qm pvesm pvesh curl python3 sfdisk losetup gunzip dd; do
    command -v "$b" >/dev/null || die "comando '$b' não encontrado."
done
grep -qE 'vmx|svm' /proc/cpuinfo || die "CPU sem VT-x/AMD-V (ou desligado na BIOS)."
grep -qw sse4_2 /proc/cpuinfo || warn "CPU do host sem SSE4.2: 10.6 pode subir, versões novas não."
HOST_FLAGS=$(grep -m1 '^flags' /proc/cpuinfo)

echo
echo "${c_ok}== Mac OS X legado no Proxmox (OpenCore) ==${c_0}"
echo

# ---------------------------------------------------------------- ignore_msrs
KVM_PARAMS=/sys/module/kvm/parameters
KVM_CONF=/etc/modprobe.d/kvm.conf
[[ -r $KVM_PARAMS/ignore_msrs ]] || die "módulo kvm não carregado ($KVM_PARAMS). Confira a virtualização na BIOS e 'modprobe kvm'."
if [[ $(cat "$KVM_PARAMS/ignore_msrs") != Y ]]; then
    if yesno "kvm.ignore_msrs está desligado. Ligar agora e deixar persistente? (vale p/ todas as VMs)" s; then
        echo 1 > "$KVM_PARAMS/ignore_msrs"
        [[ -w $KVM_PARAMS/report_ignored_msrs ]] && echo 0 > "$KVM_PARAMS/report_ignored_msrs"
        # preserva outras opções do arquivo: só troca/acrescenta a nossa linha (backup em .bak)
        [[ -f $KVM_CONF ]] && cp -p "$KVM_CONF" "$KVM_CONF.bak"
        { [[ -f $KVM_CONF ]] && grep -vE '^[[:space:]]*options[[:space:]]+kvm[[:space:]].*(ignore_msrs|report_ignored_msrs)' "$KVM_CONF" || true
          echo 'options kvm ignore_msrs=1 report_ignored_msrs=0'; } > "$KVM_CONF.new"
        mv "$KVM_CONF.new" "$KVM_CONF"
        info "ignore_msrs ligado (${KVM_CONF}; anterior em ${KVM_CONF}.bak se existia)."
    else
        warn "sem ignore_msrs o macOS costuma dar kernel panic no boot."
    fi
fi

# ---------------------------------------------------------------- ISO
ISO_DIR=/var/lib/vz/template/iso
mapfile -t ISOS < <(find "$ISO_DIR" -maxdepth 1 -type f \( -iname '*.iso' -o -iname '*.img' -o -iname '*.cdr' \) ! -iname 'OpenCore*' 2>/dev/null | sort)
if ((${#ISOS[@]})); then
    echo "Imagens encontradas em $ISO_DIR:"
    for i in "${!ISOS[@]}"; do printf '  %d) %s\n' "$((i+1))" "$(basename "${ISOS[$i]}")"; done
    def=1
    for i in "${!ISOS[@]}"; do [[ ${ISOS[$i]} =~ [Mm]ac|OS_X|OSX|[Ll]eopard|[Ll]ion ]] && { def=$((i+1)); break; }; done
    ask SEL "Número da imagem do instalador (ou caminho completo)" "$def"
    if [[ $SEL =~ ^[0-9]+$ ]] && ((SEL>=1 && SEL<=${#ISOS[@]})); then ISO=${ISOS[$((SEL-1))]}; else ISO=$SEL; fi
else
    ask ISO "Caminho do DVD/ISO do Mac OS X" ""
fi
[[ -f $ISO ]] || die "arquivo '$ISO' não existe."

# Descobre onde está o HFS+ do instalador: APM (DVD retail) ou HFS+ cru.
# Imprime: "<offset_bytes> <tamanho_bytes> <nome>"
read -r HFS_OFF HFS_LEN HFS_NAME < <(python3 "$LIBDIR/apm_hfs.py" "$ISO")
case $HFS_OFF in
    DMG)  die "isso é um .dmg (UDIF). Converta antes: dmg2img arquivo.dmg arquivo.img" ;;
    NADA) die "não achei partição Apple_HFS nem volume HFS+ em '$ISO'." ;;
esac
info "Instalador HFS+ '${HFS_NAME}': offset ${HFS_OFF}, $((HFS_LEN/1024/1024)) MiB."

# ---------------------------------------------------------------- parâmetros
NEXTID=$(pvesh get /cluster/nextid)
ask VMID    "VMID"                         "$NEXTID"
qm status "$VMID" >/dev/null 2>&1 && die "VMID $VMID já existe."
ask VMNAME  "Nome da VM"                   "macos-legacy"
mapfile -t STORS < <(pvesm status -content images | awk 'NR>1 && $3=="active"{print $1}')
((${#STORS[@]})) || die "nenhum storage ativo com conteúdo 'images'."
DEFSTOR=${STORS[0]}; for s in "${STORS[@]}"; do [[ $s == local-lvm ]] && DEFSTOR=$s; done
echo "Storages p/ disco: ${STORS[*]}"
ask STOR    "Storage dos discos"           "$DEFSTOR"
ask DISKGB  "Tamanho do disco de destino (GB)" "64"
ask CORES   "Cores (macOS antigo gosta de 1/2/4/8)" "2"
ask MEMMB   "Memória (MB)"                 "4096"
ask BRIDGE  "Bridge de rede"               "vmbr0"
ask CPUMODEL "Modelo de CPU emulado"       "Penryn"
LEGACY=1
yesno "É 10.7 Lion ou mais antigo? (modo legado do OpenCore: AllowRelocationBlock, sem CPUID falso, sem Lilu)" s || LEGACY=0
VERBOSE=1
yesno "Boot em modo verbose (-v)? Ajuda a ver onde trava" s || VERBOSE=0

CPUFLAGS="kvm=on,vendor=GenuineIntel"
grep -qw nonstop_tsc <<<"$HOST_FLAGS" && CPUFLAGS+=",+invtsc,vmware-cpuid-freq=on"
for fl in ssse3 sse4_1 sse4_2 popcnt; do
    grep -qw "$fl" <<<"$HOST_FLAGS" && CPUFLAGS+=",+${fl/_/.}"
done
ARGS="-device isa-applesmc,osk=\"$OSK\" -smbios type=2 -device usb-kbd,bus=ehci.0,port=2 -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off -cpu ${CPUMODEL},${CPUFLAGS}"

echo
echo "Resumo:"
echo "  VM ${VMID} '${VMNAME}'  ${CORES} cores / ${MEMMB} MB  disco ${DISKGB}G em ${STOR}  rede ${BRIDGE}"
echo "  Instalador: $(basename "$ISO")  (HFS+ ${HFS_NAME}, $((HFS_LEN/1024/1024)) MiB)"
echo "  CPU: ${CPUMODEL},${CPUFLAGS}"
echo "  OpenCore: modo legado=$([[ $LEGACY == 1 ]] && echo sim || echo não)  verbose=$([[ $VERBOSE == 1 ]] && echo sim || echo não)"
yesno "Mandar ver?" s || die "cancelado."

mkdir -p "$WORKDIR"

# ---------------------------------------------------------------- OpenCore
OC_ISO="$WORKDIR/OpenCore.iso"
PATCH_OPTS=()
[[ $LEGACY == 1 ]] || PATCH_OPTS+=(--no-legacy)
[[ $VERBOSE == 1 ]] || PATCH_OPTS+=(--no-verbose)

# oc_prepare URL -> baixa o OpenCore-*.iso.gz em $OC_ISO e aplica o patch no config.plist.
# Retorna 1 (sem matar o script) se o download ou o patch falhar, para tentar a versão fixa.
oc_prepare() {
    local url=$1 ok=0
    info "  $url"
    curl -fsSL "$url" | gunzip > "$OC_ISO" || { warn "download do OpenCore falhou."; return 1; }
    LOOPDEV=$(losetup -fP --show "$OC_ISO") || return 1
    udevadm settle 2>/dev/null || sleep 2
    MNT=$(mktemp -d)
    if mount "${LOOPDEV}p1" "$MNT"; then
        cp "$MNT/EFI/OC/config.plist" "$WORKDIR/config.plist.original"
        if python3 "$LIBDIR/oc_legacy_patch.py" "$MNT/EFI/OC/config.plist" "${PATCH_OPTS[@]}"; then
            cp "$MNT/EFI/OC/config.plist" "$WORKDIR/config.plist.vm${VMID}"
            ok=1
        else
            warn "o config.plist desta versão do OpenCore não aceitou o patch do modo legado."
        fi
        sync; umount "$MNT"
    else
        warn "não consegui montar a partição EFI do OpenCore."
    fi
    rmdir "$MNT"; MNT=''
    losetup -d "$LOOPDEV"; LOOPDEV=''
    ((ok))
}

info "Baixando e ajustando o OpenCore (${OPENCORE_API}) ..."
OC_URL=$(curl -fsSL "$OPENCORE_API" \
         | grep -o '"browser_download_url": *"[^"]*OpenCore-v[^"]*\.iso\.gz"' | cut -d'"' -f4 | head -1) || OC_URL=''
if [[ -z $OC_URL ]] || ! oc_prepare "$OC_URL"; then
    [[ -z $OC_URL ]] && warn "não consegui achar o OpenCore-*.iso.gz na última release."
    warn "usando a versão testada (fixa) do OpenCore: ${OPENCORE_V21}"
    oc_prepare "$OPENCORE_V21" || die "o OpenCore fixo também falhou. Veja os avisos acima."
fi

# ---------------------------------------------------------------- VM
info "Criando VM ${VMID} ..."
qm create "$VMID" --name "$VMNAME" --ostype other --machine q35 --bios ovmf \
    --sockets 1 --cores "$CORES" --memory "$MEMMB" --balloon 0 \
    --efidisk0 "${STOR}:1,efitype=4m,pre-enrolled-keys=0" \
    --sata0 "${STOR}:${DISKGB},cache=unsafe,discard=on,ssd=1" \
    --net0 "e1000-82545em,bridge=${BRIDGE},firewall=0" \
    --vga std --tablet 1 --agent 0
VM_CREATED=$VMID

# importa direto como ide0 (NÃO use 'qm set --delete unused0': isso apaga o volume)
info "Importando OpenCore como ide0 ..."
qm disk import "$VMID" "$OC_ISO" "$STOR" --format raw --target-disk ide0 2>&1 | grep -v transferred || true
OCVOL=$(qm config "$VMID" | awk -F'[ ,]' '/^ide0:/{print $2}')
[[ -n $OCVOL ]] || die "importação do OpenCore falhou."
qm set "$VMID" --ide0 "${OCVOL},cache=unsafe" >/dev/null

# ---------------------------------------------------------------- disco do instalador
# GPT com uma partição HFS+ começando em 1 MiB; + 1 MiB de folga p/ GPT backup.
INST_MB=$(( (HFS_LEN + 1048575) / 1048576 + 2 ))
INST_SECT=$(( HFS_LEN / 512 ))
info "Criando disco do instalador (${INST_MB} MiB) ..."
# nome vazio = o PVE escolhe o próximo vm-<id>-disk-N livre
INSTVOL=$(pvesm alloc "$STOR" "$VMID" '' "${INST_MB}M" --format raw 2>/dev/null | grep -o "'[^']*'" | tr -d "'" | tail -1)
[[ -n $INSTVOL ]] || die "pvesm alloc falhou no storage ${STOR}."
INSTPATH=$(pvesm path "$INSTVOL")
[[ -b $INSTPATH || -f $INSTPATH ]] || die "storage ${STOR} não expõe caminho local (${INSTPATH}); use lvm/lvmthin/zfs/dir."

printf 'label: gpt\nstart=2048, size=%d, type=%s, name="Mac OS X Install"\n' "$INST_SECT" "$HFS_GUID" \
    | sfdisk -q "$INSTPATH" 2>&1 | grep -v 'Re-reading' || true
sfdisk -d "$INSTPATH" 2>/dev/null | grep -qi "$HFS_GUID" || die "falha ao gravar a GPT em ${INSTPATH}."

info "Copiando o instalador HFS+ (demora: $((HFS_LEN/1024/1024)) MiB) ..."
dd if="$ISO" of="$INSTPATH" bs=4M iflag=skip_bytes,count_bytes oflag=seek_bytes \
   skip="$HFS_OFF" count="$HFS_LEN" seek=1048576 conv=fsync,notrunc status=progress

SIG=$(dd if="$INSTPATH" bs=1 skip=$((1048576+1024)) count=2 status=none)
[[ $SIG == H+ || $SIG == HX ]] || die "assinatura HFS+ não encontrada no disco do instalador (achei '$SIG')."

qm set "$VMID" --sata1 "${INSTVOL},cache=unsafe" >/dev/null
qm set "$VMID" --boot "order=ide0;sata1;sata0" >/dev/null
qm set "$VMID" --args "$ARGS" >/dev/null

VM_DONE=1
info "VM ${VMID} pronta. Config:"
cat "/etc/pve/qemu-server/${VMID}.conf"
echo
echo "Configs do OpenCore salvos em: ${WORKDIR}/config.plist.{original,vm${VMID}}"
echo
echo "Próximos passos:"
echo "  - Console noVNC da VM ${VMID}; no picker do OpenCore escolha 'Mac OS X Install'."
echo "  - O disco de ${DISKGB}G vem cru, por isso a lista de destino do instalador aparece VAZIA."
echo "    Antes: Utilitários > Utilitário de Disco > disco de ${DISKGB}G > Particionar > 1 partição,"
echo "    Opções: Tabela GUID, formato 'Mac OS Extended (Journaled)'. Depois instale nele."
echo "  - Depois de instalado, dá pra remover o sata1 (instalador) e deixar boot ide0;sata0."
echo
if yesno "Ligar a VM agora?" s; then qm start "$VMID" && info "VM ${VMID} ligada."; fi
