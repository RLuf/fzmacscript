#!/usr/bin/env bash
# install.sh — baixa a última release do fzmacscript direto no host Proxmox.
#
# Ordem de tentativa:
#   1. GitHub CLI logado (gh auth login);
#   2. variável GITHUB_TOKEN com token de leitura (repo privado; nunca grave o token em arquivo versionado);
#   3. sem credencial, pela API pública (funciona quando o repositório é público).
#
# uso: bash install.sh [diretório_destino]
#      GITHUB_TOKEN=xxx bash install.sh   # repo privado sem gh
set -euo pipefail

REPO=RLuf/fzmacscript
DEST=${1:-/root/fzmacscript}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
    echo "==> Baixando a última release com gh"
    gh release download --repo "$REPO" --pattern 'fzmacscript-linux-*.tar.gz' --dir "$TMP"
else
    AUTH=()
    if [[ -n ${GITHUB_TOKEN:-} ]]; then
        echo "==> Baixando a última release via API (GITHUB_TOKEN)"
        AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")
    else
        echo "==> Baixando a última release pela API pública (sem credencial)"
    fi
    api() { curl -fsSL "${AUTH[@]}" -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }
    if ! JSON=$(api "https://api.github.com/repos/$REPO/releases/latest"); then
        echo "ERRO: não achei a release de $REPO. Se o repositório for privado, faça 'gh auth login' ou exporte GITHUB_TOKEN." >&2
        exit 1
    fi
    ASSET=$(python3 -c 'import json,sys; a=[x for x in json.load(sys.stdin)["assets"] if x["name"].startswith("fzmacscript-linux-") and x["name"].endswith(".tar.gz")]; print(a[0]["url"], a[0]["name"]) if a else sys.exit("ERRO: a release não tem o fzmacscript-linux-*.tar.gz")' <<<"$JSON")
    read -r URL NAME <<<"$ASSET"
    api -H "Accept: application/octet-stream" -o "$TMP/$NAME" "$URL"
fi

mkdir -p "$DEST"
tar -xzf "$TMP"/fzmacscript-linux-*.tar.gz -C "$DEST" --strip-components=1
chmod +x "$DEST/pve-macos-legacy.sh"
echo "==> Instalado em $DEST"
echo "    Rode: $DEST/pve-macos-legacy.sh"
