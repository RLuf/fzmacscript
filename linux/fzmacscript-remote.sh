#!/usr/bin/env bash
# fzmacscript-remote.sh — roda o pve-macos-legacy.sh num host Proxmox remoto
# a partir de uma máquina Linux/macOS (via ssh/scp).
#
# uso: ./fzmacscript-remote.sh [-i chave] [-p porta] [usuario@]host_proxmox
#   ex.: ./fzmacscript-remote.sh root@192.168.0.24
#        ./fzmacscript-remote.sh pv01            # alias do ~/.ssh/config
set -euo pipefail

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

SSH_OPTS=()
while getopts ':i:p:h' o; do
    case $o in
        i) SSH_OPTS+=(-i "$OPTARG") ;;
        p) SSH_OPTS+=(-o "Port=$OPTARG") ;;
        h) usage 0 ;;
        *) usage 1 ;;
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 1 ]] || usage 1
TARGET=$1
# Sem usuário explícito: usa root, a menos que o ~/.ssh/config defina um User para o host.
# ('ssh -G' sempre imprime "user"; comparamos com o padrão sem config, '-F /dev/null'.)
if [[ $TARGET != *@* ]]; then
    cfg_user=$(ssh -G "${SSH_OPTS[@]}" "$TARGET" 2>/dev/null | awk '$1=="user"{print $2; exit}')
    def_user=$(ssh -G -F /dev/null "$TARGET" 2>/dev/null | awk '$1=="user"{print $2; exit}')
    [[ -n $cfg_user && $cfg_user != "$def_user" ]] || TARGET="root@$TARGET"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REMOTE_DIR=/root/fzmacscript
for b in ssh scp; do command -v "$b" >/dev/null || { echo "falta o comando $b" >&2; exit 1; }; done

echo "==> Copiando fzmacscript para ${TARGET}:${REMOTE_DIR}"
ssh "${SSH_OPTS[@]}" "$TARGET" "mkdir -p $REMOTE_DIR/lib"
scp "${SSH_OPTS[@]}" -q "$ROOT/pve-macos-legacy.sh" "$ROOT/urls.conf" "$TARGET:$REMOTE_DIR/"
scp "${SSH_OPTS[@]}" -q "$ROOT"/lib/*.py "$TARGET:$REMOTE_DIR/lib/"

echo "==> Executando no Proxmox (interativo)"
exec ssh "${SSH_OPTS[@]}" -t "$TARGET" "chmod +x $REMOTE_DIR/pve-macos-legacy.sh && $REMOTE_DIR/pve-macos-legacy.sh"
